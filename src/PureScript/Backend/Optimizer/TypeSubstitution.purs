module PureScript.Backend.Optimizer.TypeSubstitution
  ( substitute
  , substituteMaybe
  , underForAll
  , underForAllAvoid
  , underForAllAvoidLazy
  , typeVariables
  ) where

import Prelude

import Data.Array as Array
import Data.Foldable (any, foldMap, foldl)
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
        args' = mapMaybeChanged go args
        argsVal = fromMaybe args args'
      in
        case normalizeAdt name argsVal of
          Just norm -> Just norm
          Nothing -> map (ADT name path) args'
    TypeApp fn args ->
      let
        fn' = go fn
        args' = mapMaybeChanged go args
        fnVal = fromMaybe fn fn'
        argsVal = fromMaybe args args'
      in
        case reduceTypeApp fnVal argsVal of
          Just reduced -> Just reduced
          Nothing -> case fn', args' of
            Nothing, Nothing -> Nothing
            _, _ -> Just (TypeApp fnVal argsVal)
    Func args result -> case mapMaybeChanged go args, go result of
      Nothing, Nothing -> case result of
        Func more ret2 -> Just (Func (args <> more) ret2)
        _ -> Nothing
      args', result' -> Just (mkFunc (fromMaybe args args') (fromMaybe result result'))
    Row fields tail ->
      let
        fields' = mapMaybeChanged (\(Tuple k v) -> map (Tuple k) (go v)) fields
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
        constraints' = mapMaybeChanged (\(Tuple cls args) -> map (Tuple cls) (mapMaybeChanged go args)) constraints
        body' = go body
      in
        case constraints', body' of
          Nothing, Nothing -> Nothing
          _, _ -> Just (ConstrainedType (fromMaybe constraints constraints') (fromMaybe body body'))
    _ -> Nothing

-- | Zero-allocation scan over an array that copies only from the first changed
-- | element onward, returning `Nothing` if every element returned `Nothing`.
mapMaybeChanged :: forall a. (a -> Maybe a) -> Array a -> Maybe (Array a)
mapMaybeChanged f xs = scan 0
  where
  n = Array.length xs
  scan i
    | i >= n = Nothing
    | otherwise = case Array.index xs i of
        Nothing -> Nothing
        Just x -> case f x of
          Nothing -> scan (i + 1)
          Just x' -> Just (build (Array.snoc (Array.slice 0 i xs) x') (i + 1))
  build acc i
    | i >= n = acc
    | otherwise = case Array.index xs i of
        Nothing -> acc
        Just x -> build (Array.snoc acc (fromMaybe x (f x))) (i + 1)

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
    let all = prev <> args
    in case all of
      [ elem ] -> Just (Array elem)
      _ -> Just (ADT "Prim.Array" [ "Prim", "Array" ] all)
  ADT "Prim.Function" _ prev ->
    let all = prev <> args
    in case all of
      [ a, b ] -> Just (mkFunc [ a ] b)
      _ -> Just (ADT "Prim.Function" [ "Prim", "Function" ] all)
  ADT "Prim.Record" _ prev ->
    let all = prev <> args
    in case all of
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
  | otherwise = any (hasFreeIn vars) scoped
  where
  hasFreeIn targets = go
    where
    go = case _ of
      TypeVar name -> Array.elem name targets
      Array item -> go item
      ADT _ _ args -> Array.any go args
      TypeApp fn args -> go fn || Array.any go args
      Func args result -> Array.any go args || go result
      Row fields tail ->
        Array.any (\(Tuple _ v) -> go v) fields || case tail of
          Nothing -> false
          Just t -> go t
      Record row -> go row
      ForAll bound body ->
        let remaining = Array.filter (\v -> not (Array.elem v bound)) targets
        in not (Array.null remaining) && hasFreeIn remaining body
      TypeLam bound body ->
        let remaining = Array.filter (\v -> not (Array.elem v bound)) targets
        in not (Array.null remaining) && hasFreeIn remaining body
      ConstrainedType constraints body ->
        Array.any (\(Tuple _ args) -> Array.any go args) constraints || go body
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
        captures = foldMap freeVariables (Map.values scoped)
        used = avoid unit
          <> Set.fromFoldable vars
          <> typeVariables body
          <> Map.keys substitution
          <> foldMap typeVariables (Map.values substitution)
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
typeVariables = collectVariables true

freeVariables :: ExprType -> Set String
freeVariables = collectVariables false

collectVariables :: Boolean -> ExprType -> Set String
collectVariables includeBound = go
  where
  go = case _ of
    TypeVar name -> Set.singleton name
    Array item -> go item
    ADT _ _ args -> foldMap go args
    TypeApp fn args -> go fn <> foldMap go args
    Func args result -> foldMap go args <> go result
    Row fields tail -> foldMap (\(Tuple _ ty) -> go ty) fields <> foldMap go tail
    Record row -> go row
    ForAll vars body ->
      if includeBound then Set.fromFoldable vars <> go body
      else Set.difference (go body) (Set.fromFoldable vars)
    TypeLam vars body ->
      if includeBound then Set.fromFoldable vars <> go body
      else Set.difference (go body) (Set.fromFoldable vars)
    ConstrainedType constraints body ->
      foldMap (\(Tuple _ args) -> foldMap go args) constraints <> go body
    _ -> Set.empty
