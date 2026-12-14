-- | Moteur de Substitution (Substitute.purs)
-- | S'occupe du remplacement (substitution) des variables dans l'AST lors des phases d'inlining et de monomorphisation.
-- | Inclut des algorithmes pour l'alpha-renommage (renommer des variables locales de manière unique) garantissant qu'aucune variable capturée ne rentre en conflit avec une variable globale (shadowing).

module PureScript.Backend.Optimizer.Substitute (unify, substituteExprType, substituteExprTypeScoped, setTcoExprType, setBackendSyntaxType, substituteAst, mapTcoExprTypes) where

import Prelude

import Data.Array as Array
import Data.Foldable (foldl)
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe)
import Data.Newtype (unwrap)
import Data.Tuple (Tuple(..))
import PureScript.Backend.Optimizer.Codegen.Tco (TcoExpr(..))
import PureScript.Backend.Optimizer.CoreFn (ExprType(..), Ident(..), Literal(..), Prop(..), Qualified(..))
import PureScript.Backend.Optimizer.Syntax (BackendEffect(..), BackendOperator(..), BackendSyntax(Var, Local, Lit, App, Abs, UncurriedApp, UncurriedAbs, UncurriedEffectApp, UncurriedEffectAbs, Accessor, Update, CtorSaturated, CtorDef, LetRec, Let, EffectBind, EffectPure, EffectDefer, Branch, PrimOp, PrimEffect, PrimUndefined, Fail, Typed), Pair(..))
import PureScript.Backend.Optimizer.Syntax as Syn
import PureScript.Backend.Optimizer.TypeSubstitution as TypeSubstitution

unify :: ExprType -> ExprType -> Map String ExprType -> Map String ExprType
unify (ForAll _ t1) t2 subst = unify t1 t2 subst
unify t1 (ForAll _ t2) subst = unify t1 t2 subst
unify (ConstrainedType cs1 t1) (ConstrainedType cs2 t2) subst =
  let
    acc' =
      if Array.length cs1 == Array.length cs2 then
        foldl
          ( \acc (Tuple (Tuple c1 a1) (Tuple c2 a2)) ->
              if c1 == c2 then
                foldl (\a (Tuple x y) -> unify x y a) acc (Array.zip a1 a2)
              else
                acc
          )
          subst
          (Array.zip cs1 cs2)
      else
        subst
  in
    unify t1 t2 acc'
unify (ConstrainedType _ t1) t2 subst = unify t1 t2 subst
unify t1 (ConstrainedType _ t2) subst = unify t1 t2 subst
unify (Func [] ret1) t2 subst = unify ret1 t2 subst
unify t1 (Func [] ret2) subst = unify t1 ret2 subst
unify (Func args1 ret1) (Func args2 ret2) subst =
  let
    len1 = Array.length args1
    len2 = Array.length args2
    acc' = foldl (\acc'' (Tuple t1 t2) -> unify t1 t2 acc'') subst (Array.zip args1 args2)
  in
    if len1 == len2 then
      unify ret1 ret2 acc'
    else if len1 < len2 then
      unify ret1 (Func (Array.drop len1 args2) ret2) acc'
    else
      unify (Func (Array.drop len2 args1) ret1) ret2 acc'
unify (TypeVar a) concrete acc =
  case Map.lookup a acc of
    Just existing | existing /= Any -> acc
    _ -> Map.insert a concrete acc
unify (Array t1) (Array t2) acc = unify t1 t2 acc
unify (Record row1) (Record row2) acc = unify row1 row2 acc
unify (Row props1 mbTail1) (Row props2 mbTail2) acc =
  let
    p2Map = Map.fromFoldable props2
    acc1 = foldl (\acc' (Tuple lbl t1) -> case Map.lookup lbl p2Map of
      Just t2 -> unify t1 t2 acc'
      Nothing -> acc'
    ) acc props1
  in
    case mbTail1 of
      Just tail1 ->
        let
          p1Map = Map.fromFoldable props1
          remaining = Array.filter (\(Tuple lbl _) -> not (Map.member lbl p1Map)) props2
        in
          unify tail1 (Row remaining mbTail2) acc1
      Nothing -> acc1
