module PureScript.Backend.Optimizer.Analysis
  ( BackendAnalysis(..)
  , Capture(..)
  , Complexity(..)
  , ResultTerm(..)
  , Usage(..)
  , class HasAnalysis
  , analysisOf
  , analyze
  , analyzeEffectBlock
  , bound
  , bump
  , capture
  , complex
  , resultOf
  , updated
  , withArgs
  , withResult
  , withRewrite
  ) where

import Prelude

import Data.Array as Array
import Data.Array.NonEmpty as NonEmptyArray
import Data.Foldable (foldl, foldr)
import Data.Generic.Rep (class Generic)
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..))
import Data.Newtype (class Newtype, over)
import Data.Set (Set)
import Data.Set as Set
import Data.String.CodeUnits as SCU
import Data.Tuple (Tuple(..))
import PureScript.Backend.Optimizer.CoreFn (Ident, Literal(..), Prop(..), Qualified)
import PureScript.Backend.Optimizer.NativeMaps (intCompare, unionWithIntImpl)
import PureScript.Backend.Optimizer.Syntax
  ( class HasSyntax
  , BackendAccessor(..)
  , BackendEffect(..)
  , BackendOperator(..)
  , BackendOperator1(..)
  , BackendSyntax(..)
  , Level
  , Pair(..)
  , syntaxOf
  )

data Capture = CaptureNone | CaptureBranch | CaptureClosure

derive instance Eq Capture
derive instance Ord Capture

maxCapture :: Capture -> Capture -> Capture
maxCapture CaptureClosure _ = CaptureClosure
maxCapture _ CaptureClosure = CaptureClosure
maxCapture CaptureBranch _ = CaptureBranch
maxCapture _ CaptureBranch = CaptureBranch
maxCapture CaptureNone CaptureNone = CaptureNone

instance Semigroup Capture where
  append = maxCapture

instance Monoid Capture where
  mempty = CaptureNone

newtype Usage = Usage
  { total :: Int
  , captured :: Capture
  , arities :: Set Int
  , call :: Int
  , access :: Int
  , case :: Int
  , update :: Int
  }

derive instance Newtype Usage _

appendUsage :: Usage -> Usage -> Usage
appendUsage (Usage a) (Usage b) = Usage
  { total: a.total + b.total
  , captured: maxCapture a.captured b.captured
  , arities:
      if Set.isEmpty a.arities then b.arities
      else if Set.isEmpty b.arities then a.arities
      else Set.union a.arities b.arities
  , call: a.call + b.call
  , access: a.access + b.access
  , case: a.case + b.case
  , update: a.update + b.update
  }

emptyUsage :: Usage
emptyUsage = Usage
  { total: 0
  , captured: CaptureNone
  , arities: Set.empty
  , call: 0
  , access: 0
  , case: 0
  , update: 0
  }

unitUsage :: Usage
unitUsage = Usage
  { total: 1
  , captured: CaptureNone
  , arities: Set.empty
  , call: 0
  , access: 0
  , case: 0
  , update: 0
  }

instance Semigroup Usage where
  append = appendUsage

instance Monoid Usage where
  mempty = emptyUsage

data Complexity = Trivial | Deref | KnownSize | NonTrivial

derive instance Eq Complexity
derive instance Ord Complexity

maxComplexity :: Complexity -> Complexity -> Complexity
maxComplexity NonTrivial _ = NonTrivial
maxComplexity _ NonTrivial = NonTrivial
maxComplexity KnownSize _ = KnownSize
maxComplexity _ KnownSize = KnownSize
maxComplexity Deref _ = Deref
maxComplexity _ Deref = Deref
maxComplexity Trivial Trivial = Trivial

instance Semigroup Complexity where
  append = maxComplexity

instance Monoid Complexity where
  mempty = Trivial

data ResultTerm = KnownNeutral | Unknown

derive instance Eq ResultTerm

appendResult :: ResultTerm -> ResultTerm -> ResultTerm
appendResult Unknown _ = Unknown
appendResult _ Unknown = Unknown
appendResult KnownNeutral KnownNeutral = KnownNeutral

instance Semigroup ResultTerm where
  append = appendResult

instance Monoid ResultTerm where
  mempty = KnownNeutral

newtype BackendAnalysis = BackendAnalysis
  { usages :: Map Level Usage
  , size :: Int
  , complexity :: Complexity
  , args :: Array Usage
  , rewrite :: Boolean
  , deps :: Set (Qualified Ident)
  , result :: ResultTerm
  , externs :: Boolean
  }

