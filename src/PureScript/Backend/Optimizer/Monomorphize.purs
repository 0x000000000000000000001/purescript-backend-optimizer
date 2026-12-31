-- | Monomorphisation, Spécialisation et DPE (Dictionary Passing Elimination)
-- | L'une des passes d'optimisation les plus sophistiquées.
-- | Elle a pour rôle d'éliminer l'overhead de l'abstraction fonctionnelle :
-- | 1. En spécialisant le code polymorphe (générique) pour des types concrets.
-- | 2. En inlinant les dictionnaires de Type Classes pour transformer des appels dynamiques en appels directs statiques (DPE).
-- | 3. En préparant la décurryfication (via eta-expansion) pour s'assurer que l'arité des fonctions reste visible après l'élimination des dictionnaires.

module PureScript.Backend.Optimizer.Monomorphize
  ( Instantiation
  , InstantiationMap
  , collectInstantiations
  , collectAllTypes
  , mangleType
  , defaultToAny
  , collectSpine
  , SpineArg(..)
  , getExprAnn
  , inferExprType
  , monomorphize
  , monomorphizeWith
  , monomorphizeWithReads
  , SpecializationLookup
  , specializationLookup
  , specializationIndexLookup
  , extractFuncType
  , transitiveCollect
  , transitiveCollectWith
  , transitiveCollectWithReads
  , transitiveCollectEligibleWithReads
  , TransitiveResult
  , PreparedInstantiation
  , SpecializationReads
  , applyStaticArgs
  , normalizeInstantiation
  , isStatic
  , isPureConstructorOrNewtype
  , mangleExpr
  ) where

import Prelude

import Control.Monad.Rec.Class (class MonadRec, Step(..), tailRecM)
import Data.Array as Array
import Data.Foldable (foldl)
import Data.FoldableWithIndex (foldrWithIndex)
import Data.FunctorWithIndex (mapWithIndex)
import Data.Identity (Identity(..))
import Data.Map (Map)
import Data.Map as Map
import Data.String as String
import Data.Maybe (Maybe(..), fromMaybe, maybe)
import Data.Newtype (unwrap)
import Data.Set (Set)
import Data.Set as Set
import Data.String.Pattern (Pattern(..))
import Data.Tuple (Tuple(..))
import Effect (Effect)
import Effect.Ref as Ref
import Effect.Unsafe (unsafePerformEffect)
import PureScript.Backend.Optimizer.CoreFn (Ann(..), Bind(..), Binder(..), Binding(..), CaseAlternative(..), CaseGuard(..), Expr(..), ExprType(..), Guard(..), Ident(..), Literal(..), Meta(..), Module(..), ModuleName(..), Prop(..), Qualified(..), emptySpan)
import PureScript.Backend.Optimizer.CoreFn.BindingGroups (sortBindingGroups)
import PureScript.Backend.Optimizer.CoreFn.Usage (invalidateSourceUsageModule)
import PureScript.Backend.Optimizer.FfiSupport (StringBuilder, finishCompactSpecKeyImpl, finishStringBuilderImpl, hashString, newCompactBuilderImpl, newStringBuilderImpl, pushStringBuilderImpl)
import PureScript.Backend.Optimizer.NativeMaps (insertWithStringImpl, stringCompare, unionStringImpl, unionWithStringImpl)
import PureScript.Backend.Optimizer.Substitute (substituteExprType, substituteExprTypeScoped, unify)

type Instantiation =
  { instType :: ExprType
  , dictArgs :: Array (Expr Ann)
  , normalArgs :: Array (Expr Ann)
  , callers :: Set String
  , subst :: Map String ExprType
  }

type InstantiationMap = Map String (Map String Instantiation)

type PreparedInstantiation =
  { info :: Instantiation
  , expr :: Expr Ann
  , dependencies :: Tuple (Map String Int) SpecializationReads
  , contribution :: InstantiationMap
  , bodyReads :: Set String
  }

type PreparedInstantiations = Map (Tuple String String) PreparedInstantiation

type TransitiveResult = Maybe
  { key :: Tuple String String
  , entry :: PreparedInstantiation
  , reused :: Boolean
  }

type TransitiveState =
  { prepared :: PreparedInstantiations
  , instantiations :: InstantiationMap
  -- Caller sets only grow (merges union them), so the right-hand count of a
  -- round is the left-hand count of the next one: no need to rescan the map.
  , callers :: Int
  }

-- Private identity guard for immutable compiler inputs, not semantic equality.
-- Reboxing may cause a cache miss; it must never permit an approximate hit.
foreign import sameIdentity :: forall a. a -> a -> Boolean

sameInstantiationInputs :: Instantiation -> Instantiation -> Boolean
sameInstantiationInputs a b =
  sameIdentity a.instType b.instType
    && sameIdentity a.subst b.subst
    && sameArguments a.dictArgs b.dictArgs
    && sameArguments a.normalArgs b.normalArgs
  where
  -- The native bridge may rebuild the array container while retaining its items.
  sameArguments xs ys = Array.length xs == Array.length ys
    && Array.all identity (Array.zipWith sameIdentity xs ys)


isStatic :: Expr Ann -> Boolean
isStatic = case _ of
  ExprVar _ (Qualified (Just _) _) -> true
  ExprVar _ (Qualified Nothing _) -> false
  ExprApp _ f arg -> isStatic f && isStatic arg
  ExprAccessor _ e _ -> isStatic e
  ExprTypeApp _ e _ -> isStatic e
  -- We deliberately do NOT consider data values (literals, constructors) as static.
  -- Specializing on data values breaks recursive functions where the accumulator 
  -- changes (e.g. `foldl`), because PBO blindly substitutes the initial static value 
  -- everywhere in the body, ruining the loop state.
  ExprLit _ _ -> false
  ExprConstructor _ _ _ _ -> false
  _ -> false

-- | Final specialization inspects only static expressions and the types of
-- | dynamic arguments (the latter matter when eta-expanding a dictionary).
-- | Keep every argument position and arity while dropping unused dynamic trees.
-- | This projection is for persisted final payloads, not source expressions.
normalizeInstantiation :: Instantiation -> Instantiation
normalizeInstantiation info = info
  { instType = erasePhantomRows info.instType
  , subst = erasePhantomRowsInSubst info.subst
  , dictArgs = map normalizeArgument info.dictArgs
  , normalArgs = map normalizeArgument info.normalArgs
  }
  where
  normalizeArgument arg
    | isStatic arg = if exprHasPhantomRows arg then stripStaticPhantomRows arg else arg
    | otherwise = ExprVar
        (Ann { span: emptySpan, meta: Nothing, sourceUsage: Nothing, type: map erasePhantomRows (inferExprType arg) })
        (Qualified Nothing (Ident "__dynamic_argument"))

  exprHasPhantomRows = case _ of
    ExprVar ann _ -> annHasPhantom ann
    ExprApp ann f a -> annHasPhantom ann || exprHasPhantomRows f || exprHasPhantomRows a
    ExprAccessor ann e _ -> annHasPhantom ann || exprHasPhantomRows e
    ExprTypeApp ann e t -> annHasPhantom ann || hasTopPhantomRows t || exprHasPhantomRows e
    _ -> false

  annHasPhantom (Ann a) = maybe false hasPhantomRows a.type

  stripStaticPhantomRows = case _ of
    ExprVar ann q -> ExprVar (mapAnn erasePhantomRows ann) q
    ExprApp ann f a -> ExprApp (mapAnn erasePhantomRows ann) (stripStaticPhantomRows f) (stripStaticPhantomRows a)
    ExprAccessor ann e p -> ExprAccessor (mapAnn erasePhantomRows ann) (stripStaticPhantomRows e) p
    ExprTypeApp ann e t -> ExprTypeApp (mapAnn erasePhantomRows ann) (stripStaticPhantomRows e) (eraseTopPhantomRows t)
    other -> other

anyRowProp :: (ExprType -> Boolean) -> Array (Tuple String ExprType) -> Boolean
anyRowProp pred xs = loop 0
  where
  n = Array.length xs
  loop i
    | i >= n = false
    | otherwise = case Array.index xs i of
        Nothing -> false
        Just (Tuple _ v) -> if pred v then true else loop (i + 1)

hasPhantomRows :: ExprType -> Boolean
hasPhantomRows = go false
  where
  go inRecord = case _ of
    Record row -> go true row
    Row props tail
      | inRecord -> anyProp props || maybe false (go true) tail
      | otherwise -> true
    Array t -> go false t
    Func args ret -> anyTy args || go false ret
    TypeApp (TypeVar _) args -> anyTopTy args
    TypeApp c args -> go false c || anyTy args
    ForAll _ body -> go false body
    TypeLam _ body -> go false body
    ConstrainedType constraints body ->
      anyCon constraints || go false body
    ADT _ _ args -> anyTy args
    _ -> false

  anyTy xs = loop 0
    where
    n = Array.length xs
    loop i
      | i >= n = false
      | otherwise = case Array.index xs i of
          Nothing -> false
          Just x -> if go false x then true else loop (i + 1)

  anyTopTy xs = loop 0
    where
    n = Array.length xs
    loop i
      | i >= n = false
      | otherwise = case Array.index xs i of
          Nothing -> false
          Just x -> if hasTopPhantomRows x then true else loop (i + 1)

  anyProp xs = loop 0
    where
    n = Array.length xs
    loop i
      | i >= n = false
      | otherwise = case Array.index xs i of
          Nothing -> false
          Just (Tuple _ v) -> if go false v then true else loop (i + 1)

  anyCon xs = loop 0
    where
    n = Array.length xs
    loop i
      | i >= n = false
      | otherwise = case Array.index xs i of
          Nothing -> false
          Just (Tuple _ a) -> if anyTopTy a then true else loop (i + 1)

mapMaybeRowProps :: (ExprType -> Maybe ExprType) -> Array (Tuple String ExprType) -> Maybe (Array (Tuple String ExprType))
mapMaybeRowProps f xs = scan 0
  where
  n = Array.length xs
  scan i
    | i >= n = Nothing
    | otherwise = case Array.index xs i of
        Nothing -> Nothing
        Just (Tuple k v) -> case f v of
          Nothing -> scan (i + 1)
          Just v' -> Just (build (i + 1) (Array.snoc (Array.take i xs) (Tuple k v')))
  build i acc
    | i >= n = acc
    | otherwise = case Array.index xs i of
        Nothing -> acc
        Just kv@(Tuple k v) -> case f v of
          Nothing -> build (i + 1) (Array.snoc acc kv)
          Just v' -> build (i + 1) (Array.snoc acc (Tuple k v'))

-- | Non-Record Rows (e.g. inside Variant, VariantF, Run, HalogenM, Proxy) are
-- | phantom for memory layout and codegen. Preserve every Record's Row (and
-- | nested Row tails inside it) intact while collapsing phantom Rows to empty.
-- | Single-pass copy-on-write: allocates nothing on unchanged subtrees.
erasePhantomRows :: ExprType -> ExprType
erasePhantomRows ty = fromMaybe ty (erasePhantomRowsMaybe false ty)

erasePhantomRowsMaybe :: Boolean -> ExprType -> Maybe ExprType
erasePhantomRowsMaybe = go
  where
  go inRecord = case _ of
    Record row -> map Record (go true row)
    row@(Row props tail)
      | inRecord ->
          let
            props' = mapProps props
            tail' = tail >>= go true
          in case props', tail' of
            Nothing, Nothing -> Nothing
            _, _ -> Just (Row (fromMaybe props props') (maybe tail Just tail'))
      | hasTypeVariables row -> Just (Row [] (Just Any))
      | otherwise -> Just (Row [] Nothing)
    Array t -> map Array (go false t)
    Func args ret ->
      let
        args' = mapTypes args
        ret' = go false ret
      in case args', ret' of
        Nothing, Nothing -> Nothing
        _, _ -> Just (Func (fromMaybe args args') (fromMaybe ret ret'))
    TypeApp c@(TypeVar _) args ->
      map (TypeApp c) (mapTopTypes args)
    TypeApp c args ->
      let
        c' = go false c
        args' = mapTypes args
      in case c', args' of
        Nothing, Nothing -> Nothing
        _, _ -> Just (TypeApp (fromMaybe c c') (fromMaybe args args'))
    ForAll vars body -> map (ForAll vars) (go false body)
    TypeLam vars body -> map (TypeLam vars) (go false body)
    ConstrainedType constraints body ->
      let
        constraints' = mapCons constraints
        body' = go false body
      in case constraints', body' of
        Nothing, Nothing -> Nothing
        _, _ -> Just (ConstrainedType (fromMaybe constraints constraints') (fromMaybe body body'))
    ADT fn names args -> map (ADT fn names) (mapTypes args)
    _ -> Nothing

  mapTypes xs = scan 0
    where
    n = Array.length xs
    scan i
      | i >= n = Nothing
      | otherwise = case Array.index xs i of
          Nothing -> Nothing
          Just x -> case go false x of
            Nothing -> scan (i + 1)
            Just x' -> Just (build (i + 1) (Array.snoc (Array.take i xs) x'))
    build i acc
      | i >= n = acc
      | otherwise = case Array.index xs i of
          Nothing -> acc
          Just x -> build (i + 1) (Array.snoc acc (fromMaybe x (go false x)))

  mapTopTypes xs = scan 0
    where
    n = Array.length xs
    scan i
      | i >= n = Nothing
      | otherwise = case Array.index xs i of
          Nothing -> Nothing
          Just x -> case eraseTopPhantomRowsMaybe x of
            Nothing -> scan (i + 1)
            Just x' -> Just (build (i + 1) (Array.snoc (Array.take i xs) x'))
    build i acc
      | i >= n = acc
      | otherwise = case Array.index xs i of
          Nothing -> acc
          Just x -> build (i + 1) (Array.snoc acc (fromMaybe x (eraseTopPhantomRowsMaybe x)))

  mapProps xs = scan 0
    where
    n = Array.length xs
    scan i
      | i >= n = Nothing
      | otherwise = case Array.index xs i of
          Nothing -> Nothing
          Just (Tuple k v) -> case go false v of
            Nothing -> scan (i + 1)
            Just v' -> Just (build (i + 1) (Array.snoc (Array.take i xs) (Tuple k v')))
    build i acc
      | i >= n = acc
      | otherwise = case Array.index xs i of
          Nothing -> acc
          Just kv@(Tuple k v) -> case go false v of
            Nothing -> build (i + 1) (Array.snoc acc kv)
            Just v' -> build (i + 1) (Array.snoc acc (Tuple k v'))

  mapCons xs = scan 0
    where
    n = Array.length xs
    scan i
      | i >= n = Nothing
      | otherwise = case Array.index xs i of
          Nothing -> Nothing
          Just (Tuple c a) -> case mapTopTypes a of
            Nothing -> scan (i + 1)
            Just a' -> Just (build (i + 1) (Array.snoc (Array.take i xs) (Tuple c a')))
    build i acc
      | i >= n = acc
      | otherwise = case Array.index xs i of
          Nothing -> acc
          Just ca@(Tuple c a) -> case mapTopTypes a of
            Nothing -> build (i + 1) (Array.snoc acc ca)
            Just a' -> build (i + 1) (Array.snoc acc (Tuple c a'))

