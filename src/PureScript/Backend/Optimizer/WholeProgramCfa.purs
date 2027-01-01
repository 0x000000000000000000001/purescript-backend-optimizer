-- | Target-independent whole-program 0-CFA constant-argument analysis and
-- | specialization powered by `Purlog.Iteration` (100 % pure PureScript,
-- | zero-FFI, unboxed SoA semi-naive Datalog).
-- |
-- | Runs over live post-PBO `BackendModule`s in topological order:
-- |   1. Extracts direct call-site arguments, interprocedural parameter-to-parameter
-- |      flow edges, and conservative escape / partial-application / root sets.
-- |   2. Solves the exact 0-CFA constant-value fixpoint via `Purlog.Iteration`
-- |      with widening at cardinality 1 (`advance2Widened 1`).
-- |   3. Specializes proven single-constant parameters:
-- |      - Tier 1 (in-place body specialization): upstream/same-module global
-- |        references and pure non-Number literals, keeping parameter signatures
-- |        intact (zero call-site ABI changes, zero import cycles).
-- |      - Tier 2 (optional single-caller-module clone): downstream global
-- |        constants (e.g. `Dodo.print` with `Tidy.Printer.plainText`) cloned
-- |        into the unique downstream caller module when all internal deps are
-- |        exported (zero import cycles, zero code duplication).
-- |   4. Re-optimizes only the specialized bindings with `Semantics.optimize` so
-- |      typeclass dictionary projections and higher-order callbacks inline into
-- |      direct native operations across every downstream backend.
module PureScript.Backend.Optimizer.WholeProgramCfa
  ( CfaConstant(..)
  , CfaPolicy
  , CfaSpecialization
  , CfaStats
  , CfaResult
  , CfaRewriteEnv
  , defaultCfaPolicy
  , solveWholeProgramCfa
  , applyWholeProgramCfa
  , applyWholeProgramCfaWithSolved
  , formatCfaSummary
  ) where

import Prelude

import Control.Monad.ST as ST
import Control.Monad.ST.Ref as STRef
import Data.Array as Array
import Data.Array.NonEmpty as NonEmptyArray
import Data.Array.ST as STArray
import Data.Foldable (foldl)
import Data.Foldable as Foldable
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe)
import Data.Set (Set)
import Data.Set as Set
import Data.String.CodeUnits as SCU
import Data.Tuple (Tuple(..), fst, snd)
import Effect.Unsafe (unsafePerformEffect)
import Partial.Unsafe (unsafePartial)
import PureScript.Backend.Optimizer.Analysis
  ( BackendAnalysis(..)
  , analyze
  , analyzeEffectBlock
  , bump
  )
import PureScript.Backend.Optimizer.BoundedMemo (createUnaryMemo)
import PureScript.Backend.Optimizer.Convert (BackendImplementations, BackendModule)
import PureScript.Backend.Optimizer.CoreFn
  ( Ident(..)
  , Literal(..)
  , ModuleName(..)
  , Prop(..)
  , Qualified(..)
  , eqIdents
  , eqQualifiedIdent
  )
import PureScript.Backend.Optimizer.NativeMaps
  ( insertQualifiedIdentImpl
  , lookupQualifiedIdentImpl
  , qualifiedIdentCompare
  )
import PureScript.Backend.Optimizer.Semantics
  ( BackendExpr(..)
  , BackendSemantics(..)
  , Ctx(..)
  , Env(..)
  , EvalRef(..)
  , ExternImpl(..)
  , ExternSpine(..)
  , InlineAccessor(..)
  , InlineDirective(..)
  , InlineDirectiveMap
  , NeutralExpr(..)
  , OptimizationProfile(..)
  , evalExternFromImplWithProfile
  , evalExternRefFromImpl
  , freeze
  , hasLocalRec
  , instantiateNeutralTypeWith
  , lookupDirective
  , optimize
  , unwrapSemTyped
  )
import PureScript.Backend.Optimizer.Semantics.Foreign (ForeignEval)
import PureScript.Backend.Optimizer.Syntax
  ( BackendAccessor(..)
  , BackendEffect(..)
  , BackendOperator(..)
  , BackendOperator1(..)
  , BackendSyntax(..)
  , Level
  , Pair(..)
  )
import PureScript.Backend.Optimizer.TypeSubstitution as TypeSubstitution
import Purlog.Iteration
  ( advance1
  , advance2Widened
  , complete1
  , complete2
  , fromJoin1_2StaticTo1
  , fromJoin2_2StaticTo2
  , newVar1
  , newVar2
  , push1
  , push2
  )
import Purlog.Relation
  ( Rel2(..)
  , rel1Member
  , rel2FromST
  , rel2Size
  )

data CfaConstant
  = CfaVar (Qualified Ident)
  | CfaLitInt Int
  | CfaLitBool Boolean
  | CfaLitChar Char
  | CfaLitString String

derive instance Eq CfaConstant
derive instance Ord CfaConstant

type CfaPolicy =
  { entryRoots :: Set (Qualified Ident)
  , opaqueModules :: Set ModuleName
  , enableDownstreamClone :: Boolean
  , maxCloneSize :: Int
  , rewriteLimit :: Int
  }

type CfaSpecialization =
  { decl :: Qualified Ident
  , params :: Map Int CfaConstant
  }

type CfaStats =
  { totalDecls :: Int
  , totalParams :: Int
  , escapedParams :: Int
  , provenParams :: Int
  , provenDecls :: Int
  , specializedInPlace :: Int
  , specializedCloned :: Int
  }

type CfaResult =
  { provenByDecl :: Map (Qualified Ident) (Map Int CfaConstant)
  , callerModsByDecl :: Map (Qualified Ident) (Set ModuleName)
  , promotedExportsByMod :: Map ModuleName (Set Ident)
  , stats :: CfaStats
  }

type CfaRewriteEnv =
  { directives :: InlineDirectiveMap
  , foreignSemantics :: Map (Qualified Ident) ForeignEval
  , analyzeCustom :: Ctx -> BackendSyntax BackendExpr -> Maybe BackendAnalysis
  }

defaultCfaPolicy :: ModuleName -> CfaPolicy
defaultCfaPolicy mainMod =
  { entryRoots: Set.singleton (Qualified (Just mainMod) (Ident "main"))
  , opaqueModules: Set.empty
  , enableDownstreamClone: true
  , maxCloneSize: 4096
  , rewriteLimit: 200
  }

type DeclSig =
  { qual :: Qualified Ident
  , isUncurried :: Boolean
  , arity :: Int
  , paramBase :: Int
  , paramLevelToSlot :: Map Level Int
  }

