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
    ADT name path args -> map (ADT name path) (mapMaybeChanged go args)
    TypeApp fn args -> case go fn, mapMaybeChanged go args of
      Nothing, Nothing -> Nothing
      fn', args' -> Just (TypeApp (fromMaybe fn fn') (fromMaybe args args'))
    Func args result -> case mapMaybeChanged go args, go result of
      Nothing, Nothing -> Nothing
      args', result' -> Just (Func (fromMaybe args args') (fromMaybe result result'))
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
    ConstrainedType constraints body ->
      foldMap (\(Tuple _ args) -> foldMap go args) constraints <> go body
    _ -> Set.empty
