module PureScript.Backend.Optimizer.TypeSubstitution
  ( substitute
  , substituteMaybe
  , underForAll
  , underForAllAvoid
  , underForAllAvoidLazy
  , typeVariables
  , hasFreeTypeVars
  ) where

import Prelude

import Data.Array as Array
import Data.Foldable (any, foldl)
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe)
import Data.Set (Set)
import Data.Set as Set
import Data.Tuple (Tuple(..))
import PureScript.Backend.Optimizer.CoreFn (ExprType(..))

-- | Simultaneous substitution: inserted types retain their own free variables.
substitute :: Map String ExprType -> ExprType -> ExprType
substitute substitution
  | Map.isEmpty substitution = identity
  | otherwise = \ty -> fromMaybe ty (substituteMaybe substitution ty)

-- | Single-pass structural-sharing substitution. Returns `Nothing` when no
-- | subterm changed (and no nested row tail needed flattening), avoiding both
-- | double traversal and copying unchanged subtrees.
substituteMaybe :: Map String ExprType -> ExprType -> Maybe ExprType
substituteMaybe substitution
  | Map.isEmpty substitution = \_ -> Nothing
  | otherwise = go
      where
      go ty = case ty of
        TypeVar name -> Map.lookup name substitution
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
            case reduceTypeApp fnVal argsVal of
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
            else if not (anyBoundCaptured vars scoped) then
              map (ForAll vars) (substituteMaybe scoped body)
            else
              let
                res = underForAll substitution vars body
              in
                Just (ForAll res.vars (substitute res.substitution res.body))
        TypeLam vars body ->
          let
            scoped = foldl (flip Map.delete) substitution vars
          in
            if Map.isEmpty scoped then Nothing
            else if not (anyBoundCaptured vars scoped) then
              map (TypeLam vars) (substituteMaybe scoped body)
            else
              let
                res = underForAll substitution vars body
              in
                Just (TypeLam res.vars (substitute res.substitution res.body))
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

reduceTypeApp :: ExprType -> Array ExprType -> Maybe ExprType
reduceTypeApp head args = case head of
  TypeLam vars body ->
    let
      nVars = Array.length vars
      nArgs = Array.length args
    in
      if nArgs == 0 then Just (TypeLam vars body)
      else if nVars == 0 then Just (applyTypeApp body args)
      else if nArgs < nVars then
        let
          bound = Array.take nArgs vars
          remVars = Array.drop nArgs vars
          sub = Map.fromFoldable (Array.zip bound args)
          res = underForAll sub remVars body
        in
          Just (TypeLam res.vars (substitute res.substitution res.body))
      else
        let
          sub = Map.fromFoldable (Array.zip vars (Array.take nVars args))
          remArgs = Array.drop nVars args
          reduced = substitute sub body
        in
          Just (if Array.null remArgs then reduced else applyTypeApp reduced remArgs)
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
  TypeApp inner prev -> Just (applyTypeApp inner (prev <> args))
  _ -> Nothing

applyTypeApp :: ExprType -> Array ExprType -> ExprType
applyTypeApp head args
  | Array.null args = head
  | otherwise = fromMaybe (TypeApp head args) (reduceTypeApp head args)

-- | Check whether any variable in `vars` occurs free in any value of `scoped`
-- | without allocating intermediate `List` or `Set` structures in the common
-- | capture-free case.
anyBoundCaptured :: Array String -> Map String ExprType -> Boolean
anyBoundCaptured vars scoped
  | Array.null vars || Map.isEmpty scoped = false
  | otherwise = any (hasFreeTypeVars vars) scoped

-- | Check whether any variable in `targets` occurs free in an `ExprType`,
-- | respecting nested `ForAll` and `TypeLam` binders.
hasFreeTypeVars :: Array String -> ExprType -> Boolean
hasFreeTypeVars targets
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
            not (Array.null remaining) && hasFreeTypeVars remaining body
        TypeLam bound body ->
          let
            remaining = Array.filter (\v -> not (Array.elem v bound)) targets
          in
            not (Array.null remaining) && hasFreeTypeVars remaining body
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
underForAll = underForAllAvoid Set.empty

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
underForAllAvoidLazy avoid substitution vars body =
  let
    scoped = foldl (flip Map.delete) substitution vars
  in
    if Map.isEmpty scoped || not (anyBoundCaptured vars scoped) then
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