atInt :: Array Int -> Int -> Int
atInt arr i = unsafePartial (Array.unsafeIndex arr i)

atAny :: forall a. Array a -> Int -> a
atAny arr i = unsafePartial (Array.unsafeIndex arr i)

unwrapNeutral :: NeutralExpr -> NeutralExpr
unwrapNeutral (NeutralExpr (Typed _ inner)) = unwrapNeutral inner
unwrapNeutral (NeutralExpr (TypeApp inner _)) = unwrapNeutral inner
unwrapNeutral other = other

extractTopLevelParams :: NeutralExpr -> Maybe { isUncurried :: Boolean, params :: Array (Tuple (Maybe Ident) Level) }
extractTopLevelParams expr = case unwrapNeutral expr of
  NeutralExpr (Abs ps body) ->
    Just { isUncurried: false, params: NonEmptyArray.toArray ps <> collectMoreAbs body }
  NeutralExpr (UncurriedAbs ps _) | not (Array.null ps) ->
    Just { isUncurried: true, params: ps }
  _ ->
    Nothing
  where
  collectMoreAbs e = case unwrapNeutral e of
    NeutralExpr (Abs ps b) -> NonEmptyArray.toArray ps <> collectMoreAbs b
    _ -> []

qualKey :: Qualified Ident -> String
qualKey (Qualified mbMod (Ident nm)) = case mbMod of
  Just (ModuleName mn) -> mn <> "." <> nm
  Nothing -> "." <> nm

constKey :: CfaConstant -> String
constKey = case _ of
  CfaVar q -> "V:" <> qualKey q
  CfaLitInt n -> "I:" <> show n
  CfaLitBool b -> if b then "B:1" else "B:0"
  CfaLitChar c -> "C:" <> show c
  CfaLitString s -> "S:" <> s

extractCandidateConst :: ModuleName -> NeutralExpr -> Maybe CfaConstant
extractCandidateConst selfMod expr = case unwrapNeutral expr of
  NeutralExpr (Var (Qualified mbMod id_)) ->
    let
      mn = fromMaybe selfMod mbMod
    in
      if mn == ModuleName "Effect.Unsafe" || mn == ModuleName "Debug" then
        Nothing
      else
        Just (CfaVar (Qualified (Just mn) id_))
  NeutralExpr (Lit lit) -> case lit of
    LitInt n -> Just (CfaLitInt n)
    LitBoolean b -> Just (CfaLitBool b)
    LitChar c -> Just (CfaLitChar c)
    LitString s | SCU.length s <= 32 -> Just (CfaLitString s)
    _ -> Nothing
  _ ->
    Nothing