-- | Keep top-level Row types intact (in substitution maps, `ExprTypeApp`
-- | arguments, `ConstrainedType` arguments, and `TypeApp (TypeVar _)`
-- | arguments) because a row-kinded type variable can be substituted into
-- | `Record (TypeVar "r")`, while erasing nested phantom Rows inside field
-- | types and all non-Row types.
hasTopPhantomRows :: ExprType -> Boolean
hasTopPhantomRows = case _ of
  Row props tail -> anyRowProp hasPhantomRows props || maybe false hasTopPhantomRows tail
  other -> hasPhantomRows other

eraseTopPhantomRows :: ExprType -> ExprType
eraseTopPhantomRows ty = fromMaybe ty (eraseTopPhantomRowsMaybe ty)

eraseTopPhantomRowsMaybe :: ExprType -> Maybe ExprType
eraseTopPhantomRowsMaybe = case _ of
  Row props tail ->
    let
      props' = mapMaybeRowProps (erasePhantomRowsMaybe false) props
      tail' = tail >>= eraseTopPhantomRowsMaybe
    in case props', tail' of
      Nothing, Nothing -> Nothing
      _, _ -> Just (Row (fromMaybe props props') (maybe tail Just tail'))
  other -> erasePhantomRowsMaybe false other

-- | Keep top-level Row substitutions intact because a row-kinded type variable
-- | can be substituted into `Record (TypeVar "r")`, while erasing nested
-- | phantom Rows inside its field types and all non-Row substitutions.
erasePhantomRowsInSubst :: Map String ExprType -> Map String ExprType
erasePhantomRowsInSubst subst =
  if Map.isEmpty subst || not (anyTopPhantom subst) then subst
  else map eraseTopPhantomRows subst
  where
  anyTopPhantom = foldl (\acc v -> acc || hasTopPhantomRows v) false

defaultToAny :: ExprType -> ExprType
defaultToAny ty = fromMaybe ty (go Set.empty ty)
  where
  go bound = case _ of
    TypeVar v -> if not (Set.isEmpty bound) && Set.member v bound then Nothing else Just Any
    Array t -> map Array (go bound t)
    Func args ret ->
      let
        args' = mapTypes bound args
        ret' = go bound ret
      in case args', ret' of
        Nothing, Nothing -> Nothing
        _, _ -> Just (Func (fromMaybe args args') (fromMaybe ret ret'))
    Record row -> map Record (go bound row)
    Row props tail ->
      let
        props' = mapProps bound props
        tail' = tail >>= go bound
      in case props', tail' of
        Nothing, Nothing -> Nothing
        _, _ -> Just (Row (fromMaybe props props') (maybe tail Just tail'))
    TypeApp c args ->
      let
        c' = go bound c
        args' = mapTypes bound args
      in case c', args' of
        Nothing, Nothing -> Nothing
        _, _ -> Just (TypeApp (fromMaybe c c') (fromMaybe args args'))
    ForAll vars body -> map (ForAll vars) (go bound body)
    TypeLam vars body -> map (TypeLam vars) (go (foldl (flip Set.insert) bound vars) body)
    ConstrainedType constraints body ->
      let
        constraints' = mapCons bound constraints
        body' = go bound body
      in case constraints', body' of
        Nothing, Nothing -> Nothing
        _, _ -> Just (ConstrainedType (fromMaybe constraints constraints') (fromMaybe body body'))
    ADT fn names args -> map (ADT fn names) (mapTypes bound args)
    _ -> Nothing

  mapTypes bound xs = scan 0
    where
    n = Array.length xs
    scan i
      | i >= n = Nothing
      | otherwise = case Array.index xs i of
          Nothing -> Nothing
          Just x -> case go bound x of
            Nothing -> scan (i + 1)
            Just x' -> Just (build (i + 1) (Array.snoc (Array.take i xs) x'))
    build i acc
      | i >= n = acc
      | otherwise = case Array.index xs i of
          Nothing -> acc
          Just x -> build (i + 1) (Array.snoc acc (fromMaybe x (go bound x)))

  mapProps bound xs = scan 0
    where
    n = Array.length xs
    scan i
      | i >= n = Nothing
      | otherwise = case Array.index xs i of
          Nothing -> Nothing
          Just (Tuple k v) -> case go bound v of
            Nothing -> scan (i + 1)
            Just v' -> Just (build (i + 1) (Array.snoc (Array.take i xs) (Tuple k v')))
    build i acc
      | i >= n = acc
      | otherwise = case Array.index xs i of
          Nothing -> acc
          Just kv@(Tuple k v) -> case go bound v of
            Nothing -> build (i + 1) (Array.snoc acc kv)
            Just v' -> build (i + 1) (Array.snoc acc (Tuple k v'))

  mapCons bound xs = scan 0
    where
    n = Array.length xs
    scan i
      | i >= n = Nothing
      | otherwise = case Array.index xs i of
          Nothing -> Nothing
          Just (Tuple c a) -> case mapTypes bound a of
            Nothing -> scan (i + 1)
            Just a' -> Just (build (i + 1) (Array.snoc (Array.take i xs) (Tuple c a')))
    build i acc
      | i >= n = acc
      | otherwise = case Array.index xs i of
          Nothing -> acc
          Just ca@(Tuple c a) -> case mapTypes bound a of
            Nothing -> build (i + 1) (Array.snoc acc ca)
            Just a' -> build (i + 1) (Array.snoc acc (Tuple c a'))

withStringBuf :: (StringBuilder -> StringBuilder) -> String
withStringBuf write = unsafePerformEffect do
  sb <- newStringBuilderImpl
  pure (finishStringBuilderImpl (write sb))

withCompactSpecKey :: (StringBuilder -> StringBuilder) -> String
withCompactSpecKey write = unsafePerformEffect do
  sb <- newCompactBuilderImpl
  pure (finishCompactSpecKeyImpl (write sb))

writeJoinedStrings :: StringBuilder -> Array String -> StringBuilder
writeJoinedStrings sb0 xs = loop 0 sb0
  where
  n = Array.length xs
  loop i sb
    | i >= n = sb
    | otherwise = case Array.index xs i of
        Nothing -> sb
        Just x ->
          let sb1 = if i == 0 then sb else pushStringBuilderImpl sb "_"
          in loop (i + 1) (pushStringBuilderImpl sb1 x)

writeJoinedExprTypes :: (StringBuilder -> ExprType -> StringBuilder) -> StringBuilder -> Array ExprType -> StringBuilder
writeJoinedExprTypes writeItem sb0 xs = loop 0 sb0
  where
  n = Array.length xs
  loop i sb
    | i >= n = sb
    | otherwise = case Array.index xs i of
        Nothing -> sb
        Just x ->
          let sb1 = if i == 0 then sb else pushStringBuilderImpl sb "_"
          in loop (i + 1) (writeItem sb1 x)

writeJoinedRowProps :: (StringBuilder -> ExprType -> StringBuilder) -> StringBuilder -> Array (Tuple String ExprType) -> StringBuilder
writeJoinedRowProps writeVal sb0 xs = loop 0 sb0
  where
  n = Array.length xs
  loop i sb
    | i >= n = sb
    | otherwise = case Array.index xs i of
        Nothing -> sb
        Just (Tuple k v) ->
          let sb1 = if i == 0 then sb else pushStringBuilderImpl sb "_"
          in loop (i + 1) (writeVal (pushStringBuilderImpl (pushStringBuilderImpl sb1 k) "_") v)

writeJoinedConstraints :: (StringBuilder -> ExprType -> StringBuilder) -> StringBuilder -> Array (Tuple (Array String) (Array ExprType)) -> StringBuilder
writeJoinedConstraints writeVal sb0 xs = loop 0 sb0
  where
  n = Array.length xs
  loop i sb
    | i >= n = sb
    | otherwise = case Array.index xs i of
        Nothing -> sb
        Just (Tuple c a) ->
          let sb1 = if i == 0 then sb else pushStringBuilderImpl sb "_"
              sb2 = pushStringBuilderImpl (writeJoinedStrings sb1 c) "_"
          in loop (i + 1) (writeJoinedExprTypes writeVal sb2 a)

mangleType :: ExprType -> String
mangleType ty = withStringBuf (\sb -> writeMangleType sb ty)

writeMangleType :: StringBuilder -> ExprType -> StringBuilder
writeMangleType sb0 = go sb0
  where
  push = pushStringBuilderImpl
  go sb = case _ of
    Int -> push sb "Int"
    Number -> push sb "Number"
    String -> push sb "String"
    Char -> push sb "Char"
    Boolean -> push sb "Boolean"
    Unit -> push sb "Unit"
    Any -> push sb "Any"
    TypeLevelString s -> push (push sb "TypeLevelString_") s
    Array t -> go (push sb "Array_") t
    Func args ret ->
      let
        sb1 = writeJoinedExprTypes go (push sb "Func_") args
      in go (push sb1 "_") ret
    Record row -> go (push sb "Record_") row
    Row props tail ->
      let
        sb1 = writeJoinedRowProps go (push sb "Row_") props
        sb2 = push sb1 "_"
      in case tail of
        Nothing -> push sb2 "Empty"
        Just t -> go sb2 t
    TypeApp c args ->
      let
        sb1 = go (push sb "TypeApp_") c
      in writeJoinedExprTypes go (push sb1 "_") args
    ForAll vars body ->
      let
        sb1 = writeJoinedStrings (push sb "ForAll_") vars
      in go (push sb1 "_") body
    TypeLam vars body ->
      let
        sb1 = writeJoinedStrings (push sb "TypeLam_") vars
      in go (push sb1 "_") body
    ConstrainedType constraints body ->
      let
        sb1 = writeJoinedConstraints go (push sb "ConstrainedType_") constraints
      in go (push sb1 "_") body
    ADT _ names args ->
      let
        sb1 = writeJoinedStrings (push sb "ADT_") names
      in if Array.null args then sb1 else writeJoinedExprTypes go (push sb1 "_") args
    TypeVar name -> push (push sb "Var_") name

compactMangleTypeDefault :: ExprType -> String
compactMangleTypeDefault ty = withCompactSpecKey (\sb -> writeMangleTypeDefault false Set.empty sb ty)

writeMangleTypeDefault :: Boolean -> Set String -> StringBuilder -> ExprType -> StringBuilder
writeMangleTypeDefault = go
  where
  push = pushStringBuilderImpl
  go inRecord bound sb = case _ of
    Int -> push sb "Int"
    Number -> push sb "Number"
    String -> push sb "String"
    Char -> push sb "Char"
    Boolean -> push sb "Boolean"
    Unit -> push sb "Unit"
    Any -> push sb "Any"
    TypeVar v ->
      if not (Set.isEmpty bound) && Set.member v bound then push (push sb "Var_") v
      else push sb "Any"
    TypeLevelString s -> push (push sb "TypeLevelString_") s
    Array t -> go false bound (push sb "Array_") t
    Func args ret ->
      let
        sb1 = writeTypes bound (push sb "Func_") args
      in go false bound (push sb1 "_") ret
    Record row -> go true bound (push sb "Record_") row
    Row props tail
      | inRecord ->
          let
            sb1 = writeProps bound (push sb "Row_") props
            sb2 = push sb1 "_"
          in case tail of
            Nothing -> push sb2 "Empty"
            Just t -> go true bound sb2 t
      | otherwise -> push sb "Row_Phantom"
    TypeApp c args ->
      let
        sb1 = go false bound (push sb "TypeApp_") c
      in writeTypes bound (push sb1 "_") args
    ForAll vars body ->
      let
        sb1 = writeJoinedStrings (push sb "ForAll_") vars
      in go false bound (push sb1 "_") body
    TypeLam vars body ->
      let
        sb1 = writeJoinedStrings (push sb "TypeLam_") vars
        bound' = foldl (flip Set.insert) bound vars
      in go false bound' (push sb1 "_") body
    ConstrainedType constraints body ->
      let
        sb1 = writeCons bound (push sb "ConstrainedType_") constraints
      in go false bound (push sb1 "_") body
    ADT _ names args ->
      let
        sb1 = writeJoinedStrings (push sb "ADT_") names
      in if Array.null args then sb1 else writeTypes bound (push sb1 "_") args

  writeTypes bound sb0 xs = loop 0 sb0
    where
    n = Array.length xs
    loop i sb
      | i >= n = sb
      | otherwise = case Array.index xs i of
          Nothing -> sb
          Just x ->
            let sb1 = if i == 0 then sb else push sb "_"
            in loop (i + 1) (go false bound sb1 x)

  writeProps bound sb0 xs = loop 0 sb0
    where
    n = Array.length xs
    loop i sb
      | i >= n = sb
      | otherwise = case Array.index xs i of
          Nothing -> sb
          Just (Tuple k v) ->
            let sb1 = if i == 0 then sb else push sb "_"
            in loop (i + 1) (go false bound (push (push sb1 k) "_") v)

  writeCons bound sb0 xs = loop 0 sb0
    where
    n = Array.length xs
    loop i sb
      | i >= n = sb
      | otherwise = case Array.index xs i of
          Nothing -> sb
          Just (Tuple c a) ->
            let sb1 = if i == 0 then sb else push sb "_"
                sb2 = push (writeJoinedStrings sb1 c) "_"
            in loop (i + 1) (writeTypes bound sb2 a)

-- | Recover the canonical 32-bit specialization suffix from either a raw or
-- | compacted key so compacted map keys preserve identical Go symbol hashes.
specKeySuffix :: String -> String
specKeySuffix key = case String.stripPrefix (Pattern "#k_") key of
  Just rest -> case String.indexOf (Pattern "_") rest of
    Just idx -> String.take idx rest
    Nothing -> hashString key
  Nothing -> hashString key

definerModuleOf :: String -> String
definerModuleOf qualName = case String.lastIndexOf (Pattern ".") qualName of
  Just idx -> String.take idx qualName
  Nothing -> ""

mangleExpr :: forall a. Expr a -> String
mangleExpr expr = withStringBuf (\sb -> writeMangleExpr sb expr)