derive instance Newtype BackendAnalysis _

derive instance Generic Capture _
derive instance Generic Usage _
derive instance Generic Complexity _
derive instance Generic ResultTerm _
derive instance Generic BackendAnalysis _

emptyAnalysis :: BackendAnalysis
emptyAnalysis = BackendAnalysis
  { usages: Map.empty
  , size: 0
  , complexity: Trivial
  , args: []
  , rewrite: false
  , deps: Set.empty
  , result: KnownNeutral
  , externs: false
  }

-- Pre-allocated leaf analyses (zero heap allocation for common AST leaves).
litTrivialAnalysis :: BackendAnalysis
litTrivialAnalysis = BackendAnalysis
  { usages: Map.empty
  , size: 1
  , complexity: Trivial
  , args: []
  , rewrite: false
  , deps: Set.empty
  , result: KnownNeutral
  , externs: false
  }

litKnownSizeAnalysis :: BackendAnalysis
litKnownSizeAnalysis = BackendAnalysis
  { usages: Map.empty
  , size: 1
  , complexity: KnownSize
  , args: []
  , rewrite: false
  , deps: Set.empty
  , result: KnownNeutral
  , externs: false
  }

nonTrivialLeafAnalysis :: BackendAnalysis
nonTrivialLeafAnalysis = BackendAnalysis
  { usages: Map.empty
  , size: 1
  , complexity: NonTrivial
  , args: []
  , rewrite: false
  , deps: Set.empty
  , result: KnownNeutral
  , externs: false
  }

appendAnalysis :: BackendAnalysis -> BackendAnalysis -> BackendAnalysis
appendAnalysis (BackendAnalysis a) (BackendAnalysis b) = BackendAnalysis
  { usages:
      if Map.isEmpty a.usages then b.usages
      else if Map.isEmpty b.usages then a.usages
      else unionWithIntImpl intCompare appendUsage a.usages b.usages
  , size: a.size + b.size
  , complexity: maxComplexity a.complexity b.complexity
  , args: []
  , rewrite: a.rewrite || b.rewrite
  , deps:
      if Set.isEmpty a.deps then b.deps
      else if Set.isEmpty b.deps then a.deps
      else Set.union a.deps b.deps
  , result: appendResult a.result b.result
  , externs: a.externs || b.externs
  }

instance Semigroup BackendAnalysis where
  append = appendAnalysis

instance Monoid BackendAnalysis where
  mempty = emptyAnalysis

bound :: Level -> BackendAnalysis -> BackendAnalysis
bound level ba@(BackendAnalysis s) =
  if Map.isEmpty s.usages then ba
  else BackendAnalysis s { usages = Map.delete level s.usages }

withArgs :: Array Usage -> BackendAnalysis -> BackendAnalysis
withArgs args (BackendAnalysis s) = BackendAnalysis s { args = args }

withRewrite :: BackendAnalysis -> BackendAnalysis
withRewrite (BackendAnalysis s) = BackendAnalysis s { rewrite = true }

accessedMap :: Level -> Map Level Usage -> Map Level Usage
accessedMap level usages =
  if Map.isEmpty usages then usages
  else Map.update (\(Usage us) -> Just (Usage us { access = us.access + 1 })) level usages

casedMap :: Level -> Map Level Usage -> Map Level Usage
casedMap level usages =
  if Map.isEmpty usages then usages
  else Map.update (\(Usage us) -> Just (Usage us { case = us.case + 1 })) level usages

updated :: Level -> BackendAnalysis -> BackendAnalysis
updated level ba@(BackendAnalysis s) =
  if Map.isEmpty s.usages then ba
  else BackendAnalysis s
    { usages = Map.update (\(Usage us) -> Just (Usage us { update = us.update + 1 })) level s.usages
    }

updatedMap :: Level -> Map Level Usage -> Map Level Usage
updatedMap level usages =
  if Map.isEmpty usages then usages
  else Map.update (\(Usage us) -> Just (Usage us { update = us.update + 1 })) level usages

bump :: BackendAnalysis -> BackendAnalysis
bump (BackendAnalysis s) = BackendAnalysis s { size = s.size + 1 }

complex :: Complexity -> BackendAnalysis -> BackendAnalysis
complex complexity (BackendAnalysis s) = BackendAnalysis s { complexity = maxComplexity s.complexity complexity }