-- | Solve whole-program 0-CFA single-constant parameter facts over a set of
-- | post-PBO `BackendModule`s using `Purlog.Iteration`'s SoA semi-naive engine.
solveWholeProgramCfa :: CfaPolicy -> Array BackendModule -> CfaResult
solveWholeProgramCfa policy mods = ST.run do
  -- Phase 1: Index all top-level function parameter slots across live modules.
  declSigMapRef <- STRef.new (Map.empty :: Map String DeclSig)
  paramOwnerBuf <- STArray.new
  paramIndexBuf <- STArray.new
  paramCountRef <- STRef.new 0
  declCountRef <- STRef.new 0

  ST.for 0 (Array.length mods) \mi -> do
    let m = atAny mods mi
    let selfMod = m.name
    ST.for 0 (Array.length m.bindings) \gi -> do
      let grp = atAny m.bindings gi
      ST.for 0 (Array.length grp.bindings) \bi -> do
        let Tuple id_ expr = atAny grp.bindings bi
        let qual = Qualified (Just selfMod) id_
        void (STRef.modify (_ + 1) declCountRef)
        case extractTopLevelParams expr of
          Nothing -> pure unit
          Just { isUncurried, params } -> do
            base <- STRef.read paramCountRef
            let arity = Array.length params
            _ <- STRef.write (base + arity) paramCountRef
            let
              lvlToSlot =
                foldl
                  (\acc (Tuple i (Tuple _ lvl)) -> Map.insert lvl (base + i) acc)
                  Map.empty
                  (Array.mapWithIndex Tuple params)
            ST.for 0 arity \pi -> do
              _ <- STArray.push qual paramOwnerBuf
              void (STArray.push pi paramIndexBuf)
            let sig = { qual, isUncurried, arity, paramBase: base, paramLevelToSlot: lvlToSlot }
            void (STRef.modify (Map.insert (qualKey qual) sig) declSigMapRef)

  declSigMap <- STRef.read declSigMapRef
  totalParams <- STRef.read paramCountRef
  totalDecls <- STRef.read declCountRef
  paramOwnerArr <- STArray.unsafeFreeze paramOwnerBuf
  paramIndexArr <- STArray.unsafeFreeze paramIndexBuf

  if totalParams == 0 then
    pure
      { provenByDecl: Map.empty
      , callerModsByDecl: Map.empty
      , promotedExportsByMod: Map.empty
      , stats:
          { totalDecls
          , totalParams: 0
          , escapedParams: 0
          , provenParams: 0
          , provenDecls: 0
          , specializedInPlace: 0
          , specializedCloned: 0
          }
      }
  else do
    paramTopVar <- newVar1
    paramValVar <- newVar2
    flowFromBuf <- STArray.new
    flowToBuf <- STArray.new

    valIdMapRef <- STRef.new (Map.empty :: Map String Int)
    valArrBuf <- STArray.new
    valCountRef <- STRef.new 0
    callerModsRef <- STRef.new (Map.empty :: Map (Qualified Ident) (Set ModuleName))

    let
      internConst c = do
        let k = constKey c
        m <- STRef.read valIdMapRef
        case Map.lookup k m of
          Just vid -> pure vid
          Nothing -> do
            vid <- STRef.read valCountRef
            _ <- STRef.write (vid + 1) valCountRef
            _ <- STArray.push c valArrBuf
            _ <- STRef.write (Map.insert k vid m) valIdMapRef
            pure vid

      markDeclAllTop sig =
        ST.for 0 sig.arity \pi ->
          push1 (sig.paramBase + pi) paramTopVar

      recordCaller qual callerMod =
        void $ STRef.modify
          ( Map.alter
              ( case _ of
                  Nothing -> Just (Set.singleton callerMod)
                  Just s -> Just (Set.insert callerMod s)
              )
              qual
          )
          callerModsRef

      qualify selfMod (Qualified mbMod id_) = Qualified (Just (fromMaybe selfMod mbMod)) id_

      lookupSig selfMod q = Map.lookup (qualKey (qualify selfMod q)) declSigMap

      -- Mark roots, opaque modules, and foreign-exposed bindings as Top.
    ST.for 0 (Array.length mods) \mi -> do
      let m = atAny mods mi
      let isOpaqueMod = Set.member m.name policy.opaqueModules
      ST.for 0 (Array.length m.bindings) \gi -> do
        let grp = atAny m.bindings gi
        ST.for 0 (Array.length grp.bindings) \bi -> do
          let Tuple id_ _ = atAny grp.bindings bi
          let qual = Qualified (Just m.name) id_
          when (isOpaqueMod || Set.member qual policy.entryRoots) do
            case Map.lookup (qualKey qual) declSigMap of
              Just sig -> markDeclAllTop sig
              Nothing -> pure unit

    -- Phase 2: Extract call-site arguments, param-flow edges, and escapes.
    let
      walkArgs selfMod callerParamMap isUncurriedCall headQual args =
        case lookupSig selfMod headQual of
          Just sig | sig.isUncurried == isUncurriedCall -> do
            let fullQual = qualify selfMod headQual
            recordCaller fullQual selfMod
            let nArgs = Array.length args
            let matched = min sig.arity nArgs
            ST.for 0 matched \ai -> do
              let arg = atAny args ai
              let targetSlot = sig.paramBase + ai
              case extractCandidateConst selfMod arg of
                Just c -> do
                  vid <- internConst c
                  push2 targetSlot vid paramValVar
                Nothing -> case unwrapNeutral arg of
                  NeutralExpr (Local _ lvl) -> case Map.lookup lvl callerParamMap of
                    Just srcSlot -> do
                      _ <- STArray.push srcSlot flowFromBuf
                      void (STArray.push targetSlot flowToBuf)
                    Nothing ->
                      push1 targetSlot paramTopVar
                  _ ->
                    push1 targetSlot paramTopVar
            -- Partial application leaves trailing parameters unknown.
            when (nArgs < sig.arity) do
              ST.for nArgs sig.arity \pi ->
                push1 (sig.paramBase + pi) paramTopVar
            -- Walk inside every argument expression so any nested Var/App is analyzed.
            ST.for 0 nArgs \ai ->
              walkExpr selfMod callerParamMap (atAny args ai)
          Just sig -> do
            -- Calling convention mismatch (curried vs uncurried): conservatively escape.
            markDeclAllTop sig
            ST.for 0 (Array.length args) \ai ->
              walkExpr selfMod callerParamMap (atAny args ai)
          Nothing ->
            ST.for 0 (Array.length args) \ai ->
              walkExpr selfMod callerParamMap (atAny args ai)

      walkExpr selfMod callerParamMap (NeutralExpr syn) = case syn of
        Typed _ inner -> walkExpr selfMod callerParamMap inner
        TypeApp inner _ -> walkExpr selfMod callerParamMap inner
        Var q -> case lookupSig selfMod q of
          Just sig -> markDeclAllTop sig
          Nothing -> pure unit
        App fn argsNea ->
          let
            args = NonEmptyArray.toArray argsNea
          in
            case unwrapNeutral fn of
              NeutralExpr (Var q) ->
                walkArgs selfMod callerParamMap false q args
              _ -> do
                walkExpr selfMod callerParamMap fn
                ST.for 0 (Array.length args) \i ->
                  walkExpr selfMod callerParamMap (atAny args i)
        UncurriedApp fn args ->
          case unwrapNeutral fn of
            NeutralExpr (Var q) ->
              walkArgs selfMod callerParamMap true q args
            _ -> do
              walkExpr selfMod callerParamMap fn
              ST.for 0 (Array.length args) \i ->
                walkExpr selfMod callerParamMap (atAny args i)
        UncurriedEffectApp fn args -> do
          walkExpr selfMod callerParamMap fn
          ST.for 0 (Array.length args) \i ->
            walkExpr selfMod callerParamMap (atAny args i)
        Abs _ body -> walkExpr selfMod callerParamMap body
        UncurriedAbs _ body -> walkExpr selfMod callerParamMap body
        UncurriedEffectAbs _ body -> walkExpr selfMod callerParamMap body
        Let _ _ v b -> do
          walkExpr selfMod callerParamMap v
          walkExpr selfMod callerParamMap b
        LetRec _ bs b -> do
          let arr = NonEmptyArray.toArray bs
          ST.for 0 (Array.length arr) \i ->
            walkExpr selfMod callerParamMap (snd (atAny arr i))
          walkExpr selfMod callerParamMap b
        EffectBind _ _ v b -> do
          walkExpr selfMod callerParamMap v
          walkExpr selfMod callerParamMap b
        EffectPure v -> walkExpr selfMod callerParamMap v
        EffectDefer v -> walkExpr selfMod callerParamMap v
        Accessor v _ -> walkExpr selfMod callerParamMap v
        Update v ps -> do
          walkExpr selfMod callerParamMap v
          ST.for 0 (Array.length ps) \i ->
            case atAny ps i of
              Prop _ pv -> walkExpr selfMod callerParamMap pv
        CtorSaturated _ _ _ _ fs ->
          ST.for 0 (Array.length fs) \i ->
            walkExpr selfMod callerParamMap (snd (atAny fs i))
        Branch ps d -> do
          let arr = NonEmptyArray.toArray ps
          ST.for 0 (Array.length arr) \i ->
            case atAny arr i of
              Pair c b -> do
                walkExpr selfMod callerParamMap c
                walkExpr selfMod callerParamMap b
          walkExpr selfMod callerParamMap d
        PrimOp op -> case op of
          Op1 _ a -> walkExpr selfMod callerParamMap a
          Op2 _ a b -> do
            walkExpr selfMod callerParamMap a
            walkExpr selfMod callerParamMap b
        PrimEffect ef -> case ef of
          EffectRefNew a -> walkExpr selfMod callerParamMap a
          EffectRefRead a -> walkExpr selfMod callerParamMap a
          EffectRefWrite a b -> do
            walkExpr selfMod callerParamMap a
            walkExpr selfMod callerParamMap b
        Lit lit -> case lit of
          LitArray xs ->
            ST.for 0 (Array.length xs) \i ->
              walkExpr selfMod callerParamMap (atAny xs i)
          LitRecord ps ->
            ST.for 0 (Array.length ps) \i ->
              case atAny ps i of
                Prop _ pv -> walkExpr selfMod callerParamMap pv
          _ -> pure unit
        _ -> pure unit

    ST.for 0 (Array.length mods) \mi -> do
      let m = atAny mods mi
      let selfMod = m.name
      ST.for 0 (Array.length m.bindings) \gi -> do
        let grp = atAny m.bindings gi
        ST.for 0 (Array.length grp.bindings) \bi -> do
          let Tuple id_ expr = atAny grp.bindings bi
          let qual = Qualified (Just selfMod) id_
          let
            callerParamMap = case Map.lookup (qualKey qual) declSigMap of
              Just sig -> sig.paramLevelToSlot
              Nothing -> Map.empty
          walkExpr selfMod callerParamMap expr

    -- Phase 3: Semi-naive Datalog fixpoint in Purlog.Iteration with widening at 1.
    paramFlowRel <- rel2FromST flowFromBuf flowToBuf
    _ <- advance1 paramTopVar
    _ <- advance2Widened 1 paramTopVar paramValVar

    let
      fixpointLoop = do
        fromJoin1_2StaticTo1 paramTopVar paramFlowRel 1 paramTopVar
        fromJoin2_2StaticTo2 paramValVar paramFlowRel 2 1 paramValVar
        cTop <- advance1 paramTopVar
        cVal <- advance2Widened 1 paramTopVar paramValVar
        when (cTop || cVal) fixpointLoop

    fixpointLoop

    topRel <- complete1 paramTopVar
    valRel@(Rel2 vCol0 vCol1) <- complete2 paramValVar
    valArr <- STArray.unsafeFreeze valArrBuf
    callerModsByDecl <- STRef.read callerModsRef

    -- Phase 4: Collect strictly proven single-constant parameters (not in Top).
    provenRef <- STRef.new (Map.empty :: Map (Qualified Ident) (Map Int CfaConstant))
    provenCountRef <- STRef.new 0
    let nVals = rel2Size valRel
    ST.for 0 nVals \i -> do
      let slot = atInt vCol0 i
      unless (rel1Member slot topRel) do
        let vid = atInt vCol1 i
        let owner = atAny paramOwnerArr slot
        let pIdx = atInt paramIndexArr slot
        let cVal = atAny valArr vid
        void (STRef.modify (_ + 1) provenCountRef)
        void $ STRef.modify
          ( Map.alter
              ( case _ of
                  Nothing -> Just (Map.singleton pIdx cVal)
                  Just pm -> Just (Map.insert pIdx cVal pm)
              )
              owner
          )
          provenRef

    provenByDecl <- STRef.read provenRef
    provenParams <- STRef.read provenCountRef
    let
      escapedParams = case topRel of
        _ -> countTop topRel totalParams
    pure
      { provenByDecl
      , callerModsByDecl
      , promotedExportsByMod: Map.empty
      , stats:
          { totalDecls
          , totalParams
          , escapedParams
          , provenParams
          , provenDecls: Map.size provenByDecl
          , specializedInPlace: 0
          , specializedCloned: 0
          }
      }
  where
  countTop topRel total = ST.run do
    cRef <- STRef.new 0
    ST.for 0 total \i ->
      when (rel1Member i topRel) (void (STRef.modify (_ + 1) cRef))
    STRef.read cRef