writeMangleExpr :: forall a. StringBuilder -> Expr a -> StringBuilder
writeMangleExpr = go
  where
  push = pushStringBuilderImpl
  go sb = case _ of
    ExprVar _ (Qualified mbMod (Ident name)) ->
      let sb1 = push sb "Var_"
          sb2 = case mbMod of
            Nothing -> sb1
            Just (ModuleName mn) -> push (push sb1 mn) "_"
      in push sb2 name
    ExprLit _ (LitInt i) -> push (push sb "LitInt_") (show i)
    ExprLit _ (LitNumber n) -> push (push sb "LitNum_") (show n)
    ExprLit _ (LitString s) -> push (push sb "LitStr_") s
    ExprLit _ (LitChar _) -> push sb "LitChar"
    ExprLit _ (LitBoolean b) -> push (push sb "LitBool_") (show b)
    ExprLit _ _ -> push sb "LitUnk"
    ExprApp _ f arg ->
      let sb1 = go (push sb "App_") f
      in go (push sb1 "_") arg
    ExprAccessor _ e prop ->
      go (push (push (push sb "Acc_") prop) "_") e
    ExprTypeApp _ e _ -> go sb e
    ExprConstructor _ _ (Ident c) _ -> push (push sb "Ctor_") c
    _ -> push sb "Unk"

specializationKey :: ExprType -> Array (Expr Ann) -> Array (Expr Ann) -> String
specializationKey instType dictArgs normalArgs =
  withCompactSpecKey \sb0 ->
    let
      sb1 = writeMangleTypeDefault false Set.empty sb0 instType
      sb2 = pushStringBuilderImpl sb1 "_dict_"
      sb3 = writeMangleArgs sb2 dictArgs
      sb4 = pushStringBuilderImpl sb3 "_args_"
    in writeMangleArgs sb4 normalArgs
  where
  -- The static values, their positions, and the supplied arity all determine
  -- the specialized body. Dynamic arguments retain their own placeholders.
  writeMangleArgs sb args
    | Array.null args = pushStringBuilderImpl sb "0:[]"
    | otherwise =
        let
          n = Array.length args
          sb1 = pushStringBuilderImpl (pushStringBuilderImpl sb (show n)) ":["
          loop i acc
            | i >= n = pushStringBuilderImpl acc "]"
            | otherwise = case Array.index args i of
                Nothing -> pushStringBuilderImpl acc "]"
                Just arg ->
                  let
                    acc1 = if i == 0 then acc else pushStringBuilderImpl acc ","
                    acc2 =
                      if isStatic arg then
                        pushStringBuilderImpl (pushStringBuilderImpl (pushStringBuilderImpl acc1 "(Just ") (show (mangleExpr arg))) ")"
                      else
                        pushStringBuilderImpl acc1 "Nothing"
                  in loop (i + 1) acc2
        in loop 0 sb1

type CollectState =
  { insts :: InstantiationMap
  , seenGlobals :: Set String
  }

collectInstantiations :: Map String (Binding Ann) -> InstantiationMap -> Module Ann -> InstantiationMap
collectInstantiations globalAstMap acc (Module m) =
  (foldl collectTopBind { insts: acc, seenGlobals: Set.empty } m.decls).insts
  where
  modNameStr = unwrap m.name
  -- Qualify free globals once at the top-level boundary. References left
  -- unqualified are lexical locals, including nested let and case bindings.
  collectTopBinding st (Binding _ _ expr) =
    collectExprState globalAstMap modNameStr st (resolveGlobals modNameStr Set.empty expr)
  collectTopBind st = case _ of
    NonRec binding -> collectTopBinding st binding
    Rec bindings -> foldl collectTopBinding st bindings

collectBindState :: Map String (Binding Ann) -> String -> CollectState -> Bind Ann -> CollectState
collectBindState globalAstMap modName st (NonRec binding) = collectBindingState globalAstMap modName st binding
collectBindState globalAstMap modName st (Rec bindings) = foldl (collectBindingState globalAstMap modName) st bindings

collectBindingState :: Map String (Binding Ann) -> String -> CollectState -> Binding Ann -> CollectState
collectBindingState globalAstMap modName st (Binding _ _ expr) = collectExprState globalAstMap modName st expr

getExprAnn :: Expr Ann -> Ann
getExprAnn = case _ of
  ExprVar ann _ -> ann
  ExprLit ann _ -> ann
  ExprApp ann _ _ -> ann
  ExprAbs ann _ _ -> ann
  ExprLet ann _ _ -> ann
  ExprTypeApp ann _ _ -> ann
  ExprCase ann _ _ -> ann
  ExprConstructor ann _ _ _ -> ann
  ExprAccessor ann _ _ -> ann
  ExprUpdate ann _ _ -> ann

inferExprType :: Expr Ann -> Maybe ExprType
inferExprType expr = let (Ann ann) = getExprAnn expr in ann.type

extractFuncType :: ExprType -> Maybe { fArgs :: Array ExprType, fRet :: ExprType }
extractFuncType = case _ of
  Func fArgs fRet -> Just { fArgs, fRet }
  ForAll _ body -> extractFuncType body
  ConstrainedType _ body -> extractFuncType body
  _ -> Nothing

-- Remaining constraints are runtime arguments too. Preserve their position
-- and annotate each generated node with the type at that point in the spine.
etaExpand :: Ann -> ExprType -> Expr Ann -> Expr Ann
etaExpand ann ty expr =
  let
    parameters = Array.mapWithIndex (\index step -> step { ident = Ident ("__eta" <> show index) }) (steps ty)
    typedAnn t = mapAnn (\_ -> t) ann
    applied = foldl
      (\fn parameter -> ExprApp (typedAnn parameter.resultType) fn
        (ExprVar (typedAnn parameter.argType) (Qualified Nothing parameter.ident)))
      expr parameters
  in
    Array.foldr (\parameter body -> ExprAbs (typedAnn parameter.functionType) parameter.ident body) applied parameters
  where
  steps = case _ of
    ForAll _ body -> steps body
    functionType@(ConstrainedType constraints body) -> case Array.uncons constraints of
      Just { head: Tuple name args, tail } ->
        let resultType = if Array.null tail then body else ConstrainedType tail body
        in Array.cons
          { ident: Ident "", argType: ADT (String.joinWith "." name) name args, functionType, resultType }
          (steps resultType)
      Nothing -> steps body
    Func args ret -> Array.mapWithIndex
      (\index argType ->
        { ident: Ident ""
        , argType
        , functionType: Func (Array.drop index args) ret
        , resultType: if index + 1 == Array.length args then ret else Func (Array.drop (index + 1) args) ret
        }) args
    _ -> []

data SpineArg = SpineApp (Expr Ann) | SpineTypeApp ExprType

collectSpine :: Expr Ann -> { f_var :: Expr Ann, spine :: Array SpineArg }
collectSpine = go []
  where
  go acc (ExprApp _ f x) = go (Array.cons (SpineApp x) acc) f
  go acc (ExprTypeApp _ f t) = go (Array.cons (SpineTypeApp t) acc) f
  go acc f = { f_var: f, spine: acc }

getSpineArgs :: Array SpineArg -> Array (Expr Ann)
getSpineArgs = Array.mapMaybe (case _ of
  SpineApp e -> Just e
  _ -> Nothing)

getSpineTypeArgs :: Array SpineArg -> Array ExprType
getSpineTypeArgs = Array.mapMaybe (case _ of
  SpineTypeApp t -> Just t
  _ -> Nothing)

buildSubst :: ExprType -> Array ExprType -> Map String ExprType
buildSubst (ForAll vars body) typeArgs =
  let
    subst1 = Map.fromFoldable (Array.zip vars typeArgs)
    subst2 = buildSubst body (Array.drop (Array.length vars) typeArgs)
  in unionStringImpl stringCompare subst1 subst2
buildSubst (ConstrainedType _ body) typeArgs = buildSubst body typeArgs
buildSubst _ _ = Map.empty

countConstraints :: ExprType -> Int
countConstraints = case _ of
  ConstrainedType constraints body -> Array.length constraints + countConstraints body
  ForAll _ body -> countConstraints body
  _ -> 0

partitionArgs :: ExprType -> Array (Expr Ann) -> { dictArgs :: Array (Expr Ann), normalArgs :: Array (Expr Ann) }
partitionArgs ty args =
  let
    numDicts = countConstraints ty
    dictArgs = Array.take numDicts args
    normalArgs = Array.drop numDicts args
  in
    { dictArgs, normalArgs }

stripStaticConstraints :: Array (Expr Ann) -> ExprType -> ExprType
stripStaticConstraints dictArgs = case _ of
  ConstrainedType constraints body ->
    let
      n = Array.length constraints
      hereDicts = Array.take n dictArgs
      restDicts = Array.drop n dictArgs
      newConstraints = Array.mapMaybe (\(Tuple d c) -> if isStatic d then Nothing else Just c) (Array.zip hereDicts constraints)
      remainingConstraints = Array.drop (Array.length hereDicts) constraints
      finalConstraints = newConstraints <> remainingConstraints
      body' = stripStaticConstraints restDicts body
    in
      if Array.length finalConstraints == 0 then body' else ConstrainedType finalConstraints body'
  ForAll vars body -> ForAll vars (stripStaticConstraints dictArgs body)
  t -> t

-- | PureScript-defined Prelude bindings that have dedicated semantic intrinsics
-- | in `Semantics.Foreign` (required for IEEE-754 `-0.0` negation and `NaN`
-- | ordering comparisons, where Prelude's PureScript bodies diverge from
-- | IEEE-754). Never monomorphize them into renamed clones, so
-- | `coreForeignSemantics` always recognizes them.
isSemanticIntrinsic :: String -> Boolean
isSemanticIntrinsic = case _ of
  "Data.Ring.negate" -> true
  "Data.Ord.lessThan" -> true
  "Data.Ord.lessThanOrEq" -> true
  "Data.Ord.greaterThan" -> true
  "Data.Ord.greaterThanOrEq" -> true
  _ -> false

-- | True for pure data constructors (`ExprConstructor`), newtype identities
-- | (`IsNewtype`), and single-field typeclass dictionary identities
-- | (`IsTypeClassConstructor`). None of these reference callees: PBO already
-- | saturates `ExprConstructor` via `ExternCtor` using call-site types and
-- | erases newtype/dict identities via `isIdentityImplementation`.
isPureConstructorOrNewtype :: Binding Ann -> Boolean
isPureConstructorOrNewtype (Binding (Ann bAnn) _ expr) = case expr of
  ExprConstructor _ _ _ _ -> true
  ExprAbs (Ann eAnn) param (ExprVar _ (Qualified Nothing v)) ->
    v == param
      && ( bAnn.meta == Just IsNewtype
             || bAnn.meta == Just IsTypeClassConstructor
             || eAnn.meta == Just IsNewtype
             || eAnn.meta == Just IsTypeClassConstructor
         )
  _ -> false

collectExpr :: Map String (Binding Ann) -> String -> InstantiationMap -> Expr Ann -> InstantiationMap
collectExpr globalAstMap modName acc expr =
  (collectExprState globalAstMap modName { insts: acc, seenGlobals: Set.empty } expr).insts