captureMap :: Capture -> Map Level Usage -> Map Level Usage
captureMap cap usages =
  if Map.isEmpty usages then usages
  else over Usage (\u -> u { captured = maxCapture u.captured cap }) <$> usages

capture :: Capture -> BackendAnalysis -> BackendAnalysis
capture cap ba@(BackendAnalysis s) =
  if Map.isEmpty s.usages then ba
  else BackendAnalysis s { usages = captureMap cap s.usages }

callArityMap :: Level -> Int -> Map Level Usage -> Map Level Usage
callArityMap lvl arity usages =
  if Map.isEmpty usages then usages
  else Map.update
    (\(Usage us) -> Just (Usage us { arities = Set.insert arity us.arities, call = us.call + 1 }))
    lvl
    usages

withResult :: ResultTerm -> BackendAnalysis -> BackendAnalysis
withResult r (BackendAnalysis s) = BackendAnalysis s { result = r }

class HasAnalysis a where
  analysisOf :: a -> BackendAnalysis

resultOf :: forall a. HasAnalysis a => a -> ResultTerm
resultOf a =
  let
    BackendAnalysis s = analysisOf a
  in
    s.result

mergeArrayAnalysis :: forall a. HasAnalysis a => Array a -> BackendAnalysis
mergeArrayAnalysis xs = case Array.uncons xs of
  Nothing -> emptyAnalysis
  Just { head, tail } -> foldl (\acc x -> appendAnalysis acc (analysisOf x)) (analysisOf head) tail

mergeNeaAnalysis :: forall a. HasAnalysis a => NonEmptyArray.NonEmptyArray a -> BackendAnalysis
mergeNeaAnalysis xs =
  foldl (\acc x -> appendAnalysis acc (analysisOf x)) (analysisOf (NonEmptyArray.head xs))
    (NonEmptyArray.tail xs)

mergePropsAnalysis :: forall a. HasAnalysis a => Array (Prop a) -> BackendAnalysis
mergePropsAnalysis ps = case Array.uncons ps of
  Nothing -> emptyAnalysis
  Just { head: Prop _ v0, tail } ->
    foldl (\acc (Prop _ v) -> appendAnalysis acc (analysisOf v)) (analysisOf v0) tail

mergeTupleArrAnalysis :: forall k a. HasAnalysis a => Array (Tuple k a) -> BackendAnalysis
mergeTupleArrAnalysis fs = case Array.uncons fs of
  Nothing -> emptyAnalysis
  Just { head: Tuple _ v0, tail } ->
    foldl (\acc (Tuple _ v) -> appendAnalysis acc (analysisOf v)) (analysisOf v0) tail

mergeTupleNeaAnalysis
  :: forall k a. HasAnalysis a => NonEmptyArray.NonEmptyArray (Tuple k a) -> BackendAnalysis
mergeTupleNeaAnalysis fs =
  let
    Tuple _ v0 = NonEmptyArray.head fs
  in
    foldl (\acc (Tuple _ v) -> appendAnalysis acc (analysisOf v)) (analysisOf v0)
      (NonEmptyArray.tail fs)

mergePairsAnalysis :: forall a. HasAnalysis a => Array (Pair a) -> BackendAnalysis
mergePairsAnalysis ps = case Array.uncons ps of
  Nothing -> emptyAnalysis
  Just { head: Pair c0 b0, tail } ->
    foldl
      (\acc (Pair c b) -> appendAnalysis (appendAnalysis acc (analysisOf c)) (analysisOf b))
      (appendAnalysis (analysisOf c0) (analysisOf b0))
      tail

-- Direct single-allocation helpers for common AST shapes.
analyzeLet :: forall a. HasAnalysis a => Level -> a -> a -> BackendAnalysis
analyzeLet lvl a b =
  let
    BackendAnalysis sa = analysisOf a
    BackendAnalysis sb = analysisOf b
    usagesB = if Map.isEmpty sb.usages then sb.usages else Map.delete lvl sb.usages
  in
    BackendAnalysis
      { usages:
          if Map.isEmpty sa.usages then usagesB
          else if Map.isEmpty usagesB then sa.usages
          else unionWithIntImpl intCompare appendUsage sa.usages usagesB
      , size: sa.size + sb.size + 1
      , complexity: NonTrivial
      , args: []
      , rewrite: sa.rewrite || sb.rewrite
      , deps:
          if Set.isEmpty sa.deps then sb.deps
          else if Set.isEmpty sb.deps then sa.deps
          else Set.union sa.deps sb.deps
      , result: sb.result
      , externs: sa.externs || sb.externs
      }

