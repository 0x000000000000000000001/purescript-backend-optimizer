module PureScript.Backend.Optimizer.TypeSubstitution
  ( TypeInfoMemo
  , noTypeInfo
  , createTypeInfoMemo
  , substitute
  , substituteWith
  , substituteMaybe
  , substituteMaybeWith
  , underForAll
  , underForAllWith
  , underForAllAvoid
  , underForAllAvoidLazy
  , underForAllAvoidLazyWith
  , typeVariables
  , hasFreeTypeVars
  , hasFreeTypeVarsWith
  ) where

import Prelude

import Data.Array as Array
import Data.Foldable (any, foldl)
import Data.FoldableWithIndex (anyWithIndex)
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe)
import Data.Set (Set)
import Data.Set as Set
import Data.Tuple (Tuple(..))
import Effect (Effect)
import Effect.Ref as Ref
import Effect.Unsafe (unsafePerformEffect)
import PureScript.Backend.Optimizer.BoundedMemo (createUnaryMemo)
import PureScript.Backend.Optimizer.CoreFn (ExprType(..))

-- | Per-module memoized normal-form free-variable oracle:
-- | `Just fvs` guarantees the type is already normalized (no unreduced
-- | `TypeApp`, no `Prim.{Array,Function,Record}` ADT wrapper, no nested `Func`
-- | return or nested `Row` tail) and every free `TypeVar` is in `fvs`.
-- | `Nothing` conservatively requests a full structural walk.
type TypeInfoMemo = ExprType -> Maybe (Set String)

createTypeInfoMemo :: Effect TypeInfoMemo
createTypeInfoMemo = do
  -- Tie the recursive knot lazily through a single per-module bounded memo.
  let
    step :: TypeInfoMemo -> ExprType -> Maybe (Set String)
    step rec = case _ of
      Array item -> rec item
      Record row -> rec row
      ADT name _ args ->
        case name, Array.length args of
          "Prim.Array", 1 -> Nothing
          "Prim.Function", 2 -> Nothing
          "Prim.Record", 1 -> Nothing
          _, _ -> combineTypes rec args
      TypeApp _ _ -> Nothing
      Func args result -> case result of
        Func _ _ -> Nothing
        _ -> case combineTypes rec args, rec result of
          Just s1, Just s2 -> Just (unionFast s1 s2)
          _, _ -> Nothing
      Row fields tail -> case tail of
        Just (Row _ _) -> Nothing
        Nothing -> combineRowFields rec fields
        Just t -> case combineRowFields rec fields, rec t of
          Just s1, Just s2 -> Just (unionFast s1 s2)
          _, _ -> Nothing
      ForAll vars body -> case rec body of
        Nothing -> Nothing
        Just fvs ->
          if Set.isEmpty fvs then Just fvs
          else Just (foldl (flip Set.delete) fvs vars)
      TypeLam vars body -> case rec body of
        Nothing -> Nothing
        Just fvs ->
          if Set.isEmpty fvs then Just fvs
          else Just (foldl (flip Set.delete) fvs vars)
      ConstrainedType constraints body ->
        case combineConstraints rec constraints, rec body of
          Just s1, Just s2 -> Just (unionFast s1 s2)
          _, _ -> Nothing
      _ -> Just Set.empty

    unionFast :: Set String -> Set String -> Set String
    unionFast a b
      | Set.isEmpty a = b
      | Set.isEmpty b = a
      | otherwise = Set.union a b

    combineTypes :: TypeInfoMemo -> Array ExprType -> Maybe (Set String)
    combineTypes rec xs = loop 0 Set.empty
      where
      n = Array.length xs
      loop i acc
        | i >= n = Just acc
        | otherwise = case Array.index xs i of
            Nothing -> Just acc
            Just x -> case rec x of
              Nothing -> Nothing
              Just s -> loop (i + 1) (unionFast acc s)

    combineRowFields :: TypeInfoMemo -> Array (Tuple String ExprType) -> Maybe (Set String)
    combineRowFields rec xs = loop 0 Set.empty
      where
      n = Array.length xs
      loop i acc
        | i >= n = Just acc
        | otherwise = case Array.index xs i of
            Nothing -> Just acc
            Just (Tuple _ v) -> case rec v of
              Nothing -> Nothing
              Just s -> loop (i + 1) (unionFast acc s)

    combineConstraints :: TypeInfoMemo -> Array (Tuple (Array String) (Array ExprType)) -> Maybe (Set String)
    combineConstraints rec xs = loop 0 Set.empty
      where
      n = Array.length xs
      loop i acc
        | i >= n = Just acc
        | otherwise = case Array.index xs i of
            Nothing -> Just acc
            Just (Tuple _ args) -> case combineTypes rec args of
              Nothing -> Nothing
              Just s -> loop (i + 1) (unionFast acc s)
  -- Create the bounded memo; leaf types bypass the map entirely.
  memoRef <- Ref.new (\_ -> Nothing :: Maybe (Set String))
  let
    rec :: TypeInfoMemo
    rec ty = queryLeaf (\t -> unsafePerformEffect (Ref.read memoRef) t) ty
  memoBox <- createUnaryMemo 8192 (step rec)
  Ref.write memoBox memoRef
  pure (queryLeaf memoBox)
  where
  queryLeaf :: TypeInfoMemo -> TypeInfoMemo
  queryLeaf memo ty = case ty of
    TypeVar v -> Just (Set.singleton v)
    Int -> Just Set.empty
    Number -> Just Set.empty
    String -> Just Set.empty
    Boolean -> Just Set.empty
    Char -> Just Set.empty
    Unit -> Just Set.empty
    Any -> Just Set.empty
    TypeLevelString _ -> Just Set.empty
    _ -> memo ty