collectExprState :: Map String (Binding Ann) -> String -> CollectState -> Expr Ann -> CollectState
collectExprState globalAstMap modName st expr = case expr of
  ExprVar (Ann ann) (Qualified (Just mod) (Ident name)) ->
    let
      qualName = unwrap mod <> "." <> name
    in
      if Set.member qualName st.seenGlobals then st
      else case Map.lookup qualName globalAstMap of
        Just binding@(Binding (Ann bAnn) _ _) ->
          let
            seen' = Set.insert qualName st.seenGlobals
          in
            if isPureConstructorOrNewtype binding || isSemanticIntrinsic qualName then { insts: st.insts, seenGlobals: seen' }
            else case bAnn.type of
              Just t ->
                let
                  instTy = erasePhantomRows (if hasTypeVariables t then defaultToAny t else t)
                  key = compactMangleTypeDefault instTy
                  insts' = insertWithStringImpl stringCompare (\new old -> unionWithStringImpl stringCompare mergeInstantiation new old) qualName (Map.singleton key { instType: instTy, dictArgs: [], normalArgs: [], callers: Set.singleton modName, subst: Map.empty }) st.insts
                in
                  { insts: insts', seenGlobals: seen' }
              Nothing -> { insts: st.insts, seenGlobals: seen' }
        Nothing ->
          case ann.type of
            Just t ->
              let
                instTy = erasePhantomRows (if hasTypeVariables t then defaultToAny t else t)
                key = compactMangleTypeDefault instTy
                insts' = insertWithStringImpl stringCompare (\new old -> unionWithStringImpl stringCompare mergeInstantiation new old) qualName (Map.singleton key { instType: instTy, dictArgs: [], normalArgs: [], callers: Set.singleton modName, subst: Map.empty }) st.insts
              in
                { insts: insts', seenGlobals: st.seenGlobals }
            Nothing -> st
  ExprVar _ (Qualified Nothing _) -> st
  ExprApp _ _ _ ->
    let
      { f_var, spine } = collectSpine expr
      args = getSpineArgs spine
      typeArgs = getSpineTypeArgs spine
      st1 = collectExprState globalAstMap modName st f_var
      st2 = foldl (collectExprState globalAstMap modName) st1 args
    in
      case f_var of
        ExprVar (Ann varAnn) (Qualified (Just mod) (Ident name)) ->
          let
             qualName = unwrap mod <> "." <> name
          in
            case Map.lookup qualName globalAstMap of
              _ | isSemanticIntrinsic qualName -> st2
              Just binding | isPureConstructorOrNewtype binding -> st2
              mbBinding ->
                let
                  genericType = case mbBinding of
                    Just (Binding (Ann bAnn) _ _) -> case bAnn.type of
                      Just t -> t
                      Nothing -> fromMaybe Any varAnn.type
                    Nothing -> fromMaybe Any varAnn.type
                in
                  if not (hasTypeVariables genericType) then st2
                  else
                    let
                      substFromTypeArgs = buildSubst genericType typeArgs
                      unifySpine :: ExprType -> Array (Expr Ann) -> Map String ExprType -> Map String ExprType
                      unifySpine _ [] s = s
                      unifySpine (ForAll _ t) args' s = unifySpine t args' s
                      unifySpine (ConstrainedType constraints t) args' s =
                        let
                          numConstraints = Array.length constraints
                          appliedDicts = Array.take numConstraints args'
                          s1 = foldl (\currentSubst (Tuple (Tuple path cArgs) appliedArg) ->
                            let actualType = case getExprAnn appliedArg of Ann a -> fromMaybe Any a.type
                            in unify (ADT (String.joinWith "." path) path cArgs) actualType currentSubst
                          ) s (Array.zip constraints appliedDicts)
                        in unifySpine t (Array.drop numConstraints args') s1
                      unifySpine (Func paramTypes ret) args' s =
                        let
                          numParams = Array.length paramTypes
                          appliedArgs = Array.take numParams args'
                          remainingArgs = Array.drop numParams args'
                          s1 = foldl (\currentSubst (Tuple paramType appliedArg) ->
                                 let actualType = case getExprAnn appliedArg of Ann a -> fromMaybe Any a.type
                                 in unify paramType actualType currentSubst
                               ) s (Array.zip paramTypes appliedArgs)
                        in
                          unifySpine ret remainingArgs s1
                      unifySpine _ _ s = s
                      subst = unifySpine genericType args substFromTypeArgs
                      stripForAlls = case _ of
                        ForAll _ b -> stripForAlls b
                        x -> x
                      instType = stripQuantifiers (substituteExprType subst (stripForAlls genericType))
                    in
                      if hasTypeVariables instType then st2
                      else
                        let
                          cleanInstType = erasePhantomRows instType
                          cleanSubst = erasePhantomRowsInSubst subst
                          { dictArgs, normalArgs } = partitionArgs genericType args
                          specKey = specializationKey cleanInstType dictArgs normalArgs
                          insts' = insertWithStringImpl stringCompare (\new old -> unionWithStringImpl stringCompare mergeInstantiation new old) qualName (Map.singleton specKey { instType: cleanInstType, dictArgs, normalArgs, callers: Set.singleton modName, subst: cleanSubst }) st2.insts
                        in
                          { insts: insts', seenGlobals: st2.seenGlobals }
        _ -> st2

  ExprLit _ lit -> foldl (collectExprState globalAstMap modName) st lit
  ExprConstructor _ _ _ _ -> st
  ExprAccessor _ e _ -> collectExprState globalAstMap modName st e
  ExprUpdate _ e props -> foldl (collectPropState globalAstMap modName) (collectExprState globalAstMap modName st e) props
  ExprAbs _ _ e -> collectExprState globalAstMap modName st e
  ExprTypeApp _ e _ -> collectExprState globalAstMap modName st e
  ExprCase _ exprs alts -> foldl (collectAltState globalAstMap modName) (foldl (collectExprState globalAstMap modName) st exprs) alts
  ExprLet _ binds e -> foldl (collectBindState globalAstMap modName) (collectExprState globalAstMap modName st e) binds

collectPropState :: Map String (Binding Ann) -> String -> CollectState -> Prop (Expr Ann) -> CollectState
collectPropState globalAstMap modName st (Prop _ e) = collectExprState globalAstMap modName st e

collectAltState :: Map String (Binding Ann) -> String -> CollectState -> CaseAlternative Ann -> CollectState
collectAltState globalAstMap modName st (CaseAlternative _ cg) = case cg of
  Unconditional e -> collectExprState globalAstMap modName st e
  Guarded guards -> foldl (collectGuardState globalAstMap modName) st guards

collectGuardState :: Map String (Binding Ann) -> String -> CollectState -> Guard Ann -> CollectState
collectGuardState globalAstMap modName st (Guard e1 e2) = collectExprState globalAstMap modName (collectExprState globalAstMap modName st e1) e2

collectAllTypes :: Module Ann -> Set ExprType
collectAllTypes (Module m) = foldl (\a b -> collectTypesFromBind b a) Set.empty m.decls

type LocalInstMap = Map Ident { genericType :: ExprType, insts :: Array (Map String ExprType) }

collectLocalExpr :: Set Ident -> Set Ident -> LocalInstMap -> Expr Ann -> LocalInstMap
collectLocalExpr targets recs acc expr = case expr of
  ExprApp ann f arg ->
    let
      spineRec = collectSpine (ExprApp ann f arg)
      f_var = spineRec.f_var
      spine = spineRec.spine
      typeArgs = getSpineTypeArgs spine
      args = getSpineArgs spine
      
      acc1 = case f_var of
        ExprVar _ (Qualified Nothing id) | Set.member id targets && not (Set.member id recs) ->
          let
            genericType = case getExprAnn f_var of Ann a -> fromMaybe Any a.type
            substFromTypeArgs = buildSubst genericType typeArgs
            
            unifySpine :: ExprType -> Array (Expr Ann) -> Map String ExprType -> Map String ExprType
            unifySpine _ [] s = s
            unifySpine (ForAll _ t) args' s = unifySpine t args' s
            unifySpine (ConstrainedType constraints t) args' s =
              let
                numConstraints = Array.length constraints
                appliedDicts = Array.take numConstraints args'
                s1 = foldl (\currentSubst (Tuple (Tuple path cArgs) appliedArg) ->
                  let actualType = case getExprAnn appliedArg of Ann a -> fromMaybe Any a.type
                  in unify (ADT (String.joinWith "." path) path cArgs) actualType currentSubst
                ) s (Array.zip constraints appliedDicts)
              in unifySpine t (Array.drop numConstraints args') s1
            unifySpine (Func paramTypes ret) args' s =
              let
                numParams = Array.length paramTypes
                appliedArgs = Array.take numParams args'
                remainingArgs = Array.drop numParams args'
                s1 = foldl (\currentSubst (Tuple paramType appliedArg) ->
                       let actualType = case getExprAnn appliedArg of Ann a -> fromMaybe Any a.type
                       in unify paramType actualType currentSubst
                     ) s (Array.zip paramTypes appliedArgs)
              in
                unifySpine ret remainingArgs s1
            unifySpine _ _ s = s
            
            finalSubst = unifySpine genericType args substFromTypeArgs
          in
            if not (Map.isEmpty finalSubst) then
              let
                stripForAlls = case _ of
                  ForAll _ b -> stripForAlls b
                  x -> x
                instType = stripQuantifiers (substituteExprType finalSubst (stripForAlls genericType))
              in
                if (hasTypeVariables genericType) && (hasTypeVariables instType && instType == stripForAlls genericType) then
                  acc
                else
                  Map.insertWith (\old new -> { genericType: new.genericType, insts: Array.nub (old.insts <> new.insts) }) id { genericType, insts: [finalSubst] } acc
            else if genericType == Any then
              -- Compiler-generated pattern continuations have no type annotation.
              -- An empty substitution cannot specialize or restore their type;
              -- cloning them at every call duplicates all nested continuations.
              acc
            else
              -- Even if finalSubst is empty, we must record the genericType so it can be restored!
              Map.insertWith (\old new -> { genericType: new.genericType, insts: Array.nub (old.insts <> new.insts) }) id { genericType, insts: [Map.empty] } acc
        _ -> collectLocalExpr targets recs acc f_var
      
      acc2 = foldl (collectLocalExpr targets recs) acc1 args
    in
      acc2
  ExprLit _ lit -> foldl (collectLocalExpr targets recs) acc lit
  ExprConstructor _ _ _ _ -> acc
  ExprAccessor _ e _ -> collectLocalExpr targets recs acc e
  ExprUpdate _ e props -> foldl (\a (Prop _ v) -> collectLocalExpr targets recs a v) (collectLocalExpr targets recs acc e) props
  ExprAbs _ _ e -> collectLocalExpr targets recs acc e
  ExprTypeApp _ e _ -> collectLocalExpr targets recs acc e
  ExprCase _ exprs alts ->
    foldl (\a (CaseAlternative _ cg) -> case cg of
      Unconditional e' -> collectLocalExpr targets recs a e'
      Guarded guards -> foldl (\a2 (Guard e1 e2) -> collectLocalExpr targets recs (collectLocalExpr targets recs a2 e1) e2) a guards
    ) (foldl (collectLocalExpr targets recs) acc exprs) alts
  ExprLet _ binds e -> foldl (\a b -> collectLocalBind targets recs a b) (collectLocalExpr targets recs acc e) binds
  ExprVar _ _ -> acc

collectLocalBind :: Set Ident -> Set Ident -> LocalInstMap -> Bind Ann -> LocalInstMap
collectLocalBind targets recs acc = case _ of
  NonRec (Binding _ _ e) -> collectLocalExpr targets recs acc e
  Rec binds -> 
    let newRecs = Set.fromFoldable (map (\(Binding _ id _) -> id) binds)
        combinedRecs = Set.union recs newRecs
    in foldl (\a (Binding _ _ e) -> collectLocalExpr targets combinedRecs a e) acc binds

collectTypesFromExpr :: Expr Ann -> Set ExprType -> Set ExprType
collectTypesFromExpr expr acc = case expr of
  ExprVar (Ann ann) _ -> maybe acc (\t -> Set.insert t acc) ann.type
  ExprLit (Ann ann) lit -> foldl (\a e -> collectTypesFromExpr e a) (maybe acc (\t -> Set.insert t acc) ann.type) lit
  ExprApp (Ann ann) f arg -> collectTypesFromExpr arg (collectTypesFromExpr f (maybe acc (\t -> Set.insert t acc) ann.type))
  ExprAbs (Ann ann) _ e -> collectTypesFromExpr e (maybe acc (\t -> Set.insert t acc) ann.type)
  ExprLet (Ann ann) binds e -> foldl (\a b -> collectTypesFromBind b a) (collectTypesFromExpr e (maybe acc (\t -> Set.insert t acc) ann.type)) binds
  ExprTypeApp (Ann ann) e _ -> collectTypesFromExpr e (maybe acc (\t -> Set.insert t acc) ann.type)
  ExprCase (Ann ann) exprs alts -> foldl (\a alt -> collectTypesFromAlt alt a) (foldl (flip collectTypesFromExpr) (maybe acc (\t -> Set.insert t acc) ann.type) exprs) alts
  ExprConstructor (Ann ann) _ _ _ -> maybe acc (\t -> Set.insert t acc) ann.type
  ExprAccessor (Ann ann) e _ -> collectTypesFromExpr e (maybe acc (\t -> Set.insert t acc) ann.type)
  ExprUpdate (Ann ann) e props -> foldl (\a (Prop _ v) -> collectTypesFromExpr v a) (collectTypesFromExpr e (maybe acc (\t -> Set.insert t acc) ann.type)) props

collectTypesFromBind :: Bind Ann -> Set ExprType -> Set ExprType
collectTypesFromBind (NonRec (Binding _ _ e)) acc = collectTypesFromExpr e acc
collectTypesFromBind (Rec binds) acc = foldl (\a (Binding _ _ e) -> collectTypesFromExpr e a) acc binds

collectTypesFromAlt :: CaseAlternative Ann -> Set ExprType -> Set ExprType
collectTypesFromAlt (CaseAlternative _ (Unconditional e)) acc = collectTypesFromExpr e acc
collectTypesFromAlt (CaseAlternative _ (Guarded guards)) acc = foldl (\a (Guard e1 e2) -> collectTypesFromExpr e2 (collectTypesFromExpr e1 a)) acc guards

mapAnn :: (ExprType -> ExprType) -> Ann -> Ann
mapAnn f (Ann ann) = Ann (ann { type = map f ann.type })

rewriteExpr :: Map String (Binding Ann) -> Map Ident (Expr Ann) -> Map String (Expr Ann) -> Map String ExprType -> Expr Ann -> Expr Ann
rewriteExpr globalAstMap = rewriteExprUsing (\name -> Map.lookup name globalAstMap)

type BodyLookup = String -> Maybe (Binding Ann)

leadingForAllVars :: ExprType -> Array String
leadingForAllVars = case _ of
  ForAll vars body -> vars <> leadingForAllVars body
  _ -> []

stripRootQuantifiers :: Expr Ann -> Expr Ann
stripRootQuantifiers = case _ of
  ExprVar ann q -> ExprVar (mapAnn stripQuantifiers ann) q
  ExprLit ann lit -> ExprLit (mapAnn stripQuantifiers ann) lit
  ExprApp ann e1 e2 -> ExprApp (mapAnn stripQuantifiers ann) e1 e2
  ExprAbs ann id e -> ExprAbs (mapAnn stripQuantifiers ann) id e
  ExprLet ann binds e -> ExprLet (mapAnn stripQuantifiers ann) binds e
  ExprTypeApp ann e t -> ExprTypeApp (mapAnn stripQuantifiers ann) e t
  ExprCase ann exprs alts -> ExprCase (mapAnn stripQuantifiers ann) exprs alts
  ExprConstructor ann t c ids -> ExprConstructor (mapAnn stripQuantifiers ann) t c ids
  ExprAccessor ann e prop -> ExprAccessor (mapAnn stripQuantifiers ann) e prop
  ExprUpdate ann e props -> ExprUpdate (mapAnn stripQuantifiers ann) e props

rewriteExprUsing :: BodyLookup -> Map Ident (Expr Ann) -> Map String (Expr Ann) -> Map String ExprType -> Expr Ann -> Expr Ann
rewriteExprUsing lookupBody = goLocals
  where
  goLocals locals globalSubst subst = go
    where
    f = substituteExprTypeScoped subst
    go expr = case expr of
      ExprVar ann q@(Qualified mbMod (Ident name)) ->
        let
          qualName = case mbMod of
            Just mod -> unwrap mod <> "." <> name
            Nothing -> name
        in case Map.lookup qualName globalSubst of
          Just newExpr -> newExpr
          Nothing -> 
            let 
              -- A global function's quantifiers belong to its own declaration.
              -- Local polymorphic vars preserve their own ForAll via capture-avoiding
              -- substituteExprType without stripping inner quantifiers.
              newAnn = case mbMod, ann of
                Just _, Ann { type: Just (ForAll _ _) } -> ann
                _, _ -> mapAnn f ann
            in ExprVar newAnn q
      ExprLit ann lit -> ExprLit (mapAnn f ann) (map go lit)
      ExprApp ann e1 e2 -> ExprApp (mapAnn f ann) (go e1) (go e2)
      ExprAbs ann id e -> ExprAbs (mapAnn f ann) id (goLocals (Map.delete id locals) globalSubst subst e)
      ExprLet ann binds e ->
        let
          binds' = map goBind binds
          newLocals = foldl
            ( \acc b -> case b of
                NonRec (Binding _ ident val) -> Map.insert ident val acc
                Rec bs -> foldl (\a (Binding _ ident _) -> Map.delete ident a) acc bs
            )
            locals
            binds'
          e' = goLocals newLocals globalSubst subst e

          foldFn b acc = case b of
            NonRec (Binding _ ident val) ->
              if Set.member ident acc.used then
                { used: Set.union (Set.delete ident acc.used) (collectFreeVars val), binds: Array.cons b acc.binds }
              else
                acc
            Rec bs ->
              let
                bound = foldl (\a (Binding _ ident _) -> Set.insert ident a) Set.empty bs
                isUsed = Array.any (\(Binding _ ident _) -> Set.member ident acc.used) bs
              in
                if isUsed then
                  let
                    usedByRec = foldl (\a (Binding _ _ val) -> Set.union a (collectFreeVars val)) acc.used bs
                    newUsed = Set.difference usedByRec bound
                  in
                    { used: newUsed, binds: Array.cons b acc.binds }
                else
                  acc

          filtered = Array.foldr foldFn { used: collectFreeVars e', binds: [] } binds'
        in
          if Array.length filtered.binds == 0 then e' else ExprLet (mapAnn f ann) filtered.binds e'
      ExprTypeApp ann e t ->
        ExprTypeApp (mapAnn f ann) (go e) (f t)
      ExprCase ann exprs alts ->
        let
          exprs' = map go exprs
        in
          case exprs', alts of
            [ e1 ], [ CaseAlternative [ BinderConstructor _ _ _ [ BinderVar _ ident ] ] (Unconditional e2) ] ->
              case resolveDict e1 of
                Just lit -> goLocals (Map.insert ident (ExprLit (getExprAnn e1) lit) locals) globalSubst subst e2
                Nothing -> ExprCase (mapAnn f ann) exprs' (map goAlt alts)
            _, _ -> ExprCase (mapAnn f ann) exprs' (map goAlt alts)
      ExprConstructor ann t c ids -> ExprConstructor (mapAnn f ann) t c ids
      ExprAccessor ann e prop ->
        let
          e' = go e
        in
          case resolveDict e' of
            Just (LitRecord props) ->
              case Array.find (\(Prop p _) -> p == prop) props of
                Just (Prop _ val) -> go val
                Nothing -> ExprAccessor (mapAnn f ann) e' prop
            Just (LitArray _) ->
              ExprAccessor (mapAnn f ann) e' prop
            _ -> ExprAccessor (mapAnn f ann) e' prop
      ExprUpdate ann e props -> ExprUpdate (mapAnn f ann) (go e) (map goProp props)

    resolveDict :: Expr Ann -> Maybe (Literal (Expr Ann))
    resolveDict e = case e of
      ExprLit _ lit@(LitRecord _) -> Just lit
      ExprApp _ (ExprConstructor _ _ _ _) e' -> resolveDict e'
      ExprVar _ (Qualified mbMod ident) ->
        case mbMod of
          Nothing -> case Map.lookup ident locals of
            Just val -> resolveDict val
            Nothing -> Nothing
          Just (ModuleName mn) ->
            let
              fullName = mn <> "." <> (\(Ident n) -> n) ident
            in
              case lookupBody fullName of
                Just (Binding _ _ val) -> resolveDict (resolveGlobals mn Set.empty val)
                Nothing -> Nothing
      ExprApp _ (ExprVar _ (Qualified _ (Ident ctorName))) arg | String.contains (Pattern "$Dict") ctorName -> resolveDict arg
      _ -> Nothing

    goBind (NonRec b) = NonRec (goBinding b)
    goBind (Rec bs) = Rec (map goBinding bs)

    goBinding (Binding ann id e) =
      let
        ann' = mapAnn f ann
        boundVars = case ann of
          Ann { type: Just ty } -> leadingForAllVars ty
          _ -> []
        innerSubst =
          if Array.null boundVars then subst
          else foldl (flip Map.delete) subst boundVars
      in
        Binding ann' id (goLocals locals globalSubst innerSubst e)

    goAlt (CaseAlternative binders cg) =
      let
        bound = foldl (\acc binder -> Set.union acc (binderIdents binder)) Set.empty binders
        branchLocals = Map.filterKeys (\ident -> not (Set.member ident bound)) locals
        goBranch = goLocals branchLocals globalSubst subst
        goBranchGuard (Unconditional e) = Unconditional (goBranch e)
        goBranchGuard (Guarded guards) = Guarded (map (\(Guard e1 e2) -> Guard (goBranch e1) (goBranch e2)) guards)
      in
        CaseAlternative (map goBinder binders) (goBranchGuard cg)

    goBinder binder = map (mapAnn f) binder

    goProp (Prop p e) = Prop p (go e)


substituteVars :: Map Ident (Expr Ann) -> Expr Ann -> Expr Ann
substituteVars subst = go
  where
  go = case _ of
    ExprVar ann (Qualified Nothing ident) ->
      case Map.lookup ident subst of
        Just e -> e
        Nothing -> ExprVar ann (Qualified Nothing ident)
    ExprVar ann q -> ExprVar ann q
    ExprLit ann lit -> ExprLit ann (map go lit)
    ExprApp ann f arg -> ExprApp ann (go f) (go arg)
    ExprAbs ann ident body ->
      ExprAbs ann ident (substituteVars (Map.delete ident subst) body)
    ExprLet ann binds body ->
      let
        bound = foldl
          ( \acc -> case _ of
              NonRec (Binding _ ident _) -> Set.insert ident acc
              Rec bs -> foldl (\acc2 (Binding _ ident _) -> Set.insert ident acc2) acc bs
          )
          Set.empty
          binds
        subst' = Map.filterKeys (\k -> not (Set.member k bound)) subst
      in
        ExprLet ann
          (map (\b -> case b of
              NonRec (Binding annB ident expr) -> NonRec (Binding annB ident (substituteVars subst' expr))
              Rec bs -> Rec (map (\(Binding annB ident expr) -> Binding annB ident (substituteVars subst' expr)) bs)
          ) binds)
          (substituteVars subst' body)
    ExprConstructor ann t c idents -> ExprConstructor ann t c idents
    ExprTypeApp ann e t -> ExprTypeApp ann (go e) t
    ExprCase ann exprs alts -> ExprCase ann (map go exprs) (map (\(CaseAlternative binders guard) ->
      let
        bound = foldl (\acc binder -> Set.union acc (binderIdents binder)) Set.empty binders
        branchSubst = Map.filterKeys (\ident -> not (Set.member ident bound)) subst
      in CaseAlternative binders (goGuard branchSubst guard)) alts)
    ExprAccessor ann e prop -> ExprAccessor ann (go e) prop
    ExprUpdate ann e props -> ExprUpdate ann (go e) (map (\(Prop p v) -> Prop p (go v)) props)

  goGuard guardSubst (Unconditional e) = Unconditional (substituteVars guardSubst e)
  goGuard guardSubst (Guarded guards) = Guarded (map (\(Guard e1 e2) -> Guard (substituteVars guardSubst e1) (substituteVars guardSubst e2)) guards)

-- The binding signature and its lambda body can use different scoped names
-- for the same type variables. Match the body's own TAST type to the known
-- instantiation before rewriting its annotations and recursive TypeApps.
bodySubstitution :: Instantiation -> Expr Ann -> Map String ExprType
bodySubstitution info expr = case inferExprType expr of
  Just bodyType -> unify bodyType info.instType info.subst
  Nothing -> info.subst

applyStaticArgs :: Array (Expr Ann) -> Array (Expr Ann) -> Expr Ann -> Expr Ann
applyStaticArgs dictArgs normalArgs functionBody =
  go Map.empty (map (Tuple "dict") dictArgs <> map (Tuple "norm") normalArgs) functionBody
  where
  go subst args e = case Array.uncons args of
    Nothing -> substituteVars subst e
    Just { head: Tuple prefix a, tail: as' } ->
      case e of
        ExprLet letAnn binds body ->
          let
            bound = foldl
              ( \acc b -> case b of
                  NonRec (Binding _ id _) -> Set.insert id acc
                  Rec bs -> foldl (\acc2 (Binding _ id _) -> Set.insert id acc2) acc bs
              )
              Set.empty
              binds
            staticFvs = foldl
              (\acc (Tuple _ arg) -> if isStatic arg then Set.union acc (collectFreeVars arg) else acc)
              Set.empty
              args
          in
            if Set.isEmpty (Set.intersection bound staticFvs) then
              let
                subst' = Map.filterKeys (\k -> not (Set.member k bound)) subst
                binds' = map
                  ( \b -> case b of
                      NonRec (Binding annB id rhs) -> NonRec (Binding annB id (substituteVars subst' rhs))
                      Rec bs -> Rec (map (\(Binding annB id rhs) -> Binding annB id (substituteVars subst' rhs)) bs)
                  )
                  binds
                remDicts = Array.mapMaybe (\(Tuple p arg) -> if p == "dict" then Just arg else Nothing) args
                letAnn' = mapAnn (stripStaticConstraints remDicts) letAnn
              in
                ExprLet letAnn' binds' (go subst' args body)
            else
              applyOne subst prefix a as' e
        _ -> applyOne subst prefix a as' e

  applyOne subst prefix a as' e =
    if isStatic a then
      case e of
        ExprAbs ann id b ->
          keepUnused prefix ann id (go (Map.insert id a subst) as' b)
        _ ->
          let
            freshId = Ident ("__eta_" <> prefix <> "_" <> show (Array.length as'))
            ann = getExprAnn e
            etaBody = applyEtaArgument freshId a e
          in
            keepUnused prefix ann freshId (go (Map.insert freshId a subst) as' etaBody)
    else
      case e of
        ExprAbs ann id b ->
          ExprAbs ann id (go (Map.delete id subst) as' b)
        _ ->
          let
            freshId = Ident ("__eta_" <> prefix <> "_" <> show (Array.length as'))
            ann = getExprAnn e
            etaBody = applyEtaArgument freshId a e
          in
            ExprAbs ann freshId (go (Map.delete freshId subst) as' etaBody)

  applyEtaArgument ident arg fn =
    let
      Ann ann = getExprAnn fn
      step = ann.type >>= consumeType
      argAnn = Ann (ann { type = map _.argType step })
      resultAnn = Ann (ann { type = map _.resultType step })
    in
      ExprApp resultAnn fn (ExprVar argAnn (Qualified Nothing ident))
    where
    consumeType = case _ of
      ForAll vars body -> map (\step -> step { resultType = ForAll vars step.resultType }) (consumeType body)
      ConstrainedType constraints body -> case Array.uncons constraints of
        Just { tail } -> Just
          { argType: fromMaybe Any (inferExprType arg)
          , resultType: if Array.null tail then body else ConstrainedType tail body
          }
        Nothing -> consumeType body
      Func paramTypes ret -> case Array.uncons paramTypes of
        Just { head, tail } -> Just
          { argType: head
          , resultType: if Array.null tail then ret else Func tail ret
          }
        Nothing -> consumeType ret
      _ -> Nothing

  -- Normal arguments remain in the caller's spine, so retain each placeholder
  -- in its original position relative to dynamic parameters. Static dictionaries
  -- are removed from the caller's spine and do not need a placeholder.
  keepUnused prefix ann id e =
    if prefix == "norm" then ExprAbs ann (Ident (unwrap id <> "_unused")) e
    else e

getBindIdents :: Array (Bind Ann) -> Array Ident
getBindIdents = Array.concatMap case _ of
  NonRec (Binding _ id _) -> [ id ]
  Rec binds -> map (\(Binding _ id _) -> id) binds

monomorphize :: Map String (Binding Ann) -> InstantiationMap -> Module Ann -> Module Ann
monomorphize globalAstMap instMap = monomorphizeWith globalAstMap (specializationLookup instMap) instMap

-- | Final rewriting reads the global specialization key index, while clone
-- | generation reads payloads only for bindings defined in this module. The
-- | caller must provide every own payload and a complete global lookup; omitting
-- | either is not a conservative cache miss and can change generated calls.
-- | Body lookup remains separate because dictionary unfolding reads definitions.
monomorphizeWith :: Map String (Binding Ann) -> SpecializationLookup -> InstantiationMap -> Module Ann -> Module Ann
monomorphizeWith globalAstMap =
  let lookupOwn name = Map.lookup name globalAstMap
  in monomorphizeUsing lookupOwn lookupOwn

-- | Record every dictionary-unfolding body lookup (including misses).
-- | Own-module clone generation reads its own source binding directly from
-- | `globalAstMap` without polluting `bodyReads`, because a literal edit
-- | inside a specialized function already re-monomorphizes its owner module.
monomorphizeWithReads :: Map String (Binding Ann) -> SpecializationLookup -> InstantiationMap -> Module Ann -> Tuple (Module Ann) (Set String)
monomorphizeWithReads globalAstMap lookup ownInstantiations mod =
  let lookupOwn name = Map.lookup name globalAstMap
  in trackBodyReads globalAstMap \lookupBody -> monomorphizeUsing lookupOwn lookupBody lookup ownInstantiations mod

trackBodyReads :: forall a. Map String (Binding Ann) -> (BodyLookup -> a) -> Tuple a (Set String)
trackBodyReads globalAstMap action = unsafePerformEffect do
  observed <- Ref.new Set.empty
  let lookupBody name = unsafePerformEffect do
        Ref.modify_ (Set.insert name) observed
        pure (Map.lookup name globalAstMap)
  result <- evaluateTracked (\_ -> action lookupBody)
  reads <- Ref.read observed
  pure (Tuple result reads)

monomorphizeUsing :: BodyLookup -> BodyLookup -> SpecializationLookup -> InstantiationMap -> Module Ann -> Module Ann
monomorphizeUsing lookupOwn lookupBody lookup ownInstantiations (Module m) =
  let
    modNameStr = unwrap m.name

    getInjectedBindsFor qualName = case Map.lookup qualName ownInstantiations of
      Just typeMap ->
        let
          processBinding = case lookupOwn qualName of
            Just (Binding ann (Ident name) expr) ->
              Array.mapMaybe
                ( \(Tuple specKey info) ->
                    if hasTypeVariables info.instType then Nothing
                    else
                      let
                        definerMod = case String.split (Pattern ".") qualName of
                          parts -> String.joinWith "." (fromMaybe [] (Array.init parts))
                      in
                        if modNameStr == definerMod then
                          let
                            stripForAlls = case _ of
                              ForAll _ b -> stripForAlls b
                              x -> x
                            substFn t = stripStaticConstraints info.dictArgs (substituteExprType info.subst (stripForAlls t))
                            bodySubst = bodySubstitution info expr

                            exprWithDicts = applyStaticArgs info.dictArgs info.normalArgs (stripRootQuantifiers expr)
                            resolvedExpr = resolveGlobals definerMod Set.empty exprWithDicts

                            -- The call-site type may already omit dictionaries;
                            -- the binding annotation retains the full runtime spine.
                            finalTy = case ann of
                              Ann bindingAnn -> substFn (fromMaybe info.instType bindingAnn.type)

                            -- Recursive calls need the same spine rewrite as other
                            -- calls, including removal of static dictionaries.
                            specializedExpr = monomorphizeExprWith modNameStr lookup Map.empty (rewriteExprUsing lookupBody Map.empty Map.empty bodySubst (stripRootQuantifiers resolvedExpr))

                            etaExpandedExpr = case specializedExpr of
                              ExprAbs _ _ _ -> specializedExpr
                              _ | Array.length info.dictArgs == 0 && Array.length info.normalArgs == 0 -> specializedExpr
                              _ -> etaExpand ann finalTy specializedExpr

                            newName = Ident (name <> "__" <> specKeySuffix specKey)
                            -- Dynamic dictionaries still have runtime parameters.
                            -- Keep their constraints after removing only static ones.
                            -- Emit as NonRec; sortBindingGroups upgrades any
                            -- self- or mutually-recursive specialization to Rec
                            -- while keeping non-recursive specializations inlineable.
                            newBinding = NonRec (Binding (mapAnn substFn ann) newName etaExpandedExpr)
                          in
                            Just newBinding
                        else Nothing
                )
                (Map.toUnfoldable typeMap :: Array _)
            Nothing -> []
        in
          processBinding
      Nothing -> []

    processDecl bind =
      let
        originalBinds = monomorphizeBind modNameStr lookup Map.empty bind
        injectedBinds = case bind of
          NonRec (Binding _ (Ident name) _) -> getInjectedBindsFor (modNameStr <> "." <> name)
          Rec bindings -> Array.concatMap (\(Binding _ (Ident name) _) -> getInjectedBindsFor (modNameStr <> "." <> name)) bindings
      in originalBinds <> injectedBinds

    finalDecls = sortBindingGroups m.name (Array.concatMap processDecl m.decls)
    newIdents = getBindIdents finalDecls
  in
    -- Specialization and dictionary inlining change use counts and lexical
    -- identities. No source certificate survives this public boundary.
    invalidateSourceUsageModule $ Module (m { decls = finalDecls, exports = newIdents })

monomorphizeBind :: String -> SpecializationLookup -> Map Ident (Expr Ann) -> Bind Ann -> Array (Bind Ann)
monomorphizeBind modName lookup localDicts (NonRec binding) =
  [ NonRec (monomorphizeBinding modName lookup localDicts binding) ]
monomorphizeBind modName lookup localDicts (Rec bindings) =
  [ Rec (map (monomorphizeBinding modName lookup localDicts) bindings) ]

monomorphizeBinding :: String -> SpecializationLookup -> Map Ident (Expr Ann) -> Binding Ann -> Binding Ann
monomorphizeBinding modName lookup localDicts (Binding ann (Ident name) expr) =
  Binding ann (Ident name) (monomorphizeExprWith modName lookup localDicts (resolveGlobals modName Set.empty expr))

collectFreeVars :: Expr Ann -> Set Ident
collectFreeVars = case _ of
  ExprVar _ (Qualified Nothing ident) -> Set.singleton ident
  ExprVar _ _ -> Set.empty
  ExprLit _ lit -> foldl (\acc e -> Set.union acc (collectFreeVars e)) Set.empty lit
  ExprApp _ e1 e2 -> Set.union (collectFreeVars e1) (collectFreeVars e2)
  ExprAbs _ ident e -> Set.delete ident (collectFreeVars e)
  ExprLet _ binds e ->
    let
      bound = foldl
        ( \acc b -> case b of
            NonRec (Binding _ ident _) -> Set.insert ident acc
            Rec bs -> foldl (\a (Binding _ ident _) -> Set.insert ident a) acc bs
        )
        Set.empty
        binds
      used = foldl
        ( \acc b -> case b of
            NonRec (Binding _ _ val) -> Set.union acc (collectFreeVars val)
            Rec bs -> foldl (\a (Binding _ _ val) -> Set.union a (collectFreeVars val)) acc bs
        )
        (collectFreeVars e)
        binds
    in
      Set.difference used bound
  ExprTypeApp _ e _ ->
    collectFreeVars e
  ExprCase _ exprs alts ->
    foldl (\acc alt -> Set.union acc (collectFreeVarsAlt alt)) (foldl (\acc e -> Set.union acc (collectFreeVars e)) Set.empty exprs) alts
  ExprConstructor _ _ _ _ -> Set.empty
  ExprAccessor _ e _ -> collectFreeVars e
  ExprUpdate _ e props -> foldl (\acc (Prop _ val) -> Set.union acc (collectFreeVars val)) (collectFreeVars e) props

collectFreeVarsAlt :: CaseAlternative Ann -> Set Ident
collectFreeVarsAlt (CaseAlternative binders cg) =
  let
    bound = foldl (\acc binder -> Set.union acc (binderIdents binder)) Set.empty binders
    used = case cg of
      Unconditional e -> collectFreeVars e
      Guarded guards -> foldl (\acc (Guard g e) -> Set.union acc (Set.union (collectFreeVars g) (collectFreeVars e))) Set.empty guards
  in
    Set.difference used bound

-- A global lookup can establish absence before type substitution. For present
-- globals the returned function answers membership, never reading payloads.
type SpecializationLookup = String -> Maybe (String -> Boolean)

specializationLookup :: InstantiationMap -> SpecializationLookup
specializationLookup instMap name = (\types key -> Map.member key types) <$> Map.lookup name instMap

-- | Compact persisted state can restore membership without decoding any
-- | instantiation expressions belonging to foreign modules.
specializationIndexLookup :: Map String (Set String) -> SpecializationLookup
specializationIndexLookup index name = (\keys key -> Set.member key keys) <$> Map.lookup name index

monomorphizeExprWith :: String -> SpecializationLookup -> Map Ident (Expr Ann) -> Expr Ann -> Expr Ann
monomorphizeExprWith modName lookup localDicts rootExpr = case rootExpr of
  ExprVar ann ident@(Qualified mbMod (Ident name)) ->
    case mbMod of
      Nothing -> case Map.lookup (Ident name) localDicts of
        Just d -> d
        Nothing -> ExprVar ann ident
      _ -> ExprVar ann ident
  expr | isAppOrTypeApp expr ->
    let
      Ann ann = getExprAnn expr
      { f_var, spine } = collectAnnotatedSpine expr
      f_var' = monomorphizeExprWith modName lookup localDicts f_var
      annotatedSpine' = map (\(Tuple appAnn arg) -> Tuple appAnn case arg of
        SpineApp e -> SpineApp (monomorphizeExprWith modName lookup localDicts e)
        SpineTypeApp t -> SpineTypeApp t) spine
      spine' = map (\(Tuple _ arg) -> arg) annotatedSpine'
      transformedExpr = foldl applyAnnotatedSpine f_var' annotatedSpine'

      typeArgs = getSpineTypeArgs spine'
      args' = getSpineArgs spine'
    in
      case f_var' of
        ExprVar (Ann varAnn) (Qualified (Just mod) (Ident name)) | Just hasSpecialization <- lookup (unwrap mod <> "." <> name) ->
          let
             genericType = fromMaybe Any varAnn.type
             substFromTypeArgs = buildSubst genericType typeArgs
             unifyCallSpine _ [] s = s
             unifyCallSpine (ForAll _ t) as s = unifyCallSpine t as s
             unifyCallSpine (ConstrainedType constraints t) as s =
               let
                 numConstraints = Array.length constraints
                 appliedDicts = Array.take numConstraints as
                 s1 = foldl (\currentSubst (Tuple (Tuple path cArgs) appliedArg) ->
                   let actualType = case getExprAnn appliedArg of Ann a -> fromMaybe Any a.type
                   in unify (ADT (String.joinWith "." path) path cArgs) actualType currentSubst
                 ) s (Array.zip constraints appliedDicts)
               in unifyCallSpine t (Array.drop numConstraints as) s1
             unifyCallSpine (Func paramTypes ret) as s =
               let
                 numParams = Array.length paramTypes
                 appliedArgs = Array.take numParams as
                 s1 = foldl (\currentSubst (Tuple paramType appliedArg) ->
                   let actualType = case getExprAnn appliedArg of Ann a -> fromMaybe Any a.type
                   in unify paramType actualType currentSubst
                 ) s (Array.zip paramTypes appliedArgs)
               in unifyCallSpine ret (Array.drop numParams as) s1
             unifyCallSpine _ _ s = s
             subst = unifyCallSpine genericType args' substFromTypeArgs
             stripForAlls = case _ of
               ForAll _ b -> stripForAlls b
               x -> x
             instType = stripQuantifiers (substituteExprType subst (stripForAlls genericType))
          in
             if hasTypeVariables instType then
               transformedExpr
             else
                let
                  cleanInstType = erasePhantomRows instType
                  { dictArgs, normalArgs } = partitionArgs genericType args'
                  specKey = specializationKey cleanInstType dictArgs normalArgs
                in if hasSpecialization specKey then
                    let
                       filteredArgs = Array.filter (\d -> not (isStatic d)) dictArgs <> normalArgs
                       specializedName = Ident (name <> "__" <> specKeySuffix specKey)
                       stripForAlls2 = case _ of
                         ForAll _ b -> stripForAlls2 b
                         x -> x
                       -- varAnn binds the call site's type variables; info.subst
                       -- belongs to the definition and may use different names.
                       substFn t = stripStaticConstraints dictArgs (substituteExprType subst (stripForAlls2 t))
                       newAnn = varAnn { type = map substFn varAnn.type }
                       specializedVar = ExprVar (Ann newAnn) (Qualified (Just mod) specializedName)
                    in
                       rebuildSpecializedCall (Ann ann) specializedVar filteredArgs
                else transformedExpr
        _ -> transformedExpr

  ExprLit ann lit -> ExprLit ann (map (monomorphizeExprWith modName lookup localDicts) lit)
  ExprAbs ann id e -> ExprAbs ann id (monomorphizeExprWith modName lookup (Map.delete id localDicts) e)
  ExprLet ann binds e ->
    let
      newLocalDicts = Array.foldl
        ( \acc b -> case b of
            NonRec (Binding _ id bindExpr) ->
              if isStatic bindExpr then Map.insert id bindExpr acc
              else Map.delete id acc
            Rec bs ->
              foldl (\a (Binding _ id _) -> Map.delete id a) acc bs
        )
        localDicts
        binds

      needsLocalMono :: Binding Ann -> Boolean
      needsLocalMono (Binding (Ann a) (Ident name) _) =
        if String.take 8 name == "$pgfail_" then false
        else case a.type of
          Nothing -> true
          Just Any -> true
          Just (ForAll _ _) -> true
          Just (ConstrainedType _ _) -> true
          Just ty -> hasTypeVariables ty

      boundIds = foldl (\acc -> case _ of
          NonRec b@(Binding _ id _) -> if needsLocalMono b then Set.insert id acc else acc
          Rec bs -> foldl (\a b@(Binding _ id _) -> if needsLocalMono b then Set.insert id a else a) acc bs
        ) Set.empty binds
        
      localInstMap = collectLocalExpr boundIds Set.empty Map.empty (ExprLet ann binds e)
      
    in
      if Map.isEmpty localInstMap then
        ExprLet ann (map (monomorphizeBindLocal modName lookup newLocalDicts) binds) (monomorphizeExprWith modName lookup newLocalDicts e)
      else
        let
          injectType ty expr =
            let
              stripped = stripQuantifiers ty
            in
              case stripped, expr of
                Func paramTypes ret, ExprAbs (Ann a) argId bodyExpr ->
                  if Array.length paramTypes > 1 then
                    let nextTy = Func (Array.drop 1 paramTypes) ret
                    in ExprAbs (Ann (a { type = Just stripped })) argId (injectType nextTy bodyExpr)
                  else if Array.length paramTypes == 1 then
                    ExprAbs (Ann (a { type = Just stripped })) argId (injectType ret bodyExpr)
                  else
                    ExprAbs (Ann (a { type = Just stripped })) argId bodyExpr
                _, ExprAbs (Ann a) argId bodyExpr ->
                  ExprAbs (Ann (a { type = Just stripped })) argId bodyExpr
                _, _ -> expr

          processBinds = foldl (\acc bind -> 
            case bind of
              NonRec b@(Binding bAnn id bExpr) ->
                case Map.lookup id localInstMap of
                  Just { genericType, insts: substList } ->
                     let
                       fixedAnn = case bAnn of Ann a -> Ann (a { type = Just genericType })
                       fixedExpr = injectType genericType bExpr
                       specs = Array.mapMaybe (\substType ->
                           let
                             instType = stripQuantifiers (substituteExprType substType (stripQuantifiers genericType))
                             specKey = compactMangleTypeDefault instType
                             mangledId = Ident (unwrap id <> "__" <> specKeySuffix specKey)
                             specExpr = rewriteExpr Map.empty Map.empty Map.empty substType (stripRootQuantifiers fixedExpr)
                             newBind = Binding (mapAnn (\t -> substituteExprType substType (stripQuantifiers t)) fixedAnn) mangledId specExpr
                           in
                             Just { specKey, mangledId, newBind }
                       ) substList
                       
                       newBinds = [NonRec b] <> map (\s -> NonRec s.newBind) specs
                       polyMapEntry = Map.fromFoldable (map (\s -> Tuple s.specKey s.mangledId) specs)
                     in
                       { binds: acc.binds <> newBinds, polyMap: Map.insert id polyMapEntry acc.polyMap }
                  Nothing -> { binds: Array.snoc acc.binds bind, polyMap: acc.polyMap }
              
              Rec bs ->
                let
                  specs = foldl (\accRec (Binding bAnn id bExpr) ->
                    case Map.lookup id localInstMap of
                      Just { genericType, insts: substList } ->
                         let
                           fixedAnn = case bAnn of Ann a -> Ann (a { type = Just genericType })
                           fixedExpr = injectType genericType bExpr
                           s = Array.mapMaybe (\substType ->
                               let
                                 instType = stripQuantifiers (substituteExprType substType (stripQuantifiers genericType))
                                 specKey = compactMangleTypeDefault instType
                                 mangledId = Ident (unwrap id <> "__" <> specKeySuffix specKey)
                                 specExpr = rewriteExpr Map.empty Map.empty Map.empty substType (stripRootQuantifiers fixedExpr)
                                 newBind = Binding (mapAnn (\t -> substituteExprType substType (stripQuantifiers t)) fixedAnn) mangledId specExpr
                               in
                                 Just { specKey, mangledId, newBind }
                           ) substList
                         in
                           { newBinds: accRec.newBinds <> map _.newBind s
                           , polyMap: Map.insert id (Map.fromFoldable (map (\x -> Tuple x.specKey x.mangledId) s)) accRec.polyMap 
                           }
                      Nothing -> accRec
                  ) { newBinds: [], polyMap: acc.polyMap } bs
                in
                  -- Specialized bodies can still pass the original recursive
                  -- function as a value, so both must share the same scope.
                  if Array.length specs.newBinds > 0 then
                    { binds: Array.snoc acc.binds (Rec (specs.newBinds <> bs)), polyMap: specs.polyMap }
                  else
                    { binds: Array.snoc acc.binds (Rec bs), polyMap: acc.polyMap }
          ) { binds: [], polyMap: Map.empty } binds

          polys = processBinds.polyMap
          
          go expr = case expr of
            ExprApp _ _ _ ->
              let
                spineRec = collectAnnotatedSpine expr
                f_var = spineRec.f_var
                spine = map (\(Tuple _ arg) -> arg) spineRec.spine
                transformedSpine = map (\(Tuple appAnn arg) -> Tuple appAnn case arg of
                  SpineApp e' -> SpineApp (go e')
                  SpineTypeApp t -> SpineTypeApp t) spineRec.spine
                fallback = foldl applyAnnotatedSpine (go f_var) transformedSpine
              in
                case f_var of
                  ExprVar varAnn (Qualified Nothing id) | Just insts <- Map.lookup id polys ->
                    let
                      typeArgs = getSpineTypeArgs spine
                      args = getSpineArgs spine
                      
                      genericType = case getExprAnn f_var of Ann a -> fromMaybe Any a.type
                      substFromTypeArgs = buildSubst genericType typeArgs
                      
                      unifySpine :: ExprType -> Array (Expr Ann) -> Map String ExprType -> Map String ExprType
                      unifySpine _ [] s = s
                      unifySpine (ForAll _ t) args' s = unifySpine t args' s
                      unifySpine (ConstrainedType constraints t) args' s =
                        let
                          numConstraints = Array.length constraints
                          appliedDicts = Array.take numConstraints args'
                          s1 = foldl (\currentSubst (Tuple (Tuple path cArgs) appliedArg) ->
                            let actualType = case getExprAnn appliedArg of Ann a -> fromMaybe Any a.type
                            in unify (ADT (String.joinWith "." path) path cArgs) actualType currentSubst
                          ) s (Array.zip constraints appliedDicts)
                        in unifySpine t (Array.drop numConstraints args') s1
                      unifySpine (Func paramTypes ret) args' s =
                        let
                          numParams = Array.length paramTypes
                          appliedArgs = Array.take numParams args'
                          remainingArgs = Array.drop numParams args'
                          s1 = foldl (\currentSubst (Tuple paramType appliedArg) ->
                                 let actualType = case getExprAnn appliedArg of Ann a -> fromMaybe Any a.type
                                 in unify paramType actualType currentSubst
                               ) s (Array.zip paramTypes appliedArgs)
                        in
                          unifySpine ret remainingArgs s1
                      unifySpine _ _ s = s
                      
                      substType = unifySpine genericType args substFromTypeArgs
                    in
                        let
                          instType = stripQuantifiers (substituteExprType substType (stripQuantifiers genericType))
                          specKey = compactMangleTypeDefault instType
                        in
                          case Map.lookup specKey insts of
                            Just mangledId ->
                              let
                                newVar = ExprVar (mapAnn (\_ -> defaultToAny instType) varAnn) (Qualified Nothing mangledId)
                                valueSpine = Array.filter (\(Tuple _ arg) -> case arg of
                                  SpineApp _ -> true
                                  SpineTypeApp _ -> false) transformedSpine
                              in
                                foldl applyAnnotatedSpine newVar valueSpine
                            Nothing -> fallback
                  _ -> fallback
            ExprLit annLit lit -> ExprLit annLit (map go lit)
            ExprAbs annAbs id e' -> ExprAbs annAbs id (go e')
            ExprLet annLet binds' e' -> ExprLet annLet (map goBind binds') (go e')
            ExprTypeApp annTy e' t -> ExprTypeApp annTy (go e') t
            ExprCase annCase exprs alts -> ExprCase annCase (map go exprs) (map goAlt alts)
            ExprConstructor annCtor t c ids -> ExprConstructor annCtor t c ids
            ExprAccessor annAcc e' prop -> ExprAccessor annAcc (go e') prop
            ExprUpdate annUp e' props -> ExprUpdate annUp (go e') (map goProp props)
            ExprVar _ _ -> expr

          goBind (NonRec (Binding bAnn id e')) = NonRec (Binding bAnn id (go e'))
          goBind (Rec binds') = Rec (map (\(Binding bAnn id e') -> Binding bAnn id (go e')) binds')
          goAlt (CaseAlternative binders cg) = CaseAlternative binders (goCaseGuard cg)
          goCaseGuard (Unconditional e') = Unconditional (go e')
          goCaseGuard (Guarded guards) = Guarded (map (\(Guard e1 e2) -> Guard (go e1) (go e2)) guards)
          goProp (Prop p e') = Prop p (go e')

          rewrittenBinds = map goBind processBinds.binds
          rewrittenE = go e

          -- Prune original polymorphic local bindings whose every call site
          -- was rewritten to a specialized clone, so dead polymorphic loops
          -- do not bloat letrec groups or block inlining / ADT monomorphization.
          polyOriginals = Map.keys polys
          bindFreeVars (Binding _ _ rhs) = collectFreeVars rhs
          polyBindMap = foldl (\acc bn -> case bn of
            NonRec b@(Binding _ id _) | Set.member id polyOriginals -> Map.insert id b acc
            Rec bs -> foldl (\a b@(Binding _ id _) -> if Set.member id polyOriginals then Map.insert id b a else a) acc bs
            _ -> acc
          ) Map.empty rewrittenBinds
          seedLive = foldl (\acc bn -> case bn of
            NonRec b@(Binding _ id _) -> if Set.member id polyOriginals then acc else Set.union acc (bindFreeVars b)
            Rec bs -> foldl (\a b@(Binding _ id _) -> if Set.member id polyOriginals then a else Set.union a (bindFreeVars b)) acc bs
          ) (collectFreeVars rewrittenE) rewrittenBinds
          growLive live =
            let next = foldl (\acc (Tuple id b) ->
                  if Set.member id live then Set.union acc (bindFreeVars b) else acc
                ) live (Map.toUnfoldable polyBindMap :: Array _)
            in if Set.size next == Set.size live then live else growLive next
          liveIds = growLive seedLive
          keepBind (Binding _ id _) = not (Set.member id polyOriginals) || Set.member id liveIds
          prunedBinds = Array.mapMaybe (\bn -> case bn of
            NonRec b -> if keepBind b then Just (NonRec b) else Nothing
            Rec bs ->
              let kept = Array.filter keepBind bs
              in if Array.null kept then Nothing else Just (Rec kept)
          ) rewrittenBinds
        in
          ExprLet ann (map (monomorphizeBindLocal modName lookup newLocalDicts) prunedBinds) (monomorphizeExprWith modName lookup newLocalDicts rewrittenE)
  ExprCase ann exprs alts ->
    let exprs' = map (monomorphizeExprWith modName lookup localDicts) exprs
    in ExprCase ann exprs' (map (monomorphizeAlt modName lookup localDicts <<< staticCaseAliases exprs') alts)
  ExprConstructor ann t c ids -> ExprConstructor ann t c ids
  ExprAccessor ann e prop -> ExprAccessor ann (monomorphizeExprWith modName lookup localDicts e) prop
  ExprUpdate ann e props -> ExprUpdate ann (monomorphizeExprWith modName lookup localDicts e) (map (monomorphizeProp modName lookup localDicts) props)
  _ -> rootExpr
  where
  -- Keep the original head boundary and each application's TAST annotation.
  collectAnnotatedSpine = go []
    where
    go spine = case _ of
      ExprApp ann fn arg -> go (Array.cons (Tuple ann (SpineApp arg)) spine) fn
      ExprTypeApp ann fn ty -> go (Array.cons (Tuple ann (SpineTypeApp ty)) spine) fn
      head -> { f_var: head, spine }

  -- Reuse transformed arguments when no specialization applies.
  applyAnnotatedSpine fn (Tuple ann arg) = case arg of
    SpineApp e -> ExprApp ann fn e
    SpineTypeApp t -> ExprTypeApp ann fn t

  isAppOrTypeApp (ExprApp _ _ _) = true
  isAppOrTypeApp (ExprTypeApp _ _ _) = true
  isAppOrTypeApp _ = false

monomorphizeBindLocal :: String -> SpecializationLookup -> Map Ident (Expr Ann) -> Bind Ann -> Bind Ann
monomorphizeBindLocal modName lookup localDicts (NonRec b) = NonRec (monomorphizeBindingLocal modName lookup localDicts b)
monomorphizeBindLocal modName lookup localDicts (Rec bs) = Rec (map (monomorphizeBindingLocal modName lookup localDicts) bs)

monomorphizeBindingLocal :: String -> SpecializationLookup -> Map Ident (Expr Ann) -> Binding Ann -> Binding Ann
monomorphizeBindingLocal modName lookup localDicts (Binding ann id e) =
  Binding ann id (monomorphizeExprWith modName lookup localDicts e)

-- A variable pattern aliases its corresponding scrutinee exactly. Retain the
-- case and its evaluation order, while exposing closed static arguments to
-- recursive specialization. substituteVars respects nested lexical binders.
staticCaseAliases :: Array (Expr Ann) -> CaseAlternative Ann -> CaseAlternative Ann
staticCaseAliases exprs (CaseAlternative binders guard) =
  let
    aliases = foldl (\acc (Tuple binder expr) -> case binder of
      BinderVar _ ident | isStatic expr -> Map.insert ident expr acc
      _ -> acc) Map.empty (Array.zip binders exprs)
  in if Map.isEmpty aliases then CaseAlternative binders guard
     else
       let
         rewrite = substituteVars aliases
         guard' = case guard of
           Unconditional expr -> Unconditional (rewrite expr)
           Guarded guards -> Guarded (map (\(Guard condition expr) -> Guard (rewrite condition) (rewrite expr)) guards)
       in CaseAlternative binders guard'

monomorphizeAlt :: String -> SpecializationLookup -> Map Ident (Expr Ann) -> CaseAlternative Ann -> CaseAlternative Ann
monomorphizeAlt modName lookup localDicts (CaseAlternative binders cg) =
  let
    bound = foldl (\acc binder -> Set.union acc (binderIdents binder)) Set.empty binders
    branchDicts = Map.filterKeys (\ident -> not (Set.member ident bound)) localDicts
  in
    CaseAlternative binders (monomorphizeCaseGuard modName lookup branchDicts cg)

monomorphizeCaseGuard :: String -> SpecializationLookup -> Map Ident (Expr Ann) -> CaseGuard Ann -> CaseGuard Ann
monomorphizeCaseGuard modName lookup localDicts (Unconditional e) = Unconditional (monomorphizeExprWith modName lookup localDicts e)
monomorphizeCaseGuard modName lookup localDicts (Guarded guards) = Guarded (map (monomorphizeGuard modName lookup localDicts) guards)

monomorphizeGuard :: String -> SpecializationLookup -> Map Ident (Expr Ann) -> Guard Ann -> Guard Ann
monomorphizeGuard modName lookup localDicts (Guard e1 e2) = Guard (monomorphizeExprWith modName lookup localDicts e1) (monomorphizeExprWith modName lookup localDicts e2)

monomorphizeProp :: String -> SpecializationLookup -> Map Ident (Expr Ann) -> Prop (Expr Ann) -> Prop (Expr Ann)
monomorphizeProp modName lookup localDicts (Prop p e) = Prop p (monomorphizeExprWith modName lookup localDicts e)

rebuildSpecializedCall :: Ann -> Expr Ann -> Array (Expr Ann) -> Expr Ann
rebuildSpecializedCall (Ann sourceAnn) f args = Array.foldl applyArgument f args
  where
  -- Each application consumes one remaining runtime parameter. In particular,
  -- a partial application must not inherit the saturated call's result type.
  applyArgument acc arg =
    let resultType = inferExprType acc >>= consumeArgument
    in ExprApp (Ann (sourceAnn { type = resultType })) acc arg

  consumeArgument = case _ of
    ForAll _ body -> consumeArgument body
    ConstrainedType constraints body -> case Array.uncons constraints of
      Just { tail } -> Just (if Array.null tail then body else ConstrainedType tail body)
      Nothing -> consumeArgument body
    Func params result -> case Array.uncons params of
      Just { tail } -> Just (if Array.null tail then result else Func tail result)
      Nothing -> consumeArgument result
    _ -> Nothing

hasTypeVariables :: ExprType -> Boolean
hasTypeVariables = go Set.empty
  where
  go bound = case _ of
    TypeVar v ->
      if not (Set.isEmpty bound) && Set.member v bound then false
      else if v == "gopurs_runtime.Value" then false
      else
        let c = String.take 1 v
        in c == String.toLower c
    Func args ret -> anyTy bound args || go bound ret
    Array t -> go bound t
    Record row -> go bound row
    Row props tail ->
      anyProp bound props || maybe false (go bound) tail
    TypeApp c args -> go bound c || anyTy bound args
    ForAll _ body -> go bound body
    TypeLam vars body -> go (foldl (flip Set.insert) bound vars) body
    ConstrainedType constraints body -> anyCon bound constraints || go bound body
    Int -> false
    String -> false
    Char -> false
    Number -> false
    Boolean -> false
    Unit -> false
    TypeLevelString _ -> false
    ADT _ _ args -> anyTy bound args
    Any -> true

  anyTy bound xs = loop 0
    where
    n = Array.length xs
    loop i
      | i >= n = false
      | otherwise = case Array.index xs i of
          Nothing -> false
          Just x -> if go bound x then true else loop (i + 1)

  anyProp bound xs = loop 0
    where
    n = Array.length xs
    loop i
      | i >= n = false
      | otherwise = case Array.index xs i of
          Nothing -> false
          Just (Tuple _ v) -> if go bound v then true else loop (i + 1)

  anyCon bound xs = loop 0
    where
    n = Array.length xs
    loop i
      | i >= n = false
      | otherwise = case Array.index xs i of
          Nothing -> false
          Just (Tuple _ a) -> if anyTy bound a then true else loop (i + 1)

-- Local specialization keeps dictionary arguments at runtime. Remove only
-- quantifiers so applying a dictionary still leaves the ordinary function.
stripQuantifiers :: ExprType -> ExprType
stripQuantifiers (ForAll _ t) = stripQuantifiers t
stripQuantifiers t = t

resolveGlobals :: String -> Set Ident -> Expr Ann -> Expr Ann
resolveGlobals definerMod = go
  where
  go bound = case _ of
    ExprVar ann (Qualified Nothing ident) ->
      if Set.member ident bound then
        ExprVar ann (Qualified Nothing ident)
      else
        ExprVar ann (Qualified (Just (ModuleName definerMod)) ident)
    ExprVar ann q -> ExprVar ann q
    ExprAbs ann ident body ->
      ExprAbs ann ident (go (Set.insert ident bound) body)
    ExprApp ann f arg ->
      ExprApp ann (go bound f) (go bound arg)
    ExprLet ann binds body ->
      let
        bound' = foldl
          ( \acc -> case _ of
              NonRec (Binding _ ident _) -> Set.insert ident acc
              Rec bs -> foldl (\acc2 (Binding _ ident _) -> Set.insert ident acc2) acc bs
          )
          bound
          binds
        binds' = map
          ( \b -> case b of
              NonRec (Binding annB ident expr) -> NonRec (Binding annB ident (go bound' expr))
              Rec bs -> Rec (map (\(Binding annB ident expr) -> Binding annB ident (go bound' expr)) bs)
          )
          binds
      in
        ExprLet ann binds' (go bound' body)
    ExprConstructor ann t c idents ->
      ExprConstructor ann t c idents
    ExprTypeApp ann e t ->
      ExprTypeApp ann (go bound e) t
    ExprCase ann exprs alts ->
      ExprCase ann (map (go bound) exprs)
        ( map
            ( \(CaseAlternative binders guard) ->
                let
                  binders' = map (resolveGlobalsBinder definerMod) binders
                  bound' = foldl (\acc binder -> Set.union (binderIdents binder) acc) bound binders'

                  goGuard cgGuard = case cgGuard of
                    Unconditional e -> Unconditional (go bound' e)
                    Guarded guards -> Guarded (map (\(Guard g e) -> Guard (go bound' g) (go bound' e)) guards)

                in
                  CaseAlternative binders' (goGuard guard)
            )
            alts
        )
    ExprAccessor ann expr p -> ExprAccessor ann (go bound expr) p
    ExprUpdate ann expr updates -> ExprUpdate ann (go bound expr) (map (\(Prop p e) -> Prop p (go bound e)) updates)
    ExprLit ann lit -> ExprLit ann (map (go bound) lit)

resolveGlobalsBinder :: String -> Binder Ann -> Binder Ann
resolveGlobalsBinder definerMod = case _ of
  BinderConstructor ann t c binders ->
    let
      t' = case t of
        Qualified Nothing pn -> Qualified (Just (ModuleName definerMod)) pn
        _ -> t
      c' = case c of
        Qualified Nothing id -> Qualified (Just (ModuleName definerMod)) id
        _ -> c
    in
      BinderConstructor ann t' c' (map (resolveGlobalsBinder definerMod) binders)
  BinderNamed ann ident b -> BinderNamed ann ident (resolveGlobalsBinder definerMod b)
  BinderLit ann lit -> BinderLit ann (map (resolveGlobalsBinder definerMod) lit)
  b -> b

binderIdents :: forall a. Binder a -> Set Ident
binderIdents = case _ of
  BinderVar _ ident -> Set.singleton ident
  BinderConstructor _ _ _ binders -> foldl (\acc b -> Set.union (binderIdents b) acc) Set.empty binders
  BinderNamed _ ident binder -> Set.insert ident (binderIdents binder)
  BinderLit _ lit -> foldl (\acc b -> Set.union (binderIdents b) acc) Set.empty lit
  _ -> Set.empty

-- Map.insertWith passes the existing value first: preserve its payload and
-- union callers, whether collecting directly or replaying a cached contribution.
mergeInstantiation :: Instantiation -> Instantiation -> Instantiation
mergeInstantiation first next = first { callers = Set.union first.callers next.callers }

mergeInstantiations :: InstantiationMap -> InstantiationMap -> InstantiationMap
mergeInstantiations = unionWithStringImpl stringCompare (unionWithStringImpl stringCompare mergeInstantiation)

-- Conservative dependencies of monomorphizeExpr, including globals in local
-- dictionaries and static arguments. Local specialization only introduces local
-- names; every global it can consult comes from this prepared expression.
collectDependencies :: Expr Ann -> Set String
collectDependencies = go Set.empty
  where
  go acc = case _ of
    ExprVar _ (Qualified (Just mod) (Ident name)) -> Set.insert (unwrap mod <> "." <> name) acc
    ExprVar _ _ -> acc
    ExprLit _ lit -> foldl go acc lit
    ExprConstructor _ _ _ _ -> acc
    ExprApp _ f x -> go (go acc f) x
    ExprTypeApp _ e _ -> go acc e
    ExprAbs _ _ e -> go acc e
    ExprAccessor _ e _ -> go acc e
    ExprUpdate _ e props -> foldl (\a (Prop _ v) -> go a v) (go acc e) props
    ExprLet _ binds e -> foldl goBind (go acc e) binds
    ExprCase _ exprs alts -> foldl goAlt (foldl go acc exprs) alts
  goBind acc = case _ of
    NonRec (Binding _ _ e) -> go acc e
    Rec binds -> foldl (\a (Binding _ _ e) -> go a e) acc binds
  goAlt acc (CaseAlternative _ guard) = case guard of
    Unconditional e -> go acc e
    Guarded guards -> foldl (\a (Guard g e) -> go (go a g) e) acc guards

specializationCount :: InstantiationMap -> String -> Int
specializationCount instantiations name = maybe 0 Map.size (Map.lookup name instantiations)

-- Within one transitiveCollect call keys only grow, and globalAstMap is fixed.
-- Equal cardinalities therefore imply equal key sets. Payload/caller changes
-- cannot affect monomorphizeExpr, which only tests membership of those keys.
sameDependencySizes :: InstantiationMap -> Map String Int -> Boolean
sameDependencySizes instantiations dependencies = Array.all
  (\(Tuple name size) -> specializationCount instantiations name == size)
  (Map.toUnfoldable dependencies :: Array _)

-- Membership is monotone within this fixed point. Successful lookups remain
-- successful; only a previously missing global or specialization can invalidate
-- a cached result. Unrelated new keys under Inl/Inr must not invalidate a large
-- generic representation just because its conservative dependency size changed.
type SpecializationReads = Map String (Maybe (Set String))

sameLookupResults :: InstantiationMap -> SpecializationReads -> Boolean
sameLookupResults instantiations = foldrWithIndex
  (\name misses valid -> valid && case misses of
    Nothing -> not (Map.member name instantiations)
    Just keys -> case Map.lookup name instantiations of
      Nothing -> true
      Just types -> foldl (\unchanged key -> unchanged && not (Map.member key types)) true keys)
  true

samePreparedDependencies :: InstantiationMap -> Tuple (Map String Int) SpecializationReads -> Boolean
samePreparedDependencies instantiations (Tuple sizes lookups) =
  sameDependencySizes instantiations sizes || sameLookupResults instantiations lookups

-- Keep the entire tracked evaluation sequenced before reading observations.
-- This opaque Effect boundary prevents pure inlining/arity raising from moving
-- the recursive transform past the final Ref.read.
foreign import evaluateTracked :: forall a. (Unit -> a) -> Effect a

-- Reuse Tuple and the existing prepared-record field set. Adding a global
-- runtime Value record variant perturbs otherwise unchanged later compiler
-- phases under the frozen profile; this experiment isolates that layout cost.
specializeTracked :: String -> InstantiationMap -> Expr Ann -> Tuple (Expr Ann) SpecializationReads
specializeTracked modName instantiations original = unsafePerformEffect do
  observed <- Ref.new Map.empty
  let
    lookup name = case Map.lookup name instantiations of
      Nothing -> unsafePerformEffect do
        Ref.modify_ (\seen -> if Map.member name seen then seen else Map.insert name Nothing seen) observed
        pure Nothing
      Just types -> Just \key ->
        if Map.member key types then true
        else unsafePerformEffect do
          Ref.modify_ (\seen -> case Map.lookup name seen of
            Just (Just keys) | Set.member key keys -> seen
            Just (Just keys) -> Map.insert name (Just (Set.insert key keys)) seen
            Just Nothing -> seen
            Nothing -> Map.insert name (Just (Set.singleton key)) seen) observed
          pure false
  expr <- evaluateTracked (\_ -> monomorphizeExprWith modName lookup Map.empty original)
  lookups <- Ref.read observed
  pure (Tuple expr lookups)

transitiveCollect :: Map String (Binding Ann) -> InstantiationMap -> InstantiationMap
transitiveCollect globalAstMap initialMap =
  unwrap $ transitiveCollectWith (Identity <<< map (\job -> job unit)) globalAstMap initialMap

-- | Evaluate a round's independent jobs, returning results in input order.
-- | Jobs only read immutable snapshots. The ordered merge and the barrier
-- | between fixed-point rounds remain here, independently of the dispatcher.
transitiveCollectWith
  :: forall m
   . MonadRec m
  => (Array (Unit -> TransitiveResult) -> m (Array TransitiveResult))
  -> Map String (Binding Ann)
  -> InstantiationMap
  -> m InstantiationMap
transitiveCollectWith runJobs globalAstMap initialMap =
  _.instantiations <$> transitiveCollectWithReads runJobs globalAstMap initialMap

transitiveCollectWithReads
  :: forall m
   . MonadRec m
  => (Array (Unit -> TransitiveResult) -> m (Array TransitiveResult))
  -> Map String (Binding Ann)
  -> InstantiationMap
  -> m { instantiations :: InstantiationMap, bodyReads :: Set String }
transitiveCollectWithReads = transitiveCollectEligibleWithReads (const true)

transitiveCollectEligibleWithReads
  :: forall m
   . MonadRec m
  => (String -> Boolean)
  -> (Array (Unit -> TransitiveResult) -> m (Array TransitiveResult))
  -> Map String (Binding Ann)
  -> InstantiationMap
  -> m { instantiations :: InstantiationMap, bodyReads :: Set String }
transitiveCollectEligibleWithReads isEligible runJobs globalAstMap initialMap =
  tailRecM loop
    { prepared: Map.empty
    , instantiations: initialMap
    , callers: countCallers initialMap
    }
  where
  finish instantiations prepared =
    { instantiations
    , bodyReads: foldl (\reads entry -> Set.union reads entry.bodyReads) Set.empty prepared
    }

  loop :: TransitiveState -> m (Step TransitiveState { instantiations :: InstantiationMap, bodyReads :: Set String })
  loop { prepared, instantiations: currentMap, callers: callers1 } = do
    let
      -- Foreign declarations and barrier-excluded definitions will not emit
      -- specializations. Keep their collected type information and traverse
      -- their bodies in `jobs`, but never rewrite calls into nonexistent
      -- specialized names inside another specialization's static arguments.
      specializationMap = Map.filterKeys (\name -> not (isSemanticIntrinsic name) && Map.member name globalAstMap && isEligible name) currentMap
      -- Only entries that can still contribute get a job. Foreign/intrinsic
      -- names, typed-only instantiations and caller-less entries can only
      -- return `Nothing`; filtering them here means skipped entries cost
      -- neither the `definerMod` split nor a prepared-cache lookup, round
      -- after round.
      jobs = Array.concatMap
        ( \(Tuple qualName typeMap) ->
            if isSemanticIntrinsic qualName then []
            else case Map.lookup qualName globalAstMap of
              Nothing -> []
              Just binding | isPureConstructorOrNewtype binding -> []
              Just binding ->
                Array.mapMaybe
                  ( \(Tuple specKey info) ->
                      if hasTypeVariables info.instType || Set.isEmpty info.callers then Nothing
                      else Just (\_ -> collectEntry specializationMap prepared binding qualName specKey info)
                  )
                  (Map.toUnfoldable typeMap :: Array _)
        )
        (Map.toUnfoldable currentMap :: Array _)
    results <- runJobs jobs
    if Array.all settledResult results then
      -- Every contribution is `Nothing` or a reused cache hit, and a reused
      -- contribution is exactly what `currentMap` already holds (it was merged
      -- when first computed, dependency sizes still match and caller sets only
      -- grow): `mergeResult` would be the identity. Skip the fold, the final
      -- round's discarded merge and both caller scans.
      pure (Done (finish currentMap prepared))
    else do
      let
        collected = Array.foldl mergeResult
          { prepared, instantiations: currentMap, callers: callers1 }
          results
        newMap = collected.instantiations
        callers2 = countCallers newMap
      pure $ if callers1 == callers2 then Done (finish currentMap collected.prepared) else Loop (collected { callers = callers2 })

  -- `Nothing` jobs and replayed cache hits cannot change the map.
  settledResult :: TransitiveResult -> Boolean
  settledResult = case _ of
    Nothing -> true
    Just { reused } -> reused

  collectEntry :: InstantiationMap -> PreparedInstantiations -> Binding Ann -> String -> String -> Instantiation -> TransitiveResult
  collectEntry specializationMap prepared (Binding _ _ expr) qualName specKey info =
    let
      cacheKey = Tuple qualName specKey
      previous = case Map.lookup cacheKey prepared of
        Just old | sameInstantiationInputs old.info info -> Just old
        _ -> Nothing
    in
      case previous of
        Just cached | samePreparedDependencies specializationMap cached.dependencies ->
          Just { key: cacheKey, entry: cached, reused: true }
        _ ->
          let
            definerMod = definerModuleOf qualName
            Tuple substitutedExpr bodyReads = case previous of
              Just cached -> Tuple cached.expr cached.bodyReads
              Nothing ->
                let
                  bodySubst = bodySubstitution info expr
                  exprWithDicts = applyStaticArgs info.dictArgs info.normalArgs (stripRootQuantifiers expr)
                  resolvedExpr = resolveGlobals definerMod Set.empty exprWithDicts
                in trackBodyReads globalAstMap \lookupBody ->
                    rewriteExprUsing lookupBody Map.empty Map.empty bodySubst (stripRootQuantifiers resolvedExpr)
            dependencies = case previous of
              Just cached -> case cached.dependencies of
                Tuple sizes _ -> mapWithIndex (\name _ -> specializationCount specializationMap name) sizes
              Nothing -> Map.fromFoldable (map (\name -> Tuple name (specializationCount specializationMap name)) (Set.toUnfoldable (collectDependencies substitutedExpr) :: Array String))
            Tuple specializedExpr lookups = specializeTracked definerMod specializationMap substitutedExpr
            entry =
              { info
              , expr: substitutedExpr
              , dependencies: Tuple dependencies lookups
              , contribution: collectExpr globalAstMap definerMod Map.empty specializedExpr
              , bodyReads
              }
          in
            Just { key: cacheKey, entry, reused: false }

  -- Do not re-merge a contribution a previous round already merged: while its
  -- dependency key sizes hold, the cached contribution is identical, and caller
  -- sets only grow, so the union would be the identity.
  mergeResult :: TransitiveState -> TransitiveResult -> TransitiveState
  mergeResult acc = case _ of
    Nothing -> acc
    Just { key, entry, reused }
      | reused -> acc
      | otherwise ->
          { instantiations: mergeInstantiations acc.instantiations entry.contribution
          , prepared: Map.insert key entry acc.prepared
          , callers: acc.callers
          }

  -- One indexed fold per map: no `Map.toUnfoldable` tuple array per round.
  countCallers :: InstantiationMap -> Int
  countCallers = foldrWithIndex
    (\_ typeMap acc -> acc + foldrWithIndex (\_ info a -> a + Set.size info.callers) 0 typeMap)
    0