-- =============================================================================
-- Specialization & Re-Optimization (Tier 1 in-place + Tier 2 downstream clone)
-- =============================================================================

constToNeutral :: CfaConstant -> NeutralExpr
constToNeutral = case _ of
  CfaVar q -> NeutralExpr (Var q)
  CfaLitInt n -> NeutralExpr (Lit (LitInt n))
  CfaLitBool b -> NeutralExpr (Lit (LitBoolean b))
  CfaLitChar c -> NeutralExpr (Lit (LitChar c))
  CfaLitString s -> NeutralExpr (Lit (LitString s))

neutralExprSize :: NeutralExpr -> Int
neutralExprSize (NeutralExpr syn) = case syn of
  Typed _ inner -> neutralExprSize inner
  TypeApp inner _ -> neutralExprSize inner
  _ -> 1 + Foldable.foldl (\acc ch -> acc + neutralExprSize ch) 0 syn

-- | Collect all module-qualified value/ctor references appearing inside a NeutralExpr.
collectExternalModRefs :: ModuleName -> NeutralExpr -> Set ModuleName
collectExternalModRefs selfMod = go Set.empty
  where
  addQual acc (Qualified mbMod _) = case mbMod of
    Just mn | mn /= selfMod && mn /= ModuleName "Prim" -> Set.insert mn acc
    _ -> acc
  go acc (NeutralExpr syn) =
    let
      acc1 = case syn of
        Var q -> addQual acc q
        CtorSaturated q _ _ _ _ -> addQual acc q
        Accessor _ (GetCtorField q _ _ _ _ _) -> addQual acc q
        PrimOp (Op1 (OpIsTag q) _) -> addQual acc q
        _ -> acc
    in
      Foldable.foldl go acc1 syn

-- | Collect private (non-exported) bindings/constructors of `originMod`
-- | referenced by `expr` (other than `selfIdent`). Returns `Nothing` if any
-- | referenced symbol does not exist as a binding/foreign/ctor in `originMod`,
-- | or `Just privateIds` (which can be safely promoted into `originMod.exports`
-- | when cloning `expr` into a downstream module).
collectPromotableOriginRefs :: BackendModule -> Ident -> NeutralExpr -> Maybe (Set Ident)
collectPromotableOriginRefs originMod selfIdent expr =
  go Set.empty expr
  where
  originName = originMod.name
  ctorNames =
    Foldable.foldl
      (\s meta -> Set.union s (Set.fromFoldable (Map.keys meta.constructors)))
      Set.empty
      originMod.dataTypes
  definedNames =
    Foldable.foldl
      (\s grp -> Foldable.foldl (\acc (Tuple id_ _) -> Set.insert id_ acc) s grp.bindings)
      (Set.union (Set.fromFoldable (Map.keys originMod.foreign)) ctorNames)
      originMod.bindings
  checkQual acc (Qualified mbMod id_) = case mbMod of
    Nothing -> checkLocal acc id_
    Just mn | mn == originName -> checkLocal acc id_
    _ -> Just acc
  checkLocal acc id_
    | eqIdents id_ selfIdent = Just acc
    | Set.member id_ originMod.exports || Map.member id_ originMod.foreign = Just acc
    | Set.member id_ definedNames = Just (Set.insert id_ acc)
    | otherwise = Nothing
  go acc (NeutralExpr syn) = do
    acc1 <- case syn of
      Var q -> checkQual acc q
      CtorSaturated q _ _ _ _ -> checkQual acc q
      Accessor _ (GetCtorField q _ _ _ _ _) -> checkQual acc q
      PrimOp (Op1 (OpIsTag q) _) -> checkQual acc q
      _ -> Just acc
    Foldable.foldM go acc1 syn