analyzeLetRec
  :: forall k a
   . HasAnalysis a
  => Level
  -> NonEmptyArray.NonEmptyArray (Tuple k a)
  -> a
  -> BackendAnalysis
analyzeLetRec lvl as b =
  let
    BackendAnalysis sAll = appendAnalysis (mergeTupleNeaAnalysis as) (analysisOf b)
    BackendAnalysis sb = analysisOf b
  in
    BackendAnalysis
      { usages: if Map.isEmpty sAll.usages then sAll.usages else Map.delete lvl sAll.usages
      , size: sAll.size + 1
      , complexity: NonTrivial
      , args: []
      , rewrite: sAll.rewrite
      , deps: sAll.deps
      , result: sb.result
      , externs: sAll.externs
      }

analyzeAbsBinders :: forall k a. HasAnalysis a => Array (Tuple k Level) -> a -> BackendAnalysis
analyzeAbsBinders binders body =
  let
    BackendAnalysis sb = analysisOf body
    step (Tuple _ lvl) (Tuple us argAcc) =
      if Map.isEmpty us then Tuple us (Array.cons emptyUsage argAcc)
      else case Map.pop lvl us of
        Nothing -> Tuple us (Array.cons emptyUsage argAcc)
        Just (Tuple u us') -> Tuple us' (Array.cons u argAcc)
    Tuple remUsages boundArgs = foldr step (Tuple sb.usages sb.args) binders
  in
    BackendAnalysis
      { usages: captureMap CaptureClosure remUsages
      , size: sb.size + 1
      , complexity: maxComplexity sb.complexity KnownSize
      , args: boundArgs
      , rewrite: sb.rewrite
      , deps: sb.deps
      , result: KnownNeutral
      , externs: sb.externs
      }

analyze :: forall a. HasAnalysis a => HasSyntax a => (Qualified Ident -> Maybe String -> Maybe BackendAnalysis) -> BackendSyntax a -> BackendAnalysis
analyze externAnalysis expr = case expr of
  Var qi ->
    let
      args = case externAnalysis qi Nothing of
        Just (BackendAnalysis s) -> s.args
        Nothing -> []
    in
      BackendAnalysis
        { usages: Map.empty
        , size: 1
        , complexity: Trivial
        , args
        , rewrite: false
        , deps: Set.singleton qi
        , result: KnownNeutral
        , externs: true
        }
  Local _ lvl ->
    BackendAnalysis
      { usages: Map.singleton lvl unitUsage
      , size: 1
      , complexity: Trivial
      , args: []
      , rewrite: false
      , deps: Set.empty
      , result: KnownNeutral
      , externs: false
      }
  Let _ lvl a b ->
    analyzeLet lvl a b
  LetRec lvl as b ->
    analyzeLetRec lvl as b
  EffectBind _ lvl a b ->
    let
      BackendAnalysis sa = analysisOf a
      BackendAnalysis sb = analysisOf b
      usagesB = if Map.isEmpty sb.usages then sb.usages else Map.delete lvl sb.usages
      mergedUsages =
        if Map.isEmpty sa.usages then usagesB
        else if Map.isEmpty usagesB then sa.usages
        else unionWithIntImpl intCompare appendUsage sa.usages usagesB
    in
      BackendAnalysis
        { usages: captureMap CaptureClosure mergedUsages
        , size: sa.size + sb.size + 1
        , complexity: NonTrivial
        , args: []
        , rewrite: sa.rewrite || sb.rewrite
        , deps:
            if Set.isEmpty sa.deps then sb.deps
            else if Set.isEmpty sb.deps then sa.deps
            else Set.union sa.deps sb.deps
        , result: Unknown
        , externs: sa.externs || sb.externs
        }
  EffectPure a ->
    let
      BackendAnalysis sa = analysisOf a
    in
      BackendAnalysis
        { usages: captureMap CaptureClosure sa.usages
        , size: sa.size + 1
        , complexity: sa.complexity
        , args: sa.args
        , rewrite: sa.rewrite
        , deps: sa.deps
        , result: Unknown
        , externs: sa.externs
        }
  EffectDefer a ->
    let
      BackendAnalysis sa = analysisOf a
    in
      BackendAnalysis
        { usages: captureMap CaptureClosure sa.usages
        , size: sa.size + 1
        , complexity: sa.complexity
        , args: sa.args
        , rewrite: sa.rewrite
        , deps: sa.deps
        , result: Unknown
        , externs: sa.externs
        }
  Abs args body ->
    analyzeAbsBinders (NonEmptyArray.toArray args) body
  UncurriedAbs args body ->
    analyzeAbsBinders args body
  UncurriedApp hd tl ->
    let
      BackendAnalysis s =
        if Array.null tl then analysisOf hd
        else appendAnalysis (analysisOf hd) (mergeArrayAnalysis tl)
      usages' = case untypedSyntaxOf hd of
        Just (Local _ lvl) -> callArityMap lvl (Array.length tl) s.usages
        _ -> s.usages
    in
      BackendAnalysis
        { usages: usages'
        , size: s.size + 1
        , complexity: NonTrivial
        , args: []
        , rewrite: s.rewrite
        , deps: s.deps
        , result: Unknown
        , externs: s.externs
        }
  UncurriedEffectAbs args body ->
    analyzeAbsBinders args body
  UncurriedEffectApp hd tl ->
    let
      BackendAnalysis s =
        if Array.null tl then analysisOf hd
        else appendAnalysis (analysisOf hd) (mergeArrayAnalysis tl)
      capUsages = captureMap CaptureClosure s.usages
      usages' = case untypedSyntaxOf hd of
        Just (Local _ lvl) -> callArityMap lvl (Array.length tl) capUsages
        _ -> capUsages
    in
      BackendAnalysis
        { usages: usages'
        , size: s.size + 1
        , complexity: NonTrivial
        , args: []
        , rewrite: s.rewrite
        , deps: s.deps
        , result: Unknown
        , externs: s.externs
        }
  App hd tl ->
    let
      BackendAnalysis sHd = analysisOf hd
      nArgs = NonEmptyArray.length tl
      remainingArgs = Array.drop nArgs sHd.args
      BackendAnalysis s = appendAnalysis (BackendAnalysis sHd) (mergeNeaAnalysis tl)
      usages' = case untypedSyntaxOf hd of
        Just (Local _ lvl) -> callArityMap lvl nArgs s.usages
        _ -> s.usages
    in
      BackendAnalysis
        { usages: usages'
        , size: s.size + 2
        , complexity: if Array.null remainingArgs then NonTrivial else s.complexity
        , args: remainingArgs
        , rewrite: s.rewrite
        , deps: s.deps
        , result: Unknown
        , externs: s.externs
        }
  TypeApp hd _ ->
    analysisOf hd
  Update hd props ->
    let
      BackendAnalysis s =
        if Array.null props then analysisOf hd
        else appendAnalysis (analysisOf hd) (mergePropsAnalysis props)
      usages' = case untypedSyntaxOf hd of
        Just (Local _ lvl) -> updatedMap lvl s.usages
        _ -> s.usages
    in
      BackendAnalysis
        { usages: usages'
        , size: s.size + 1
        , complexity: NonTrivial
        , args: []
        , rewrite: s.rewrite
        , deps: s.deps
        , result: Unknown
        , externs: s.externs
        }
  CtorSaturated qi _ _ _ cs ->
    if Array.null cs then
      BackendAnalysis
        { usages: Map.empty
        , size: 1
        , complexity: Trivial
        , args: []
        , rewrite: false
        , deps: Set.singleton qi
        , result: KnownNeutral
        , externs: false
        }
    else
      let
        BackendAnalysis s = mergeTupleArrAnalysis cs
      in
        BackendAnalysis
          { usages: s.usages
          , size: s.size + 1
          , complexity: s.complexity
          , args: []
          , rewrite: s.rewrite
          , deps: Set.insert qi s.deps
          , result: KnownNeutral
          , externs: s.externs
          }
  CtorDef _ _ _ _ ->
    nonTrivialLeafAnalysis
  Branch bs def ->
    let
      Pair a b = NonEmptyArray.head bs
      tailBs = NonEmptyArray.tail bs
      result = foldl (\acc (Pair _ br) -> appendResult acc (resultOf br)) (resultOf b) tailBs
      branchesTail =
        if Array.null tailBs then appendAnalysis (analysisOf b) (analysisOf def)
        else appendAnalysis (appendAnalysis (analysisOf b) (mergePairsAnalysis tailBs)) (analysisOf def)
      BackendAnalysis sHead = analysisOf a
      BackendAnalysis sCap = branchesTail
      capUsages = captureMap CaptureBranch sCap.usages
    in
      BackendAnalysis
        { usages:
            if Map.isEmpty sHead.usages then capUsages
            else if Map.isEmpty capUsages then sHead.usages
            else unionWithIntImpl intCompare appendUsage sHead.usages capUsages
        , size: sHead.size + sCap.size
        , complexity: NonTrivial
        , args: []
        , rewrite: sHead.rewrite || sCap.rewrite
        , deps:
            if Set.isEmpty sHead.deps then sCap.deps
            else if Set.isEmpty sCap.deps then sHead.deps
            else Set.union sHead.deps sCap.deps
        , result
        , externs: sHead.externs || sCap.externs
        }
  Fail _ ->
    nonTrivialLeafAnalysis
  PrimOp op ->
    case op of
      Op1 (OpIsTag qi) b ->
        let
          BackendAnalysis sb = analysisOf b
          usages' = case untypedSyntaxOf b of
            Just (Local _ lvl) -> casedMap lvl sb.usages
            _ -> sb.usages
        in
          BackendAnalysis
            { usages: usages'
            , size: sb.size + 1
            , complexity: NonTrivial
            , args: sb.args
            , rewrite: sb.rewrite
            , deps: Set.insert qi sb.deps
            , result: Unknown
            , externs: sb.externs
            }
      Op1 _ a ->
        let
          BackendAnalysis sa = analysisOf a
        in
          BackendAnalysis
            { usages: sa.usages
            , size: sa.size + 1
            , complexity: NonTrivial
            , args: sa.args
            , rewrite: sa.rewrite
            , deps: sa.deps
            , result: Unknown
            , externs: sa.externs
            }
      Op2 _ a b ->
        let
          BackendAnalysis s = appendAnalysis (analysisOf a) (analysisOf b)
        in
          BackendAnalysis
            { usages: s.usages
            , size: s.size + 1
            , complexity: NonTrivial
            , args: []
            , rewrite: s.rewrite
            , deps: s.deps
            , result: Unknown
            , externs: s.externs
            }
  PrimEffect eff ->
    let
      BackendAnalysis s = case eff of
        EffectRefNew a -> analysisOf a
        EffectRefRead a -> analysisOf a
        EffectRefWrite a b -> appendAnalysis (analysisOf a) (analysisOf b)
    in
      BackendAnalysis
        { usages: captureMap CaptureClosure s.usages
        , size: s.size + 1
        , complexity: NonTrivial
        , args: s.args
        , rewrite: s.rewrite
        , deps: s.deps
        , result: Unknown
        , externs: s.externs
        }
  PrimUndefined ->
    litTrivialAnalysis
  Accessor hd acc ->
    let
      BackendAnalysis sh = analysisOf hd
      deps' = case acc of
        GetCtorField qi _ _ _ _ _ -> Set.insert qi sh.deps
        _ -> sh.deps
      Tuple usages' (Tuple comp' args') = case untypedSyntaxOf hd of
        Just (Accessor _ _) ->
          Tuple sh.usages (Tuple sh.complexity sh.args)
        Just (Local _ lvl) ->
          Tuple (accessedMap lvl sh.usages) (Tuple (maxComplexity sh.complexity Deref) sh.args)
        Just (Var qi) -> case acc of
          GetProp prop
            | Just (BackendAnalysis ext) <- externAnalysis qi (Just prop) ->
                Tuple sh.usages (Tuple sh.complexity ext.args)
          _ ->
            Tuple sh.usages (Tuple sh.complexity sh.args)
        _ ->
          Tuple sh.usages (Tuple (maxComplexity sh.complexity Deref) sh.args)
    in
      BackendAnalysis
        { usages: usages'
        , size: sh.size + 1
        , complexity: comp'
        , args: args'
        , rewrite: sh.rewrite
        , deps: deps'
        , result: Unknown
        , externs: sh.externs
        }
  Lit lit ->
    case lit of
      LitArray as ->
        if Array.null as then litTrivialAnalysis
        else
          let
            BackendAnalysis s = mergeArrayAnalysis as
          in
            BackendAnalysis
              { usages: s.usages
              , size: s.size + 1
              , complexity: maxComplexity s.complexity KnownSize
              , args: []
              , rewrite: s.rewrite
              , deps: s.deps
              , result: KnownNeutral
              , externs: s.externs
              }
      LitRecord ps ->
        if Array.null ps then litTrivialAnalysis
        else
          let
            BackendAnalysis s = mergePropsAnalysis ps
          in
            BackendAnalysis
              { usages: s.usages
              , size: s.size + 1
              , complexity: maxComplexity s.complexity KnownSize
              , args: []
              , rewrite: s.rewrite
              , deps: s.deps
              , result: KnownNeutral
              , externs: s.externs
              }
      LitString str ->
        if SCU.length str > 128 then litKnownSizeAnalysis
        else litTrivialAnalysis
      _ ->
        litTrivialAnalysis
  Typed _ a ->
    analysisOf a

untypedSyntaxOf :: forall a. HasSyntax a => a -> Maybe (BackendSyntax a)
untypedSyntaxOf x = case syntaxOf x of
  Just (Typed _ inner) -> untypedSyntaxOf inner
  Just (TypeApp inner _) -> untypedSyntaxOf inner
  other -> other

analyzeEffectBlock :: forall a. HasAnalysis a => HasSyntax a => (Qualified Ident -> Maybe String -> Maybe BackendAnalysis) -> BackendSyntax a -> BackendAnalysis
analyzeEffectBlock externAnalysis expr = case expr of
  Let _ lvl a b ->
    analyzeLet lvl a b
  LetRec lvl as b ->
    analyzeLetRec lvl as b
  EffectBind _ lvl a b ->
    let
      BackendAnalysis sa = analysisOf a
      BackendAnalysis sb = analysisOf b
      usagesB = if Map.isEmpty sb.usages then sb.usages else Map.delete lvl sb.usages
    in
      BackendAnalysis
        { usages:
            if Map.isEmpty sa.usages then usagesB
            else if Map.isEmpty usagesB then sa.usages
            else unionWithIntImpl intCompare appendUsage sa.usages usagesB
        , size: sa.size + sb.size + 1
        , complexity: NonTrivial
        , args: []
        , rewrite: sa.rewrite || sb.rewrite
        , deps:
            if Set.isEmpty sa.deps then sb.deps
            else if Set.isEmpty sb.deps then sa.deps
            else Set.union sa.deps sb.deps
        , result: Unknown
        , externs: sa.externs || sb.externs
        }
  EffectPure a ->
    let
      BackendAnalysis sa = analysisOf a
    in
      BackendAnalysis
        { usages: sa.usages
        , size: sa.size + 1
        , complexity: sa.complexity
        , args: sa.args
        , rewrite: sa.rewrite
        , deps: sa.deps
        , result: Unknown
        , externs: sa.externs
        }
  EffectDefer a ->
    let
      BackendAnalysis sa = analysisOf a
    in
      BackendAnalysis
        { usages: sa.usages
        , size: sa.size + 1
        , complexity: sa.complexity
        , args: sa.args
        , rewrite: sa.rewrite
        , deps: sa.deps
        , result: Unknown
        , externs: sa.externs
        }
  UncurriedEffectApp hd tl ->
    let
      BackendAnalysis s =
        if Array.null tl then analysisOf hd
        else appendAnalysis (analysisOf hd) (mergeArrayAnalysis tl)
      usages' = case untypedSyntaxOf hd of
        Just (Local _ lvl) -> callArityMap lvl (Array.length tl) s.usages
        _ -> s.usages
    in
      BackendAnalysis
        { usages: usages'
        , size: s.size + 1
        , complexity: NonTrivial
        , args: []
        , rewrite: s.rewrite
        , deps: s.deps
        , result: Unknown
        , externs: s.externs
        }
  PrimEffect eff ->
    let
      BackendAnalysis s = case eff of
        EffectRefNew a -> analysisOf a
        EffectRefRead a -> analysisOf a
        EffectRefWrite a b -> appendAnalysis (analysisOf a) (analysisOf b)
    in
      BackendAnalysis
        { usages: s.usages
        , size: s.size + 1
        , complexity: NonTrivial
        , args: s.args
        , rewrite: s.rewrite
        , deps: s.deps
        , result: Unknown
        , externs: s.externs
        }
  Typed _ a ->
    analysisOf a
  _ ->
    analyze externAnalysis expr