unify (TypeApp c1 a1) (TypeApp c2 a2) acc =
  let
    len1 = Array.length a1
    len2 = Array.length a2
  in
    if len1 == len2 then
      foldl (\acc' (Tuple t1 t2) -> unify t1 t2 acc') (unify c1 c2 acc) (Array.zip a1 a2)
    else if len1 < len2 then
      let
        split = len2 - len1
        c2' = TypeApp c2 (Array.take split a2)
      in
        foldl (\acc' (Tuple t1 t2) -> unify t1 t2 acc') (unify c1 c2' acc) (Array.zip a1 (Array.drop split a2))
    else
      let
        split = len1 - len2
        c1' = TypeApp c1 (Array.take split a1)
      in
        foldl (\acc' (Tuple t1 t2) -> unify t1 t2 acc') (unify c1' c2 acc) (Array.zip (Array.drop split a1) a2)
unify (TypeApp c1 a1) (ADT name path a2) acc =
  let
    len1 = Array.length a1
    len2 = Array.length a2
  in
    if len1 <= len2 then
      let
        split = len2 - len1
        c2 = ADT name path (Array.take split a2)
      in
        foldl (\acc' (Tuple t1 t2) -> unify t1 t2 acc') (unify c1 c2 acc) (Array.zip a1 (Array.drop split a2))
    else
      acc
unify (ADT name path a1) (TypeApp c2 a2) acc =
  let
    len1 = Array.length a1
    len2 = Array.length a2
  in
    if len2 <= len1 then
      let
        split = len1 - len2
        c1 = ADT name path (Array.take split a1)
      in
        foldl (\acc' (Tuple t1 t2) -> unify t1 t2 acc') (unify c1 c2 acc) (Array.zip (Array.drop split a1) a2)
    else
      acc
unify (TypeApp c1 [ t1 ]) (Array t2) acc =
  unify t1 t2 (unify c1 (ADT "Prim.Array" [ "Prim", "Array" ] []) acc)
unify (Array t1) (TypeApp c2 [ t2 ]) acc =
  unify t1 t2 (unify (ADT "Prim.Array" [ "Prim", "Array" ] []) c2 acc)
unify (TypeApp c1 [ a1, b1 ]) (Func args2 ret2) acc =
  case Array.uncons args2 of
    Just { head: a2, tail: rest2 } ->
      let b2 = if Array.null rest2 then ret2 else Func rest2 ret2
      in unify b1 b2 (unify a1 a2 (unify c1 (ADT "Prim.Function" [ "Prim", "Function" ] []) acc))
    Nothing -> acc
unify (Func args1 ret1) (TypeApp c2 [ a2, b2 ]) acc =
  case Array.uncons args1 of
    Just { head: a1, tail: rest1 } ->
      let b1 = if Array.null rest1 then ret1 else Func rest1 ret1
      in unify b1 b2 (unify a1 a2 (unify (ADT "Prim.Function" [ "Prim", "Function" ] []) c2 acc))
    Nothing -> acc
unify (TypeApp c1 [ r1 ]) (Record r2) acc =
  unify r1 r2 (unify c1 (ADT "Prim.Record" [ "Prim", "Record" ] []) acc)
unify (Record r1) (TypeApp c2 [ r2 ]) acc =
  unify r1 r2 (unify (ADT "Prim.Record" [ "Prim", "Record" ] []) c2 acc)
unify (TypeLam vars1 body1) (TypeLam vars2 body2) acc
  | Array.length vars1 == Array.length vars2 =
      let
        rename = Map.fromFoldable (Array.zip vars1 (map TypeVar vars2))
        body1' = if vars1 == vars2 then body1 else substituteExprTypeScoped rename body1
        inner = unify body1' body2 acc
      in
        foldl (\m v -> case Map.lookup v acc of
          Just prev -> Map.insert v prev m
          Nothing -> Map.delete v m) inner vars2
unify (ADT name1 _ a1) (ADT name2 _ a2) acc | name1 == name2 =
  foldl (\acc' (Tuple t1 t2) -> unify t1 t2 acc') acc (Array.zip a1 a2)
unify _ _ acc = acc

substituteExprType :: Map String ExprType -> ExprType -> ExprType
substituteExprType subst t = fromMaybe t (substituteExprTypeMaybe false subst t)

substituteExprTypeScoped :: Map String ExprType -> ExprType -> ExprType
substituteExprTypeScoped subst t = fromMaybe t (substituteExprTypeMaybe true subst t)

substituteExprTypeMaybe :: Boolean -> Map String ExprType -> ExprType -> Maybe ExprType
substituteExprTypeMaybe scopedForAll subst = go
  where
  empty = Map.isEmpty subst

  go t = case t of
    TypeVar a -> if empty then Nothing else Map.lookup a subst
    Func args ret -> case mapChanged go args, go ret of
      Nothing, Nothing -> case ret of
        Func more ret2 -> Just (Func (args <> more) ret2)
        _ -> Nothing
      args', ret' -> Just (mkFunc (fromMaybe args args') (fromMaybe ret ret'))
    Array inner -> map Array (go inner)
    Record row -> map Record (go row)
    Row props tail ->
      let
        props' = mapChanged (\(Tuple k v) -> map (Tuple k) (go v)) props
        tail' = case tail of
          Nothing -> Nothing
          Just ty -> map Just (go ty)
      in
        case props', tail' of
          Nothing, Nothing -> Nothing
          _, _ -> Just (Row (fromMaybe props props') (fromMaybe tail tail'))
    TypeApp c args ->
      let
        c' = go c
        args' = mapChanged go args
        cVal = fromMaybe c c'
        argsVal = fromMaybe args args'
      in
        case reduceTypeApp cVal argsVal of
          Just reduced -> Just reduced
          Nothing -> case c', args' of
            Nothing, Nothing -> Nothing
            _, _ -> Just (TypeApp cVal argsVal)
    ADT name path args ->
      let
        args' = mapChanged go args
        argsVal = fromMaybe args args'
      in
        case normalizeAdt name argsVal of
          Just norm -> Just norm
          Nothing -> map (ADT name path) args'
    TypeLam vars body ->
      let
        scoped = foldl (flip Map.delete) subst vars
      in
        if Map.isEmpty scoped then
          map (TypeLam vars) (substituteExprTypeMaybe true Map.empty body)
        else
          let
            res = TypeSubstitution.underForAll subst vars body
          in
            if res.vars == vars then
              map (TypeLam vars) (substituteExprTypeMaybe true res.substitution body)
            else
              Just (TypeLam res.vars (substituteExprTypeScoped res.substitution res.body))
    ForAll vars body ->
      if scopedForAll then
        let
          scoped = foldl (flip Map.delete) subst vars
        in
          if Map.isEmpty scoped then Nothing
          else
            let
              res = TypeSubstitution.underForAll subst vars body
            in
              if res.vars == vars then
                map (ForAll vars) (substituteExprTypeMaybe true res.substitution body)
              else
                Just (ForAll res.vars (substituteExprTypeScoped res.substitution res.body))
      else
        let
          newVars = if empty then vars else Array.filter (\v -> not (Map.member v subst)) vars
          varsChanged = Array.length newVars /= Array.length vars
          body' = go body
        in
          if Array.length newVars == 0 then Just (fromMaybe body body')
          else if not varsChanged then map (ForAll vars) body'
          else Just (ForAll newVars (fromMaybe body body'))
    ConstrainedType constraints body ->
      let
        constraints' = mapChanged (\(Tuple c a) -> map (Tuple c) (mapChanged go a)) constraints
        body' = go body
      in
        case constraints', body' of
          Nothing, Nothing -> Nothing
          _, _ -> Just (ConstrainedType (fromMaybe constraints constraints') (fromMaybe body body'))
    _ -> Nothing

  mapChanged :: forall a. (a -> Maybe a) -> Array a -> Maybe (Array a)
  mapChanged f xs = scan 0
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
            res = TypeSubstitution.underForAll sub remVars body
          in
            Just (TypeLam res.vars (substituteExprTypeScoped res.substitution res.body))
        else
          let
            sub = Map.fromFoldable (Array.zip vars (Array.take nVars args))
            remArgs = Array.drop nVars args
            reduced = substituteExprTypeScoped sub body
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

setTcoExprType :: ExprType -> TcoExpr -> TcoExpr
setTcoExprType ty (TcoExpr analysis syn) =
  TcoExpr analysis (setBackendSyntaxType ty syn)

setBackendSyntaxType :: ExprType -> BackendSyntax TcoExpr -> BackendSyntax TcoExpr
setBackendSyntaxType ty syn = case syn of
  Typed _ inner -> Typed ty inner
  _ -> Typed ty (TcoExpr mempty syn)

substituteAst :: Map String (Array ExprType) -> (ExprType -> String) -> TcoExpr -> TcoExpr
substituteAst insts mangle = go Nothing
  where
  go mbTy (TcoExpr a syn) = case syn of
    Typed ty inner -> TcoExpr a (Typed ty (go (Just ty) inner))
    Var (Qualified mbMn (Ident name)) ->
      let
        fullName = case mbMn of
          Just mn -> unwrap mn <> "." <> name
          Nothing -> name
      in
        case Map.lookup fullName insts of
          Just concretes ->
            let
              varTy = case mbTy of
                Just ty -> ty
                Nothing -> TypeVar "gopurs_runtime.Value"
            in
              if Array.elem varTy concretes then
                let
                  mangled = name <> "__" <> mangle varTy
                in
                  TcoExpr a (Var (Qualified mbMn (Ident mangled)))
              else TcoExpr a (Var (Qualified mbMn (Ident name)))
          Nothing -> TcoExpr a (Var (Qualified mbMn (Ident name)))
    App fn args -> TcoExpr a (App (go Nothing fn) (map (go Nothing) args))
    Syn.TypeApp fn ty -> TcoExpr a (Syn.TypeApp (go Nothing fn) ty)
    Abs args body -> TcoExpr a (Abs args (go Nothing body))
    UncurriedApp fn args -> TcoExpr a (UncurriedApp (go Nothing fn) (map (go Nothing) args))
    UncurriedAbs args body -> TcoExpr a (UncurriedAbs args (go Nothing body))
    UncurriedEffectApp fn args -> TcoExpr a (UncurriedEffectApp (go Nothing fn) (map (go Nothing) args))
    UncurriedEffectAbs args body -> TcoExpr a (UncurriedEffectAbs args (go Nothing body))
    Accessor obj prop -> TcoExpr a (Accessor (go Nothing obj) prop)
    Update obj props -> TcoExpr a (Update (go Nothing obj) (map (\(Prop k v) -> Prop k (go Nothing v)) props))
    CtorSaturated mbMn ty pn ident args -> TcoExpr a (CtorSaturated mbMn ty pn ident (map (\(Tuple s v) -> Tuple s (go Nothing v)) args))
    CtorDef _ _ _ _ -> TcoExpr a syn
    LetRec lvl bindings body -> TcoExpr a (LetRec lvl (map (\(Tuple ident val) -> Tuple ident (go Nothing val)) bindings) (go Nothing body))
    Let ident lvl val body -> TcoExpr a (Let ident lvl (go Nothing val) (go Nothing body))
    EffectBind ident lvl val body -> TcoExpr a (EffectBind ident lvl (go Nothing val) (go Nothing body))
    EffectPure val -> TcoExpr a (EffectPure (go Nothing val))
    EffectDefer val -> TcoExpr a (EffectDefer (go Nothing val))
    Branch pairs def -> TcoExpr a (Branch (map (\(Pair p r) -> Pair (go Nothing p) (go Nothing r)) pairs) (go Nothing def))
    Lit lit -> TcoExpr a
      ( Lit
          ( case lit of
              LitArray arr -> LitArray (map (go Nothing) arr)
              LitRecord props -> LitRecord (map (\(Prop k v) -> Prop k (go Nothing v)) props)
              _ -> lit
          )
      )
    PrimEffect eff -> TcoExpr a
      ( PrimEffect
          ( case eff of
              EffectRefNew val -> EffectRefNew (go Nothing val)
              EffectRefRead ref -> EffectRefRead (go Nothing ref)
              EffectRefWrite ref val -> EffectRefWrite (go Nothing ref) (go Nothing val)
          )
      )
    PrimOp op -> TcoExpr a
      ( PrimOp
          ( case op of
              Op1 o1 v1 -> Op1 o1 (go Nothing v1)
              Op2 o2 v1 v2 -> Op2 o2 (go Nothing v1) (go Nothing v2)
          )
      )
    Local _ _ -> TcoExpr a syn
    Fail _ -> TcoExpr a syn
    PrimUndefined -> TcoExpr a syn

mapTcoExprTypes :: (ExprType -> ExprType) -> TcoExpr -> TcoExpr
mapTcoExprTypes f = go
  where
  go (TcoExpr a syn) = case syn of
    Typed ty inner -> TcoExpr a (Typed (f ty) (go inner))
    Var v -> TcoExpr a (Var v)
    App fn args -> TcoExpr a (App (go fn) (map go args))
    Syn.TypeApp fn ty -> TcoExpr a (Syn.TypeApp (go fn) (f ty))
    Abs args body -> TcoExpr a (Abs args (go body))
    UncurriedApp fn args -> TcoExpr a (UncurriedApp (go fn) (map go args))
    UncurriedAbs args body -> TcoExpr a (UncurriedAbs args (go body))
    UncurriedEffectApp fn args -> TcoExpr a (UncurriedEffectApp (go fn) (map go args))
    UncurriedEffectAbs args body -> TcoExpr a (UncurriedEffectAbs args (go body))
    Accessor obj prop -> TcoExpr a (Accessor (go obj) prop)
    Update obj props -> TcoExpr a (Update (go obj) (map (\(Prop k v) -> Prop k (go v)) props))
    CtorSaturated mbMn ty pn ident args -> TcoExpr a (CtorSaturated mbMn ty pn ident (map (\(Tuple s v) -> Tuple s (go v)) args))
    CtorDef ty pn ident args -> TcoExpr a (CtorDef ty pn ident args)
    LetRec lvl bindings body -> TcoExpr a (LetRec lvl (map (\(Tuple ident val) -> Tuple ident (go val)) bindings) (go body))
    Let ident lvl val body -> TcoExpr a (Let ident lvl (go val) (go body))
    EffectBind ident lvl val body -> TcoExpr a (EffectBind ident lvl (go val) (go body))
    EffectPure val -> TcoExpr a (EffectPure (go val))
    EffectDefer val -> TcoExpr a (EffectDefer (go val))
    Branch pairs def -> TcoExpr a (Branch (map (\(Pair p r) -> Pair (go p) (go r)) pairs) (go def))
    Lit lit -> TcoExpr a
      ( Lit
          ( case lit of
              LitArray arr -> LitArray (map go arr)
              LitRecord props -> LitRecord (map (\(Prop k v) -> Prop k (go v)) props)
              _ -> lit
          )
      )
    PrimEffect eff -> TcoExpr a
      ( PrimEffect
          ( case eff of
              EffectRefNew val -> EffectRefNew (go val)
              EffectRefRead ref -> EffectRefRead (go ref)
              EffectRefWrite ref val -> EffectRefWrite (go ref) (go val)
          )
      )
    PrimOp op -> TcoExpr a
      ( PrimOp
          ( case op of
              Op1 o1 v1 -> Op1 o1 (go v1)
              Op2 o2 v1 v2 -> Op2 o2 (go v1) (go v2)
          )
      )
    Local mbIdent lvl -> TcoExpr a (Local mbIdent lvl)
    Fail str -> TcoExpr a (Fail str)
    PrimUndefined -> TcoExpr a PrimUndefined