-- | Qualify any module-local `Qualified Nothing id` references to `originMod`
-- | and rewrite `Var originQual` to `Var targetQual` (for self-recursive clones).
qualifyAndRewriteSelf :: ModuleName -> Qualified Ident -> Qualified Ident -> NeutralExpr -> NeutralExpr
qualifyAndRewriteSelf originMod originQual targetQual = go
  where
  fixQual q@(Qualified mbMod id_) =
    let
      full = case mbMod of
        Nothing -> Qualified (Just originMod) id_
        Just _ -> q
    in
      if eqQualifiedIdent full originQual then targetQual else full
  go (NeutralExpr syn) = NeutralExpr $ case syn of
    Var q -> Var (fixQual q)
    CtorSaturated q ct ty tag fs ->
      CtorSaturated (fixQual q) ct ty tag (map (\(Tuple k v) -> Tuple k (go v)) fs)
    Accessor e (GetCtorField q ct ty tag f idx) ->
      Accessor (go e) (GetCtorField (fixQual q) ct ty tag f idx)
    PrimOp (Op1 (OpIsTag q) e) ->
      PrimOp (Op1 (OpIsTag (fixQual q)) (go e))
    _ -> map go syn

-- | Rewrite all references `Var fromQual` to `Var toQual` inside a NeutralExpr.
rewriteVarRefs :: ModuleName -> Map (Qualified Ident) (Qualified Ident) -> NeutralExpr -> NeutralExpr
rewriteVarRefs selfMod rewrites = go
  where
  go (NeutralExpr syn) = NeutralExpr $ case syn of
    Var (Qualified mbMod id_) ->
      let
        full = Qualified (Just (fromMaybe selfMod mbMod)) id_
      in
        case Map.lookup full rewrites of
          Just replacement -> Var replacement
          Nothing -> Var (Qualified mbMod id_)
    _ -> map go syn