noTypeInfo :: TypeInfoMemo
noTypeInfo _ = Nothing

disjointFromSubst :: Map String ExprType -> Set String -> Boolean
disjointFromSubst subst fvs
  | Set.isEmpty fvs = true
  | Map.size subst <= Set.size fvs =
      not (anyWithIndex (\k _ -> Set.member k fvs) subst)
  | otherwise =
      not (any (\v -> Map.member v subst) fvs)

-- | Simultaneous substitution: inserted types retain their own free variables.
substitute :: Map String ExprType -> ExprType -> ExprType
substitute = substituteWith noTypeInfo

substituteWith :: TypeInfoMemo -> Map String ExprType -> ExprType -> ExprType
substituteWith info substitution
  | Map.isEmpty substitution = identity
  | otherwise = \ty -> fromMaybe ty (substituteMaybeWith info substitution ty)

-- | Single-pass structural-sharing substitution. Returns `Nothing` when no
-- | subterm changed (and no nested row tail needed flattening), avoiding both
-- | double traversal and copying unchanged subtrees.
substituteMaybe :: Map String ExprType -> ExprType -> Maybe ExprType
substituteMaybe = substituteMaybeWith noTypeInfo

substituteMaybeWith :: TypeInfoMemo -> Map String ExprType -> ExprType -> Maybe ExprType
substituteMaybeWith info substitution
  | Map.isEmpty substitution = \_ -> Nothing
  | otherwise = go
      where
      go ty = case ty of
        TypeVar name -> Map.lookup name substitution
        Int -> Nothing
        Number -> Nothing
        String -> Nothing
        Boolean -> Nothing
        Char -> Nothing
        Unit -> Nothing
        Any -> Nothing
        TypeLevelString _ -> Nothing
        _ -> case info ty of
          Just fvs | disjointFromSubst substitution fvs -> Nothing
          _ -> goCompound ty

      goCompound ty = case ty of
        Array item -> map Array (go item)
        ADT name path args ->
          let
            args' = mapTypesChanged go args
            argsVal = fromMaybe args args'
          in
            case normalizeAdt name argsVal of
              Just norm -> Just norm
              Nothing -> map (ADT name path) args'
        TypeApp fn args ->
          let
            fn' = go fn
            args' = mapTypesChanged go args
            fnVal = fromMaybe fn fn'
            argsVal = fromMaybe args args'
          in
            case reduceTypeApp info fnVal argsVal of
              Just reduced -> Just reduced
              Nothing -> case fn', args' of
                Nothing, Nothing -> Nothing
                _, _ -> Just (TypeApp fnVal argsVal)
        Func args result -> case mapTypesChanged go args, go result of
          Nothing, Nothing -> case result of
            Func more ret2 -> Just (Func (args <> more) ret2)
            _ -> Nothing
          args', result' -> Just (mkFunc (fromMaybe args args') (fromMaybe result result'))
        Row fields tail ->
          let
            fields' = mapRowFieldsChanged go fields
          in
            case tail of
              Nothing -> map (\fs -> Row fs Nothing) fields'
              Just tailTy -> case go tailTy of
                Just (Row tailFields tailRest) ->
                  Just (Row (fromMaybe fields fields' <> tailFields) tailRest)
                Just tailTy' ->
                  Just (Row (fromMaybe fields fields') (Just tailTy'))
                Nothing -> case tailTy of
                  Row tailFields tailRest ->
                    Just (Row (fromMaybe fields fields' <> tailFields) tailRest)
                  _ -> map (\fs -> Row fs tail) fields'
        Record row -> map Record (go row)
        ForAll vars body ->
          let
            scoped = foldl (flip Map.delete) substitution vars
          in
            if Map.isEmpty scoped then Nothing
            else if not (anyBoundCapturedWith info vars scoped) then
              map (ForAll vars) (substituteMaybeWith info scoped body)
            else
              let
                res = underForAllWith info substitution vars body
              in
                Just (ForAll res.vars (substituteWith info res.substitution res.body))
        TypeLam vars body ->
          let
            scoped = foldl (flip Map.delete) substitution vars
          in
            if Map.isEmpty scoped then Nothing
            else if not (anyBoundCapturedWith info vars scoped) then
              map (TypeLam vars) (substituteMaybeWith info scoped body)
            else
              let
                res = underForAllWith info substitution vars body
              in
                Just (TypeLam res.vars (substituteWith info res.substitution res.body))
        ConstrainedType constraints body ->
          let
            constraints' = mapConstraintsChanged go constraints
            body' = go body
          in
            case constraints', body' of
              Nothing, Nothing -> Nothing
              _, _ -> Just (ConstrainedType (fromMaybe constraints constraints') (fromMaybe body body'))
        _ -> Nothing

-- | Zero-allocation scans over concrete type arrays that return `Nothing` when
-- | every element is unchanged and perform a single O(n) pass when one changes.
mapTypesChanged :: (ExprType -> Maybe ExprType) -> Array ExprType -> Maybe (Array ExprType)
mapTypesChanged f xs = scan 0
  where
  n = Array.length xs
  scan i
    | i >= n = Nothing
    | otherwise = case Array.index xs i of
        Nothing -> Nothing
        Just x -> case f x of
          Nothing -> scan (i + 1)
          Just x' -> Just $ Array.mapWithIndex
            (\j cur -> if j < i then cur else if j == i then x' else fromMaybe cur (f cur))
            xs

mapRowFieldsChanged
  :: (ExprType -> Maybe ExprType)
  -> Array (Tuple String ExprType)
  -> Maybe (Array (Tuple String ExprType))
mapRowFieldsChanged f xs = scan 0
  where
  n = Array.length xs
  scan i
    | i >= n = Nothing
    | otherwise = case Array.index xs i of
        Nothing -> Nothing
        Just (Tuple k v) -> case f v of
          Nothing -> scan (i + 1)
          Just v' ->
            let
              first = Tuple k v'
            in
              Just $ Array.mapWithIndex
                ( \j cur ->
                    if j < i then cur
                    else if j == i then first
                    else case cur of
                      Tuple k2 v2 -> case f v2 of
                        Nothing -> cur
                        Just v2' -> Tuple k2 v2'
                )
                xs

mapConstraintsChanged
  :: (ExprType -> Maybe ExprType)
  -> Array (Tuple (Array String) (Array ExprType))
  -> Maybe (Array (Tuple (Array String) (Array ExprType)))
mapConstraintsChanged f xs = scan 0
  where
  n = Array.length xs
  scan i
    | i >= n = Nothing
    | otherwise = case Array.index xs i of
        Nothing -> Nothing
        Just (Tuple cls args) -> case mapTypesChanged f args of
          Nothing -> scan (i + 1)
          Just args' ->
            let
              first = Tuple cls args'
            in
              Just $ Array.mapWithIndex
                ( \j cur ->
                    if j < i then cur
                    else if j == i then first
                    else case cur of
                      Tuple cls2 args2 -> case mapTypesChanged f args2 of
                        Nothing -> cur
                        Just args2' -> Tuple cls2 args2'
                )
                xs

mkFunc :: Array ExprType -> ExprType -> ExprType
mkFunc args = case _ of
  Func more ret -> Func (args <> more) ret
  ret -> Func args ret

normalizeAdt :: String -> Array ExprType -> Maybe ExprType
normalizeAdt name args = case name, args of
  "Prim.Array", [ elem ] -> Just (Array elem)
  "Prim.Function", [ a, b ] -> Just (mkFunc [ a ] b)
  "Prim.Record", [ row ] -> Just (Record row)
  _, _ -> Nothing

reduceTypeApp :: TypeInfoMemo -> ExprType -> Array ExprType -> Maybe ExprType
reduceTypeApp info head args = case head of
  TypeLam vars body ->
    let
      nVars = Array.length vars
      nArgs = Array.length args
    in
      if nArgs == 0 then Just (TypeLam vars body)
      else if nVars == 0 then Just (applyTypeApp info body args)
      else if nArgs < nVars then
        let
          bound = Array.take nArgs vars
          remVars = Array.drop nArgs vars
          sub = Map.fromFoldable (Array.zip bound args)
          res = underForAllWith info sub remVars body
        in
          Just (TypeLam res.vars (substituteWith info res.substitution res.body))
      else
        let
          sub = Map.fromFoldable (Array.zip vars (Array.take nVars args))
          remArgs = Array.drop nVars args
          reduced = substituteWith info sub body
        in
          Just (if Array.null remArgs then reduced else applyTypeApp info reduced remArgs)
  ADT "Prim.Array" _ prev ->
    let
      all = prev <> args
    in
      case all of
        [ elem ] -> Just (Array elem)
        _ -> Just (ADT "Prim.Array" [ "Prim", "Array" ] all)
  ADT "Prim.Function" _ prev ->
    let
      all = prev <> args
    in
      case all of
        [ a, b ] -> Just (mkFunc [ a ] b)
        _ -> Just (ADT "Prim.Function" [ "Prim", "Function" ] all)
  ADT "Prim.Record" _ prev ->
    let
      all = prev <> args
    in
      case all of
        [ row ] -> Just (Record row)
        _ -> Just (ADT "Prim.Record" [ "Prim", "Record" ] all)
  ADT name path prev -> Just (ADT name path (prev <> args))
  TypeApp inner prev -> Just (applyTypeApp info inner (prev <> args))
  _ -> Nothing

applyTypeApp :: TypeInfoMemo -> ExprType -> Array ExprType -> ExprType
applyTypeApp info head args
  | Array.null args = head
  | otherwise = fromMaybe (TypeApp head args) (reduceTypeApp info head args)

-- | Check whether any variable in `vars` occurs free in any value of `scoped`
-- | without allocating intermediate `List` or `Set` structures in the common
-- | capture-free case.
anyBoundCapturedWith :: TypeInfoMemo -> Array String -> Map String ExprType -> Boolean
anyBoundCapturedWith info vars scoped
  | Array.null vars || Map.isEmpty scoped = false
  | otherwise = any (hasFreeTypeVarsWith info vars) scoped

-- | Check whether any variable in `targets` occurs free in an `ExprType`,
-- | respecting nested `ForAll` and `TypeLam` binders.
hasFreeTypeVars :: Array String -> ExprType -> Boolean
hasFreeTypeVars = hasFreeTypeVarsWith noTypeInfo

hasFreeTypeVarsWith :: TypeInfoMemo -> Array String -> ExprType -> Boolean
hasFreeTypeVarsWith info targets
  | Array.null targets = const false
  | otherwise = go
      where
      anyType xs = loop 0
        where
        loop i = case Array.index xs i of
          Nothing -> false
          Just x -> go x || loop (i + 1)

      anyRowField fields = loop 0
        where
        loop i = case Array.index fields i of
          Nothing -> false
          Just (Tuple _ v) -> go v || loop (i + 1)

      anyConstraint constraints = loop 0
        where
        loop i = case Array.index constraints i of
          Nothing -> false
          Just (Tuple _ args) -> anyType args || loop (i + 1)

      go = case _ of
        TypeVar name -> Array.elem name targets
        Int -> false
        Number -> false
        String -> false
        Boolean -> false
        Char -> false
        Unit -> false
        Any -> false
        TypeLevelString _ -> false
        ty -> case info ty of
          Just fvs ->
            if Set.isEmpty fvs then false
            else Array.any (\v -> Set.member v fvs) targets
          Nothing -> goCompound ty

      goCompound = case _ of
        Array item -> go item
        ADT _ _ args -> anyType args
        TypeApp fn args -> go fn || anyType args
        Func args result -> anyType args || go result
        Row fields tail ->
          anyRowField fields || case tail of
            Nothing -> false
            Just t -> go t
        Record row -> go row
        ForAll bound body ->
          let
            remaining = Array.filter (\v -> not (Array.elem v bound)) targets
          in
            not (Array.null remaining) &&
              (if Array.length remaining == Array.length targets then go body else hasFreeTypeVarsWith info remaining body)
        TypeLam bound body ->
          let
            remaining = Array.filter (\v -> not (Array.elem v bound)) targets
          in
            not (Array.null remaining) &&
              (if Array.length remaining == Array.length targets then go body else hasFreeTypeVarsWith info remaining body)
        ConstrainedType constraints body ->
          anyConstraint constraints || go body
        _ -> false

-- | Return the scope for both the quantified type and its expression annotations.
-- | The body is unchanged; the effective substitution also performs alpha-renaming.
underForAll
  :: Map String ExprType
  -> Array String
  -> ExprType
  -> { vars :: Array String, body :: ExprType, substitution :: Map String ExprType }
underForAll = underForAllWith noTypeInfo

underForAllWith
  :: TypeInfoMemo
  -> Map String ExprType
  -> Array String
  -> ExprType
  -> { vars :: Array String, body :: ExprType, substitution :: Map String ExprType }
underForAllWith info = underForAllAvoidLazyWith info (\_ -> Set.empty)

-- | Extra names can include variables found only in nested expression annotations.
underForAllAvoid
  :: Set String
  -> Map String ExprType
  -> Array String
  -> ExprType
  -> { vars :: Array String, body :: ExprType, substitution :: Map String ExprType }
underForAllAvoid avoid = underForAllAvoidLazy (\_ -> avoid)

-- | Collect expression names only when a bound variable must be renamed.
underForAllAvoidLazy
  :: (Unit -> Set String)
  -> Map String ExprType
  -> Array String
  -> ExprType
  -> { vars :: Array String, body :: ExprType, substitution :: Map String ExprType }
underForAllAvoidLazy = underForAllAvoidLazyWith noTypeInfo

underForAllAvoidLazyWith
  :: TypeInfoMemo
  -> (Unit -> Set String)
  -> Map String ExprType
  -> Array String
  -> ExprType
  -> { vars :: Array String, body :: ExprType, substitution :: Map String ExprType }
underForAllAvoidLazyWith info avoid substitution vars body =
  let
    scoped = foldl (flip Map.delete) substitution vars
  in
    if Map.isEmpty scoped || not (anyBoundCapturedWith info vars scoped) then
      { vars, body, substitution: scoped }
    else
      let
        captures = foldl (collectFreeVarsInto []) Set.empty scoped
        used0 = foldl (flip Set.insert) (avoid unit) vars
        used1 = collectTypeVarsInto used0 body
        used = foldl collectTypeVarsInto (used1 <> Map.keys substitution) substitution
        renamed = foldl (rename captures)
          { vars: [], substitution: scoped, used }
          vars
      in
        { vars: renamed.vars, body, substitution: renamed.substitution }
  where
  rename captures state name
    | Set.member name captures =
        let
          fresh = freshName state.used name 0
        in
          { vars: Array.snoc state.vars fresh
          , substitution: Map.insert name (TypeVar fresh) state.substitution
          , used: Set.insert fresh state.used
          }
    | otherwise = state { vars = Array.snoc state.vars name }

  freshName used name index =
    let
      candidate = name <> "_typeapp" <> show index
    in
      if Set.member candidate used then freshName used name (index + 1)
      else candidate

-- | Include bound names when reserving fresh names, even in nested quantifiers.
typeVariables :: ExprType -> Set String
typeVariables = collectTypeVarsInto Set.empty

collectTypeVarsInto :: Set String -> ExprType -> Set String
collectTypeVarsInto acc0 = go acc0
  where
  foldTypes acc xs = loop 0 acc
    where
    loop i cur = case Array.index xs i of
      Nothing -> cur
      Just t -> loop (i + 1) (go cur t)

  foldRowFields acc fields = loop 0 acc
    where
    loop i cur = case Array.index fields i of
      Nothing -> cur
      Just (Tuple _ t) -> loop (i + 1) (go cur t)

  foldConstraints acc constraints = loop 0 acc
    where
    loop i cur = case Array.index constraints i of
      Nothing -> cur
      Just (Tuple _ args) -> loop (i + 1) (foldTypes cur args)

  go acc = case _ of
    TypeVar name -> Set.insert name acc
    Array item -> go acc item
    ADT _ _ args -> foldTypes acc args
    TypeApp fn args -> foldTypes (go acc fn) args
    Func args result -> go (foldTypes acc args) result
    Row fields tail ->
      let
        acc1 = foldRowFields acc fields
      in
        case tail of
          Nothing -> acc1
          Just t -> go acc1 t
    Record row -> go acc row
    ForAll vars body -> go (foldl (flip Set.insert) acc vars) body
    TypeLam vars body -> go (foldl (flip Set.insert) acc vars) body
    ConstrainedType constraints body -> go (foldConstraints acc constraints) body
    _ -> acc

collectFreeVarsInto :: Array String -> Set String -> ExprType -> Set String
collectFreeVarsInto bound acc0 = go acc0
  where
  hasBound = not (Array.null bound)

  foldTypes acc xs = loop 0 acc
    where
    loop i cur = case Array.index xs i of
      Nothing -> cur
      Just t -> loop (i + 1) (go cur t)

  foldRowFields acc fields = loop 0 acc
    where
    loop i cur = case Array.index fields i of
      Nothing -> cur
      Just (Tuple _ t) -> loop (i + 1) (go cur t)

  foldConstraints acc constraints = loop 0 acc
    where
    loop i cur = case Array.index constraints i of
      Nothing -> cur
      Just (Tuple _ args) -> loop (i + 1) (foldTypes cur args)

  go acc = case _ of
    TypeVar name ->
      if hasBound && Array.elem name bound then acc else Set.insert name acc
    Array item -> go acc item
    ADT _ _ args -> foldTypes acc args
    TypeApp fn args -> foldTypes (go acc fn) args
    Func args result -> go (foldTypes acc args) result
    Row fields tail ->
      let
        acc1 = foldRowFields acc fields
      in
        case tail of
          Nothing -> acc1
          Just t -> go acc1 t
    Record row -> go acc row
    ForAll vars body ->
      collectFreeVarsInto (if hasBound then bound <> vars else vars) acc body
    TypeLam vars body ->
      collectFreeVarsInto (if hasBound then bound <> vars else vars) acc body
    ConstrainedType constraints body -> go (foldConstraints acc constraints) body
    _ -> acc
