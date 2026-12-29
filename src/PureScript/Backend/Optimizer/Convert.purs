-- | ### Algorithm Summary for Optimized Pattern Matching Conversion
-- |
-- | The algorithm used for converting `ExprCase` into `BackendExpr` is based on two papers:
-- | 1. https://www.cs.tufts.edu/comp/150FP/archive/luc-maranget/jun08.pdf - "Compiling Pattern Matching to Good Decision Trees" (CPMtGDT paper)
-- | 2. https://julesjacobs.com/notes/patternmatching/patternmatching.pdf - "How to compile pattern matching"
-- |
-- | The algorithm uses the composition of heuristics `p`, `b`, `a`, and pseudo-heuristic `N` described in
-- | the CPMtGDT paper.
-- |
-- | The algorithm can be summarized as:
-- |
-- | 1. Entry point preprocessing steps:
-- |     1. let-bind the expressions in the case head and refer to these as `caseHeadIdents`
-- |     2. for each case row, convert each column's `Binder` into its corresponding `Pattern` type, removing Newtypes completely
-- |     3. for each case row, zip the corresponding ident in `caseHeadIdents` with its corresponding `Pattern` value
-- |     4. calculate the references introduced in a case row's binders, sort them by their name, store the result with the case row expression, and reference these as `leafFnArgs`
-- |     5. let-bind the "leafs" in the case row's expression:
-- |         1. if `Unconditional`, let-bind the expression as a function, using `leafFnArgs` to determine the number, order, and names of the function args, and using the original expression as the function's body.
-- |         2. if `Guarded`, do the same let-bind-expression-as-function described in the `Unconditional` step for each `Guard` but do not yet convert the guards predicate. Since the references introduced by the case row's binders are not yet in scope, the predicate won't reference the correct values
-- | 2. Start the recursive algorithm
-- |     1. preprocess all record patterns as described previously, so that each case row's corresponding column has all fields referenced in that column and orders its fields in the same order throughout all case rows
-- |     2. If the clause matrix has 0 rows, then we produce a pattern match failure
-- |     3. Otherwise, there's at least 1 row. If the clause matrix's first row contains only wildcard patterns (e.g. `value is _`) or is otherwise empty
-- |         1. calculate the `allReferences` value by combining the case row's "References" array with the references introduced by each remaining column (if any)
-- |         2. Sort the `allReferences` array by the reference names, so that the order of the references matches the order originally calculated in `leafFnArgs`
-- |         3. case on the guard
-- |             1. if `Unconditional`, call the function it references with the ordered `allReferences` args
-- |             2. if `Guarded`
-- |                 1. add `allReferences` to the current scope and then convert the predicate.
-- |                 2. call the function it references with the ordered `allReferences` args
-- |     4. Otherwise, there's at least one column in the first row against which we still need to test (i.e. there is a `value is pattern` test where the `pattern` is not a wildcard/`_`).
-- |         1. From among the remaining non-wildcard patterns we could test, use a heuristic to determine which column's `value is pattern` test from the first row will produce the smallest tree
-- |             1. if the chosen column is a value that can always be expanded (e.g. a `Product` type or `Record` type), use that column
-- |             2. Otherwise, use heuristic `pbaN`
-- |         2. Build 2 new clause matrices, Problem A and Problem B, using the below rules. Problem A contains rows where a match occurred. Problem B contains rows where a match did not occur.
-- |             1. If a row's corresponding column uses the same pattern as the chosen one (e.g. `chosen: a is 1; row's: a is 1`), then
-- |                 1. in the case row, add the references row's corresponding pattern introduces the case rows' "References" array
-- |                 2. in the case row's columns, replace the parent pattern with its subterm patterns (if any)
-- |                 3. put the case row into Problem A because a match occurred
-- |             2. If a row's corresponding column differs from the chosen one (e.g. `chosen: a is 1; row's: a is 2`), then put it in Problem B; a match did not occur.
-- |             3. If a row's corresponding column is a wildcard (e.g. `chosen: a is 1; row's: a is _`)
-- |                 1. follow the instructions above as if there was a normal match and put the resulting row in Problem A
-- |                 2. put a copy of the row in Problem B
-- |         3. If the chosen column is an expandable type, recurse on Problem A
-- |         4. Otherwise, guard against the chosen pattern, recursing on Problem A if it succeeds and recursing on Problem B if it fails.
module PureScript.Backend.Optimizer.Convert
  ( BackendBindingGroup
  , BackendImplementations
  , BackendModule
  , ExternLookup(..)
  , OptimizationSteps
  , PurmetaLookup
  , alignClassMemberAnnotations
  , toBackendModule
  , toBackendModuleWithLookup
  , toBackendModuleWithLookups
  , toBackendModuleWithLookupsAndProfile
  , lookupPurmetaImplementation
  ) where

import Prelude

import Control.Alternative (guard, (<|>))
import Data.Array as Array
import Data.Array.NonEmpty (NonEmptyArray)
import Data.Array.NonEmpty as NonEmptyArray
import Data.Foldable (any, foldMap, foldl)
import Data.FoldableWithIndex (foldMapWithIndex, foldlWithIndex, foldrWithIndex)
import Data.Function (on)
import Data.FunctorWithIndex (mapWithIndex)
import Data.Map (Map, SemigroupMap(..))
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe, isNothing, maybe)
import Data.Monoid as Monoid
import Data.Monoid.Additive (Additive(..))
import Data.Newtype (class Newtype, over, unwrap)
import Data.Semigroup.First (First(..))
import Data.Semigroup.Foldable (maximum)
import Data.Set (Set)
import Data.Set as Set
import Data.String as String
import Data.Traversable (class Foldable, Accum)
import Data.Tuple (Tuple(..), fst, snd)
import Effect.Unsafe (unsafePerformEffect)
import Partial.Unsafe (unsafeCrashWith)
import PureScript.Backend.Optimizer.Analysis (BackendAnalysis, analysisOf, analyze, analyzeEffectBlock, withArgs)
import PureScript.Backend.Optimizer.BoundedMemo (createUnaryMemo)
import PureScript.Backend.Optimizer.CoreFn (Ann(..), Bind(..), Binder(..), Binding(..), CaseAlternative(..), CaseGuard(..), ClassDecl, Comment, ConstructorType(..), DataDecl, Expr(..), ExprType(..), Guard(..), Ident(..), Literal(..), Meta(..), Module(..), ModuleName(..), Prop(..), ProperName(..), Qualified(..), ReExport, binderAnn, exprAnn, findProp, propKey, propValue, qualifiedModuleName, unQualified)
import PureScript.Backend.Optimizer.Directives (DirectiveHeaderResult, parseDirectiveHeader)
import PureScript.Backend.Optimizer.CoreFn.Usage (invalidateSourceUsageModule)
import PureScript.Backend.Optimizer.NativeMaps (insertQualifiedIdentImpl, insertStringImpl, lookupQualifiedIdentImpl, lookupStringImpl, qualifiedIdentCompare, stringCompare)
import PureScript.Backend.Optimizer.Semantics (BackendExpr(..), BackendSemantics, Ctx(..), DataTypeMeta, Env(..), EvalRef(..), ExternImpl(..), ExternSpine(..), InlineAccessor(..), InlineDirective(..), InlineDirectiveMap, NeutralExpr(..), OptimizationProfile(..), build, evalExternFromImplWithProfile, evalExternRefFromImpl, freeze, isDevOpaqueImpl, optimize, unwrapSemTyped)
import PureScript.Backend.Optimizer.Semantics.Foreign (ForeignEval, coreForeignArity)
import PureScript.Backend.Optimizer.Semantics as Semantics
import PureScript.Backend.Optimizer.Substitute (substituteExprType)
import PureScript.Backend.Optimizer.Syntax (BackendAccessor(..), BackendOperator(..), BackendOperator1(..), BackendOperator2(..), BackendOperatorOrd(..), BackendSyntax(Var, Local, Lit, App, Abs, UncurriedApp, UncurriedAbs, Accessor, Update, CtorDef, LetRec, Let, Branch, PrimOp, PrimUndefined, Fail, Typed), Level(..), Pair(..))
import PureScript.Backend.Optimizer.Syntax as Syn
import PureScript.Backend.Optimizer.TypeSubstitution as TypeSubstitution
import PureScript.Backend.Optimizer.Cache (readPurmetaSync)
import Safe.Coerce (coerce)

type BackendBindingGroup a b =
  { recursive :: Boolean
  , bindings :: Array (Tuple a b)
  }

type BackendImplementations = Map (Qualified Ident) (Tuple BackendAnalysis ExternImpl)

type BackendModule =
  { name :: ModuleName
  , comments :: Array Comment
  , imports :: Set ModuleName
  , dataTypes :: Map ProperName DataTypeMeta
  , bindings :: Array (BackendBindingGroup Ident NeutralExpr)
  , exports :: Set Ident
  , reExports :: Set ReExport
  , dataDecls :: Array DataDecl
  , classDecls :: Array ClassDecl
  , foreign :: Map Ident (Maybe ExprType)
  , implementations :: BackendImplementations
  , directives :: InlineDirectiveMap
  }

type ConvertEnvFields =
  ( analyzeCustom :: Ctx -> BackendSyntax BackendExpr -> Maybe BackendAnalysis
  , instantiateNeutral :: ExprType -> NeutralExpr -> Maybe NeutralExpr
  , currentLevel :: Int
  , currentModule :: ModuleName
  , dataTypes :: Map ProperName DataTypeMeta
  , toLevel :: Map Ident Level
  , implementations :: BackendImplementations
  , moduleImplementations :: BackendImplementations
  , optimizationSteps :: OptimizationSteps
  , directives :: InlineDirectiveMap
  , foreignSemantics :: Map (Qualified Ident) ForeignEval
  , rewriteLimit :: Int
  , traceIdents :: Set (Qualified Ident)
  )

-- | Issue d'une consultation d'implémentation externe.
-- |
-- | `ExternPending` est produit par une vue de build lorsqu'un prédécesseur
-- | n'est pas encore finalisé : la tentative sera rejouée plus tard. La
-- | conversion traite cette issue comme une absence ; c'est le coordinateur
-- | qui décide de publier le résultat ou de réessayer.
data ExternLookup
  = ExternFound (Tuple BackendAnalysis ExternImpl)
  | ExternMissing
  | ExternPending

type PurmetaLookup = String -> String -> ExternLookup

type ConvertEnv =
  { optimizationProfile :: OptimizationProfile
  , lookupPurmeta :: PurmetaLookup
  , lookupDirective :: Semantics.DirectiveLookup
  | ConvertEnvFields
  }

toBackendModule :: Module Ann -> Record ConvertEnvFields -> Tuple OptimizationSteps BackendModule
toBackendModule = toBackendModuleWithLookup lookupPurmetaImplementation

-- | The caller owns the fallback's lifetime. Builder uses a private memo for
-- | one synchronous module conversion, during which purmeta stays unchanged.
-- | Local implementations still change after each binding and remain uncached.
toBackendModuleWithLookup :: PurmetaLookup -> Module Ann -> Record ConvertEnvFields -> Tuple OptimizationSteps BackendModule
toBackendModuleWithLookup lookupPurmeta = toBackendModuleWithLookups lookupPurmeta Semantics.lookupDirective

toBackendModuleWithLookups :: PurmetaLookup -> Semantics.DirectiveLookup -> Module Ann -> Record ConvertEnvFields -> Tuple OptimizationSteps BackendModule
toBackendModuleWithLookups = toBackendModuleWithLookupsAndProfile Release

toBackendModuleWithLookupsAndProfile :: OptimizationProfile -> PurmetaLookup -> Semantics.DirectiveLookup -> Module Ann -> Record ConvertEnvFields -> Tuple OptimizationSteps BackendModule
toBackendModuleWithLookupsAndProfile optimizationProfile lookupPurmeta lookupDirective source env =
  toBackendModuleWithoutSourceUsage (invalidateSourceUsageModule source)
    { optimizationProfile
    , lookupPurmeta
    , lookupDirective
    , analyzeCustom: env.analyzeCustom
    , instantiateNeutral: env.instantiateNeutral
    , currentLevel: env.currentLevel
    , currentModule: env.currentModule
    , dataTypes: env.dataTypes
    , toLevel: env.toLevel
    , implementations: env.implementations
    , moduleImplementations: env.moduleImplementations
    , optimizationSteps: env.optimizationSteps
    , directives: env.directives
    , foreignSemantics: env.foreignSemantics
    , rewriteLimit: env.rewriteLimit
    , traceIdents: env.traceIdents
    }

-- Pattern compilation and inlining introduce/copy bindings. Source IDs and
-- source usage facts are intentionally absent from BackendSyntax. A backend requiring
-- last-use or sharing information must recompute it after its final rewrites.
toBackendModuleWithoutSourceUsage :: Module Ann -> ConvertEnv -> Tuple OptimizationSteps BackendModule
toBackendModuleWithoutSourceUsage (Module mod) env = do
  let
    directives :: DirectiveHeaderResult
    directives = parseDirectiveHeader mod.name mod.comments

    ctors :: Array (Tuple ProperName (Tuple Ident (Array String)))
    ctors =
      if Array.null mod.dataDecls then do
        Binding _ _ value <- mod.decls >>= case _ of
          Rec bindings -> bindings
          NonRec binding -> pure binding
        case value of
          ExprConstructor _ dataTy ctor fields ->
            pure $ Tuple dataTy (Tuple ctor fields)
          _ -> []
      else do
        decl <- mod.dataDecls
        ctor <- decl.constructors
        let fieldNames = Array.mapWithIndex (\i _ -> "value" <> show i) ctor.fields
        pure $ Tuple (ProperName decl.name) (Tuple (Ident ctor.name) fieldNames)

    dataTypes :: Map ProperName DataTypeMeta
    dataTypes = ctors
      # Array.groupAllBy (comparing fst)
      # map
          ( \group -> do
              let proper = fst $ NonEmptyArray.head group
              let constructors = Map.fromFoldable $ mapWithIndex (\tag (Tuple _ (Tuple ctor fields)) -> Tuple ctor { fields, tag }) group
              let sizes = Array.length <<< snd <<< snd <$> group
              Tuple proper { constructors, size: maximum sizes }
          )
      # Map.fromFoldable

    localExports :: Set Ident
    localExports = Set.fromFoldable mod.exports

    alignedDecls :: Array (Bind Ann)
    alignedDecls = alignClassMemberAnnotations mod.classDecls mod.decls

    singleUsePrivate :: Set Ident
    singleUsePrivate =
      let counts = countLocalDeclRefs mod.name alignedDecls
      in foldlWithIndex (\id acc n ->
           if n == 1 && not (Set.member id localExports) then Set.insert id acc else acc
         ) Set.empty counts

    typeInfoMemo :: TypeSubstitution.TypeInfoMemo
    typeInfoMemo = unsafePerformEffect TypeSubstitution.createTypeInfoMemo

    hasLocalRecMemo :: NeutralExpr -> Boolean
    hasLocalRecMemo = unsafePerformEffect (createUnaryMemo 1024 Semantics.hasLocalRec)

    moduleBindings :: Accum ConvertEnv (Array (BackendBindingGroup Ident (WithDeps NeutralExpr)))
    moduleBindings = toBackendTopLevelBindingGroups typeInfoMemo hasLocalRecMemo singleUsePrivate alignedDecls env
      { dataTypes = dataTypes
      , directives =
          foldlWithIndex
            ( \qual dirs dir ->
                Map.alter (maybe (Just dir) Just) qual dirs
            )
            (Map.union directives.locals env.directives)
            directives.exports
      , moduleImplementations = Map.empty
      }

    isBindingUsed :: forall a. Set (Qualified Ident) -> Tuple Ident a -> Boolean
    isBindingUsed deps (Tuple ident _) =
      let
        res = Set.member ident localExports || Set.member (Qualified (Just mod.name) ident) deps

      in
        if unwrap mod.name == "Data.Set" then res
        else res

    usedBindings :: Accum (Set (Qualified Ident)) (Array (BackendBindingGroup Ident NeutralExpr))
    usedBindings =
      let
        nGroups = Array.length moduleBindings.value
        filterNonRec :: Set (Qualified Ident) -> Array (Tuple Ident (WithDeps NeutralExpr)) -> Accum (Set (Qualified Ident)) (Array (Tuple Ident NeutralExpr))
        filterNonRec deps0 bs =
          let
            goB i deps acc
              | i < 0 = { accum: deps, value: Array.reverse acc }
              | otherwise = case Array.index bs i of
                  Nothing -> { accum: deps, value: Array.reverse acc }
                  Just binding@(Tuple ident (Tuple deps'' expr)) ->
                    if isBindingUsed deps binding then
                      goB (i - 1) (Set.union deps'' deps) (Array.snoc acc (Tuple ident expr))
                    else
                      goB (i - 1) deps acc
          in
            goB (Array.length bs - 1) deps0 []

        goG i deps acc
          | i < 0 = { accum: deps, value: Array.reverse acc }
          | otherwise = case Array.index moduleBindings.value i of
              Nothing -> { accum: deps, value: Array.reverse acc }
              Just group ->
                if group.recursive then
                  if Array.any (isBindingUsed deps) group.bindings then
                    let
                      deps' = foldl (\d (Tuple _ (Tuple bd _)) -> Set.union bd d) deps group.bindings
                      kept = map (\(Tuple id (Tuple _ e)) -> Tuple id e) group.bindings
                    in
                      goG (i - 1) deps' (Array.snoc acc (group { bindings = kept }))
                  else
                    goG (i - 1) deps (Array.snoc acc (group { bindings = [] }))
                else
                  let res = filterNonRec deps group.bindings
                  in goG (i - 1) res.accum (Array.snoc acc (group { bindings = res.value }))
      in
        goG (nGroups - 1) Set.empty []

    usedImports :: Set ModuleName
    usedImports = usedBindings.accum # Set.mapMaybe \qi -> do
      mn <- qualifiedModuleName qi
      mn <$ guard (mn /= mod.name && mn /= ModuleName "Prim")

    finalBindings :: Array (BackendBindingGroup Ident NeutralExpr)
    finalBindings = case env.optimizationProfile of
      Release ->
        map (\g -> g { bindings = map (map Semantics.elimIdentityCtorsNeutral) g.bindings }) usedBindings.value
      Dev ->
        usedBindings.value

  Tuple moduleBindings.accum.optimizationSteps $
    { name: mod.name
    , comments: mod.comments
    , dataDecls: mod.dataDecls
    , classDecls: mod.classDecls
    , imports: usedImports
    , dataTypes: Map.filter (Array.any (isBindingUsed usedBindings.accum) <<< Map.toUnfoldable <<< _.constructors) dataTypes
    , bindings: finalBindings
    , exports: localExports
    , reExports: Set.fromFoldable mod.reExports
    , implementations: moduleBindings.accum.moduleImplementations
    , directives: moduleBindings.accum.directives
        # Map.filterWithKey
            ( \k _ -> case k of
                EvalExtern (Qualified (Just mn) _) -> mn == mod.name
                _ -> false
            )
    , foreign: mod.foreign
    }

type WithDeps = Tuple (Set (Qualified Ident))

toBackendTopLevelBindingGroups :: TypeSubstitution.TypeInfoMemo -> (NeutralExpr -> Boolean) -> Set Ident -> Array (Bind Ann) -> ConvertEnv -> Accum ConvertEnv (Array (BackendBindingGroup Ident (WithDeps NeutralExpr)))
toBackendTopLevelBindingGroups typeInfoMemo hasLocalRecMemo singleUsePrivate binds env0 =
  let
    n = Array.length binds
    go i env acc
      | i >= n = { accum: env, value: acc }
      | otherwise = case Array.index binds i of
          Nothing -> { accum: env, value: acc }
          Just b ->
            let res = toBackendTopLevelBindingGroup typeInfoMemo hasLocalRecMemo singleUsePrivate env b
            in go (i + 1) res.accum (Array.snoc acc res.value)
    result = go 0 env0 []
  in
    result
      { value =
          (\as -> { recursive: (NonEmptyArray.head as).recursive, bindings: _.bindings =<< NonEmptyArray.toArray as }) <$>
            Array.groupBy ((&&) `on` (not <<< _.recursive)) result.value
      }

toBackendTopLevelBindingGroup :: TypeSubstitution.TypeInfoMemo -> (NeutralExpr -> Boolean) -> Set Ident -> ConvertEnv -> Bind Ann -> Accum ConvertEnv (BackendBindingGroup Ident (WithDeps NeutralExpr))
toBackendTopLevelBindingGroup typeInfoMemo hasLocalRecMemo singleUsePrivate env = case _ of
  Rec bindings ->
    let
      group = map (\(Binding _ ident _) -> Qualified (Just env.currentModule) ident) bindings
      n = Array.length bindings
      go i e acc
        | i >= n = { accum: e, value: { recursive: true, bindings: acc } }
        | otherwise = case Array.index bindings i of
            Nothing -> { accum: e, value: { recursive: true, bindings: acc } }
            Just b ->
              let res = toTopLevelBackendBinding typeInfoMemo hasLocalRecMemo singleUsePrivate group e b
              in go (i + 1) res.accum (Array.snoc acc res.value)
    in
      go 0 env []
  NonRec binding ->
    let res = toTopLevelBackendBinding typeInfoMemo hasLocalRecMemo singleUsePrivate [] env binding
    in { accum: res.accum, value: { recursive: false, bindings: [ res.value ] } }

-- | For the NonEmptyArray,
-- | - `head` = the original expression
-- | - `last` = the final optimized expression
-- | - everything in-between the two are the steps that were taken from `head` to `last`
type OptimizationSteps = Array (Tuple (Qualified Ident) (NonEmptyArray BackendExpr))

toTopLevelBackendBinding :: TypeSubstitution.TypeInfoMemo -> (NeutralExpr -> Boolean) -> Set Ident -> Array (Qualified Ident) -> ConvertEnv -> Binding Ann -> Accum ConvertEnv (Tuple Ident (WithDeps NeutralExpr))
toTopLevelBackendBinding typeInfoMemo hasLocalRecMemo singleUsePrivate group env (Binding (Ann bindingAnn) ident cfn) = do
  let evalEnv = Env { currentModule: env.currentModule, instantiateNeutral: env.instantiateNeutral, evalExternRef: makeExternEvalRef group env, evalExternSpine: makeExternEvalSpine group env, locals: Map.empty, localsSize: 0, inlineWeight: 0, typeSubst: Map.empty, typeInfoMemo, hasLocalRecMemo, directives: env.directives, lookupDirective: env.lookupDirective }
  let qualifiedIdent = Qualified (Just env.currentModule) ident
  let ctx = getCtx env
  let backendExpr = toBackendExpr ctx env env.currentLevel env.toLevel cfn
  let enableTracing = Set.member qualifiedIdent env.traceIdents
  let
    mbType = case backendExpr of
      ExprSyntax _ (Typed ty _) -> Just ty
      _ -> Nothing
  let
    Tuple mbSteps optimizedExpr = case env.optimizationProfile of
      Dev | not enableTracing && isTrivialNormalDev backendExpr ->
        Tuple [] backendExpr
      _ ->
        optimize enableTracing ctx evalEnv qualifiedIdent env.rewriteLimit backendExpr
  let
    optimizedExprWithTy = case bindingAnn.type <|> mbType of
      Just ty | ExprSyntax _ (Typed existing _) <- optimizedExpr, existing == ty -> optimizedExpr
      Just ty -> ExprSyntax (analysisOf optimizedExpr) (Typed ty optimizedExpr)
      Nothing -> optimizedExpr
  let isDict = fst (isTypeClassDictionaryWithProps cfn)
  let Tuple impl expr' = toExternImpl env group isDict optimizedExprWithTy
  { accum: env
      { implementations = insertQualifiedIdentImpl qualifiedIdentCompare qualifiedIdent impl env.implementations
      , moduleImplementations = insertQualifiedIdentImpl qualifiedIdentCompare qualifiedIdent impl env.moduleImplementations
      , optimizationSteps = maybe env.optimizationSteps (Array.snoc env.optimizationSteps <<< Tuple qualifiedIdent) $ NonEmptyArray.fromArray mbSteps
      , directives =
          let
            inferredDirs = inferTransitiveDirective env.optimizationProfile env.currentModule env.lookupDirective env.directives (unwrap (fst impl)).size (snd impl) backendExpr cfn
            singleUseDirs =
              case env.optimizationProfile, inferredDirs of
                Release, Nothing
                  | Array.null group
                  , not isDict
                  , Set.member ident singleUsePrivate
                  , (unwrap (fst impl)).size <= 384
                  , arity <- directTopAbsArity expr'
                  , arity >= 1
                  , not (hasLocalRec expr')
                  , isAbstractionEliminating (bindingAnn.type <|> mbType) arity expr'
                  , isNothing (env.lookupDirective (EvalExtern qualifiedIdent) env.directives >>= Map.lookup InlineRef) ->
                      let inlineAr = fromMaybe arity (firstHigherOrderArity (bindingAnn.type <|> mbType) arity)
                      in Just (Map.singleton InlineRef (InlineArity inlineAr))
                _, _ -> inferredDirs
          in case singleUseDirs of
            Just dirs ->
              Map.alter
                case _ of
                  Just oldDirs ->
                    if Map.lookup InlineRef oldDirs == Just InlineNever then
                      Just oldDirs
                    else
                      Just $ Map.union oldDirs dirs
                  Nothing ->
                    Just dirs
                (EvalExtern (Qualified (Just env.currentModule) ident))
                env.directives
            Nothing ->
              case env.optimizationProfile of
                Dev
                  | isDevOpaqueImpl (snd impl)
                  , isNothing (Map.lookup (EvalExtern qualifiedIdent) env.directives) ->
                      Map.insert (EvalExtern qualifiedIdent) (Map.singleton (InlineProp devOpaqueProp) InlineNever) env.directives
                _ ->
                  env.directives
      }
  , value: Tuple ident (Tuple (unwrap (fst impl)).deps expr')
  }

directTopAbsArity :: NeutralExpr -> Int
directTopAbsArity = case _ of
  NeutralExpr (Typed _ inner) -> directTopAbsArity inner
  NeutralExpr (Syn.TypeApp inner _) -> directTopAbsArity inner
  NeutralExpr (Abs args body) -> NonEmptyArray.length args + directTopAbsArity body
  NeutralExpr (UncurriedAbs args body) -> Array.length args + directTopAbsArity body
  _ -> 0

peelTopAbs :: NeutralExpr -> NeutralExpr
peelTopAbs = case _ of
  NeutralExpr (Typed _ inner) -> peelTopAbs inner
  NeutralExpr (Syn.TypeApp inner _) -> peelTopAbs inner
  NeutralExpr (Abs _ body) -> peelTopAbs body
  NeutralExpr (UncurriedAbs _ body) -> peelTopAbs body
  other -> other

bodyReturnsAbs :: NeutralExpr -> Boolean
bodyReturnsAbs = case _ of
  NeutralExpr (Typed _ inner) -> bodyReturnsAbs inner
  NeutralExpr (Syn.TypeApp inner _) -> bodyReturnsAbs inner
  NeutralExpr (Abs _ _) -> true
  NeutralExpr (UncurriedAbs _ _) -> true
  NeutralExpr (Let _ _ _ body) -> bodyReturnsAbs body
  NeutralExpr (Branch arms fb) -> bodyReturnsAbs fb || any (\(Pair _ b) -> bodyReturnsAbs b) arms
  _ -> false

surfaceTypeArity :: ExprType -> Int
surfaceTypeArity = case _ of
  ForAll _ inner -> surfaceTypeArity inner
  ConstrainedType _ inner -> 1 + surfaceTypeArity inner
  Func args res -> Array.length args + surfaceTypeArity res
  _ -> 0

containsFuncType :: ExprType -> Boolean
containsFuncType = case _ of
  Func _ _ -> true
  ConstrainedType _ _ -> true
  ForAll _ inner -> containsFuncType inner
  Array inner -> containsFuncType inner
  Record (Row fields _) -> any (containsFuncType <<< snd) fields
  ADT _ _ args -> any containsFuncType args
  _ -> false

hasHigherOrderParam :: ExprType -> Boolean
hasHigherOrderParam = case _ of
  ForAll _ inner -> hasHigherOrderParam inner
  ConstrainedType _ _ -> true
  Func args res -> any containsFuncType args || hasHigherOrderParam res
  _ -> false

firstHigherOrderArity :: Maybe ExprType -> Int -> Maybe Int
firstHigherOrderArity mbTy maxArity = mbTy >>= go 0
  where
  go idx = case _ of
    ForAll _ inner -> go idx inner
    ConstrainedType _ _ -> Just (min maxArity (idx + 1))
    Func args res ->
      case Array.findIndex containsFuncType args of
        Just k -> Just (min maxArity (idx + k + 1))
        Nothing -> go (idx + Array.length args) res
    _ -> Nothing

isAbstractionEliminating :: Maybe ExprType -> Int -> NeutralExpr -> Boolean
isAbstractionEliminating mbTy arity expr' =
  maybe false hasHigherOrderParam mbTy
    || maybe false (\ty -> arity > surfaceTypeArity ty) mbTy
    || bodyReturnsAbs (peelTopAbs expr')

hasLocalRec :: NeutralExpr -> Boolean
hasLocalRec (NeutralExpr syn) = case syn of
  LetRec _ _ _ -> true
  _ -> any hasLocalRec syn

countLocalDeclRefs :: ModuleName -> Array (Bind Ann) -> Map Ident Int
countLocalDeclRefs modName decls = foldl countBind Map.empty decls
  where
  bump id m = Map.alter (Just <<< maybe 1 (_ + 1)) id m

  countBind acc = case _ of
    NonRec (Binding _ _ expr) -> countExpr Set.empty acc expr
    Rec bindings -> foldl (\a (Binding _ _ expr) -> countExpr Set.empty a expr) acc bindings

  binderBound :: Binder Ann -> Set Ident
  binderBound = case _ of
    BinderVar _ id -> Set.singleton id
    BinderNamed _ id b -> Set.insert id (binderBound b)
    BinderConstructor _ _ _ bs -> foldl (\s b -> Set.union s (binderBound b)) Set.empty bs
    BinderLit _ lit -> foldl (\s b -> Set.union s (binderBound b)) Set.empty lit
    BinderNull _ -> Set.empty

  countExpr :: Set Ident -> Map Ident Int -> Expr Ann -> Map Ident Int
  countExpr shadowed acc = case _ of
    ExprVar _ (Qualified (Just mn) id) | mn == modName -> bump id acc
    ExprVar _ (Qualified Nothing id) | not (Set.member id shadowed) -> bump id acc
    ExprVar _ _ -> acc
    ExprLit _ lit -> foldl (countExpr shadowed) acc lit
    ExprApp _ f x -> countExpr shadowed (countExpr shadowed acc f) x
    ExprAbs _ id body -> countExpr (Set.insert id shadowed) acc body
    ExprTypeApp _ inner _ -> countExpr shadowed acc inner
    ExprAccessor _ inner _ -> countExpr shadowed acc inner
    ExprUpdate _ base props -> foldl (\a (Prop _ v) -> countExpr shadowed a v) (countExpr shadowed acc base) props
    ExprConstructor _ _ _ _ -> acc
    ExprLet _ binds body ->
      let
        shadowed' = foldl (\s b -> case b of
          NonRec (Binding _ id _) -> Set.insert id s
          Rec bs -> foldl (\s2 (Binding _ id _) -> Set.insert id s2) s bs
        ) shadowed binds
        acc1 = foldl (\a b -> case b of
          NonRec (Binding _ _ rhs) -> countExpr shadowed' a rhs
          Rec bs -> foldl (\a2 (Binding _ _ rhs) -> countExpr shadowed' a2 rhs) a bs
        ) acc binds
      in countExpr shadowed' acc1 body
    ExprCase _ heads alts ->
      let acc1 = foldl (countExpr shadowed) acc heads
      in foldl (\a (CaseAlternative binders cg) ->
           let sh = foldl (\s b -> Set.union s (binderBound b)) shadowed binders
           in case cg of
             Unconditional e -> countExpr sh a e
             Guarded gs -> foldl (\a2 (Guard g e) -> countExpr sh (countExpr sh a2 g) e) a gs
         ) acc1 alts

-- | Already-normal bindings that `optimize` (`eval` + `quote`) leaves unchanged
-- | under the Dev profile: ADT constructor definitions, scalar literals, pure
-- | identity lambdas, and simple single-field class method accessors.
isTrivialNormalDev :: BackendExpr -> Boolean
isTrivialNormalDev = case _ of
  ExprSyntax _ (Typed _ inner) -> isTrivialNormalDev inner
  ExprSyntax _ (CtorDef _ _ _ _) -> true
  ExprSyntax _ (Lit lit) -> case lit of
    LitInt _ -> true
    LitNumber _ -> true
    LitString _ -> true
    LitChar _ -> true
    LitBoolean _ -> true
    _ -> false
  ExprSyntax _ (Abs _ body) -> isTrivialAbsBody body
  _ -> false
  where
  isTrivialAbsBody = case _ of
    ExprSyntax _ (Typed _ inner) -> isTrivialAbsBody inner
    ExprSyntax _ (Local _ _) -> true
    ExprSyntax _ (Accessor (ExprSyntax _ (Local _ _)) (GetProp _)) -> true
    _ -> false

-- | Largest method body (in analysis units) that a dictionary may force
-- | inline. Members above the budget stay runtime calls, which keeps linear
-- | the code generated for instances of recursive types.
maxInlineDictionaryMemberSize :: Int
maxInlineDictionaryMemberSize = 64

inferTransitiveDirective :: OptimizationProfile -> ModuleName -> Semantics.DirectiveLookup -> InlineDirectiveMap -> Int -> ExternImpl -> BackendExpr -> Expr Ann -> Maybe (Map InlineAccessor InlineDirective)
inferTransitiveDirective profile currentModule lookupDirective directives dictSize impl backendExpr cfn = fromImpl <|> fromBackendExpr
  where
  isRelease = case profile of
    Release -> true
    Dev -> false

  stripNeutral = case _ of
    NeutralExpr (Typed _ inner) -> stripNeutral inner
    NeutralExpr (Syn.TypeApp inner _) -> stripNeutral inner
    other -> other

  stripBackend = case _ of
    ExprSyntax _ (Typed _ inner) -> stripBackend inner
    ExprSyntax _ (Syn.TypeApp inner _) -> stripBackend inner
    other -> other

  fromImpl = case impl of
    ExternExpr group expr -> case stripNeutral expr of
      NeutralExpr (Var qual) ->
        case lookupDirective (EvalExtern qual) directives of
          Just d -> Just d
          Nothing | isRelease && Array.null group -> Just $ Map.singleton InlineRef InlineAlways
          Nothing -> Nothing
      NeutralExpr (App fn args)
        | dictSize <= 512
        , NeutralExpr (Var qual) <- stripNeutral fn ->
            case lookupDirective (EvalExtern qual) directives of
              Just dirs -> do
                let
                  newDirs = foldrWithIndex
                    ( \ix dir accum -> case ix, dir of
                        InlineRef, (InlineArity n) ->
                          accum
                            # Map.insert InlineRef (InlineArity (n - NonEmptyArray.length args))
                        InlineSpineProp prop, _ ->
                          accum
                            # Map.insert (InlineProp prop) dir
                            # Map.insert (InlineSpineProp prop) dir
                        _, _ ->
                          accum
                    )
                    Map.empty
                    dirs
                if Map.isEmpty newDirs then
                  Nothing
                else
                  Just newDirs
              _ ->
                Nothing
      NeutralExpr (Accessor target (GetProp prop)) -> case stripNeutral target of
        NeutralExpr (App fn _)
          | NeutralExpr (Var qual) <- stripNeutral fn ->
              case lookupDirective (EvalExtern qual) directives >>= Map.lookup (InlineSpineProp prop) of
                Just (InlineArity n) ->
                  Just $ Map.singleton InlineRef (InlineArity n)
                Just InlineAlways ->
                  Just $ Map.singleton InlineRef InlineAlways
                _ ->
                  Nothing
        NeutralExpr (Var qual) ->
          case lookupDirective (EvalExtern qual) directives >>= Map.lookup (InlineProp prop) of
            Just dir ->
              Just $ Map.singleton InlineRef dir
            _ ->
              Nothing
        _ ->
          Nothing
      _ ->
        Nothing
    _ ->
      Nothing

  fromBackendExpr = case cfn of
    cfn' | isRelease, Tuple isDict props <- isTypeClassDictionaryWithProps cfn', isDict, isSafeUserValueDict currentModule cfn' ->
      let
        isGenericRepDict =
          Array.length props == 2 && Array.elem "from" props && Array.elem "to" props
        memberBudget =
          if isGenericRepDict then 512 else 96
        isRecursiveGroup = case impl of
          ExternExpr g _ -> not (Array.null g)
          ExternDict g _ _ -> not (Array.null g)
          _ -> false
        refDirectives =
          if dictSize <= 512 && not isRecursiveGroup then [ Tuple InlineRef InlineAlways ] else []
        absArity = case _ of
          NeutralExpr (Typed _ inner) -> absArity inner
          NeutralExpr (Syn.TypeApp inner _) -> absArity inner
          NeutralExpr (Let _ _ _ body) -> absArity body
          NeutralExpr (Abs args body) -> NonEmptyArray.length args + absArity body
          NeutralExpr (UncurriedAbs args body) -> Array.length args + absArity body
          _ -> 0
        isSuperclassDictThunk = case _ of
          NeutralExpr (Typed _ inner) -> isSuperclassDictThunk inner
          NeutralExpr (Syn.TypeApp inner _) -> isSuperclassDictThunk inner
          NeutralExpr (Abs args body) | NonEmptyArray.length args == 1 -> returnsDict body
          _ -> false
        returnsDict = case _ of
          NeutralExpr (Typed _ inner) -> returnsDict inner
          NeutralExpr (Syn.TypeApp inner _) -> returnsDict inner
          NeutralExpr (Let _ _ _ body) -> returnsDict body
          NeutralExpr (Lit (LitRecord _)) -> true
          NeutralExpr (Var _) -> true
          _ -> false
        memberDirectives = case impl of
          ExternDict group _ members -> members >>= \(Prop prop (Tuple analysis body)) ->
            if (unwrap analysis).size <= memberBudget
              || (isRelease && (unwrap analysis).size <= 512 && Array.all (\q -> not (Set.member q (unwrap analysis).deps)) group && isSuperclassDictThunk body) then
              [ Tuple (InlineProp prop) InlineAlways
              , Tuple (InlineSpineProp prop) InlineAlways
              ]
            else if isRelease
              && (unwrap analysis).size <= 384
              && Array.all (\q -> not (Set.member q (unwrap analysis).deps)) group
              && absArity body >= 2 then
              [ Tuple (InlineProp prop) (InlineArity 2)
              , Tuple (InlineSpineProp prop) (InlineArity 2)
              ]
            else []
          _ | not isRecursiveGroup && dictSize <= 512 ->
                props >>= \p -> [ Tuple (InlineProp p) InlineAlways, Tuple (InlineSpineProp p) InlineAlways ]
            | otherwise ->
                []
      in
        case refDirectives <> memberDirectives of
          [] -> Nothing
          dirs -> Just $ Map.fromFoldable dirs
    ExprApp (Ann { meta: Just IsSyntheticApp }) _ _
      | dictSize <= 512 ->
      let
        spinePropDirs = case stripBackend backendExpr of
          ExprSyntax _ (App fn _)
            | ExprSyntax _ (Var qual) <- stripBackend fn
            , Just targetDirs <- lookupDirective (EvalExtern qual) directives ->
                Array.mapMaybe
                  (\(Tuple acc dir) -> case acc of
                    InlineSpineProp prop -> Just (Tuple (InlineProp prop) dir)
                    _ -> Nothing
                  )
                  (Map.toUnfoldable targetDirs)
          _ -> []
      in
        Just $ Map.fromFoldable (Array.cons (Tuple InlineRef InlineAlways) spinePropDirs)
    ExprAbs (Ann { meta: Just meta }) _ _
      | meta == IsTypeClassConstructor || meta == IsNewtype
      , dictSize <= 512 ->
          Just $ Map.singleton InlineRef InlineAlways
    cfn' | Tuple isDict props <- isTypeClassDictionaryWithProps cfn', isDict ->
      -- A dictionary is free to inline while it stays small (class instances
      -- of primitive and record types resolve through `eqRec`/`eqRowCons`
      -- chains). Forcing a derived method of a recursive type inline unrolls
      -- the recursive instance at every use: `Eq (BehaviourF Term)` expands
      -- `Eq Term`, `Eq QueryTerm` and `Eq RepeatSpec` inside itself, and each
      -- expansion repeats the constructor paths of every nested field. Bound
      -- each member by its own size so large instances remain runtime calls.
      -- Exception: `Data.Generic.Rep.Generic` (`from`/`to`) is always
      -- non-recursive (it encodes one ADT layer into Sum/Product/Constructor)
      -- and cancels completely inside `genericEq`/`genericCompare`/`genericShow`.
      let
        isGenericRepDict =
          Array.length props == 2 && Array.elem "from" props && Array.elem "to" props
        memberBudget =
          if isRelease && isGenericRepDict then 512 else maxInlineDictionaryMemberSize
        isRecursiveGroup = case impl of
          ExternExpr g _ -> not (Array.null g)
          ExternDict g _ _ -> not (Array.null g)
          _ -> false
        refDirectives =
          if dictSize <= 512 && not isRecursiveGroup then [ Tuple InlineRef InlineAlways ] else []
        absArity = case _ of
          NeutralExpr (Typed _ inner) -> absArity inner
          NeutralExpr (Syn.TypeApp inner _) -> absArity inner
          NeutralExpr (Let _ _ _ body) -> absArity body
          NeutralExpr (Abs args body) -> NonEmptyArray.length args + absArity body
          NeutralExpr (UncurriedAbs args body) -> Array.length args + absArity body
          _ -> 0
        isSuperclassDictThunk = case _ of
          NeutralExpr (Typed _ inner) -> isSuperclassDictThunk inner
          NeutralExpr (Syn.TypeApp inner _) -> isSuperclassDictThunk inner
          NeutralExpr (Abs args body) | NonEmptyArray.length args == 1 -> returnsDict body
          _ -> false
        returnsDict = case _ of
          NeutralExpr (Typed _ inner) -> returnsDict inner
          NeutralExpr (Syn.TypeApp inner _) -> returnsDict inner
          NeutralExpr (Let _ _ _ body) -> returnsDict body
          NeutralExpr (Lit (LitRecord _)) -> true
          NeutralExpr (Var _) -> true
          _ -> false
        memberDirectives = case impl of
          ExternDict group _ members -> members >>= \(Prop prop (Tuple analysis body)) ->
            if (unwrap analysis).size <= memberBudget
              || (isRelease && (unwrap analysis).size <= 512 && Array.all (\q -> not (Set.member q (unwrap analysis).deps)) group && isSuperclassDictThunk body) then
              [ Tuple (InlineProp prop) InlineAlways
              , Tuple (InlineSpineProp prop) InlineAlways
              ]
            else if isRelease
              && (unwrap analysis).size <= 384
              && Array.all (\q -> not (Set.member q (unwrap analysis).deps)) group
              && absArity body >= 2 then
              [ Tuple (InlineProp prop) (InlineArity 2)
              , Tuple (InlineSpineProp prop) (InlineArity 2)
              ]
            else []
          -- A dictionary whose optimized form is not a record literal has no
          -- member analyses to budget. Only force its declared members inline
          -- while the whole dictionary is small and non-recursive.
          _ | not isRecursiveGroup && dictSize <= 512 ->
                props >>= \p -> [ Tuple (InlineProp p) InlineAlways, Tuple (InlineSpineProp p) InlineAlways ]
            | otherwise ->
                []
      in
        case refDirectives <> memberDirectives of
          [] -> Nothing
          dirs -> Just $ Map.fromFoldable dirs
    _ | dictSize <= 512 -> case stripBackend backendExpr of
      ExprSyntax _ (App fn args)
        | ExprSyntax _ (Var qual) <- stripBackend fn ->
            case lookupDirective (EvalExtern qual) directives of
              Just targetDirs ->
                let
                  refDirs = case Map.lookup InlineRef targetDirs of
                    Just (InlineArity n) | NonEmptyArray.length args >= n ->
                      [ Tuple InlineRef InlineAlways ]
                    _ -> []
                  propDirs = Array.mapMaybe
                    (\(Tuple acc dir) -> case acc of
                      InlineSpineProp prop -> Just (Tuple (InlineProp prop) dir)
                      _ -> Nothing
                    )
                    (Map.toUnfoldable targetDirs)
                in
                  case refDirs <> propDirs of
                    [] -> Nothing
                    ds -> Just $ Map.fromFoldable ds
              Nothing ->
                Nothing
      _ ->
        Nothing
    _ ->
      Nothing

-- Pure value-level class dictionaries (Ord, Eq, Semiring, Ring, EuclideanRing,
-- Generic) built directly from a closed record literal can safely inline their
-- small methods without hiding container-level backend intrinsics (such as
-- Foldable/Traversable/Unfoldable/MonadRec/Show/Lazy/Semigroupoid).
-- Standard Prelude instances (ordInt, eqArray, etc.) are excluded so backend
-- intrinsics matching those exact named dictionaries continue to fire.
isSafeUserValueDict :: ModuleName -> Expr Ann -> Boolean
isSafeUserValueDict currentModule = case _ of
  ExprLet _ _ body -> isSafeUserValueDict currentModule body
  ExprTypeApp _ inner _ -> isSafeUserValueDict currentModule inner
  ExprApp _ lhs (ExprLit _ (LitRecord _)) -> case dictCtorQual lhs of
    Just (Qualified (Just mn@(ModuleName mod)) (Ident ctor)) | mn /= currentModule ->
      let
        baseCtor = case String.indexOf (String.Pattern "__") ctor of
          Just idx -> String.take idx ctor
          Nothing -> ctor
      in
        (mod == "Data.Ord" && baseCtor == "Ord$Dict")
          || (mod == "Data.Eq" && baseCtor == "Eq$Dict")
          || (mod == "Data.Semiring" && baseCtor == "Semiring$Dict")
          || (mod == "Data.Ring" && baseCtor == "Ring$Dict")
          || (mod == "Data.EuclideanRing" && baseCtor == "EuclideanRing$Dict")
          || (mod == "Data.Generic.Rep" && baseCtor == "Generic$Dict")
    _ -> false
  _ -> false
  where
  dictCtorQual = case _ of
    ExprTypeApp _ inner _ -> dictCtorQual inner
    ExprApp _ inner _ -> dictCtorQual inner
    ExprVar _ qual -> Just qual
    _ -> Nothing

isTypeClassDictionaryWithProps :: Expr Ann -> Tuple Boolean (Array String)
isTypeClassDictionaryWithProps = go false
  where
  go isClass = case _ of
    ExprAbs (Ann { type: Just ty }) _ body | isConstrainedType ty ->
      go true body
    ExprAbs _ _ body -> go isClass body
    ExprLet _ _ body -> go isClass body
    ExprTypeApp _ expr' _ -> go isClass expr'
    ExprApp _ lhs (ExprLit _ (LitRecord props))
      | Just meta <- getConstructorMeta lhs ->
          if meta == IsTypeClassConstructor || meta == IsNewtype then Tuple true (map propKey props) else Tuple false []
    ExprLit _ (LitRecord props) | isClass ->
      Tuple true (map propKey props)
    expr -> case unrollApps expr of
      Tuple (ExprVar (Ann { meta: Just meta }) _) _
        | meta == IsTypeClassConstructor || meta == IsNewtype -> Tuple true []
      _ -> Tuple false []
  unrollApps :: Expr Ann -> Tuple (Expr Ann) (Array (Expr Ann))
  unrollApps = loop []
    where
    loop acc (ExprApp _ f x) = loop (Array.cons x acc) f
    loop acc (ExprTypeApp _ f _) = loop acc f
    loop acc e = Tuple e acc

  getConstructorMeta expr' = case expr' of
    ExprVar (Ann { meta: Just meta }) _ -> Just meta
    ExprVar _ (Qualified _ (Ident name)) | String.contains (String.Pattern "$Dict") name -> Just IsTypeClassConstructor
    ExprConstructor _ _ _ _ -> Just IsTypeClassConstructor
    ExprApp _ lhs' _ -> getConstructorMeta lhs'
    ExprTypeApp _ lhs' _ -> getConstructorMeta lhs'
    _ -> Nothing

isConstrainedType :: ExprType -> Boolean
isConstrainedType = case _ of
  ConstrainedType _ _ -> true
  ForAll _ ty -> isConstrainedType ty
  _ -> false

-- | Recognise the dictionary redex the desugarer builds for an explicitly
-- | constrained lambda, `\dict -> (\dict1 -> body) dict`. The inner lambda is
-- | itself constrained (it re-takes the class dictionary) and the application
-- | forwards the enclosing binder untouched. The redex is exactly a letting of
-- | the dictionary under the inner binder's own name, so the body can be bound
-- | under that name instead of converting the application. Backends that
-- | position arguments by counting binders then see the two lambdas the
-- | ConstrainedType flattens into (dictionary then value).
dictionaryAlias :: Ident -> Expr Ann -> Maybe (Tuple Ident (Expr Ann))
dictionaryAlias arg = case _ of
  ExprApp _ (ExprAbs (Ann innerAnn) innerArg innerBody) (ExprVar _ (Qualified Nothing usedArg))
    | usedArg == arg
    , Just ty <- innerAnn.type
    , isConstrainedType ty ->
        Just (Tuple innerArg innerBody)
  _ -> Nothing

toExternImpl :: ConvertEnv -> Array (Qualified Ident) -> Boolean -> BackendExpr -> Tuple (Tuple BackendAnalysis ExternImpl) NeutralExpr
toExternImpl env group isDict expr = case unwrapTyped expr of
  ExprSyntax _ (Lit (LitRecord props)) -> do
    let dictTy = findOuterDictType expr
    let fieldTys = collectRecordFieldTypes expr
    let propsWithAnalysis = map (\(Prop k v) -> Prop k (freeze (attachFieldForAll fieldTys k v))) props
    let Tuple analysis expr' = freeze expr
    Tuple (Tuple analysis (ExternDict group dictTy propsWithAnalysis)) expr'
  app | isDict, Just (Tuple fieldTys props) <- getLitRecordWithFields app -> do
    let dictTy = findOuterDictType expr
    let allFieldTys = Map.union fieldTys (collectRecordFieldTypes expr)
    let propsWithAnalysis = map (\(Prop k v) -> Prop k (freeze (attachFieldForAll allFieldTys k v))) props
    let Tuple analysis expr' = freeze expr
    Tuple (Tuple analysis (ExternDict group dictTy propsWithAnalysis)) expr'
  ExprSyntax _ (CtorDef ct ty tag fields) -> do
    let Tuple analysis expr' = freeze expr
    let meta = fromMaybe { constructors: Map.empty, size: 0 } $ lookupStringImpl stringCompare ty env.dataTypes
    Tuple (Tuple analysis (ExternCtor meta ct ty tag fields)) expr'
  _ -> do
    let Tuple analysis expr' = freeze expr
    Tuple (Tuple analysis (ExternExpr group expr')) expr'
  where
  findOuterDictType = case _ of
    ExprSyntax _ (Typed ty@(ForAll _ _) _) -> Just ty
    ExprSyntax _ (Typed _ inner) -> findOuterDictType inner
    ExprSyntax _ (Syn.TypeApp inner _) -> findOuterDictType inner
    _ -> Nothing

  extractRowFields = case _ of
    Record (Row fields _) -> Map.fromFoldable fields
    ForAll _ inner -> extractRowFields inner
    _ -> Map.empty

  collectRecordFieldTypes = case _ of
    ExprSyntax _ (Typed ty inner) ->
      Map.union (extractRowFields ty) (collectRecordFieldTypes inner)
    ExprSyntax _ (Syn.TypeApp inner _) -> collectRecordFieldTypes inner
    _ -> Map.empty

  attachFieldForAll fieldTys k v = case Map.lookup k fieldTys of
    Just fieldTy@(ForAll _ _) -> case v of
      ExprSyntax _ (Typed (ForAll _ _) _) -> v
      ExprSyntax a (Typed _ inner) -> ExprSyntax a (Typed fieldTy inner)
      _ -> ExprSyntax (analysisOf v) (Typed fieldTy v)
    _ -> v

  getLitRecordWithFields = case _ of
    ExprSyntax _ (Typed ty inner) ->
      map (\(Tuple fs ps) -> Tuple (Map.union (extractRowFields ty) fs) ps) (getLitRecordWithFields inner)
    ExprSyntax _ (Syn.TypeApp inner _) -> getLitRecordWithFields inner
    ExprSyntax _ (App _ rhs) -> getLitRecordWithFields (NonEmptyArray.last rhs)
    ExprSyntax _ (Lit (LitRecord props)) -> Just (Tuple Map.empty props)
    _ -> Nothing

  unwrapTyped = case _ of
    ExprSyntax _ (Typed _ inner) -> unwrapTyped inner
    ExprSyntax _ (Syn.TypeApp inner _) -> unwrapTyped inner
    other -> other

topEnv :: Env -> Env
topEnv (Env env) = Env env { locals = Map.empty, localsSize = 0, typeSubst = Map.empty }

unwrapNonCallbackSemTyped :: BackendSemantics -> BackendSemantics
unwrapNonCallbackSemTyped sem = case unwrapSemTyped sem of
  Semantics.SemLam _ _ _ -> sem
  Semantics.SemMkFn _ -> sem
  Semantics.SemMkEffectFn _ -> sem
  Semantics.NeutLit (LitRecord _) -> sem
  Semantics.NeutLit (LitArray _) -> sem
  unwrapped -> unwrapped

unwrapNonCallbackExternSpine :: ExternSpine -> ExternSpine
unwrapNonCallbackExternSpine = case _ of
  ExternApp sems -> ExternApp (unwrapNonCallbackSemTyped <$> sems)
  ExternTypeApp ty -> ExternTypeApp ty
  ExternDictType ty -> ExternDictType ty
  ExternUncurriedApp sems -> ExternUncurriedApp (unwrapNonCallbackSemTyped <$> sems)
  ExternAccessor acc -> ExternAccessor acc
  ExternPrimOp op -> ExternPrimOp op

unwrapExternSpine :: ExternSpine -> ExternSpine
unwrapExternSpine = case _ of
  ExternApp sems -> ExternApp (unwrapSemTyped <$> sems)
  ExternTypeApp ty -> ExternTypeApp ty
  ExternDictType ty -> ExternDictType ty
  ExternUncurriedApp sems -> ExternUncurriedApp (unwrapSemTyped <$> sems)
  ExternAccessor acc -> ExternAccessor acc
  ExternPrimOp op -> ExternPrimOp op


devOpaqueProp :: String
devOpaqueProp = "$gopurs$devOpaque"

isCrossModuleDevOpaque :: ConvertEnv -> Env -> Qualified Ident -> Boolean
isCrossModuleDevOpaque conv (Env e) qual@(Qualified mbMn _) = case conv.optimizationProfile of
  Dev | mbMn /= Just conv.currentModule ->
    case e.lookupDirective (EvalExtern qual) e.directives of
      Just dirs -> Map.lookup (InlineProp devOpaqueProp) dirs == Just InlineNever
      Nothing -> false
  _ -> false

makeExternEvalSpine :: Array (Qualified Ident) -> ConvertEnv -> Env -> Qualified Ident -> Array ExternSpine -> Maybe BackendSemantics
makeExternEvalSpine group conv env qual spine =
  if Array.elem qual group then
    Nothing
  else
    let
      foreignResult = case lookupQualifiedIdentImpl qualifiedIdentCompare qual conv.foreignSemantics of
        Nothing -> Nothing
        Just fn ->
          let
            spine' = map unwrapExternSpine spine
            runtimeSpine = if Array.all isRuntimeSpine spine' then spine' else Array.filter isRuntimeSpine spine'
          in
            fn env qual runtimeSpine
    in
      case foreignResult of
        Just _ -> foreignResult
        Nothing ->
          if isCrossModuleDevOpaque conv env qual then Nothing
          else case lookupImplementation conv qual of
            Nothing -> Nothing
            Just impl ->
              evalExternFromImplWithProfile conv.optimizationProfile (topEnv env) qual impl (map unwrapNonCallbackExternSpine spine)
  where
  isRuntimeSpine (ExternTypeApp _) = false
  isRuntimeSpine (ExternDictType _) = false
  isRuntimeSpine _ = true

lookupImplementation :: ConvertEnv -> Qualified Ident -> Maybe (Tuple BackendAnalysis ExternImpl)
lookupImplementation conv qual@(Qualified mbMn ident) =
  case lookupQualifiedIdentImpl qualifiedIdentCompare qual conv.implementations of
    Just impl -> Just impl
    Nothing -> case mbMn of
      Just mn -> case conv.lookupPurmeta (unwrap mn) (unwrap ident) of
        ExternFound impl -> Just impl
        ExternMissing -> Nothing
        -- La dépendance est enregistrée par la vue ; la tentative se poursuit
        -- comme une absence et sera rejouée par le coordinateur.
        ExternPending -> Nothing
      Nothing -> Nothing

lookupPurmetaImplementation :: PurmetaLookup
lookupPurmetaImplementation moduleName ident =
  case unsafePerformEffect (readPurmetaSync (ModuleName moduleName)) of
    Just impls ->
      case lookupQualifiedIdentImpl qualifiedIdentCompare (Qualified (Just (ModuleName moduleName)) (Ident ident)) impls of
        Just impl -> ExternFound impl
        Nothing -> ExternMissing
    Nothing -> ExternMissing

makeExternEvalRef :: Array (Qualified Ident) -> ConvertEnv -> Env -> Qualified Ident -> Maybe BackendSemantics
makeExternEvalRef group conv env qual =
  if Array.elem qual group || isCrossModuleDevOpaque conv env qual then
    Nothing
  else
    evalExternRefFromImpl (topEnv env) qual <$> lookupImplementation conv qual

getCtx :: ConvertEnv -> Ctx
getCtx env = Ctx
  { currentModule: env.currentModule
  , currentLevel: env.currentLevel
  , lookupExtern
  , analyze: \ctx@(Ctx { effect }) expr ->
      case env.analyzeCustom ctx expr of
        Just s -> s
        Nothing ->
          if effect then
            analyzeEffectBlock lookupExtern expr
          else
            analyze lookupExtern expr
  , effect: false
  }
  where
  lookupExtern qual@(Qualified mbMn _) acc = case env.optimizationProfile of
    Dev | mbMn /= Just env.currentModule -> Nothing
    _ -> case lookupImplementation env qual of
      Just (Tuple s impl) -> case impl of
        ExternExpr _ _ ->
          case acc of
            Nothing -> Just s
            _ -> Nothing
        ExternDict _ _ a ->
          case acc of
            Just prop ->
              fst <$> findProp prop a
            Nothing ->
              Just s
        ExternCtor _ _ _ _ _ ->
          Nothing
      Nothing -> case acc of
        Nothing -> case coreForeignArity qual of
          Just 2 -> Just foreignArityAnalysis2
          Just 3 -> Just foreignArityAnalysis3
          Just arity -> Just (withArgs (Array.replicate arity mempty) mempty)
          Nothing -> Nothing
        _ -> Nothing

foreignArityAnalysis2 :: BackendAnalysis
foreignArityAnalysis2 = withArgs [ mempty, mempty ] mempty

foreignArityAnalysis3 :: BackendAnalysis
foreignArityAnalysis3 = withArgs [ mempty, mempty, mempty ] mempty

introOne :: Ident -> Level -> Map Ident Level -> Map Ident Level
introOne id lvl m = insertStringImpl stringCompare id lvl m

introMany :: Array Ident -> Level -> Map Ident Level -> Map Ident Level
introMany idents lvl m0 = foldl (\m id -> insertStringImpl stringCompare id lvl m) m0 idents

toBackendExpr :: Ctx -> ConvertEnv -> Int -> Map Ident Level -> Expr Ann -> BackendExpr
toBackendExpr ctx env curLvl toLvl expr = toBackendExprWithType ctx env curLvl toLvl Nothing expr

toBackendExprWithType :: Ctx -> ConvertEnv -> Int -> Map Ident Level -> Maybe ExprType -> Expr Ann -> BackendExpr
toBackendExprWithType ctx env curLvl toLvl mbTy expr =
  let
    backendExpr = go expr
    finalTy = case annotationType of
      Just t -> Just t
      Nothing -> case mbTy of
        Just t -> Just t
        Nothing -> inferExprType expr
  in
    case finalTy of
      Just t -> ExprSyntax (analysisOf backendExpr) (Typed t backendExpr)
      Nothing -> backendExpr
  where
  annotationType = case expr of
    ExprApp (Ann { meta: Just IsSyntheticApp, type: Just ty }) head _
      | Ann { type: Just headTy } <- exprAnn head
      , ty == headTy
      , ConstrainedType constraints body <- ty
      , Just { tail } <- Array.uncons constraints ->
          Just $ if Array.null tail then body else ConstrainedType tail body
    _ -> case exprAnn expr of
      Ann ann -> ann.type

  stripTypeApps = case _ of
    ExprTypeApp _ inner _ -> stripTypeApps inner
    inner -> inner

  go = case _ of
    ExprVar _ qi ->
      case qi of
        Qualified Nothing ident | Just lvl <- lookupStringImpl stringCompare ident toLvl ->
          build ctx (Local (Just ident) lvl)
        Qualified (Just mn) ident | mn == env.currentModule, Just lvl <- lookupStringImpl stringCompare ident toLvl ->
          build ctx (Local (Just ident) lvl)
        Qualified (Just (ModuleName "Prim")) (Ident "undefined") ->
          build ctx PrimUndefined
        Qualified Nothing ident ->
          build ctx (Var (Qualified (Just env.currentModule) ident))
        _ ->
          build ctx (Var qi)
    ExprLit (Ann { type: mbLitTy }) (LitRecord props) ->
      let
        rowFields = case mbLitTy of
          Just (Record (Row fields _)) -> Map.fromFoldable fields
          Just (ForAll _ (Record (Row fields _))) -> Map.fromFoldable fields
          _ -> Map.empty
        convertProp (Prop k v) =
          let v' = toBackendExpr ctx env curLvl toLvl v
          in Prop k case Map.lookup k rowFields of
            Just fieldTy@(ForAll _ _) -> case v' of
              ExprSyntax _ (Typed (ForAll _ _) _) -> v'
              ExprSyntax a (Typed _ inner) -> ExprSyntax a (Typed fieldTy inner)
              _ -> ExprSyntax (analysisOf v') (Typed fieldTy v')
            _ -> v'
      in
        build ctx (Lit (LitRecord (map convertProp props)))
    ExprLit _ lit ->
      let
        lit' = case lit of
          LitInt n -> LitInt n
          LitNumber n -> LitNumber n
          LitString s -> LitString s
          LitChar c -> LitChar c
          LitBoolean b -> LitBoolean b
          LitArray xs -> LitArray (map (toBackendExpr ctx env curLvl toLvl) xs)
          LitRecord ps -> LitRecord (map (\(Prop k v) -> Prop k (toBackendExpr ctx env curLvl toLvl v)) ps)
      in
        build ctx (Lit lit')
    ExprConstructor _ ty name fields ->
      let
        ct = case lookupStringImpl stringCompare ty env.dataTypes of
          Just { constructors } | Map.size constructors == 1 -> ProductType
          _ -> SumType
      in
        build ctx (CtorDef ct ty name fields)
    ExprAccessor _ a field ->
      build ctx (Accessor (toBackendExpr ctx env curLvl toLvl a) (GetProp field))
    ExprUpdate _ a bs ->
      build ctx (Update (toBackendExpr ctx env curLvl toLvl a) (map (\(Prop k v) -> Prop k (toBackendExpr ctx env curLvl toLvl v)) bs))
    ExprAbs _ arg body ->
      let
        lvl = Level curLvl
        curLvl1 = curLvl + 1
        toLvl1 = introOne arg lvl toLvl
      in
        case dictionaryAlias arg body of
          Just (Tuple innerArg innerBody) ->
            let
              lvl2 = Level curLvl1
              curLvl2 = curLvl1 + 1
              toLvl2 = introOne innerArg lvl2 toLvl1
              inner = build ctx (Let (Just innerArg) lvl2 (build ctx (Local (Just arg) lvl)) (toBackendExpr ctx env curLvl2 toLvl2 innerBody))
            in
              build ctx (Abs (NonEmptyArray.singleton (Tuple (Just arg) lvl)) inner)
          Nothing ->
            build ctx (Abs (NonEmptyArray.singleton (Tuple (Just arg) lvl)) (toBackendExpr ctx env curLvl1 toLvl1 body))
    ExprApp _ a b
      | ExprVar (Ann { meta: Just IsNewtype }) _ <- stripTypeApps a ->
          toBackendExpr ctx env curLvl toLvl b
      | otherwise ->
          build ctx (App (toBackendExpr ctx env curLvl toLvl a) (NonEmptyArray.singleton (toBackendExpr ctx env curLvl toLvl b)))
    ExprLet _ binds body ->
      goBinds 0 curLvl toLvl
      where
      nBinds = Array.length binds
      goBinds i cLvl tLvl
        | i >= nBinds = toBackendExpr ctx env cLvl tLvl body
        | otherwise = case Array.index binds i of
            Nothing -> toBackendExpr ctx env cLvl tLvl body
            Just (NonRec (Binding (Ann ann) ident exprBody)) ->
              let
                lvl = Level cLvl
                rhs = toBackendExprWithType ctx env cLvl tLvl ann.type exprBody
                next = goBinds (i + 1) (cLvl + 1) (introOne ident lvl tLvl)
              in
                build ctx (Let (Just ident) lvl rhs next)
            Just (Rec bindings) -> case NonEmptyArray.fromArray bindings of
              Just bindings' ->
                let
                  lvl = Level cLvl
                  idents = map (\(Binding _ ident _) -> ident) (NonEmptyArray.toArray bindings')
                  cLvl1 = cLvl + 1
                  tLvl1 = introMany idents lvl tLvl
                  converted = map (\(Binding (Ann ann) ident e) -> Tuple ident (toBackendExprWithType ctx env cLvl1 tLvl1 ann.type e)) bindings'
                  next = goBinds (i + 1) cLvl1 tLvl1
                in
                  build ctx (LetRec lvl converted next)
              Nothing ->
                unsafeCrashWith "CoreFn empty Rec binding group"
    ExprTypeApp _ expr' ty ->
      build ctx (Syn.TypeApp (toBackendExpr ctx env curLvl toLvl expr') ty)
    ExprCase _ exprs alts ->
      let
        firstBinders = case Array.head alts of
          Just (CaseAlternative binders _) -> binders
          Nothing -> []
        nExprs = Array.length exprs
        bindHeads i cLvl tLvl idents
          | i >= nExprs = toInitialCaseRows cLvl tLvl idents alts
          | otherwise = case Array.index exprs i of
              Nothing -> toInitialCaseRows cLvl tLvl idents alts
              Just altExpr ->
                let
                  altTy = case Array.index firstBinders i of
                    Just binder -> let Ann bAnn = binderAnn binder in bAnn.type
                    Nothing -> Nothing
                  lvl = Level cLvl
                  rhs = toBackendExprWithType ctx env cLvl tLvl altTy altExpr
                in
                  build ctx (Let Nothing lvl rhs (bindHeads (i + 1) (cLvl + 1) tLvl (Array.snoc idents lvl)))
      in
        bindHeads 0 curLvl toLvl []
    where
    toInitialCaseRows :: Int -> Map Ident Level -> Array Level -> Array (CaseAlternative Ann) -> BackendExpr
    toInitialCaseRows cLvl0 tLvl0 idents alts = goAlts 0 cLvl0 []
      where
      nAlts = Array.length alts
      goAlts i cLvl caseRows
        | i >= nAlts = buildCaseTreeFromRows ctx env cLvl tLvl0 caseRows
        | otherwise = case Array.index alts i of
            Nothing -> buildCaseTreeFromRows ctx env cLvl tLvl0 caseRows
            Just (CaseAlternative bs g) ->
              let
                patterns = Array.zipWith (\ident b -> { column: ident, pattern: binderToPattern b }) idents bs
                args = Array.sort $ foldMap patternVars patterns
                buildCaseRow guardFn = { patterns, guardFn, vars: SemigroupMap Map.empty }
              in
                case g of
                  Unconditional e ->
                    let
                      tmp = Level cLvl
                      fnExpr = makeUncurriedAbsDirect ctx env cLvl tLvl0 args e
                    in
                      build ctx (Let Nothing tmp fnExpr (goAlts (i + 1) (cLvl + 1) (Array.snoc caseRows (buildCaseRow (UnconditionalFn tmp)))))
                  Guarded gs ->
                    let
                      nGs = Array.length gs
                      goGs j cL xs
                        | j >= nGs = case NonEmptyArray.fromArray xs of
                            Nothing -> unsafeCrashWith "CoreFn empty Guarded"
                            Just xs' -> goAlts (i + 1) cL (Array.snoc caseRows (buildCaseRow (GuardedFn xs')))
                        | otherwise = case Array.index gs j of
                            Nothing -> goGs nGs cL xs
                            Just (Guard pred body) ->
                              let
                                tmp = Level cL
                                fnExpr = makeUncurriedAbsDirect ctx env cL tLvl0 args body
                              in
                                build ctx (Let Nothing tmp fnExpr (goGs (j + 1) (cL + 1) (Array.snoc xs (Tuple pred tmp))))
                    in
                      goGs 0 cLvl []

data CaseRowGuardedExpr
  = UnconditionalFn Level
  | GuardedFn (NonEmptyArray (Tuple (Expr Ann) Level))

-- guard - the code to run if the pattern matches
-- patterns - the remaining patterns to match
-- vars - the references introduced by binders thus far into the pattern matching
type CaseRow =
  { guardFn :: CaseRowGuardedExpr
  , vars :: SemigroupMap Ident (First Level)
  , patterns :: Array TopPattern
  }

-- | column - the original identifier against which this pattern matches
type TopPattern =
  { column :: Level
  , pattern :: Pattern
  }

-- | accessor - how to access this subterm from the parent expression
type SubPattern =
  { accessor :: BackendAccessor
  , pattern :: Pattern
  }

-- | vars - the references introduced at this pattern.
-- | pattern - the actual pattern match to test
-- | subterms - the subterm patterns to match only once this pattern matches.
newtype Pattern = Pattern
  { vars :: Set Ident
  , patternCase :: PatternCase
  , subterms :: Array SubPattern
  }

derive instance Newtype Pattern _

data PatternCase
  = PatWild
  | PatRecord (Array String)
  | PatProduct (Qualified ProperName) (Qualified Ident)
  | PatArray Int
  | PatSum (Qualified ProperName) (Qualified Ident)
  | PatInt Int
  | PatNumber Number
  | PatString String
  | PatChar Char
  | PatBoolean Boolean

derive instance Eq PatternCase
derive instance Ord PatternCase

binderToPattern :: Binder Ann -> Pattern
binderToPattern = case _ of
  BinderNull _ -> primitivePattern PatWild
  BinderVar _ var ->
    Pattern { vars: Set.singleton var, patternCase: PatWild, subterms: [] }
  BinderNamed _ var next ->
    over Pattern (\r -> r { vars = Set.insert var r.vars }) (binderToPattern next)
  BinderLit _ lit -> case lit of
    LitInt a -> primitivePattern $ PatInt a
    LitNumber a -> primitivePattern $ PatNumber a
    LitString a -> primitivePattern $ PatString a
    LitChar a -> primitivePattern $ PatChar a
    LitBoolean a -> primitivePattern $ PatBoolean a
    LitArray vals ->
      ctorPattern
        (PatArray $ Array.length vals)
        vals
        (\idx _ -> GetIndex idx)
        identity
    LitRecord fields ->
      ctorPattern
        (PatRecord $ map propKey fields)
        fields
        (\_ p -> GetProp $ propKey p)
        propValue
  BinderConstructor (Ann { meta }) tyName ctorName args -> case meta of
    Just IsNewtype
      | [ arg ] <- args ->
          binderToPattern arg
      | otherwise ->
          unsafeCrashWith "Newtype binder didn't wrap 1 arg"
    Just (IsConstructor ProductType _) ->
      ctorPattern
        (PatProduct tyName ctorName)
        args
        (\idx _ -> GetCtorField ctorName ProductType (unQualified tyName) (unQualified ctorName) ("value" <> show idx) idx)
        identity
    Just (IsConstructor SumType _) ->
      ctorPattern
        (PatSum tyName ctorName)
        args
        (\idx _ -> GetCtorField ctorName SumType (unQualified tyName) (unQualified ctorName) ("value" <> show idx) idx)
        identity
    _ ->
      unsafeCrashWith "binderToPattern - invalid meta"
  where
  primitivePattern :: PatternCase -> Pattern
  primitivePattern patternCase = Pattern { vars: Set.empty, patternCase, subterms: [] }

  ctorPattern
    :: forall a
     . PatternCase
    -> Array a
    -> (Int -> a -> BackendAccessor)
    -> (a -> Binder Ann)
    -> Pattern
  ctorPattern patternCase args buildAccessor toBinder =
    Pattern
      { vars: Set.empty
      , patternCase
      , subterms: Array.mapWithIndex (\idx nextArg -> { accessor: buildAccessor idx nextArg, pattern: binderToPattern (toBinder nextArg) }) args
      }

patternVars :: forall r. { pattern :: Pattern | r } -> Array Ident
patternVars { pattern: Pattern { vars, subterms } } =
  Set.toUnfoldable vars <> foldMap patternVars subterms

toCaseRowVars :: TopPattern -> SemigroupMap Ident (First Level)
toCaseRowVars { column, pattern: Pattern p } = foldMap (SemigroupMap <<< flip Map.singleton (First column)) p.vars

-- `patternCase` has a naming clash with record puns
patternPatCase :: forall r. { pattern :: Pattern | r } -> PatternCase
patternPatCase { pattern: Pattern r } = r.patternCase

patternSubterms :: forall r. { pattern :: Pattern | r } -> Array SubPattern
patternSubterms { pattern: Pattern r } = r.subterms

buildCaseTreeFromRows :: Ctx -> ConvertEnv -> Int -> Map Ident Level -> Array CaseRow -> BackendExpr
buildCaseTreeFromRows ctx env curLvl toLvl denormalizedRows = case NonEmptyArray.fromArray $ normalizeCaseRows denormalizedRows of
  Nothing ->
    build ctx (Fail "Failed pattern match")
  Just rows ->
    let
      { head: row0, tail } = NonEmptyArray.uncons rows
      row0NonPatWildPatterns =
        NonEmptyArray.fromArray
          $ foldlWithIndex (\idx acc p -> if patternPatCase p /= PatWild then Array.snoc acc (Tuple idx p) else acc) []
          $ row0.patterns
    in
      case row0NonPatWildPatterns of
        Nothing ->
          buildCaseLeaf ctx env curLvl toLvl row0 tail
        Just neaRow0Patterns ->
          buildCasePattern ctx env curLvl toLvl (chooseNextPattern neaRow0Patterns tail) (NonEmptyArray.toArray rows)

normalizeCaseRows :: Array CaseRow -> Array CaseRow
normalizeCaseRows = normalizeProps =<< columnProps
  where
  columnProps :: Array CaseRow -> Array (Set String)
  columnProps caseRows = go 0 []
    where
    go :: Int -> Array (Set String) -> Array (Set String)
    go columnIdx columnsAcc =
      case nextColumnFields of
        Nothing -> columnsAcc
        Just a -> go (columnIdx + 1) (Array.snoc columnsAcc a)
      where
      nextColumnFields = caseRows # flip foldl Nothing \acc next -> do
        pat <- Array.index next.patterns columnIdx
        pure case patternPatCase pat of
          PatRecord fields -> do
            let keys = Set.fromFoldable fields
            maybe keys (append keys) acc
          _ ->
            fromMaybe Set.empty acc

  normalizeProps :: Array (Set String) -> Array CaseRow -> Array CaseRow
  normalizeProps allFieldNames = map \nextRow ->
    nextRow { patterns = Array.zipWith addBinders allFieldNames nextRow.patterns }
    where
    addBinders allFieldsSet pat = case patternPatCase pat of
      PatRecord fields -> do
        let
          currentFieldsWithSubterms = Array.zip fields $ patternSubterms pat
          allFieldsWithWildSubterms = (Set.toUnfoldable allFieldsSet) <#> \fieldName ->
            Tuple fieldName $ { accessor: GetProp fieldName, pattern: Pattern { vars: Set.empty, patternCase: PatWild, subterms: [] } }
          Tuple allFields allSubterms =
            Array.unzip
              $ map NonEmptyArray.head
              $ Array.groupAllBy (comparing fst)
              $ currentFieldsWithSubterms <> allFieldsWithWildSubterms
        pat { pattern = over Pattern (_ { patternCase = PatRecord allFields, subterms = allSubterms }) pat.pattern }
      _ -> pat

buildCaseLeaf :: Ctx -> ConvertEnv -> Int -> Map Ident Level -> CaseRow -> Array CaseRow -> BackendExpr
buildCaseLeaf ctx env curLvl toLvl row0 tailRows =
  let
    orderedArgs =
      Map.toUnfoldable
        $ (coerce :: forall k v. SemigroupMap k (First v) -> Map k v)
        $ row0.vars <> foldMap toCaseRowVars row0.patterns
    callFn fn args =
      build ctx (UncurriedApp (build ctx (Local Nothing fn)) (map (\(Tuple i l) -> build ctx (Local (Just i) l)) args))
  in
    case row0.guardFn of
      UnconditionalFn fn ->
        callFn fn orderedArgs
      GuardedFn gs ->
        let
          nArgs = Array.length orderedArgs
          bindArgs i cLvl tLvl args
            | i >= nArgs =
                let
                  pairs = map (\(Tuple pred bodyFn) -> Pair (toBackendExpr ctx env cLvl tLvl pred) (callFn bodyFn args)) gs
                  fallback = buildCaseTreeFromRows ctx env cLvl tLvl tailRows
                in
                  build ctx (Branch pairs fallback)
            | otherwise = case Array.index orderedArgs i of
                Nothing -> bindArgs nArgs cLvl tLvl args
                Just (Tuple id l) ->
                  let tmp = Level cLvl
                  in build ctx (Let (Just id) tmp (build ctx (Local Nothing l)) (bindArgs (i + 1) (cLvl + 1) (introOne id tmp tLvl) (Array.snoc args (Tuple id tmp))))
        in
          bindArgs 0 curLvl toLvl []

chooseNextPattern :: forall r. NonEmptyArray (Tuple Int TopPattern) -> Array { patterns :: Array TopPattern | r } -> TopPattern
chooseNextPattern row0Patterns tailRows =
  case expandIfPossible of
    Just a -> a
    Nothing -> do
      let
        matchingPatternGroups :: NonEmptyArray { pattern :: TopPattern, pScore :: Int, bScore :: Int, aScore :: Int }
        matchingPatternGroups = row0Patterns <#> \(Tuple colIdx pat) -> do
          let
            matchingCols :: { tailRowIndices :: Array Int, ctors :: Set PatternCase, aScore :: Additive Int }
            matchingCols = tailRows # foldMapWithIndex \rowIdx row ->
              case Array.index row.patterns colIdx of
                Nothing ->
                  unsafeCrashWith "Impossible: rows' column lengths differ in pattern match"
                Just tailRowPat ->
                  { tailRowIndices: Monoid.guard (on eq patternPatCase pat tailRowPat) [ rowIdx + 1 ]
                  , ctors: Monoid.guard (patternPatCase tailRowPat /= PatWild) $ Set.singleton $ patternPatCase tailRowPat
                  , aScore: Additive $ negate $ Array.length $ Array.filter (notEq PatWild <<< patternPatCase) $ patternSubterms tailRowPat
                  }
          { pattern: pat
          , pScore: foldl (\l r -> if l + 1 == r then r else l) 0 matchingCols.tailRowIndices
          , bScore: negate $ Set.size $ Set.insert (patternPatCase pat) matchingCols.ctors
          , aScore: unwrap matchingCols.aScore
          }
        heuristic =
          maximumByAll (comparing _.pScore)
            >=> maximumByAll (comparing _.bScore)
            >=> maximumByAll (comparing _.aScore)
              >>> map (_.pattern <<< NonEmptyArray.head)
      case heuristic matchingPatternGroups of
        Just a -> a
        Nothing -> snd $ NonEmptyArray.head row0Patterns
  where
  maximumByAll :: forall f a. Foldable f => (a -> a -> Ordering) -> f a -> Maybe (NonEmptyArray a)
  maximumByAll f = foldl keepAllMax Nothing
    where
    keepAllMax acc next =
      case acc of
        Nothing -> Just $ NonEmptyArray.singleton next
        Just a -> case f (NonEmptyArray.head a) next of
          GT -> acc
          EQ -> Just $ NonEmptyArray.snoc a next
          LT -> Just $ NonEmptyArray.singleton next

  expandIfPossible :: Maybe TopPattern
  expandIfPossible = row0Patterns # NonEmptyArray.findMap \(Tuple _ next) -> case patternPatCase next of
    PatRecord _ -> Just next
    PatProduct _ _ -> Just next
    _ -> Nothing

buildCasePattern :: Ctx -> ConvertEnv -> Int -> Map Ident Level -> TopPattern -> Array CaseRow -> BackendExpr
buildCasePattern ctx env curLvl toLvl chosenColumn rows = case patternPatCase chosenColumn of
  PatWild ->
    unsafeCrashWith "Impossible: chosen column cannot be wild pattern"
  PatRecord _ ->
    expandSubterms unit
  PatProduct _ _ ->
    expandSubterms unit
  PatSum _ a ->
    buildCaseBranch (\lhs -> PrimOp (Op1 (OpIsTag a) lhs))
  PatArray a ->
    buildCaseBranch (\lhs -> PrimOp (Op2 (OpIntOrd OpEq) (build ctx (PrimOp (Op1 OpArrayLength lhs))) (build ctx (Lit (LitInt a)))))
  PatInt a ->
    buildCaseBranch (\lhs -> PrimOp (Op2 (OpIntOrd OpEq) lhs (build ctx (Lit (LitInt a)))))
  PatNumber a ->
    buildCaseBranch (\lhs -> PrimOp (Op2 (OpNumberOrd OpEq) lhs (build ctx (Lit (LitNumber a)))))
  PatString a ->
    buildCaseBranch (\lhs -> PrimOp (Op2 (OpStringOrd OpEq) lhs (build ctx (Lit (LitString a)))))
  PatChar a ->
    buildCaseBranch (\lhs -> PrimOp (Op2 (OpCharOrd OpEq) lhs (build ctx (Lit (LitChar a)))))
  PatBoolean a ->
    buildCaseBranch (\lhs -> PrimOp (Op2 (OpBooleanOrd OpEq) lhs (build ctx (Lit (LitBoolean a)))))
  where
  subterms = patternSubterms chosenColumn
  nSub = Array.length subterms

  bindSubterms :: Array DecomposedCaseRow -> Int -> Int -> Array Level -> BackendExpr
  bindSubterms rowsWithMatch i cLvl idents
    | i >= nSub = buildCaseTreeFromRows ctx env cLvl toLvl (rebuildCaseRow idents rowsWithMatch)
    | otherwise = case Array.index subterms i of
        Nothing -> buildCaseTreeFromRows ctx env cLvl toLvl (rebuildCaseRow idents rowsWithMatch)
        Just { accessor } ->
          let
            tmp = Level cLvl
            accExpr = build ctx (Accessor (build ctx (Local Nothing chosenColumn.column)) accessor)
          in
            build ctx (Let Nothing tmp accExpr (bindSubterms rowsWithMatch (i + 1) (cLvl + 1) (Array.snoc idents tmp)))

  expandSubterms :: Unit -> BackendExpr
  expandSubterms _ =
    let { rowsWithMatch } = decompose chosenColumn rows
    in bindSubterms rowsWithMatch 0 curLvl []

  buildCaseBranch :: (BackendExpr -> BackendSyntax BackendExpr) -> BackendExpr
  buildCaseBranch guardExpr =
    let
      { rowsWithMatch, rowsNoMatch } = decompose chosenColumn rows
      exprOnPatternMiss = buildCaseTreeFromRows ctx env curLvl toLvl rowsNoMatch
      exprOnPatternMatch = bindSubterms rowsWithMatch 0 curLvl []
      cond = build ctx (guardExpr (build ctx (Local Nothing chosenColumn.column)))
    in
      build ctx (Branch (NonEmptyArray.singleton (Pair cond exprOnPatternMatch)) exprOnPatternMiss)

  rebuildCaseRow :: Array Level -> Array DecomposedCaseRow -> Array CaseRow
  rebuildCaseRow idents = map \row@{ guardFn, nonMatchesBefore, match, nonMatchesAfter } ->
    let
      subtermPatterns = case patternPatCase match of
        PatWild -> map (\column -> { column, pattern: Pattern { vars: Set.empty, patternCase: PatWild, subterms: [] } }) idents
        _ -> Array.zipWith (\column { pattern } -> { column, pattern }) idents (patternSubterms match)
    in
      { guardFn
      , vars: row.vars <> toCaseRowVars match
      , patterns: nonMatchesBefore <> subtermPatterns <> nonMatchesAfter
      }

-- | A variant of CaseRow where the `patterns` array
-- | has been decomposed into three parts:
-- |  `nonMatchesBefore <> (Array.cons pattern nonMatchesAfter) == patterns`
-- | The `pattern` will be replaced with its subterm patterns (if any)
-- | before we can recurse.
type DecomposedCaseRow =
  { guardFn :: CaseRowGuardedExpr
  , vars :: SemigroupMap Ident (First Level)
  , nonMatchesBefore :: Array TopPattern
  , match :: TopPattern
  , nonMatchesAfter :: Array TopPattern
  }

decompose :: TopPattern -> Array CaseRow -> { rowsWithMatch :: Array DecomposedCaseRow, rowsNoMatch :: Array CaseRow }
decompose chosenColumn rows = go 0 [] []
  where
  nRows = Array.length rows
  chosenCol = chosenColumn.column
  chosenCase = patternPatCase chosenColumn

  findMatchIdx :: Array TopPattern -> Int -> Int
  findMatchIdx pats i = case Array.index pats i of
    Nothing -> -1
    Just p ->
      if p.column == chosenCol && (patternPatCase p == PatWild || chosenCase == patternPatCase p) then i
      else findMatchIdx pats (i + 1)

  go i withMatch noMatch
    | i >= nRows = { rowsWithMatch: withMatch, rowsNoMatch: noMatch }
    | otherwise = case Array.index rows i of
        Nothing -> { rowsWithMatch: withMatch, rowsNoMatch: noMatch }
        Just row ->
          let
            pats = row.patterns
            idx = findMatchIdx pats 0
          in
            if idx < 0 then
              go (i + 1) withMatch (Array.snoc noMatch row)
            else case Array.index pats idx of
              Nothing -> go (i + 1) withMatch (Array.snoc noMatch row)
              Just match ->
                let
                  decomposed =
                    { guardFn: row.guardFn
                    , vars: row.vars
                    , nonMatchesBefore: Array.slice 0 idx pats
                    , match
                    , nonMatchesAfter: Array.slice (idx + 1) (Array.length pats) pats
                    }
                  noMatch' = if patternPatCase match == PatWild then Array.snoc noMatch row else noMatch
                in
                  go (i + 1) (Array.snoc withMatch decomposed) noMatch'

makeUncurriedAbsDirect
  :: Ctx
  -> ConvertEnv
  -> Int
  -> Map Ident Level
  -> Array Ident
  -> Expr Ann
  -> BackendExpr
makeUncurriedAbsDirect ctx env cLvl0 tLvl0 args body = go 0 cLvl0 tLvl0 []
  where
  n = Array.length args
  go i cLvl tLvl tmps
    | i >= n = build ctx (UncurriedAbs tmps (toBackendExpr ctx env cLvl tLvl body))
    | otherwise = case Array.index args i of
        Nothing -> build ctx (UncurriedAbs tmps (toBackendExpr ctx env cLvl tLvl body))
        Just ident ->
          let lvl = Level cLvl
          in go (i + 1) (cLvl + 1) (introOne ident lvl tLvl) (Array.snoc tmps (Tuple (Just ident) lvl))

inferExprType :: Expr Ann -> Maybe ExprType
inferExprType (ExprApp _ fn _) = case exprAnn fn of
  Ann { type: Just ty } -> getReturnType ty
  _ -> case inferExprType fn of
    Just ty -> getReturnType ty
    Nothing -> Nothing
inferExprType _ = Nothing

getReturnType :: ExprType -> Maybe ExprType
getReturnType (ForAll vars t) = do
  res <- getReturnType t
  if Set.isEmpty (Set.intersection (Set.fromFoldable vars) (TypeSubstitution.typeVariables res)) then Just res
  else Nothing
getReturnType (ConstrainedType _ t) = getReturnType t
getReturnType (Func args ret) = case Array.uncons args of
  Just { tail } | Array.length tail > 0 -> Just (Func tail ret)
  _ -> Just ret
getReturnType _ = Nothing

-- | Compiler-generated class member accessors annotate their bodies with the
-- | class declaration's type variable names, while the member binding quantifies
-- | its own scoped variables (e.g. `a$scope0`). The declared constraint pairs
-- | the two sets, so the implementation can be instantiated as a whole later on.
-- | Bindings that are not declared class members stay untouched.
alignClassMemberAnnotations :: Array ClassDecl -> Array (Bind Ann) -> Array (Bind Ann)
alignClassMemberAnnotations classDecls = map goBind
  where
  goBind = case _ of
    NonRec binding -> NonRec (goBinding binding)
    Rec bindings -> Rec (map goBinding bindings)

  goBinding binding@(Binding (Ann ann) ident expr) = case ann.type >>= memberSubstitution classDecls ident of
    Just substitution -> Binding (Ann ann) ident (map (rewriteAnnotation substitution) expr)
    Nothing -> binding

  rewriteAnnotation substitution (Ann ann) = Ann (ann { type = map (substituteExprType substitution) ann.type })

-- | Only the member binding's own quantified variables are valid targets for a
-- | class variable. Any other argument shape keeps the original annotation.
memberSubstitution :: Array ClassDecl -> Ident -> ExprType -> Maybe (Map String ExprType)
memberSubstitution classDecls (Ident member) ty = do
  Tuple decl args <- Array.findMap classOf (constraintsOf ty)
  let substitution = Map.fromFoldable (Array.mapMaybe scopePair (Array.zip decl.vars args))
  guard (not (Map.isEmpty substitution))
  pure substitution
  where
  classOf (Tuple path args) = do
    decl <- Array.find (\d -> Array.last path == Just d.name) classDecls
    guard (Array.any (\(Tuple name _) -> name == member) decl.methods)
    pure (Tuple decl args)

  scopePair (Tuple classVar arg) = case arg of
    TypeVar scoped | scoped /= classVar -> Just (Tuple classVar (TypeVar scoped))
    _ -> Nothing

  constraintsOf = case _ of
    ForAll _ body -> constraintsOf body
    ConstrainedType constraints body -> constraints <> constraintsOf body
    _ -> []