-- | Substitute proven constant arguments for the corresponding top-level
-- | parameter `Level`s inside the function body while preserving all outer
-- | curried `Abs` / `UncurriedAbs` parameter lists and type wrappers intact.
substituteTopLevelParams :: Map Int CfaConstant -> NeutralExpr -> NeutralExpr
substituteTopLevelParams paramMap = goTop 0 Map.empty
  where
  addSubs offset params subs =
    foldl
      ( \acc (Tuple i (Tuple _ lvl)) -> case Map.lookup (offset + i) paramMap of
          Just c -> Map.insert lvl (constToNeutral c) acc
          Nothing -> acc
      )
      subs
      (Array.mapWithIndex Tuple params)

  goTop offset subs (NeutralExpr syn) = case syn of
    Typed ty inner -> NeutralExpr (Typed ty (goTop offset subs inner))
    TypeApp inner ty -> NeutralExpr (TypeApp (goTop offset subs inner) ty)
    Abs ps body ->
      let
        psArr = NonEmptyArray.toArray ps
        subs' = addSubs offset psArr subs
        nextOffset = offset + Array.length psArr
      in
        NeutralExpr (Abs ps (goTop nextOffset subs' body))
    UncurriedAbs ps body | offset == 0 ->
      let
        subs' = addSubs 0 ps subs
      in
        NeutralExpr (UncurriedAbs ps (substLocals subs' body))
    _ -> substLocals subs (NeutralExpr syn)

  substLocals :: Map Level NeutralExpr -> NeutralExpr -> NeutralExpr
  substLocals subs = go
    where
    go expr@(NeutralExpr syn)
      | Map.isEmpty subs = expr
      | otherwise = case syn of
          Local _ lvl -> fromMaybe expr (Map.lookup lvl subs)
          Let id_ lvl v b ->
            NeutralExpr (Let id_ lvl (go v) (substLocals (Map.delete lvl subs) b))
          LetRec lvl bs b ->
            let subs' = Map.delete lvl subs
            in NeutralExpr (LetRec lvl (map (\(Tuple k v) -> Tuple k (substLocals subs' v)) bs) (substLocals subs' b))
          EffectBind id_ lvl v b ->
            NeutralExpr (EffectBind id_ lvl (go v) (substLocals (Map.delete lvl subs) b))
          Abs ps b ->
            let subs' = foldl (\m (Tuple _ l) -> Map.delete l m) subs ps
            in NeutralExpr (Abs ps (substLocals subs' b))
          UncurriedAbs ps b ->
            let subs' = foldl (\m (Tuple _ l) -> Map.delete l m) subs ps
            in NeutralExpr (UncurriedAbs ps (substLocals subs' b))
          UncurriedEffectAbs ps b ->
            let subs' = foldl (\m (Tuple _ l) -> Map.delete l m) subs ps
            in NeutralExpr (UncurriedEffectAbs ps (substLocals subs' b))
          _ -> NeutralExpr (map go syn)

-- | Convert a `NeutralExpr` into a `BackendExpr` with fresh `BackendAnalysis`.
neutralToBackendExpr :: Ctx -> NeutralExpr -> BackendExpr
neutralToBackendExpr ctx@(Ctx { analyze: analyzeSyn }) = go
  where
  go (NeutralExpr syn) =
    let syn' = map go syn
    in ExprSyntax (analyzeSyn ctx syn') syn'

-- | Add `InlineProp` directives for small record literals substituted as
-- | constant arguments (e.g. `Tidy.Printer.plainText`) so their fields inline
-- | directly into the specialized function body during re-optimization.
boostSmallRecordDirectives
  :: BackendImplementations
  -> Map Int CfaConstant
  -> InlineDirectiveMap
  -> InlineDirectiveMap
boostSmallRecordDirectives impls paramMap dirs0 =
  Foldable.foldl step dirs0 paramMap
  where
  step dirs = case _ of
    CfaVar qual -> case lookupQualifiedIdentImpl qualifiedIdentCompare qual impls of
      Just (Tuple (BackendAnalysis s) (ExternExpr _ expr))
        | s.size <= 64 -> case unwrapNeutral expr of
            NeutralExpr (Lit (LitRecord props)) ->
              let
                propDirs =
                  Foldable.foldl
                    (\m (Prop k _) -> Map.insert (InlineProp k) InlineAlways m)
                    Map.empty
                    props
              in
                Map.alter
                  ( case _ of
                      Nothing -> Just propDirs
                      Just existing -> Just (Map.union existing propDirs)
                  )
                  (EvalExtern qual)
                  dirs
            _ -> dirs
      _ -> dirs
    _ -> dirs

-- | Re-optimize a single specialized `NeutralExpr` via `Semantics.optimize`
-- | using the whole-program `BackendImplementations` table.
reoptimizeSpecialized
  :: CfaRewriteEnv
  -> Int
  -> BackendImplementations
  -> InlineDirectiveMap
  -> ModuleName
  -> Array (Qualified Ident)
  -> Qualified Ident
  -> Map Int CfaConstant
  -> NeutralExpr
  -> Tuple (Tuple BackendAnalysis ExternImpl) NeutralExpr
reoptimizeSpecialized rewriteEnv rewriteLimit impls baseDirs currentMod recGroup qual paramMap expr0 =
  let
    dirs = boostSmallRecordDirectives impls paramMap baseDirs
    typeInfoMemo = unsafePerformEffect TypeSubstitution.createTypeInfoMemo
    hasLocalRecMemo = unsafePerformEffect (createUnaryMemo 1024 hasLocalRec)
    lookupExt q mbProp = case lookupQualifiedIdentImpl qualifiedIdentCompare q impls of
      Just (Tuple a (ExternDict _ _ props)) -> case mbProp of
        Just prop -> map fst (Array.findMap (\(Prop p v) -> if p == prop then Just v else Nothing) props)
        Nothing -> Just a
      Just (Tuple a _) -> Just a
      Nothing -> Nothing
    analyzeFn c@(Ctx { effect }) syn =
      case rewriteEnv.analyzeCustom c syn of
        Just a -> bump a
        Nothing ->
          if effect then analyzeEffectBlock lookupExt syn
          else analyze lookupExt syn
    ctx = Ctx
      { currentModule: currentMod
      , currentLevel: 0
      , lookupExtern: lookupExt
      , analyze: analyzeFn
      , effect: false
      }
    topEnv (Env e) = Env e { locals = Map.empty, localsSize = 0, typeSubst = Map.empty }
    isRuntimeSpine = case _ of
      ExternTypeApp _ -> false
      ExternDictType _ -> false
      _ -> true
    unwrapExternSpine = case _ of
      ExternApp sems -> ExternApp (unwrapSemTyped <$> sems)
      ExternUncurriedApp sems -> ExternUncurriedApp (unwrapSemTyped <$> sems)
      other -> other
    unwrapNonCallbackSemTyped sem = case unwrapSemTyped sem of
      SemLam _ _ _ -> sem
      SemMkFn _ -> sem
      SemMkEffectFn _ -> sem
      NeutLit (LitRecord _) -> sem
      NeutLit (LitArray _) -> sem
      unwrapped -> unwrapped
    unwrapNonCallbackExternSpine = case _ of
      ExternApp sems -> ExternApp (unwrapNonCallbackSemTyped <$> sems)
      ExternUncurriedApp sems -> ExternUncurriedApp (unwrapNonCallbackSemTyped <$> sems)
      other -> other
    evalExternRefFn env q =
      if Array.elem q recGroup then Nothing
      else case lookupQualifiedIdentImpl qualifiedIdentCompare q impls of
        Just impl -> Just (evalExternRefFromImpl (topEnv env) q impl)
        Nothing -> Nothing
    evalExternSpineFn env q spine =
      case lookupQualifiedIdentImpl qualifiedIdentCompare q rewriteEnv.foreignSemantics of
        Just fEval ->
          let
            spine' = map unwrapExternSpine spine
            runtimeSpine = if Array.all isRuntimeSpine spine' then spine' else Array.filter isRuntimeSpine spine'
          in
            fEval env q runtimeSpine
        Nothing ->
          if Array.elem q recGroup then Nothing
          else case lookupQualifiedIdentImpl qualifiedIdentCompare q impls of
            Just impl ->
              evalExternFromImplWithProfile Release (topEnv env) q impl (map unwrapNonCallbackExternSpine spine)
            Nothing -> Nothing
    evalEnv = Env
      { currentModule: currentMod
      , instantiateNeutral: instantiateNeutralTypeWith typeInfoMemo
      , evalExternRef: evalExternRefFn
      , evalExternSpine: evalExternSpineFn
      , locals: Map.empty
      , localsSize: 0
      , inlineWeight: 0
      , typeSubst: Map.empty
      , typeInfoMemo
      , hasLocalRecMemo
      , directives: dirs
      , lookupDirective
      }
    backendExpr = neutralToBackendExpr ctx expr0
    Tuple _ optimized = optimize false ctx evalEnv qual rewriteLimit backendExpr
    Tuple analysis neut = freeze optimized
  in
    Tuple (Tuple analysis (ExternExpr recGroup neut)) neut

-- | Inspect whether a `BackendModule` exports / exposes `ident` for cross-module
-- | constant substitution.
isConstAccessibleIn :: Map ModuleName BackendModule -> ModuleName -> ModuleName -> Ident -> Boolean
isConstAccessibleIn modMap targetMod constMod id_
  | constMod == targetMod = true
  | otherwise = case Map.lookup constMod modMap of
      Nothing -> false
      Just cm ->
        Set.member id_ cm.exports
          || Map.member id_ cm.foreign
          || Foldable.any (\meta -> Map.member id_ meta.constructors) cm.dataTypes

-- | Check whether a `NeutralExpr` references a specific `Qualified Ident`.
exprMentionsQual :: ModuleName -> Qualified Ident -> NeutralExpr -> Boolean
exprMentionsQual selfMod target = go
  where
  go (NeutralExpr syn) = case syn of
    Var (Qualified mbMod id_) ->
      eqQualifiedIdent (Qualified (Just (fromMaybe selfMod mbMod)) id_) target
    _ -> Foldable.any go syn

-- | Apply whole-program 0-CFA constant-argument specialization (Tier 1 in-place
-- | + optional Tier 2 single-caller-module downstream clones) over topological
-- | post-PBO `BackendModule`s.
applyWholeProgramCfa
  :: CfaRewriteEnv
  -> CfaPolicy
  -> Array BackendModule
  -> { modules :: Array BackendModule, result :: CfaResult }
applyWholeProgramCfa rewriteEnv policy mods0 =
  applyWholeProgramCfaWithSolved rewriteEnv policy (solveWholeProgramCfa policy mods0) mods0

applyWholeProgramCfaWithSolved
  :: CfaRewriteEnv
  -> CfaPolicy
  -> CfaResult
  -> Array BackendModule
  -> { modules :: Array BackendModule, result :: CfaResult }
applyWholeProgramCfaWithSolved rewriteEnv policy cfa0 mods0 =
    if Map.isEmpty cfa0.provenByDecl then
      { modules: mods0, result: cfa0 }
    else
      let
        modRank = Map.fromFoldable (Array.mapWithIndex (\i m -> Tuple m.name i) mods0)
        modMap0 = Map.fromFoldable (map (\m -> Tuple m.name m) mods0)
        rankOf mn = fromMaybe 1000000000 (Map.lookup mn modRank)

        allImpls0 =
          foldl
            ( \acc m ->
                Foldable.foldl
                  (\mAcc (Tuple q v) -> insertQualifiedIdentImpl qualifiedIdentCompare q v mAcc)
                  acc
                  (Map.toUnfoldable m.implementations :: Array _)
            )
            Map.empty
            mods0

        allDirs0 = foldl (\acc m -> Map.union m.directives acc) rewriteEnv.directives mods0

        -- Identify Tier 2 downstream clone candidates before Tier 1 modifies modules.
        -- Returns both per-caller clone specs and required export promotions on origin modules.
        clonePlan =
          if not policy.enableDownstreamClone then
            { clonesByCaller: Map.empty, promotedByMod: Map.empty }
          else
            foldl
              ( \acc (Tuple qual@(Qualified mbOriginMod fId) paramMap) -> case mbOriginMod of
                  Nothing -> acc
                  Just originMod ->
                    let
                      originRank = rankOf originMod
                      hasDownstream = Foldable.any
                        ( case _ of
                            CfaVar (Qualified (Just cMod) _) -> rankOf cMod > originRank
                            _ -> false
                        )
                        paramMap
                    in
                      if not hasDownstream || Set.member qual policy.entryRoots || Set.member originMod policy.opaqueModules then
                        acc
                      else case Map.lookup qual cfa0.callerModsByDecl of
                        Just callerSet | Set.size callerSet == 1 ->
                          case Array.head (Set.toUnfoldable callerSet) of
                            Just callerMod | callerMod /= originMod && rankOf callerMod >= originRank ->
                              let
                                allConstsValidForCaller = Foldable.all
                                  ( case _ of
                                      CfaVar (Qualified (Just cMod) cId) ->
                                        rankOf cMod <= rankOf callerMod
                                          && isConstAccessibleIn modMap0 callerMod cMod cId
                                      CfaVar (Qualified Nothing _) -> false
                                      _ -> true
                                  )
                                  paramMap
                              in
                                if not allConstsValidForCaller then acc
                                else case Map.lookup originMod modMap0 of
                                  Nothing -> acc
                                  Just om -> case findSingleBindingGroup om fId of
                                    Just { recursive, expr }
                                      | neutralExprSize expr <= policy.maxCloneSize
                                      , Just promoteSet <- collectPromotableOriginRefs om fId expr ->
                                          { clonesByCaller:
                                              Map.alter
                                                ( case _ of
                                                    Nothing -> Just [ { originMod, originQual: qual, fId, recursive, expr, paramMap } ]
                                                    Just xs -> Just (Array.snoc xs { originMod, originQual: qual, fId, recursive, expr, paramMap })
                                                )
                                                callerMod
                                                acc.clonesByCaller
                                          , promotedByMod:
                                              if Set.isEmpty promoteSet then acc.promotedByMod
                                              else
                                                Map.alter
                                                  ( case _ of
                                                      Nothing -> Just promoteSet
                                                      Just prev -> Just (Set.union prev promoteSet)
                                                  )
                                                  originMod
                                                  acc.promotedByMod
                                          }
                                    _ -> acc
                            _ -> acc
                        _ -> acc
              )
              { clonesByCaller: Map.empty, promotedByMod: Map.empty }
              (Map.toUnfoldable cfa0.provenByDecl :: Array _)

        downstreamClonesByCaller = clonePlan.clonesByCaller
        promotedByMod = clonePlan.promotedByMod

        -- Process modules in topological order: Tier 1 in-place + Tier 2 clones.
        stepMod st m =
          let
            rM = rankOf m.name
            -- Tier 1: in-place specialization for upstream/same-module/literal constants.
            stepGroup grpSt grp =
              let
                recGroup =
                  if grp.recursive then
                    map (\(Tuple id_ _) -> Qualified (Just m.name) id_) grp.bindings
                  else
                    []
                stepBind bSt (Tuple id_ expr) =
                  let
                    qual = Qualified (Just m.name) id_
                  in
                    case Map.lookup qual cfa0.provenByDecl of
                      Nothing ->
                        bSt { bindings = Array.snoc bSt.bindings (Tuple id_ expr) }
                      Just paramMap ->
                        let
                          safeParams =
                            Map.filter
                              ( case _ of
                                  CfaVar (Qualified (Just cMod) cId) ->
                                    rankOf cMod <= rM && isConstAccessibleIn modMap0 m.name cMod cId
                                  CfaVar (Qualified Nothing _) -> false
                                  _ -> true
                              )
                              paramMap
                        in
                          if Map.isEmpty safeParams then
                            bSt { bindings = Array.snoc bSt.bindings (Tuple id_ expr) }
                          else
                            let
                              substituted = substituteTopLevelParams safeParams expr
                              Tuple newImpl optExpr =
                                reoptimizeSpecialized
                                  rewriteEnv
                                  policy.rewriteLimit
                                  bSt.impls
                                  allDirs0
                                  m.name
                                  recGroup
                                  qual
                                  safeParams
                                  substituted
                              newImps = collectExternalModRefs m.name optExpr
                            in
                              { bindings: Array.snoc bSt.bindings (Tuple id_ optExpr)
                              , impls: insertQualifiedIdentImpl qualifiedIdentCompare qual newImpl bSt.impls
                              , modImpls: insertQualifiedIdentImpl qualifiedIdentCompare qual newImpl bSt.modImpls
                              , extraImports: Set.union bSt.extraImports newImps
                              , inPlaceCount: bSt.inPlaceCount + 1
                              }
                resB = foldl stepBind { bindings: [], impls: grpSt.impls, modImpls: grpSt.modImpls, extraImports: grpSt.extraImports, inPlaceCount: grpSt.inPlaceCount } grp.bindings
              in
                { groups: Array.snoc grpSt.groups (grp { bindings = resB.bindings })
                , impls: resB.impls
                , modImpls: resB.modImpls
                , extraImports: resB.extraImports
                , inPlaceCount: resB.inPlaceCount
                }

            afterTier1 =
              foldl
                stepGroup
                { groups: [], impls: st.impls, modImpls: m.implementations, extraImports: Set.empty, inPlaceCount: st.inPlaceCount }
                m.bindings

            -- Tier 2: emit any downstream clones targeting this module `m`.
            -- Normalize NonRec multi-binding groups into singleton groups only when
            -- Tier 2 actually clones into `m`, so a clone can be placed cleanly
            -- after a local constant and before its caller even within the same NonRec block.
            clonesForM = fromMaybe [] (Map.lookup m.name downstreamClonesByCaller)
            groupsForTier2 =
              if Array.null clonesForM then afterTier1.groups
              else
                Array.concatMap
                  ( \grp ->
                      if grp.recursive then [ grp ]
                      else map (\b -> { recursive: false, bindings: [ b ] }) grp.bindings
                  )
                  afterTier1.groups
            existingNames0 =
              Set.union
                (Set.fromFoldable (Map.keys m.foreign))
                ( foldl
                    (\s grp -> foldl (\acc (Tuple id_ _) -> Set.insert id_ acc) s grp.bindings)
                    Set.empty
                    groupsForTier2
                )
            freshCloneIdent used (Ident base) = goFresh 0
              where
              goFresh n =
                let cand = Ident (base <> "$cfa" <> if n == 0 then "" else show n)
                in if Set.member cand used then goFresh (n + 1) else cand

            afterTier2 =
              foldl
                ( \cSt spec ->
                    let
                      localConstIds =
                        Foldable.foldl
                          ( \acc c -> case c of
                              CfaVar (Qualified (Just cm) cid) | cm == m.name -> Array.snoc acc cid
                              _ -> acc
                          )
                          []
                          spec.paramMap
                      firstCallerIdx = findFirstGroupMentioning m.name spec.originQual cSt.groups
                      lastLocalConstIdx = findLastGroupDefining localConstIds cSt.groups
                    in
                      case firstCallerIdx of
                        Nothing -> cSt
                        Just callerIdx | lastLocalConstIdx >= callerIdx -> cSt
                        Just callerIdx ->
                          let
                            cloneId = freshCloneIdent cSt.usedNames spec.fId
                            cloneQual = Qualified (Just m.name) cloneId
                            qualifiedExpr = qualifyAndRewriteSelf spec.originMod spec.originQual cloneQual spec.expr
                            substituted = substituteTopLevelParams spec.paramMap qualifiedExpr
                            recGroup = if spec.recursive then [ cloneQual ] else []
                            Tuple newImpl optExpr =
                              reoptimizeSpecialized
                                rewriteEnv
                                policy.rewriteLimit
                                cSt.impls
                                allDirs0
                                m.name
                                recGroup
                                cloneQual
                                spec.paramMap
                                substituted
                            cloneGrp = { recursive: spec.recursive, bindings: [ Tuple cloneId optExpr ] }
                            rewrites = Map.singleton spec.originQual cloneQual
                            rewrittenGroups =
                              map
                                (\grp -> grp { bindings = map (\(Tuple bId bExpr) -> Tuple bId (rewriteVarRefs m.name rewrites bExpr)) grp.bindings })
                                cSt.groups
                            insertAt = max (lastLocalConstIdx + 1) 0
                            safePos = min insertAt callerIdx
                            groupsWithClone =
                              Array.slice 0 safePos rewrittenGroups
                                <> [ cloneGrp ]
                                <> Array.slice safePos (Array.length rewrittenGroups) rewrittenGroups
                            newImps = collectExternalModRefs m.name optExpr
                          in
                            { groups: groupsWithClone
                            , impls: insertQualifiedIdentImpl qualifiedIdentCompare cloneQual newImpl cSt.impls
                            , modImpls: insertQualifiedIdentImpl qualifiedIdentCompare cloneQual newImpl cSt.modImpls
                            , extraImports: Set.union cSt.extraImports newImps
                            , usedNames: Set.insert cloneId cSt.usedNames
                            , clonedCount: cSt.clonedCount + 1
                            }
                )
                { groups: groupsForTier2
                , impls: afterTier1.impls
                , modImpls: afterTier1.modImpls
                , extraImports: afterTier1.extraImports
                , usedNames: existingNames0
                , clonedCount: st.clonedCount
                }
                clonesForM

            promotedForM = fromMaybe Set.empty (Map.lookup m.name promotedByMod)
            m' = m
              { bindings = afterTier2.groups
              , exports = Set.union m.exports promotedForM
              , imports = Set.union m.imports afterTier2.extraImports
              , implementations = afterTier2.modImpls
              }
          in
            { modules: Array.snoc st.modules m'
            , impls: afterTier2.impls
            , inPlaceCount: afterTier1.inPlaceCount
            , clonedCount: afterTier2.clonedCount
            }

        finalSt =
          foldl
            stepMod
            { modules: [], impls: allImpls0, inPlaceCount: 0, clonedCount: 0 }
            mods0

        finalStats =
          cfa0.stats
            { specializedInPlace = finalSt.inPlaceCount
            , specializedCloned = finalSt.clonedCount
            }
      in
        { modules: finalSt.modules
        , result: cfa0 { promotedExportsByMod = promotedByMod, stats = finalStats }
        }
  where
  findSingleBindingGroup :: BackendModule -> Ident -> Maybe { recursive :: Boolean, expr :: NeutralExpr }
  findSingleBindingGroup bm targetId =
    Array.findMap
      ( \grp ->
          if not grp.recursive then
            Array.findMap
              ( \(Tuple id_ expr) ->
                  if eqIdents id_ targetId then Just { recursive: false, expr } else Nothing
              )
              grp.bindings
          else case grp.bindings of
            [ Tuple id_ expr ] | eqIdents id_ targetId ->
              Just { recursive: true, expr }
            _ -> Nothing
      )
      bm.bindings

  findFirstGroupMentioning selfMod targetQual groups =
    Array.findIndex
      (\grp -> Array.any (\(Tuple _ e) -> exprMentionsQual selfMod targetQual e) grp.bindings)
      groups

  findLastGroupDefining ids groups =
    if Array.null ids then (-1)
    else
      foldl
        ( \acc (Tuple idx grp) ->
            if Array.any (\(Tuple bId _) -> Array.any (eqIdents bId) ids) grp.bindings then idx
            else acc
        )
        (-1)
        (Array.mapWithIndex Tuple groups)

formatCfaSummary :: CfaResult -> String
formatCfaSummary res =
  let s = res.stats
  in
    "WholeProgramCfa: "
      <> show s.provenParams <> "/" <> show s.totalParams <> " constant params across "
      <> show s.provenDecls <> "/" <> show s.totalDecls <> " decls"
      <> " (in-place=" <> show s.specializedInPlace
      <> ", cloned=" <> show s.specializedCloned
      <> ", escaped=" <> show s.escapedParams <> ")"
