-- | Moteur d'Évaluation Sémantique (Semantics.purs)
-- | Ce module implémente une véritable machine virtuelle simplifiée au sein même du compilateur.
-- | Il définit les règles d'évaluation partielle du BackendSyntax, permettant à l'optimiseur de "faire tourner" virtuellement le programme pour simplifier les expressions statiques, fusionner les applications de fonctions (Beta-réduction) et propager des constantes.

module PureScript.Backend.Optimizer.Semantics
  ( Env(..)
  , DataTypeMeta
  , CtorMeta
  , LocalBinding(..)
  , MkFn(..)
  , Spine
  , RecSpine
  , SemConditional(..)
  , BackendExpr(..)
  , LetBindingAssoc
  , EffectBindingAssoc
  , BackendRewrite(..)
  , UnpackOp(..)
  , DistOp(..)
  , Ctx(..)
  , NeutralExpr(..)
  , EvalRef(..)
  , InlineAccessor(..)
  , InlineDirective(..)
  , InlineDirectiveMap
  , DirectiveLookup
  , lookupDirective
  , insertDirective
  , ExternImpl(..)
  , BackendSemantics(..)
  , ExternSpine(..)
  , deref
  , evalAccessor
  , evalApp
  , evalAssocOp
  , evalMkFn
  , evalPrimOp
  , evalUncurriedApp
  , evalUncurriedEffectApp
  , evalUpdate
  , liftBoolean
  , liftInt
  , makeEffectBind
  , makeLet
  , build
  , OptimizationProfile(..)
  , isDevOpaqueImpl
  , evalExternFromImpl
  , evalExternFromImplWithProfile
  , evalExternRefFromImpl
  , freeze
  , optimize
  , unwrapSemTyped
  , instantiateNeutralType
  , instantiateNeutralTypeWith
  , instantiateNeutralTypes
  , instantiateNeutralTypesWith
  , foldBackendExpr
  , elimIdentityCtorsNeutral
  , hasLocalRec
  ) where

import Prelude
import Data.Generic.Rep (class Generic)

import Control.Alternative (guard)
import Data.Array as Array
import Data.Array.NonEmpty (NonEmptyArray)
import Data.Array.NonEmpty as NonEmptyArray
import Data.Either (Either(..))
import Data.Foldable (class Foldable, and, foldMap, foldl, foldr)
import Data.Foldable as Foldable
import Data.Foldable as Tuple
import Data.Int.Bits (complement, shl, shr, xor, zshr, (.&.), (.|.))
import Data.Lazy (Lazy, defer, force)
import Data.List as List
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe, isNothing)
import Data.Monoid (power)
import Data.Newtype (class Newtype, unwrap)
import Data.Set (Set)
import Data.Set as Set
import Data.String as String
import Data.String.CodeUnits as CodeUnits
import Data.String.Pattern (Pattern(..))
import Data.Tuple (Tuple(..), snd)
import Partial.Unsafe (unsafeCrashWith)
import PureScript.Backend.Optimizer.Analysis (class HasAnalysis, BackendAnalysis(..), Capture(..), Complexity(..), ResultTerm(..), Usage(..), analysisOf, bound, bump, capture, complex, updated, withRewrite)
import PureScript.Backend.Optimizer.CoreFn (ConstructorType, ExprType(..), Ident(..), Literal(..), ModuleName(..), Prop(..), ProperName, Qualified(..), compareIdents, compareQualifiedIdent, eqIdents, eqQualifiedIdent, findProp, propKey, propValue)
import PureScript.Backend.Optimizer.FfiSupport (compareIntImpl)
import PureScript.Backend.Optimizer.NativeMaps (evalRefCompare, lookupEvalRefImpl)
import PureScript.Backend.Optimizer.Syntax (class HasSyntax, BackendAccessor(..), BackendEffect(..), BackendOperator(..), BackendOperator1(..), BackendOperator2(..), BackendOperatorNum(..), BackendOperatorOrd(..), BackendSyntax(Var, Local, Lit, App, Abs, UncurriedApp, UncurriedAbs, UncurriedEffectApp, UncurriedEffectAbs, Accessor, Update, CtorSaturated, CtorDef, LetRec, Let, EffectBind, EffectPure, EffectDefer, Branch, PrimOp, PrimEffect, PrimUndefined, Fail, Typed), Level(..), Pair(..), syntaxOf)
import PureScript.Backend.Optimizer.Syntax as Syn
import PureScript.Backend.Optimizer.TypeSubstitution as TypeSubstitution
import PureScript.Backend.Optimizer.Utils (foldl1Array, foldr1Array)

-- Keep this primitive across compiler bootstraps. Specializing the generic
-- Ring dictionary can expose `zero - a`, which loses the sign when a is +0.
foreign import negateNumber :: Number -> Number

-- | Alias pour un tableau d'arguments appliqués séquentiellement (l'épine).
type Spine a = Array a

-- | Alias pour un groupe de liaisons mutuellement récursives.
type RecSpine a = NonEmptyArray (Tuple Ident (Lazy a))

-- | Représente l'état interne d'évaluation d'une fonction décurryfiée, gérant l'application partielle.
data MkFn a
  = MkFnApplied a
  | MkFnNext (Maybe Ident) (a -> MkFn a)

-- | Le type central de l'évaluateur. Représente les valeurs du programme pendant l'évaluation sémantique (réduites, neutres, primitives).
data BackendSemantics
  = SemTyped ExprType BackendSemantics
  | SemForAll (Array String) ExprType (Map String ExprType -> BackendSemantics)
  | SemTypeApp ExprType BackendSemantics
  | SemRef EvalRef (Array ExternSpine) (Lazy BackendSemantics)
  | SemLam (Maybe Ident) Int (BackendSemantics -> BackendSemantics)
  | SemMkFn (MkFn BackendSemantics)
  | SemMkEffectFn (MkFn BackendSemantics)
  | SemLet (Maybe Ident) Int BackendSemantics (BackendSemantics -> BackendSemantics)
  | SemLetRec (NonEmptyArray (Tuple Ident (RecSpine BackendSemantics -> BackendSemantics))) (RecSpine BackendSemantics -> BackendSemantics)
  | SemEffectBind (Maybe Ident) BackendSemantics (BackendSemantics -> BackendSemantics)
  | SemEffectPure BackendSemantics
  | SemEffectDefer BackendSemantics
  | SemBranch (NonEmptyArray (SemConditional BackendSemantics)) (Lazy BackendSemantics)
  | SemAssocOp (Either (Qualified Ident) BackendOperator2) (NonEmptyArray BackendSemantics)
  | NeutLocal (Maybe Ident) Level
  | NeutVar (Qualified Ident)
  | NeutStop (Qualified Ident)
  | NeutData (Qualified Ident) ConstructorType ProperName Ident (Array (Tuple String BackendSemantics))
  | NeutCtorDef (Qualified Ident) ConstructorType ProperName Ident (Array String)
  | NeutApp BackendSemantics (Spine BackendSemantics)
  | NeutAccessor BackendSemantics BackendAccessor
  | NeutUpdate BackendSemantics (Array (Prop BackendSemantics))
  | NeutLit (Literal BackendSemantics)
  | NeutFail String
  | NeutUncurriedApp BackendSemantics (Array BackendSemantics)
  | NeutUncurriedEffectApp BackendSemantics (Array BackendSemantics)
  | NeutPrimOp (BackendOperator BackendSemantics)
  | NeutPrimEffect (BackendEffect BackendSemantics)
  | NeutPrimUndefined

-- | Structure paresseuse (lazy) permettant de retarder l'évaluation des conditions et des corps de branches (case).
data SemConditional a = SemConditional (Lazy a) (Lazy a)

-- | L'arbre de syntaxe finale, optimisée, générée par la phase de réification (quote).
data BackendExpr
  = ExprSyntax BackendAnalysis (BackendSyntax BackendExpr)
  | ExprRewrite BackendAnalysis (BackendRewrite BackendExpr)

instance Eq BackendExpr where
  eq = case _, _ of
    ExprSyntax (BackendAnalysis s1) x, ExprSyntax (BackendAnalysis s2) y ->
      s1.size == s2.size && x == y
    ExprRewrite (BackendAnalysis s1) x, ExprRewrite (BackendAnalysis s2) y ->
      s1.size == s2.size && x == y
    _, _ ->
      false

-- | Représente l'association d'une liaison locale sans effet (let binding).
type LetBindingAssoc a =
  { ident :: Maybe Ident
  , level :: Level
  , binding :: a
  }

-- | Représente l'association d'une liaison avec effet de bord.
type EffectBindingAssoc a =
  { ident :: Maybe Ident
  , level :: Level
  , binding :: a
  , pure :: Boolean
  }

-- | Encode les différentes opérations de réécriture d'arbre appliquées lors de l'optimisation (inlining, distribution, eta-réduction).
data BackendRewrite a
  = RewriteInline (Maybe Ident) Level a a
  | RewriteUncurry (Maybe Ident) Level (NonEmptyArray (Tuple (Maybe Ident) Level)) a a
  | RewriteStop (Qualified Ident)
  | RewriteUnpackOp (Maybe Ident) Level (UnpackOp a) a
  | RewriteDistBranchesLet (Maybe Ident) Level (NonEmptyArray (Pair a)) a a
  | RewriteDistBranchesLetBinding (Maybe Ident) Level (NonEmptyArray (Pair a)) a (Array ExprType) (Maybe Ident) Level a a
  | RewriteDistBranchesOp (NonEmptyArray (Pair a)) a (DistOp a)

derive instance Eq a => Eq (BackendRewrite a)

-- | Encode les opérations d'ouverture (unpack) de structures de données (Records, Arrays, Constructeurs).
data UnpackOp a
  = UnpackRecord (Array (Prop a))
  | UnpackUpdate a (Array (Prop a))
  | UnpackArray (Array a)
  | UnpackData (Qualified Ident) ConstructorType ProperName Ident (Array (Tuple String a))

derive instance Eq a => Eq (UnpackOp a)

-- | Encode les opérations de distribution de calculs (ex: opérateurs, accès) à travers les branches d'un 'case'.
data DistOp a
  = DistApp (NonEmptyArray a)
  | DistUncurriedApp (Array a)
  | DistAccessor BackendAccessor
  | DistPrimOp1 BackendOperator1
  | DistPrimOp2L BackendOperator2 a
  | DistPrimOp2R a BackendOperator2

derive instance Eq a => Eq (DistOp a)

-- | Représente les implémentations sémantiques fournies pour évaluer statiquement le code externe (FFI).
data ExternImpl
  = ExternExpr (Array (Qualified Ident)) NeutralExpr
  | ExternDict (Array (Qualified Ident)) (Maybe ExprType) (Array (Prop (Tuple BackendAnalysis NeutralExpr)))
  | ExternCtor DataTypeMeta ConstructorType ProperName Ident (Array String)

-- | Métadonnées d'un type algébrique (ADT), listant l'ensemble de ses constructeurs.
type DataTypeMeta =
  { constructors :: Map Ident CtorMeta
  , size :: Int
  }

-- | Métadonnées détaillant la structure d'un constructeur spécifique.
type CtorMeta =
  { fields :: Array String
  , tag :: Int
  }

instance HasAnalysis BackendExpr where
  analysisOf = case _ of
    ExprSyntax s _ -> s
    ExprRewrite s _ -> s

instance HasSyntax BackendExpr where
  syntaxOf = go
    where
    go = case _ of
      ExprSyntax _ (Typed _ a) -> go a
      ExprSyntax _ s -> Just s
      _ -> Nothing

-- | Représente une variable locale ou un groupe mutuellement récursif dans l'environnement courant.
data LocalBinding a = One a | Group (NonEmptyArray (Tuple Ident (Lazy a)))

-- | Épine d'arguments appliqués à une référence externe.
data ExternSpine
  = ExternApp (Spine BackendSemantics)
  | ExternUncurriedApp (Spine BackendSemantics)
  | ExternAccessor BackendAccessor
  | ExternPrimOp BackendOperator1
  | ExternTypeApp ExprType
  | ExternDictType ExprType

-- | Une référence permettant d'identifier de manière unique une variable locale ou externe.
data EvalRef
  = EvalExtern (Qualified Ident)
  | EvalLocal (Maybe Ident) Level

-- | Instances manuelles : les instances dérivées/polymorphes sont compilées
-- | déspecialisées en `Value` par le backend Go, qui boxe les `Maybe`/
-- | `Qualified` et reconstruit un dictionnaire à chaque comparaison. Les clés
-- | `EvalRef` dominent les `Map` de directives.
instance Eq EvalRef where
  eq (EvalExtern q1) (EvalExtern q2) = eqQualifiedIdent q1 q2
  eq (EvalLocal m1 l1) (EvalLocal m2 l2) = eqMaybeIdents m1 m2 && eqLevels l1 l2
  eq _ _ = false

-- | Même raison que pour `Qualified` : évite la comparaison générique de
-- | `Maybe` dans une clé de `Map` très sollicitée.
instance Ord EvalRef where
  compare (EvalExtern q1) (EvalExtern q2) = compareQualifiedIdent q1 q2
  compare (EvalExtern _) (EvalLocal _ _) = LT
  compare (EvalLocal _ _) (EvalExtern _) = GT
  compare (EvalLocal m1 l1) (EvalLocal m2 l2) = case compareMaybeIdents m1 m2 of
    EQ -> compareLevels l1 l2
    other -> other

compareMaybeIdents :: Maybe Ident -> Maybe Ident -> Ordering
compareMaybeIdents Nothing Nothing = EQ
compareMaybeIdents Nothing (Just _) = LT
compareMaybeIdents (Just _) Nothing = GT
compareMaybeIdents (Just a) (Just b) = compareIdents a b

eqMaybeIdents :: Maybe Ident -> Maybe Ident -> Boolean
eqMaybeIdents Nothing Nothing = true
eqMaybeIdents Nothing (Just _) = false
eqMaybeIdents (Just _) Nothing = false
eqMaybeIdents (Just a) (Just b) = eqIdents a b

compareLevels :: Level -> Level -> Ordering
compareLevels (Level a) (Level b) = compareIntImpl LT EQ GT a b

eqLevels :: Level -> Level -> Boolean
eqLevels (Level a) (Level b) = compareIntImpl false true false a b

-- | Cible spécifique d'une directive d'inlining (référence brute ou propriété d'un record).
data InlineAccessor
  = InlineProp String
  | InlineSpineProp String
  | InlineRef

derive instance Eq InlineAccessor
derive instance Ord InlineAccessor

-- | Directive utilisateur contrôlant l'agressivité de l'inlining (@inline, @noinline, etc).
data InlineDirective
  = InlineDefault
  | InlineNever
  | InlineAlways
  | InlineArity Int

derive instance Eq InlineDirective

-- | Dictionnaire liant les références à leurs directives d'inlining respectives.
type InlineDirectiveMap = Map EvalRef (Map InlineAccessor InlineDirective)

type DirectiveLookup = EvalRef -> InlineDirectiveMap -> Maybe (Map InlineAccessor InlineDirective)

lookupDirective :: DirectiveLookup
lookupDirective ref dirs = case lookupEvalRefImpl evalRefCompare compare ref dirs of
  Just found -> Just found
  Nothing -> case ref of
    EvalExtern (Qualified mbMod (Ident name))
      | Just baseName <- stripMonoSuffix name ->
          case lookupEvalRefImpl evalRefCompare compare (EvalExtern (Qualified mbMod (Ident baseName))) dirs of
            Just baseDirs | Map.lookup InlineRef baseDirs == Just InlineNever ->
              Just (Map.singleton InlineRef InlineNever)
            _ -> Nothing
    _ -> Nothing

stripMonoSuffix :: String -> Maybe String
stripMonoSuffix s = do
  idx <- String.lastIndexOf (Pattern "__") s
  let suffix = CodeUnits.drop (idx + 2) s
  if not (String.null suffix) && Array.all isAsciiDigit (CodeUnits.toCharArray suffix) then
    Just (CodeUnits.take idx s)
  else
    Nothing
  where
  isAsciiDigit c = c >= '0' && c <= '9'

-- | Look up directives for an `ExternExpr`, inheriting non-`InlineNever`
-- | directives from the un-monomorphized base symbol when the monomorphized
-- | clone is non-recursive and loop-free (so `caseJson__<hash>`,
-- | `gDecodeJsonCons__<hash>`, etc. respect explicit arity/always directives
-- | without bloating recursive/looping clones like `Map.lookup__<hash>`).
lookupMonoExprDirective
  :: Env
  -> Array (Qualified Ident)
  -> BackendAnalysis
  -> NeutralExpr
  -> EvalRef
  -> Maybe (Map InlineAccessor InlineDirective)
lookupMonoExprDirective (Env e) group analysis expr ref =
  case e.lookupDirective ref e.directives of
    Just found -> Just found
    Nothing
      | Array.null group && not (hasLocalRecFast e.hasLocalRecMemo analysis expr) ->
          case ref of
            EvalExtern (Qualified mbMod (Ident name))
              | Just baseName <- stripMonoSuffix name ->
                  lookupEvalRefImpl evalRefCompare compare (EvalExtern (Qualified mbMod (Ident baseName))) e.directives
            _ -> Nothing
      | otherwise -> Nothing

-- | L'environnement d'évaluation, transportant les variables locales et la configuration d'inlining.
newtype Env = Env
  { currentModule :: ModuleName
  , instantiateNeutral :: ExprType -> NeutralExpr -> Maybe NeutralExpr
  , locals :: Map Int (LocalBinding BackendSemantics)
  , localsSize :: Int
  , inlineWeight :: Int
  , typeSubst :: Map String ExprType
  , typeInfoMemo :: TypeSubstitution.TypeInfoMemo
  , hasLocalRecMemo :: NeutralExpr -> Boolean
  , evalExternRef :: Env -> Qualified Ident -> Maybe BackendSemantics
  , evalExternSpine :: Env -> Qualified Ident -> Array ExternSpine -> Maybe BackendSemantics
  , directives :: InlineDirectiveMap
  , lookupDirective :: DirectiveLookup
  }

derive instance Newtype Env _

-- | Recherche une variable locale dans l'environnement d'évaluation courant à l'aide de son niveau (De Bruijn level).
lookupLocal :: Env -> Level -> Maybe (LocalBinding BackendSemantics)
lookupLocal (Env { locals }) (Level lvl) = Map.lookup lvl locals

-- | Lie une nouvelle variable locale dans l'environnement d'évaluation.
bindLocal :: Env -> LocalBinding BackendSemantics -> Env
bindLocal (Env env) sem =
  let
    nextW =
      if env.inlineWeight == 0 then 0
      else case sem of
        One s ->
          let added = semInlineWeight (maxHeuristicInlineWeight + 1) 0 s
          in if added == 0 then env.inlineWeight else max env.inlineWeight added
        Group _ -> env.inlineWeight
  in
    Env env { locals = Map.insert env.localsSize sem env.locals, localsSize = env.localsSize + 1, inlineWeight = nextW }

-- | Insère une directive d'inlining (ex: @inline) pour une référence spécifique dans la map des directives.
insertDirective :: EvalRef -> InlineAccessor -> InlineDirective -> InlineDirectiveMap -> InlineDirectiveMap
insertDirective ref acc dir = Map.alter
  case _ of
    Just dirs ->
      Just $ Map.insert acc dir dirs
    Nothing ->
      Just $ Map.singleton acc dir
  ref

-- | Marque une référence comme 'stoppée' dans l'environnement,
-- | empêchant son évaluation ou son inlining ultérieur pour éviter les boucles infinies.
addStop :: Env -> EvalRef -> InlineAccessor -> Env
addStop (Env env) ref acc = Env env
  { directives = Map.alter
      (Just <<< case _ of
        Just dirs -> Map.insert acc InlineNever dirs
        Nothing -> Map.singleton acc InlineNever)
      ref
      env.directives
  }

eraseTypeVars :: Array String -> Map String ExprType
eraseTypeVars = foldl (\acc v -> Map.insert v Any acc) Map.empty

applyScopeSubst :: Map String ExprType -> Array String -> Array String -> Map String ExprType -> Map String ExprType
applyScopeSubst base origVars extVars argSub =
  foldl step base (Array.zip origVars extVars)
  where
  step acc (Tuple origVar extVar) = case Map.lookup extVar argSub of
    Just ty -> Map.insert origVar ty acc
    Nothing
      | origVar /= extVar -> Map.insert origVar (TypeVar extVar) acc
      | otherwise -> acc

syntaxAnySem :: forall a. (a -> Boolean) -> BackendSyntax a -> Boolean
syntaxAnySem p = case _ of
  Var _ -> false
  Local _ _ -> false
  CtorDef _ _ _ _ -> false
  PrimUndefined -> false
  Fail _ -> false
  Lit lit -> case lit of
    LitArray xs -> Array.any p xs
    LitRecord ps -> Array.any (\(Prop _ v) -> p v) ps
    _ -> false
  App f xs -> p f || NonEmptyArray.any p xs
  Syn.TypeApp e _ -> p e
  Typed _ e -> p e
  Abs _ b -> p b
  UncurriedAbs _ b -> p b
  UncurriedEffectAbs _ b -> p b
  UncurriedApp f xs -> p f || Array.any p xs
  UncurriedEffectApp f xs -> p f || Array.any p xs
  Accessor e _ -> p e
  Update e ps -> p e || Array.any (\(Prop _ v) -> p v) ps
  CtorSaturated _ _ _ _ fs -> Array.any (\(Tuple _ v) -> p v) fs
  LetRec _ bs b -> NonEmptyArray.any (\(Tuple _ v) -> p v) bs || p b
  Let _ _ v b -> p v || p b
  EffectBind _ _ v b -> p v || p b
  EffectPure e -> p e
  EffectDefer e -> p e
  Branch ps d -> NonEmptyArray.any (\(Pair c b) -> p c || p b) ps || p d
  PrimOp op -> case op of
    Op1 _ a -> p a
    Op2 _ a b -> p a || p b
  PrimEffect eff -> case eff of
    EffectRefNew a -> p a
    EffectRefRead a -> p a
    EffectRefWrite a b -> p a || p b

mapLitDirect :: forall a b. (a -> b) -> Literal a -> Literal b
mapLitDirect f = case _ of
  LitInt n -> LitInt n
  LitNumber n -> LitNumber n
  LitString s -> LitString s
  LitChar c -> LitChar c
  LitBoolean b -> LitBoolean b
  LitArray xs -> LitArray (map f xs)
  LitRecord ps -> LitRecord (map (\(Prop k v) -> Prop k (f v)) ps)

mapPrimOpDirect :: forall a b. (a -> b) -> BackendOperator a -> BackendOperator b
mapPrimOpDirect f = case _ of
  Op1 op a -> Op1 op (f a)
  Op2 op a b -> Op2 op (f a) (f b)

mapPrimEffectDirect :: forall a b. (a -> b) -> BackendEffect a -> BackendEffect b
mapPrimEffectDirect f = case _ of
  EffectRefNew a -> EffectRefNew (f a)
  EffectRefRead a -> EffectRefRead (f a)
  EffectRefWrite a b -> EffectRefWrite (f a) (f b)

mapSyntaxDirect :: forall a b. (a -> b) -> BackendSyntax a -> BackendSyntax b
mapSyntaxDirect f = case _ of
  Var q -> Var q
  Local id lvl -> Local id lvl
  Lit lit -> Lit (mapLitDirect f lit)
  App hd tl -> App (f hd) (map f tl)
  Syn.TypeApp hd ty -> Syn.TypeApp (f hd) ty
  Typed ty inner -> Typed ty (f inner)
  Abs args body -> Abs args (f body)
  UncurriedApp hd tl -> UncurriedApp (f hd) (map f tl)
  UncurriedAbs args body -> UncurriedAbs args (f body)
  UncurriedEffectApp hd tl -> UncurriedEffectApp (f hd) (map f tl)
  UncurriedEffectAbs args body -> UncurriedEffectAbs args (f body)
  Accessor a acc -> Accessor (f a) acc
  Update a ps -> Update (f a) (map (\(Prop k v) -> Prop k (f v)) ps)
  CtorSaturated q ct ty tag fs -> CtorSaturated q ct ty tag (map (\(Tuple k v) -> Tuple k (f v)) fs)
  CtorDef ct ty tag fs -> CtorDef ct ty tag fs
  LetRec lvl bs body -> LetRec lvl (map (\(Tuple k v) -> Tuple k (f v)) bs) (f body)
  Let id lvl a b -> Let id lvl (f a) (f b)
  EffectBind id lvl a b -> EffectBind id lvl (f a) (f b)
  EffectPure a -> EffectPure (f a)
  EffectDefer a -> EffectDefer (f a)
  Branch ps d -> Branch (map (\(Pair c b) -> Pair (f c) (f b)) ps) (f d)
  PrimOp op -> PrimOp (mapPrimOpDirect f op)
  PrimEffect eff -> PrimEffect (mapPrimEffectDirect f eff)
  PrimUndefined -> PrimUndefined
  Fail msg -> Fail msg

hasFreeTypeVarsSyntax :: forall f. (Array String -> f -> Boolean) -> Array String -> BackendSyntax f -> Boolean
hasFreeTypeVarsSyntax recur targets
  | Array.null targets = const false
  | otherwise = case _ of
      Typed (ForAll vars bodyTy) inner ->
        let
          rem = Array.filter (\v -> not (Array.elem v vars)) targets
        in
          not (Array.null rem)
            && (TypeSubstitution.hasFreeTypeVars rem bodyTy || recur rem inner)
      Typed ty inner ->
        TypeSubstitution.hasFreeTypeVars targets ty || recur targets inner
      Syn.TypeApp hd ty ->
        TypeSubstitution.hasFreeTypeVars targets ty || recur targets hd
      Var _ -> false
      Local _ _ -> false
      CtorDef _ _ _ _ -> false
      PrimUndefined -> false
      Fail _ -> false
      other ->
        syntaxAnySem (recur targets) other

evalSyntaxBackend :: Env -> BackendSyntax BackendExpr -> BackendSemantics
evalSyntaxBackend env@(Env e) = case _ of
  Var qual ->
    case e.evalExternSpine env qual [] of
      Just sem -> sem
      Nothing ->
        SemRef (EvalExtern qual) [] $ defer \_ ->
          case e.evalExternRef env qual of
            Just sem -> deref sem
            Nothing -> NeutVar qual
  Local ident lvl ->
    case lookupLocal env lvl of
      Just (One sem) -> sem
      Just (Group group) | Just sem <- flip Tuple.lookup group =<< ident ->
        force sem
      _ ->
        unsafeCrashWith $ "Unbound local at level " <> show (unwrap lvl)
  App hd tl ->
    let
      evaledArgs = map (evalBackendExpr env) (NonEmptyArray.toArray tl)
      hdEnv = withArrayArgsWeight env evaledArgs
    in
      evalApp env (evalBackendExpr hdEnv hd) evaledArgs
  Syn.TypeApp hd ty ->
    let
      ty' = if Map.isEmpty e.typeSubst then ty else TypeSubstitution.substituteWith e.typeInfoMemo e.typeSubst ty
    in
      evalTypeApp env (evalBackendExpr env hd) ty'
  UncurriedApp hd tl ->
    let
      evaledArgs = map (evalBackendExpr env) tl
      hdEnv = withArrayArgsWeight env evaledArgs
    in
      evalUncurriedApp env (evalBackendExpr hdEnv hd) evaledArgs
  UncurriedAbs idents body ->
    let
      n = Array.length idents
      loop i env' =
        if i >= n then MkFnApplied (evalBackendExpr env' body)
        else case Array.index idents i of
          Nothing -> MkFnApplied (evalBackendExpr env' body)
          Just (Tuple a _) ->
            MkFnNext a \nextArg ->
              loop (i + 1) (bindLocal env' (One nextArg))
    in
      SemMkFn (loop 0 env)
  UncurriedEffectApp hd tl ->
    evalUncurriedEffectApp env (evalBackendExpr env hd) (map (evalBackendExpr env) tl)
  UncurriedEffectAbs idents body ->
    let
      n = Array.length idents
      loop i env' =
        if i >= n then MkFnApplied (evalBackendExpr env' body)
        else case Array.index idents i of
          Nothing -> MkFnApplied (evalBackendExpr env' body)
          Just (Tuple a _) ->
            MkFnNext a \nextArg ->
              loop (i + 1) (bindLocal env' (One nextArg))
    in
      SemMkEffectFn (loop 0 env)
  Abs idents body ->
    foldr1Array
      (\(Tuple ident _) next env' -> SemLam ident (unwrap env').inlineWeight (\arg -> next (bindLocal env' (One arg))))
      (\(Tuple ident _) env' -> SemLam ident (unwrap env').inlineWeight (\arg -> evalBackendExpr (bindLocal env' (One arg)) body))
      idents
      env
  Let ident _ binding body ->
    let
      evaled = evalBackendExpr env binding
      w = max e.inlineWeight (semInlineWeight (maxHeuristicInlineWeight + 1) 0 evaled)
    in
      makeLetWithWeight w ident evaled (\arg -> evalBackendExpr (bindLocal env (One arg)) body)
  LetRec _ bindings body ->
    let bindGroup sem grp = evalBackendExpr (bindLocal env (Group grp)) sem
    in SemLetRec (map (\(Tuple id b) -> Tuple id (bindGroup b)) bindings) (bindGroup body)
  EffectBind ident _ binding body ->
    makeEffectBind ident (evalBackendExpr env binding) (\arg -> evalBackendExpr (bindLocal env (One arg)) body)
  EffectPure val ->
    guardFail (evalBackendExpr env val) SemEffectPure
  EffectDefer val ->
    guardFail (evalBackendExpr env val) SemEffectDefer
  Accessor lhs accessor ->
    evalAccessor env (evalBackendExpr env lhs) accessor
  Update lhs updates ->
    evalUpdate (evalBackendExpr env lhs) (map (\(Prop k v) -> Prop k (evalBackendExpr env v)) updates)
  Branch branches def ->
    evalBranches env (map (evalPairBackend env) branches) (defer \_ -> evalBackendExpr env def)
  PrimOp op ->
    evalPrimOp env (mapPrimOpDirect (evalBackendExpr env) op)
  PrimEffect eff ->
    guardFailOver identity (mapPrimEffectDirect (evalBackendExpr env) eff) NeutPrimEffect
  PrimUndefined ->
    NeutPrimUndefined
  Lit lit ->
    guardFailOver identity (mapLitDirect (evalBackendExpr env) lit) NeutLit
  Fail err ->
    NeutFail err
  CtorDef ct ty tag fields ->
    NeutCtorDef (Qualified (Just e.currentModule) tag) ct ty tag fields
  CtorSaturated qual ct ty tag fields ->
    guardFailOver snd (map (\(Tuple k v) -> Tuple k (evalBackendExpr env v)) fields) $ NeutData qual ct ty tag
  Typed t a ->
    case t of
      ForAll vars bodyTy
        | hasFreeTypeVarsBackend vars a ->
            let
              peel (ForAll vs inner) acc
                | Array.all (\v -> not (Array.elem v acc)) vs
                , hasFreeTypeVarsBackend vs a = peel inner (acc <> vs)
              peel inner acc = Tuple acc inner
              Tuple allVars rawBodyTy = peel bodyTy vars
            in
              if Map.isEmpty e.typeSubst then
                SemForAll allVars rawBodyTy \argSub ->
                  evalBackendExpr (if Map.isEmpty argSub then env else Env e { typeSubst = argSub }) a
              else
                let
                  scoped = foldl (flip Map.delete) e.typeSubst allVars
                  scope = TypeSubstitution.underForAllWith e.typeInfoMemo e.typeSubst allVars rawBodyTy
                  bodyTy' = TypeSubstitution.substituteWith e.typeInfoMemo scope.substitution scope.body
                in
                  SemForAll scope.vars bodyTy' \argSub ->
                    evalBackendExpr (Env e { typeSubst = applyScopeSubst scoped allVars scope.vars argSub }) a
        | otherwise ->
            if Map.isEmpty e.typeSubst then
              SemTyped t (evalBackendExpr env a)
            else
              let
                t' = TypeSubstitution.substituteWith e.typeInfoMemo e.typeSubst t
                scoped = foldl (flip Map.delete) e.typeSubst vars
                env' = if Map.size scoped == Map.size e.typeSubst then env else Env e { typeSubst = scoped }
              in
                SemTyped t' (evalBackendExpr env' a)
      _ ->
        let
          t' = if Map.isEmpty e.typeSubst then t else TypeSubstitution.substituteWith e.typeInfoMemo e.typeSubst t
        in
          SemTyped t' (evalBackendExpr env a)

evalSyntaxNeutral :: Env -> BackendSyntax NeutralExpr -> BackendSemantics
evalSyntaxNeutral env@(Env e) = case _ of
  Var qual ->
    case e.evalExternSpine env qual [] of
      Just sem -> sem
      Nothing ->
        SemRef (EvalExtern qual) [] $ defer \_ ->
          case e.evalExternRef env qual of
            Just sem -> deref sem
            Nothing -> NeutVar qual
  Local ident lvl ->
    case lookupLocal env lvl of
      Just (One sem) -> sem
      Just (Group group) | Just sem <- flip Tuple.lookup group =<< ident ->
        force sem
      _ ->
        unsafeCrashWith $ "Unbound local at level " <> show (unwrap lvl)
  App hd tl ->
    let
      evaledArgs = map (evalNeutralExpr env) (NonEmptyArray.toArray tl)
      hdEnv = withArrayArgsWeight env evaledArgs
    in
      evalApp env (evalNeutralExpr hdEnv hd) evaledArgs
  Syn.TypeApp hd ty ->
    let
      ty' = if Map.isEmpty e.typeSubst then ty else TypeSubstitution.substituteWith e.typeInfoMemo e.typeSubst ty
    in
      evalTypeApp env (evalNeutralExpr env hd) ty'
  UncurriedApp hd tl ->
    let
      evaledArgs = map (evalNeutralExpr env) tl
      hdEnv = withArrayArgsWeight env evaledArgs
    in
      evalUncurriedApp env (evalNeutralExpr hdEnv hd) evaledArgs
  UncurriedAbs idents body ->
    let
      n = Array.length idents
      loop i env' =
        if i >= n then MkFnApplied (evalNeutralExpr env' body)
        else case Array.index idents i of
          Nothing -> MkFnApplied (evalNeutralExpr env' body)
          Just (Tuple a _) ->
            MkFnNext a \nextArg ->
              loop (i + 1) (bindLocal env' (One nextArg))
    in
      SemMkFn (loop 0 env)
  UncurriedEffectApp hd tl ->
    evalUncurriedEffectApp env (evalNeutralExpr env hd) (map (evalNeutralExpr env) tl)
  UncurriedEffectAbs idents body ->
    let
      n = Array.length idents
      loop i env' =
        if i >= n then MkFnApplied (evalNeutralExpr env' body)
        else case Array.index idents i of
          Nothing -> MkFnApplied (evalNeutralExpr env' body)
          Just (Tuple a _) ->
            MkFnNext a \nextArg ->
              loop (i + 1) (bindLocal env' (One nextArg))
    in
      SemMkEffectFn (loop 0 env)
  Abs idents body ->
    foldr1Array
      (\(Tuple ident _) next env' -> SemLam ident (unwrap env').inlineWeight (\arg -> next (bindLocal env' (One arg))))
      (\(Tuple ident _) env' -> SemLam ident (unwrap env').inlineWeight (\arg -> evalNeutralExpr (bindLocal env' (One arg)) body))
      idents
      env
  Let ident _ binding body ->
    let
      evaled = evalNeutralExpr env binding
      w = max e.inlineWeight (semInlineWeight (maxHeuristicInlineWeight + 1) 0 evaled)
    in
      makeLetWithWeight w ident evaled (\arg -> evalNeutralExpr (bindLocal env (One arg)) body)
  LetRec _ bindings body ->
    let bindGroup sem grp = evalNeutralExpr (bindLocal env (Group grp)) sem
    in SemLetRec (map (\(Tuple id b) -> Tuple id (bindGroup b)) bindings) (bindGroup body)
  EffectBind ident _ binding body ->
    makeEffectBind ident (evalNeutralExpr env binding) (\arg -> evalNeutralExpr (bindLocal env (One arg)) body)
  EffectPure val ->
    guardFail (evalNeutralExpr env val) SemEffectPure
  EffectDefer val ->
    guardFail (evalNeutralExpr env val) SemEffectDefer
  Accessor lhs accessor ->
    evalAccessor env (evalNeutralExpr env lhs) accessor
  Update lhs updates ->
    evalUpdate (evalNeutralExpr env lhs) (map (\(Prop k v) -> Prop k (evalNeutralExpr env v)) updates)
  Branch branches def ->
    evalBranches env (map (evalPairNeutral env) branches) (defer \_ -> evalNeutralExpr env def)
  PrimOp op ->
    evalPrimOp env (mapPrimOpDirect (evalNeutralExpr env) op)
  PrimEffect eff ->
    guardFailOver identity (mapPrimEffectDirect (evalNeutralExpr env) eff) NeutPrimEffect
  PrimUndefined ->
    NeutPrimUndefined
  Lit lit ->
    guardFailOver identity (mapLitDirect (evalNeutralExpr env) lit) NeutLit
  Fail err ->
    NeutFail err
  CtorDef ct ty tag fields ->
    NeutCtorDef (Qualified (Just e.currentModule) tag) ct ty tag fields
  CtorSaturated qual ct ty tag fields ->
    guardFailOver snd (map (\(Tuple k v) -> Tuple k (evalNeutralExpr env v)) fields) $ NeutData qual ct ty tag
  Typed t a ->
    case t of
      ForAll vars bodyTy
        | hasFreeTypeVarsNeutral vars a ->
            let
              peel (ForAll vs inner) acc
                | Array.all (\v -> not (Array.elem v acc)) vs
                , hasFreeTypeVarsNeutral vs a = peel inner (acc <> vs)
              peel inner acc = Tuple acc inner
              Tuple allVars rawBodyTy = peel bodyTy vars
            in
              if Map.isEmpty e.typeSubst then
                SemForAll allVars rawBodyTy \argSub ->
                  evalNeutralExpr (if Map.isEmpty argSub then env else Env e { typeSubst = argSub }) a
              else
                let
                  scoped = foldl (flip Map.delete) e.typeSubst allVars
                  scope = TypeSubstitution.underForAllWith e.typeInfoMemo e.typeSubst allVars rawBodyTy
                  bodyTy' = TypeSubstitution.substituteWith e.typeInfoMemo scope.substitution scope.body
                in
                  SemForAll scope.vars bodyTy' \argSub ->
                    evalNeutralExpr (Env e { typeSubst = applyScopeSubst scoped allVars scope.vars argSub }) a
        | otherwise ->
            if Map.isEmpty e.typeSubst then
              SemTyped t (evalNeutralExpr env a)
            else
              let
                t' = TypeSubstitution.substituteWith e.typeInfoMemo e.typeSubst t
                scoped = foldl (flip Map.delete) e.typeSubst vars
                env' = if Map.size scoped == Map.size e.typeSubst then env else Env e { typeSubst = scoped }
              in
                SemTyped t' (evalNeutralExpr env' a)
      _ ->
        let
          t' = if Map.isEmpty e.typeSubst then t else TypeSubstitution.substituteWith e.typeInfoMemo e.typeSubst t
        in
          SemTyped t' (evalNeutralExpr env a)

hasFreeTypeVarsBackend :: Array String -> BackendExpr -> Boolean
hasFreeTypeVarsBackend targets
  | Array.null targets = const false
  | otherwise = case _ of
      ExprSyntax _ syn ->
        hasFreeTypeVarsSyntax hasFreeTypeVarsBackend targets syn
      ExprRewrite _ rw -> case rw of
        RewriteInline _ _ binding body ->
          hasFreeTypeVarsBackend targets binding || hasFreeTypeVarsBackend targets body
        RewriteUncurry _ _ _ binding body ->
          hasFreeTypeVarsBackend targets binding || hasFreeTypeVarsBackend targets body
        RewriteStop _ ->
          false
        RewriteUnpackOp _ _ op body ->
          hasFreeTypeVarsBackend targets body || case op of
            UnpackRecord props -> Array.any (\(Prop _ v) -> hasFreeTypeVarsBackend targets v) props
            UnpackUpdate hd props -> hasFreeTypeVarsBackend targets hd || Array.any (\(Prop _ v) -> hasFreeTypeVarsBackend targets v) props
            UnpackArray exprs -> Array.any (hasFreeTypeVarsBackend targets) exprs
            UnpackData _ _ _ _ fields -> Array.any (hasFreeTypeVarsBackend targets <<< snd) fields
        RewriteDistBranchesLet _ _ branches def body ->
          NonEmptyArray.any (\(Pair c b) -> hasFreeTypeVarsBackend targets c || hasFreeTypeVarsBackend targets b) branches
            || hasFreeTypeVarsBackend targets def
            || hasFreeTypeVarsBackend targets body
        RewriteDistBranchesLetBinding _ _ branches def tys _ _ binding2 rest ->
          Array.any (TypeSubstitution.hasFreeTypeVars targets) tys
            || NonEmptyArray.any (\(Pair c b) -> hasFreeTypeVarsBackend targets c || hasFreeTypeVarsBackend targets b) branches
            || hasFreeTypeVarsBackend targets def
            || hasFreeTypeVarsBackend targets binding2
            || hasFreeTypeVarsBackend targets rest
        RewriteDistBranchesOp branches def op ->
          NonEmptyArray.any (\(Pair c b) -> hasFreeTypeVarsBackend targets c || hasFreeTypeVarsBackend targets b) branches
            || hasFreeTypeVarsBackend targets def
            || case op of
              DistApp spine -> NonEmptyArray.any (hasFreeTypeVarsBackend targets) spine
              DistUncurriedApp spine -> Array.any (hasFreeTypeVarsBackend targets) spine
              DistAccessor _ -> false
              DistPrimOp1 _ -> false
              DistPrimOp2L _ rhs -> hasFreeTypeVarsBackend targets rhs
              DistPrimOp2R lhs _ -> hasFreeTypeVarsBackend targets lhs

evalBackendExpr :: Env -> BackendExpr -> BackendSemantics
evalBackendExpr env = case _ of
  ExprRewrite _ rewrite ->
    case rewrite of
      RewriteInline _ _ binding body ->
        evalBackendExpr (bindLocal env (One (evalBackendExpr env binding))) body
      RewriteUncurry ident _ args binding body ->
        SemLet ident (unwrap env).inlineWeight (mkFnFromArgsBackend env (NonEmptyArray.toArray args) binding) \newFn -> do
          evalBackendExpr (bindLocal env (One (mkUncurriedAppRewrite env newFn (NonEmptyArray.length args)))) body
      RewriteStop qual ->
        NeutStop qual
      RewriteUnpackOp _ _ op body ->
        case op of
          UnpackRecord props ->
            foldr
              ( \(Prop prop expr) next props' ->
                  makeLet Nothing (evalBackendExpr env expr) \val ->
                    next (Array.snoc props' (Prop prop val))
              )
              (\v -> evalBackendExpr (bindLocal env (One (NeutLit (LitRecord v)))) body)
              props
              []
          UnpackUpdate hd props ->
            makeLet Nothing (evalBackendExpr env hd) \hd' ->
              foldr
                ( \(Prop prop expr) next props' ->
                    makeLet Nothing (evalBackendExpr env expr) \val ->
                      next (Array.snoc props' (Prop prop val))
                )
                (\v -> evalBackendExpr (bindLocal env (One (NeutUpdate hd' v))) body)
                props
                []
          UnpackArray exprs ->
            foldr
              ( \expr next exprs' ->
                  makeLet Nothing (evalBackendExpr env expr) \val ->
                    next (Array.snoc exprs' val)
              )
              (\v -> evalBackendExpr (bindLocal env (One (NeutLit (LitArray v)))) body)
              exprs
              []
          UnpackData qual ct ty tag fields ->
            foldr
              ( \(Tuple field expr) next props' ->
                  makeLet Nothing (evalBackendExpr env expr) \val ->
                    next (Array.snoc props' (Tuple field val))
              )
              (\v -> evalBackendExpr (bindLocal env (One (NeutData qual ct ty tag v))) body)
              fields
              []
      RewriteDistBranchesLet ident _ branches def body ->
        rewriteBranches (\val -> makeLet ident val (\arg -> evalBackendExpr (bindLocal env (One arg)) body))
          $ evalBranches env (map (evalPairBackend env) branches) (defer \_ -> evalBackendExpr env def)
      RewriteDistBranchesLetBinding ident _ branches def tys ident2 _ binding2 rest ->
        let
          e = unwrap env
          tys' = if Map.isEmpty e.typeSubst then tys else map (TypeSubstitution.substituteWith e.typeInfoMemo e.typeSubst) tys
        in
          foldr SemTyped
            ( makeLet ident2
                ( rewriteBranches (\val -> makeLet ident val (\arg -> evalBackendExpr (bindLocal env (One arg)) binding2))
                    $ evalBranches env (map (evalPairBackend env) branches) (defer \_ -> evalBackendExpr env def)
                )
                (\val2 -> evalBackendExpr (bindLocal (bindLocal env (One NeutPrimUndefined)) (One val2)) rest)
            )
            tys'
      RewriteDistBranchesOp branches def op ->
        rewriteBranches dist $ evalBranches env (map (evalPairBackend env) branches) (defer \_ -> evalBackendExpr env def)
        where
        dist = case op of
          DistApp spine ->
            \v -> evalApp env v (NonEmptyArray.toArray (map (evalBackendExpr env) spine))
          DistUncurriedApp spine ->
            \v -> evalUncurriedApp env v (map (evalBackendExpr env) spine)
          DistAccessor acc ->
            \v -> evalAccessor env v acc
          DistPrimOp1 op1 ->
            \v -> evalPrimOp env (Op1 op1 v)
          DistPrimOp2L op2 rhs ->
            \v -> evalPrimOp env (Op2 op2 v (evalBackendExpr env rhs))
          DistPrimOp2R lhs op2 ->
            \v -> evalPrimOp env (Op2 op2 (evalBackendExpr env lhs) v)
  ExprSyntax (BackendAnalysis s) expr ->
    case expr of
      Abs idents body ->
        let
          w = max (unwrap env).inlineWeight s.size
        in
          foldr1Array
            (\(Tuple ident _) next env' -> SemLam ident w (\arg -> next (bindLocal env' (One arg))))
            (\(Tuple ident _) env' -> SemLam ident w (\arg -> evalBackendExpr (bindLocal env' (One arg)) body))
            idents
            env
      _ ->
        evalSyntaxBackend env expr

hasFreeTypeVarsNeutral :: Array String -> NeutralExpr -> Boolean
hasFreeTypeVarsNeutral targets (NeutralExpr a) = hasFreeTypeVarsSyntax hasFreeTypeVarsNeutral targets a

evalNeutralExpr :: Env -> NeutralExpr -> BackendSemantics
evalNeutralExpr env (NeutralExpr a) = evalSyntaxNeutral env a

-- | Ajoute un argument supplémentaire à la fin (snoc) de l'épine (spine) d'application d'une fonction externe.
snocApp :: Array ExternSpine -> BackendSemantics -> Array ExternSpine
snocApp prev next = case Array.last prev of
  Just (ExternApp apps) ->
    Array.snoc (Array.dropEnd 1 prev) (ExternApp (Array.snoc apps next))
  _ ->
    Array.snoc prev (ExternApp [ next ])

-- | Évalue l'application d'une fonction à ses arguments (l'épine). Gère la beta-réduction si la fonction est une abstraction connue.
-- | Top-level lambda arguments are excluded from pre-application head weight
-- | because `argsInlineWeightFor` checks the callee's exact parameter usage
-- | (avoiding penalizing linear single-use continuations such as `ST` / `Effect`
-- | `do`-blocks while still capping dictionary/record chains).
withArrayArgsWeight :: Env -> Array BackendSemantics -> Env
withArrayArgsWeight env@(Env e) args =
  let
    limit = maxHeuristicInlineWeight + 1
    extra = nonLambdaArgsWeight limit args
  in
    if extra <= e.inlineWeight then env
    else Env (e { inlineWeight = min limit extra })

withArrayArgsWeightFrom :: Env -> Array BackendSemantics -> Int -> Env
withArrayArgsWeightFrom env@(Env e) args startIdx =
  let
    n = Array.length args
  in
    if startIdx >= n then env
    else
      let
        limit = maxHeuristicInlineWeight + 1
        loop i acc
          | i >= n || acc > limit = acc
          | otherwise = case Array.index args i of
              Nothing -> acc
              Just arg
                | isSemLambdaArg arg -> loop (i + 1) acc
                | otherwise -> loop (i + 1) (semInlineWeight limit acc arg)
        extra = loop startIdx 0
      in
        if extra <= e.inlineWeight then env
        else Env (e { inlineWeight = min limit extra })

nonLambdaArgsWeight :: Int -> Spine BackendSemantics -> Int
nonLambdaArgsWeight limit args = loop 0 0
  where
  n = Array.length args
  loop i acc
    | i >= n || acc > limit = acc
    | otherwise = case Array.index args i of
        Nothing -> acc
        Just arg
          | isSemLambdaArg arg -> loop (i + 1) acc
          | otherwise -> loop (i + 1) (semInlineWeight limit acc arg)

evalApp :: Env -> BackendSemantics -> Spine BackendSemantics -> BackendSemantics
evalApp env hd spine = go Nothing env hd spine 0
  where
  isDirectAppHead :: BackendSemantics -> Boolean
  isDirectAppHead = case _ of
    SemTyped _ inner -> isDirectAppHead inner
    SemTypeApp _ inner -> isDirectAppHead inner
    SemForAll _ _ _ -> true
    SemLam _ _ _ -> true
    SemLet _ _ _ _ -> true
    SemLetRec _ _ -> true
    SemRef _ [] _ -> true
    NeutCtorDef _ _ _ _ _ -> true
    NeutFail _ -> true
    _ -> false

  sliceFrom :: Int -> Array BackendSemantics -> Array BackendSemantics
  sliceFrom idx sp = if idx == 0 then sp else Array.slice idx (Array.length sp) sp

  go :: Maybe ExprType -> Env -> BackendSemantics -> Array BackendSemantics -> Int -> BackendSemantics
  go mbTy env' fn0 sp idx =
    let
      n = Array.length sp
      rem = n - idx
    in
      case fn0 of
        SemTyped ty fn ->
          go (Just ty) env' fn sp idx
        SemForAll vars bodyTy run | rem > 0 ->
          let
            eraseSub = eraseTypeVars vars
            erasedTy = TypeSubstitution.substituteWith (unwrap env').typeInfoMemo eraseSub bodyTy
            nextMbTy = case mbTy of
              Just _ -> mbTy
              Nothing -> Just erasedTy
          in
            go nextMbTy env' (run eraseSub) sp idx
        NeutFail err ->
          NeutFail err
        _ ->
          case Array.index sp idx of
            Just (NeutFail err) ->
              NeutFail err
            Just arg ->
              case fn0 of
                SemLam _ lamW k ->
                  makeLetWithWeight lamW Nothing arg \nextArg ->
                    let
                      nextTy = mbTy >>= consumeApplicationType 1
                    in
                      go nextTy env' (k nextArg) sp (idx + 1)
                SemRef ref spRef sem ->
                  let
                    nextTy = mbTy >>= consumeApplicationType 1
                    callEnv = withArrayArgsWeightFrom env' sp (idx + 1)
                  in
                    go nextTy env' (evalRef callEnv ref spRef (ExternApp [ arg ]) sem) sp (idx + 1)
                SemLet ident w val k ->
                  SemLet ident w val \nextVal ->
                    let
                      body = k nextVal
                    in
                      if isDirectAppHead body then
                        go mbTy (bindLocal env' (One nextVal)) body sp idx
                      else
                        makeLetWithWeight w Nothing body \nextFn ->
                          go mbTy (bindLocal (bindLocal env' (One nextVal)) (One nextFn)) nextFn sp idx
                SemLetRec vals k ->
                  SemLetRec vals \nextVals ->
                    let
                      body = k nextVals
                    in
                      if isDirectAppHead body then
                        go mbTy (bindLocal env' (Group nextVals)) body sp idx
                      else
                        makeLet Nothing body \nextFn ->
                          go mbTy (bindLocal (bindLocal env' (Group nextVals)) (One nextFn)) nextFn sp idx
                NeutApp fn applied ->
                  withApplicationType mbTy rem $
                    go Nothing env' fn (applied <> sliceFrom idx sp) 0
                NeutCtorDef qual ct ty tag fields
                  | Array.length fields == rem ->
                      withApplicationType mbTy rem $
                        NeutData qual ct ty tag (Array.zip fields (sliceFrom idx sp))
                SemTypeApp _ fn
                  | Just (Tuple qual (Tuple ct (Tuple ty (Tuple tag fields)))) <- unwrapCtorDef fn
                  , Array.length fields == rem ->
                      withApplicationType mbTy rem $
                        NeutData qual ct ty tag (Array.zip fields (sliceFrom idx sp))
                fn ->
                  let
                    typedFn = case mbTy of
                      Just ty -> SemTyped ty fn
                      Nothing -> fn
                    app = NeutApp typedFn (sliceFrom idx sp)
                  in
                    withApplicationType mbTy rem app
            Nothing ->
              case fn0 of
                NeutApp fn applied ->
                  withApplicationType mbTy 0 $
                    go Nothing env' fn applied 0
                NeutCtorDef qual ct ty tag fields
                  | Array.null fields ->
                      withApplicationType mbTy 0 $
                        NeutData qual ct ty tag []
                SemTypeApp _ fn
                  | Just (Tuple qual (Tuple ct (Tuple ty (Tuple tag fields)))) <- unwrapCtorDef fn
                  , Array.null fields ->
                      withApplicationType mbTy 0 $
                        NeutData qual ct ty tag []
                fn ->
                  case mbTy of
                    Just ty -> SemTyped ty fn
                    Nothing -> fn

  withApplicationType mbTy count value =
    let
      finalTy = mbTy >>= consumeApplicationType count
    in
      case finalTy of
        Just ty -> case value of
          SemTyped _ inner -> SemTyped ty inner
          _ -> SemTyped ty value
        Nothing -> value

  unwrapCtorDef = case _ of
    SemTyped _ inner -> unwrapCtorDef inner
    SemTypeApp _ inner -> unwrapCtorDef inner
    NeutCtorDef qual ct ty tag fields -> Just (Tuple qual (Tuple ct (Tuple ty (Tuple tag fields))))
    _ -> Nothing

  -- Dictionaries are runtime arguments too. Consume their constraints before
  -- the ordinary parameters, preserving any partially applied result type.
  consumeApplicationType 0 ty = Just ty
  consumeApplicationType count (ForAll vars ty) = do
    res <- consumeApplicationType count ty
    if not (TypeSubstitution.hasFreeTypeVarsWith (unwrap env).typeInfoMemo vars res) then Just res
    else Nothing
  consumeApplicationType count (ConstrainedType constraints body) =
    if count < Array.length constraints then
      Just (ConstrainedType (Array.drop count constraints) body)
    else
      consumeApplicationType (count - Array.length constraints) body
  consumeApplicationType count (Func args ret) =
    if count < Array.length args then
      Just (Func (Array.drop count args) ret)
    else
      consumeApplicationType (count - Array.length args) ret
  consumeApplicationType _ _ = Nothing

-- | Évalue l'application d'une fonction décurryfiée. Tente de saturer la fonction avec 
-- | les arguments fournis.
evalUncurriedApp :: Env -> BackendSemantics -> Spine BackendSemantics -> BackendSemantics
evalUncurriedApp env hd spine = go Nothing env hd
  where
  isDirectUncurriedHead :: BackendSemantics -> Boolean
  isDirectUncurriedHead = case _ of
    SemTyped _ inner -> isDirectUncurriedHead inner
    SemTypeApp _ inner -> isDirectUncurriedHead inner
    SemForAll _ _ _ -> true
    SemMkFn _ -> true
    SemLet _ _ _ _ -> true
    SemRef _ [] _ -> true
    NeutFail _ -> true
    _ -> false

  go mbTy env' = case _ of
    SemTyped ty a ->
      go (Just ty) env' a
    SemForAll vars bodyTy run ->
      let
        eraseSub = eraseTypeVars vars
        erasedTy = TypeSubstitution.substituteWith (unwrap env').typeInfoMemo eraseSub bodyTy
        nextMbTy = case mbTy of
          Just _ -> mbTy
          Nothing -> Just erasedTy
      in
        go nextMbTy env' (run eraseSub)
    SemMkFn mk ->
      evalUncurriedBeta NeutUncurriedApp mk spine
    SemRef ref sp sem ->
      guardFailOver identity spine \spine' ->
        evalRef env' ref sp (ExternUncurriedApp spine') sem
    SemLet ident w val k ->
      SemLet ident w val \nextVal ->
        let
          body = k nextVal
        in
          if isDirectUncurriedHead body then
            go mbTy (bindLocal env' (One nextVal)) body
          else
            makeLetWithWeight w Nothing body \nextFn ->
              evalUncurriedApp (bindLocal (bindLocal env' (One nextVal)) (One nextFn)) nextFn spine
    NeutFail err ->
      NeutFail err
    hd' ->
      let
        app spine' = NeutUncurriedApp hd' spine'
      in
        guardFailOver identity spine \spine' -> case mbTy of
          Just ty -> SemTyped ty (app spine')
          Nothing -> app spine'

-- | Évalue l'application d'une fonction décurryfiée avec effets (UncurriedEffectApp).
evalUncurriedEffectApp :: Env -> BackendSemantics -> Spine BackendSemantics -> BackendSemantics
evalUncurriedEffectApp env hd spine = go Nothing env hd
  where
  isDirectUncurriedEffectHead :: BackendSemantics -> Boolean
  isDirectUncurriedEffectHead = case _ of
    SemTyped _ inner -> isDirectUncurriedEffectHead inner
    SemTypeApp _ inner -> isDirectUncurriedEffectHead inner
    SemForAll _ _ _ -> true
    SemMkEffectFn _ -> true
    SemLet _ _ _ _ -> true
    NeutFail _ -> true
    _ -> false

  go mbTy env' = case _ of
    SemTyped ty a ->
      go (Just ty) env' a
    SemForAll vars bodyTy run ->
      let
        eraseSub = eraseTypeVars vars
        erasedTy = TypeSubstitution.substituteWith (unwrap env').typeInfoMemo eraseSub bodyTy
        nextMbTy = case mbTy of
          Just _ -> mbTy
          Nothing -> Just erasedTy
      in
        go nextMbTy env' (run eraseSub)
    SemMkEffectFn mk ->
      evalUncurriedBeta NeutUncurriedEffectApp mk spine
    SemLet ident w val k ->
      SemLet ident w val \nextVal ->
        let
          body = k nextVal
        in
          if isDirectUncurriedEffectHead body then
            go mbTy (bindLocal env' (One nextVal)) body
          else
            makeLetWithWeight w Nothing body \nextFn ->
              evalUncurriedEffectApp (bindLocal (bindLocal env' (One nextVal)) (One nextFn)) nextFn spine
    NeutFail err ->
      NeutFail err
    hd' ->
      let
        app spine' = NeutUncurriedEffectApp hd' spine'
      in
        guardFailOver identity spine \spine' -> case mbTy of
          Just ty -> SemTyped ty (app spine')
          Nothing -> app spine'

-- | Applique la beta-réduction sur une fonction décurryfiée saturée.
evalUncurriedBeta :: (BackendSemantics -> Spine BackendSemantics -> BackendSemantics) -> MkFn BackendSemantics -> Spine BackendSemantics -> BackendSemantics
evalUncurriedBeta fn mk spine = go mk 0
  where
  n = Array.length spine
  go cur idx = case cur of
    MkFnNext _ k -> case Array.index spine idx of
      Just (NeutFail err) -> NeutFail err
      Just arg ->
        makeLet Nothing arg \nextArg ->
          go (k nextArg) (idx + 1)
      Nothing ->
        unsafeCrashWith "Uncurried function applied to too few arguments"
    MkFnApplied a ->
      if idx >= n then a
      else fn a (if idx == 0 then spine else Array.slice idx n spine)

-- | Évalue séquentiellement une liste d'arguments (l'épine) et les applique à une sémantique de base.
evalSpine :: Env -> BackendSemantics -> Array ExternSpine -> BackendSemantics
evalSpine env = foldl go
  where
  go hd = case _ of
    ExternApp spine ->
      evalApp env hd spine
    ExternUncurriedApp spine ->
      evalUncurriedApp env hd spine
    ExternAccessor accessor ->
      evalAccessor env hd accessor
    ExternPrimOp op1 ->
      evalPrimOp env (Op1 op1 hd)
    ExternTypeApp ty ->
      evalTypeApp env hd ty
    ExternDictType _ ->
      hd

-- | Retain type arguments on references until the implementation is available.
-- | Its syntax is instantiated before value arguments enter the callee's scope.
evalTypeApp :: Env -> BackendSemantics -> ExprType -> BackendSemantics
evalTypeApp env@(Env e) = case _, _ of
  SemForAll vars bodyTy run, ty ->
    case Array.uncons vars of
      Just { head: name, tail: remaining }
        | Array.null remaining ->
            let
              sub = Map.singleton name ty
            in
              SemTyped (TypeSubstitution.substituteWith e.typeInfoMemo sub bodyTy) (run sub)
        | otherwise ->
            let
              sub0 = Map.singleton name ty
              scope = TypeSubstitution.underForAllWith e.typeInfoMemo sub0 remaining bodyTy
              bodyTy' = TypeSubstitution.substituteWith e.typeInfoMemo scope.substitution scope.body
            in
              SemForAll scope.vars bodyTy' \moreSub ->
                run (applyScopeSubst sub0 remaining scope.vars moreSub)
      Nothing ->
        evalTypeApp env (SemTyped bodyTy (run Map.empty)) ty
  SemTyped (ForAll vars bodyTy) fn, ty
    | Just { head: name, tail: remaining } <- Array.uncons vars ->
        let
          rest = if Array.null remaining then bodyTy else ForAll remaining bodyTy
          instantiated = TypeSubstitution.substituteWith e.typeInfoMemo (Map.singleton name ty) rest
        in
          SemTyped instantiated (evalTypeApp env fn ty)
  SemTyped _ fn, ty -> evalTypeApp env fn ty
  SemRef ref spine sem, ty -> evalRef env ref spine (ExternTypeApp ty) sem
  SemLet ident w val k, ty ->
    SemLet ident w val \nextVal ->
      evalTypeApp (bindLocal env (One nextVal)) (k nextVal) ty
  SemLetRec vals k, ty ->
    SemLetRec vals \nextVals ->
      evalTypeApp (bindLocal env (Group nextVals)) (k nextVals) ty
  fn@(SemLam _ _ _), _ -> fn
  fn@(SemMkFn _), _ -> fn
  fn@(SemMkEffectFn _), _ -> fn
  fn@(SemEffectBind _ _ _), _ -> fn
  fn@(SemEffectPure _), _ -> fn
  fn@(SemEffectDefer _), _ -> fn
  fn, ty -> SemTypeApp ty fn

-- | Consume one explicitly quantified parameter with capture-avoiding
-- | substitution across both the remaining signature and the body.
instantiateNeutralType :: ExprType -> NeutralExpr -> Maybe NeutralExpr
instantiateNeutralType = instantiateNeutralTypeWith TypeSubstitution.noTypeInfo

instantiateNeutralTypeWith :: TypeSubstitution.TypeInfoMemo -> ExprType -> NeutralExpr -> Maybe NeutralExpr
instantiateNeutralTypeWith info arg expr = instantiateNeutralTypesWith info [ arg ] expr

-- | Simultaneously consume `k <= length vars` leading quantifiers from a
-- | `ForAll`-typed neutral expression. Applying all bindings in one
-- | simultaneous map avoids sequential variable capture (e.g. `maybe @b @(Array b)`),
-- | and any remaining quantifier colliding with free variables of `args` is
-- | alpha-renamed consistently in BOTH the remaining signature and `body`.
instantiateNeutralTypes :: Array ExprType -> NeutralExpr -> Maybe NeutralExpr
instantiateNeutralTypes = instantiateNeutralTypesWith TypeSubstitution.noTypeInfo

instantiateNeutralTypesWith :: TypeSubstitution.TypeInfoMemo -> Array ExprType -> NeutralExpr -> Maybe NeutralExpr
instantiateNeutralTypesWith info args (NeutralExpr (Typed (ForAll vars bodyTy) body))
  | not (Array.null args) && Array.length args <= Array.length vars =
      let
        k = Array.length args
        takenVars = Array.take k vars
        remaining = Array.drop k vars
        renamed =
          if Array.null remaining || not (Array.any (TypeSubstitution.hasFreeTypeVarsWith info remaining) args) then
            { remVars: remaining, renameSub: Map.empty }
          else
            let
              argFreeVars = foldl (\acc ty -> Set.union acc (TypeSubstitution.typeVariables ty)) Set.empty args
              bodyFreeVars = Set.union (TypeSubstitution.typeVariables bodyTy) (neutralTypeVariables body)
              avoid0 = Set.union (Set.fromFoldable vars) (Set.union argFreeVars bodyFreeVars)
              step acc v =
                if Set.member v argFreeVars then
                  let v' = freshNeutralTypeVar acc.avoid v
                  in
                    { avoid: Set.insert v' acc.avoid
                    , remVars: Array.snoc acc.remVars v'
                    , renameSub: Map.insert v (TypeVar v') acc.renameSub
                    }
                else
                  acc { remVars = Array.snoc acc.remVars v }
              res = foldl step { avoid: avoid0, remVars: [], renameSub: Map.empty } remaining
            in
              { remVars: res.remVars, renameSub: res.renameSub }
        sub = Map.union (Map.fromFoldable (Array.zip takenVars args)) renamed.renameSub
        bodyTy' = TypeSubstitution.substituteWith info sub bodyTy
        restTy = if Array.null renamed.remVars then bodyTy' else ForAll renamed.remVars bodyTy'
        body' = substituteNeutralTypesWith info sub body
      in
        Just (NeutralExpr (Typed restTy body'))
instantiateNeutralTypesWith _ _ _ = Nothing

freshNeutralTypeVar :: Set.Set String -> String -> String
freshNeutralTypeVar avoid base = go 0
  where
  go n =
    let candidate = base <> "$t" <> show n
    in if Set.member candidate avoid then go (n + 1) else candidate

neutralTypeVariables :: NeutralExpr -> Set.Set String
neutralTypeVariables (NeutralExpr expr) = case expr of
  Typed ty inner -> Set.union (TypeSubstitution.typeVariables ty) (neutralTypeVariables inner)
  Syn.TypeApp inner ty -> Set.union (neutralTypeVariables inner) (TypeSubstitution.typeVariables ty)
  _ -> Foldable.foldMap neutralTypeVariables expr

isAliasNeutral :: NeutralExpr -> Boolean
isAliasNeutral (NeutralExpr (Typed _ inner)) = isAliasNeutral inner
isAliasNeutral (NeutralExpr (Syn.TypeApp inner _)) = isAliasNeutral inner
isAliasNeutral (NeutralExpr (Var _)) = true
isAliasNeutral _ = false

isSemLambdaArg :: BackendSemantics -> Boolean
isSemLambdaArg = case _ of
  SemTyped _ inner -> isSemLambdaArg inner
  SemForAll vars _ run -> isSemLambdaArg (run (eraseTypeVars vars))
  SemTypeApp _ inner -> isSemLambdaArg inner
  SemLam _ _ _ -> true
  SemMkFn _ -> true
  _ -> false

hasExplicitInlineForApp :: Boolean -> Int -> Maybe (Map InlineAccessor InlineDirective) -> Array BackendSemantics -> Array ExternSpine -> Boolean
hasExplicitInlineForApp _ _ Nothing _ _ = false
hasExplicitInlineForApp allowRef exprSize (Just dirs) args tail =
  case matchLeadingAccessor tail of
    Just { prop, rest } ->
      case Map.lookup (InlineSpineProp prop) dirs of
        Just InlineAlways -> true
        Just (InlineArity n) -> spineLeadingAppArity rest >= n
        Just InlineNever -> false
        _ -> refAllowed
    Nothing -> refAllowed
  where
  matchLeadingAccessor arr = case Array.uncons arr of
    Just { head: ExternApp _, tail: t } -> matchLeadingAccessor t
    Just { head: ExternAccessor (GetProp prop), tail: rest } -> Just { prop, rest }
    _ -> Nothing
  refAllowed = case Map.lookup InlineRef dirs of
    -- Synthesized dictionary directives attach `InlineAlways` up to size 512.
    -- Keep `ForAll` value-call instantiation for explicit `InlineArity`
    -- directives and genuinely small primitives/dictionaries, without unrolling
    -- recursive RowToList/codec chains into multi-megabyte functions.
    Just InlineAlways -> allowRef && exprSize <= 48
    Just (InlineArity n) | Array.length args >= n -> true
    _ -> false

instantiateForValueCall :: TypeSubstitution.TypeInfoMemo -> NeutralExpr -> Array BackendSemantics -> Maybe NeutralExpr
instantiateForValueCall info (NeutralExpr (Typed outerTy@(ForAll _ _) body)) args =
  let
    Tuple allVars strippedTy = peelAllForAll outerTy []
    inferred = unifyArgs strippedTy args Map.empty
    fullSubst = foldl
      ( \acc varName -> case Map.lookup varName acc of
          Just ty | not (hasAnyTypeVar ty) -> acc
          _ -> Map.insert varName Any acc
      )
      inferred
      allVars
  in
    Just (substituteNeutralTypesWith info fullSubst (NeutralExpr (Typed strippedTy body)))
  where
  peelAllForAll (ForAll vs inner) acc = peelAllForAll inner (acc <> vs)
  peelAllForAll ty acc = Tuple acc ty
instantiateForValueCall _ _ _ = Nothing

inferDictVarsFromCall :: Array String -> NeutralExpr -> Array BackendSemantics -> Map String ExprType
inferDictVarsFromCall dictVars body args =
  let
    Tuple shadowed strippedTy = case body of
      NeutralExpr (Typed ty _) -> peel ty Set.empty
      _ -> Tuple Set.empty Any
    inferred = unifyArgs strippedTy args Map.empty
  in
    foldl
      ( \acc varName ->
          if Set.member varName shadowed then
            Map.insert varName Any acc
          else case Map.lookup varName inferred of
            Just ty | not (hasAnyTypeVar ty) -> Map.insert varName ty acc
            _ -> Map.insert varName Any acc
      )
      Map.empty
      dictVars
  where
  peel (ForAll vs inner) acc = peel inner (Set.union acc (Set.fromFoldable vs))
  peel ty acc = Tuple acc ty

semType :: BackendSemantics -> Maybe ExprType
semType = case _ of
  SemTyped ty _ -> Just ty
  SemForAll vars bodyTy _ -> Just (ForAll vars bodyTy)
  NeutLit (LitInt _) -> Just Int
  NeutLit (LitNumber _) -> Just Number
  NeutLit (LitString _) -> Just String
  NeutLit (LitChar _) -> Just Char
  NeutLit (LitBoolean _) -> Just Boolean
  _ -> Nothing

unifyArgs :: ExprType -> Array BackendSemantics -> Map String ExprType -> Map String ExprType
unifyArgs _ [] s = s
unifyArgs (ForAll _ inner) as s = unifyArgs inner as s
unifyArgs (ConstrainedType constraints inner) as s =
  let
    n = Array.length constraints
    s1 = foldl
      ( \acc (Tuple (Tuple path cArgs) arg) -> case semType arg of
          Just actual -> unifyType (ADT (String.joinWith "." path) path cArgs) actual acc
          Nothing -> acc
      )
      s
      (Array.zip constraints (Array.take n as))
  in
    unifyArgs inner (Array.drop n as) s1
unifyArgs (Func params ret) as s =
  let
    n = Array.length params
    s1 = foldl
      ( \acc (Tuple paramTy arg) -> case semType arg of
          Just actual -> unifyType paramTy actual acc
          Nothing -> acc
      )
      s
      (Array.zip params (Array.take n as))
  in
    unifyArgs ret (Array.drop n as) s1
unifyArgs _ _ s = s

hasAnyTypeVar :: ExprType -> Boolean
hasAnyTypeVar = case _ of
  TypeVar _ -> true
  ADT _ _ ts -> Array.any hasAnyTypeVar ts
  Array t -> hasAnyTypeVar t
  Func ps r -> Array.any hasAnyTypeVar ps || hasAnyTypeVar r
  TypeApp f ts -> hasAnyTypeVar f || Array.any hasAnyTypeVar ts
  ForAll _ b -> hasAnyTypeVar b
  ConstrainedType cs b -> Array.any (\(Tuple _ ts) -> Array.any hasAnyTypeVar ts) cs || hasAnyTypeVar b
  Record r -> hasAnyTypeVar r
  Row fs tail -> Array.any (\(Tuple _ t) -> hasAnyTypeVar t) fs || case tail of
    Nothing -> false
    Just t -> hasAnyTypeVar t
  _ -> false

unifyType :: ExprType -> ExprType -> Map String ExprType -> Map String ExprType
unifyType pat act s = case pat, act of
  TypeVar _, Any -> s
  TypeVar v, t -> case Map.lookup v s of
    Nothing -> Map.insert v t s
    Just _ -> s
  ADT n1 _ a1, ADT n2 _ a2 | n1 == n2 ->
    foldl (\acc (Tuple p a) -> unifyType p a acc) s (Array.zip a1 a2)
  ADT n1 p1 a1, TypeApp f a2 -> case flattenTypeApp f a2 of
    ADT n2 p2 a2' -> unifyType (ADT n1 p1 a1) (ADT n2 p2 a2') s
    _ -> s
  TypeApp f a1, ADT n2 p2 a2 -> case flattenTypeApp f a1 of
    ADT n1 p1 a1' -> unifyType (ADT n1 p1 a1') (ADT n2 p2 a2) s
    _ -> s
  TypeApp f1 a1, TypeApp f2 a2 ->
    foldl (\acc (Tuple p a) -> unifyType p a acc) (unifyType f1 f2 s) (Array.zip a1 a2)
  Array t1, Array t2 -> unifyType t1 t2 s
  Func p1 r1, Func p2 r2
    | Array.length p1 == Array.length p2 ->
        unifyType r1 r2 (foldl (\acc (Tuple p a) -> unifyType p a acc) s (Array.zip p1 p2))
    | Array.length p1 < Array.length p2 ->
        let
          n = Array.length p1
          s1 = foldl (\acc (Tuple p a) -> unifyType p a acc) s (Array.zip p1 (Array.take n p2))
        in
          unifyType r1 (Func (Array.drop n p2) r2) s1
    | otherwise ->
        let
          n = Array.length p2
          s1 = foldl (\acc (Tuple p a) -> unifyType p a acc) s (Array.zip (Array.take n p1) p2)
        in
          unifyType (Func (Array.drop n p1) r1) r2 s1
  Record r1, Record r2 -> unifyType r1 r2 s
  Row fs1 t1, Row fs2 t2 ->
    let
      s1 = foldl (\acc (Tuple (Tuple k1 v1) (Tuple k2 v2)) -> if k1 == k2 then unifyType v1 v2 acc else acc) s (Array.zip fs1 fs2)
    in
      case t1, t2 of
        Just a, Just b -> unifyType a b s1
        _, _ -> s1
  TypeLam vs1 b1, TypeLam vs2 b2 | Array.length vs1 == Array.length vs2 ->
    let
      bound2 = Set.fromFoldable vs2
      inner = unifyType b1 b2 s
    in
      foldl
        (\acc v -> if Map.member v s then acc else Map.delete v acc)
        (Map.filter (\t -> Set.isEmpty (Set.intersection bound2 (TypeSubstitution.typeVariables t))) inner)
        vs1
  ForAll vs b, t ->
    let
      inner = unifyType b t s
    in
      foldl (\acc v -> if Map.member v s then acc else Map.delete v acc) inner vs
  t, ForAll vs b ->
    let
      bound = Set.fromFoldable vs
      inner = unifyType t b s
    in
      Map.filter (\ty -> Set.isEmpty (Set.intersection bound (TypeSubstitution.typeVariables ty))) inner
  _, _ -> s
  where
  flattenTypeApp :: ExprType -> Array ExprType -> ExprType
  flattenTypeApp fn more = case fn of
    ADT n p prev -> ADT n p (prev <> more)
    TypeApp inner prev -> flattenTypeApp inner (prev <> more)
    other -> TypeApp other more

substituteNeutralTypesWith :: TypeSubstitution.TypeInfoMemo -> Map String ExprType -> NeutralExpr -> NeutralExpr
substituteNeutralTypesWith info subst expression
  | Map.isEmpty subst = expression
  | otherwise = fromMaybe expression (substituteNeutralTypesMaybeWith info subst expression)

substituteNeutralTypesMaybeWith :: TypeSubstitution.TypeInfoMemo -> Map String ExprType -> NeutralExpr -> Maybe NeutralExpr
substituteNeutralTypesMaybeWith info subst
  | Map.isEmpty subst = \_ -> Nothing
  | otherwise = go
  where
  go expression@(NeutralExpr syntax) = case syntax of
    Var _ -> Nothing
    Local _ _ -> Nothing
    CtorDef _ _ _ _ -> Nothing
    PrimUndefined -> Nothing
    Fail _ -> Nothing
    Lit lit -> case lit of
      LitArray xs -> map (NeutralExpr <<< Lit <<< LitArray) (mapChanged go xs)
      LitRecord props -> map (NeutralExpr <<< Lit <<< LitRecord) (mapChanged (\(Prop k v) -> map (Prop k) (go v)) props)
      _ -> Nothing
    Typed (ForAll vars bodyTy) body ->
      let
        scope = TypeSubstitution.underForAllAvoidLazyWith info (\_ -> typeNames expression) subst vars bodyTy
      in
        if Map.isEmpty scope.substitution && scope.vars == vars then Nothing
        else
          let
            ty' = TypeSubstitution.substituteMaybeWith info scope.substitution scope.body
            body' = substituteNeutralTypesMaybeWith info scope.substitution body
          in
            if scope.vars == vars then case ty', body' of
              Nothing, Nothing -> Nothing
              _, _ -> Just $ NeutralExpr $ Typed (ForAll vars (fromMaybe scope.body ty')) (fromMaybe body body')
            else
              Just $ NeutralExpr $ Typed (ForAll scope.vars (fromMaybe scope.body ty')) (fromMaybe body body')
    Typed ty body -> case TypeSubstitution.substituteMaybeWith info subst ty, go body of
      Nothing, Nothing -> Nothing
      ty', body' -> Just $ NeutralExpr $ Typed (fromMaybe ty ty') (fromMaybe body body')
    Syn.TypeApp fn ty -> case go fn, TypeSubstitution.substituteMaybeWith info subst ty of
      Nothing, Nothing -> Nothing
      fn', ty' -> Just $ NeutralExpr $ Syn.TypeApp (fromMaybe fn fn') (fromMaybe ty ty')
    App fn args -> case go fn, mapChangedNEA go args of
      Nothing, Nothing -> Nothing
      fn', args' -> Just $ NeutralExpr $ App (fromMaybe fn fn') (fromMaybe args args')
    Abs args body -> map (NeutralExpr <<< Abs args) (go body)
    UncurriedApp fn args -> case go fn, mapChanged go args of
      Nothing, Nothing -> Nothing
      fn', args' -> Just $ NeutralExpr $ UncurriedApp (fromMaybe fn fn') (fromMaybe args args')
    UncurriedAbs args body -> map (NeutralExpr <<< UncurriedAbs args) (go body)
    UncurriedEffectApp fn args -> case go fn, mapChanged go args of
      Nothing, Nothing -> Nothing
      fn', args' -> Just $ NeutralExpr $ UncurriedEffectApp (fromMaybe fn fn') (fromMaybe args args')
    UncurriedEffectAbs args body -> map (NeutralExpr <<< UncurriedEffectAbs args) (go body)
    Accessor a acc -> map (\a' -> NeutralExpr (Accessor a' acc)) (go a)
    Update a props -> case go a, mapChanged (\(Prop k v) -> map (Prop k) (go v)) props of
      Nothing, Nothing -> Nothing
      a', props' -> Just $ NeutralExpr $ Update (fromMaybe a a') (fromMaybe props props')
    CtorSaturated q ct p i fields ->
      map (NeutralExpr <<< CtorSaturated q ct p i) (mapChanged (\(Tuple k v) -> map (Tuple k) (go v)) fields)
    LetRec lvl binds body -> case mapChangedNEA (\(Tuple k v) -> map (Tuple k) (go v)) binds, go body of
      Nothing, Nothing -> Nothing
      binds', body' -> Just $ NeutralExpr $ LetRec lvl (fromMaybe binds binds') (fromMaybe body body')
    Let ident lvl val body -> case go val, go body of
      Nothing, Nothing -> Nothing
      val', body' -> Just $ NeutralExpr $ Let ident lvl (fromMaybe val val') (fromMaybe body body')
    EffectBind ident lvl val body -> case go val, go body of
      Nothing, Nothing -> Nothing
      val', body' -> Just $ NeutralExpr $ EffectBind ident lvl (fromMaybe val val') (fromMaybe body body')
    EffectPure a -> map (NeutralExpr <<< EffectPure) (go a)
    EffectDefer a -> map (NeutralExpr <<< EffectDefer) (go a)
    Branch branches def -> case mapChangedNEA goPair branches, go def of
      Nothing, Nothing -> Nothing
      branches', def' -> Just $ NeutralExpr $ Branch (fromMaybe branches branches') (fromMaybe def def')
    PrimOp op -> case op of
      Op1 op1 a -> map (NeutralExpr <<< PrimOp <<< Op1 op1) (go a)
      Op2 op2 a b -> case go a, go b of
        Nothing, Nothing -> Nothing
        a', b' -> Just $ NeutralExpr $ PrimOp (Op2 op2 (fromMaybe a a') (fromMaybe b b'))
    PrimEffect eff -> case eff of
      EffectRefNew a -> map (NeutralExpr <<< PrimEffect <<< EffectRefNew) (go a)
      EffectRefRead a -> map (NeutralExpr <<< PrimEffect <<< EffectRefRead) (go a)
      EffectRefWrite a b -> case go a, go b of
        Nothing, Nothing -> Nothing
        a', b' -> Just $ NeutralExpr $ PrimEffect (EffectRefWrite (fromMaybe a a') (fromMaybe b b'))

  goPair (Pair a b) = case go a, go b of
    Nothing, Nothing -> Nothing
    a', b' -> Just (Pair (fromMaybe a a') (fromMaybe b b'))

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
            Just x' -> Just (buildChanged (Array.snoc (Array.slice 0 i xs) x') (i + 1))
    buildChanged acc i
      | i >= n = acc
      | otherwise = case Array.index xs i of
          Nothing -> acc
          Just x -> buildChanged (Array.snoc acc (fromMaybe x (f x))) (i + 1)

  mapChangedNEA :: forall a. (a -> Maybe a) -> NonEmptyArray a -> Maybe (NonEmptyArray a)
  mapChangedNEA f nea = mapChanged f (NonEmptyArray.toArray nea) >>= NonEmptyArray.fromArray

  typeNames (NeutralExpr node) = foldMap typeNames node <> case node of
    Typed ty _ -> TypeSubstitution.typeVariables ty
    Syn.TypeApp _ ty -> TypeSubstitution.typeVariables ty
    _ -> Set.empty

-- | Reconstruit une expression neutre (non réductible) à partir d'une épine d'arguments.
neutralSpine :: BackendSemantics -> Array ExternSpine -> BackendSemantics
neutralSpine = foldl go
  where
  go hd = case _ of
    ExternApp apps ->
      NeutApp hd apps
    ExternUncurriedApp apps ->
      NeutUncurriedApp hd apps
    ExternAccessor acc ->
      NeutAccessor hd acc
    ExternPrimOp op1 ->
      NeutPrimOp (Op1 op1 hd)
    ExternTypeApp ty ->
      SemTypeApp ty hd
    ExternDictType _ ->
      hd

-- | Évalue l'accès à une propriété d'un enregistrement (record). Si l'enregistrement est statique, extrait directement la valeur.
evalAccessor :: Env -> BackendSemantics -> BackendAccessor -> BackendSemantics
evalAccessor env lhs accessor = floatLet lhs case _ of
  SemTyped ty (SemRef ref@(EvalExtern _) spine sem)
    | GetProp _ <- accessor
    , Array.all (not <<< isNotTypeApp) spine ->
        evalRef env ref (Array.snoc spine (ExternDictType ty)) (ExternAccessor accessor) sem
  SemTyped _ a ->
    evalAccessor env a accessor
  SemForAll vars _ run ->
    evalAccessor env (run (eraseTypeVars vars)) accessor
  SemTypeApp _ a ->
    evalAccessor env a accessor
  SemRef (EvalLocal _ _) [] sem
    | Just proj <- projectTrivialLocalField accessor (deref (force sem)) ->
        proj
  SemRef ref spine sem ->
    evalRef env ref spine (ExternAccessor accessor) sem
  NeutLit (LitRecord props)
    | GetProp prop <- accessor
    , Just sem <- Array.findMap (\(Prop p v) -> guard (p == prop) $> v) props ->
        sem
  NeutUpdate rec props
    | GetProp prop <- accessor ->
        case Array.findMap (\(Prop p v) -> guard (p == prop) $> v) props of
          Just sem ->
            sem
          Nothing ->
            evalAccessor env rec accessor
  NeutLit (LitArray values)
    | GetIndex n <- accessor
    , Just sem <- Array.index values n ->
        sem
  NeutData _ _ _ _ fields
    | GetCtorField _ _ _ _ _ n <- accessor
    , Just (Tuple _ sem) <- Array.index fields n ->
        sem
  NeutData _ _ _ _ [ Tuple _ inner ]
    | GetProp _ <- accessor ->
        evalAccessor env inner accessor
    | GetIndex _ <- accessor ->
        evalAccessor env inner accessor
  NeutFail err ->
    NeutFail err
  lhs' ->
    NeutAccessor lhs' accessor
  where
  projectTrivialLocalField acc val = case acc, val of
    GetCtorField _ _ _ _ _ n, NeutData _ _ _ _ fields
      | Just (Tuple _ fieldSem) <- Array.index fields n
      , isTrivialProjectedField fieldSem ->
          Just fieldSem
    GetProp prop, NeutLit (LitRecord props)
      | Just fieldSem <- Array.findMap (\(Prop p v) -> guard (p == prop) $> v) props
      , isTrivialProjectedField fieldSem ->
          Just fieldSem
    GetProp prop, NeutUpdate _ props
      | Just fieldSem <- Array.findMap (\(Prop p v) -> guard (p == prop) $> v) props
      , isTrivialProjectedField fieldSem ->
          Just fieldSem
    _, _ -> Nothing

  isTrivialProjectedField = case _ of
    SemTyped _ a -> isTrivialProjectedField a
    SemTypeApp _ a -> isTrivialProjectedField a
    NeutLocal _ _ -> true
    NeutVar _ -> true
    NeutStop _ -> true
    SemRef (EvalLocal _ _) [] _ -> true
    SemRef (EvalExtern _) [] _ -> true
    NeutLit lit -> case lit of
      LitInt _ -> true
      LitNumber _ -> true
      LitString s -> CodeUnits.length s <= 32
      LitChar _ -> true
      LitBoolean _ -> true
      _ -> false
    _ -> false

-- | Évalue la mise à jour d'un enregistrement (record update).
evalUpdate :: BackendSemantics -> Array (Prop BackendSemantics) -> BackendSemantics
evalUpdate lhs props = floatLet lhs case _ of
  SemTyped _ a ->
    evalUpdate a props
  SemForAll vars _ run ->
    evalUpdate (run (eraseTypeVars vars)) props
  SemTypeApp _ a ->
    evalUpdate a props
  NeutLit (LitRecord props') ->
    NeutLit (LitRecord (NonEmptyArray.head <$> Array.groupAllBy (comparing propKey) (props <> props')))
  NeutUpdate r props' ->
    NeutUpdate r (NonEmptyArray.head <$> Array.groupAllBy (comparing propKey) (props <> props'))
  lhs' ->
    NeutUpdate lhs' props

-- | Évalue une structure conditionnelle (case/branches). Tente d'éliminer les branches mortes si la condition est statiquement connue.
evalBranches :: Env -> NonEmptyArray (SemConditional BackendSemantics) -> Lazy BackendSemantics -> BackendSemantics
evalBranches _ initConds initDef = go [] (NonEmptyArray.toArray initConds) initDef
  where
  go acc conds def = case Array.uncons conds of
    Just { head, tail } ->
      case head of
        SemConditional c t -> case deref (force c) of
          NeutLit (LitBoolean didMatch)
            | didMatch -> go acc [] t
            | otherwise -> go acc tail def
          NeutFail err ->
            go acc [] (defer \_ -> NeutFail err)
          _ ->
            go (Array.snoc acc head) tail def
    Nothing ->
      case NonEmptyArray.fromArray acc of
        Just bs ->
          SemBranch bs def
        Nothing ->
          force def

-- | Réécrit le contenu des branches d'une expression conditionnelle en appliquant une fonction de transformation.
rewriteBranches :: (BackendSemantics -> BackendSemantics) -> BackendSemantics -> BackendSemantics
rewriteBranches k = go
  where
  go = case _ of
    SemLet a w b c ->
      SemLet a w b (go <$> c)
    SemLetRec a b ->
      SemLetRec a (go <$> b)
    SemBranch bs def ->
      SemBranch ((\(SemConditional a b) -> SemConditional a (go <$> b)) <$> bs) (go <$> def)
    sem ->
      k sem

-- | Évalue une paire clé/valeur ou condition/résultat dans le contexte sémantique.
evalPairBackend :: Env -> Pair BackendExpr -> SemConditional BackendSemantics
evalPairBackend env (Pair a b) = SemConditional (defer \_ -> evalBackendExpr env a) (defer \_ -> evalBackendExpr env b)

evalPairNeutral :: Env -> Pair NeutralExpr -> SemConditional BackendSemantics
evalPairNeutral env (Pair a b) = SemConditional (defer \_ -> evalNeutralExpr env a) (defer \_ -> evalNeutralExpr env b)

-- | Crée une liaison (bind) pour une expression avec effets de bord, préservant l'ordre d'évaluation.
makeEffectBind :: Maybe Ident -> BackendSemantics -> (BackendSemantics -> BackendSemantics) -> BackendSemantics
makeEffectBind = go
  where
  go ident1 binding1 k1 = case binding1 of
    SemLet ident2 w binding2 k2 ->
      makeLetWithWeight w ident2 binding2 \nextBinding2 ->
        makeEffectBind ident1 (k2 nextBinding2) k1
    SemEffectBind ident2 binding2 k2 ->
      go ident2 binding2 \nextBinding2 ->
        makeEffectBind ident1 (k2 nextBinding2) k1
    SemEffectDefer binding2 ->
      SemEffectDefer $ floatLet binding2 \nextBinding2 ->
        makeEffectBind ident1 nextBinding2 k1
    _ ->
      floatLet binding1 \nextBinding2 ->
        SemEffectBind ident1 nextBinding2 k1

-- | Génère une déclaration locale (let) pour éviter la duplication de code lors de l'inlining.
makeLet :: Maybe Ident -> BackendSemantics -> (BackendSemantics -> BackendSemantics) -> BackendSemantics
makeLet = makeLetWithWeight 0

makeLetWithWeight :: Int -> Maybe Ident -> BackendSemantics -> (BackendSemantics -> BackendSemantics) -> BackendSemantics
makeLetWithWeight weight ident0 binding0 k0 = floatLetWithWeight weight go ident0 binding0 k0
  where
  isTrivialSem :: BackendSemantics -> Boolean
  isTrivialSem = case _ of
    SemTyped _ a -> isTrivialSem a
    SemTypeApp _ a -> isTrivialSem a
    SemRef _ [] _ -> true
    NeutLocal _ _ -> true
    NeutStop _ -> true
    NeutVar _ -> true
    NeutLit lit -> isTrivialLit lit
    NeutData _ _ _ _ fields -> Array.all (isTrivialSem <<< snd) fields
    _ -> false

  isTrivialLit :: Literal BackendSemantics -> Boolean
  isTrivialLit = case _ of
    LitArray elems -> Array.all isTrivialSem elems
    LitRecord props -> Array.all (isTrivialSem <<< propValue) props
    _ -> true

  go ident binding k
    | isTrivialSem binding =
        k binding
    | otherwise =
        let
          effW = max weight (semInlineWeight (maxHeuristicInlineWeight + 1) 0 binding)
        in
          SemLet ident effW binding k

-- | Fait 'remonter' (float) une déclaration locale pour élargir sa portée si cela est sûr.
-- | Le type annote la valeur de l'expression ; un 'let' interne peut donc sortir
-- | de son enveloppe tant que la même annotation reste sur le corps, qui produit
-- | cette valeur. Sans cela, le 'let' typé reste imbriqué et bloque les
-- | simplifications qui l'auraient aplati.
floatLet :: BackendSemantics -> (BackendSemantics -> BackendSemantics) -> BackendSemantics
floatLet = floatLetWith (const (#)) Nothing

floatLetWith
  :: (Maybe Ident -> BackendSemantics -> (BackendSemantics -> BackendSemantics) -> BackendSemantics)
  -> Maybe Ident
  -> BackendSemantics
  -> (BackendSemantics -> BackendSemantics)
  -> BackendSemantics
floatLetWith = floatLetWithWeight 0

floatLetWithWeight
  :: Int
  -> (Maybe Ident -> BackendSemantics -> (BackendSemantics -> BackendSemantics) -> BackendSemantics)
  -> Maybe Ident
  -> BackendSemantics
  -> (BackendSemantics -> BackendSemantics)
  -> BackendSemantics
floatLetWithWeight outerWeight f0 ident0 binding0 k0 = go f0 ident0 binding0 k0
  where
  go f ident1 binding1 k1 = case binding1 of
    SemLet ident2 w binding2 k2 ->
      go (makeLetWithWeight (max outerWeight w)) ident2 binding2 \nextBinding2 ->
        go f ident1 (k2 nextBinding2) k1
    SemLetRec bindings k2 ->
      SemLetRec bindings \nextBindings ->
        go f ident1 (k2 nextBindings) k1
    SemTyped ty1 (SemTyped _ inner) ->
      go f ident1 (SemTyped ty1 inner) k1
    SemTyped ty inner ->
      go (\id b k -> f id (SemTyped ty b) k) ident1 inner k1
    SemTypeApp ty inner ->
      go (\id b k -> f id (SemTypeApp ty b) k) ident1 inner k1
    NeutFail _ ->
      binding1
    _ ->
      f ident1 binding1 k1

-- | Déréférence une variable ou une expression, tentant d'obtenir sa valeur sous-jacente.
deref :: BackendSemantics -> BackendSemantics
deref = case _ of
  SemTyped _ a ->
    deref a
  SemForAll vars _ run ->
    deref (run (eraseTypeVars vars))
  SemRef _ _ sem ->
    force sem
  sem ->
    sem

-- | Évalue une opération primitive (arithmétique, booléenne, etc.) si ses arguments sont statiquement connus.
evalPrimOp :: Env -> BackendOperator BackendSemantics -> BackendSemantics
evalPrimOp env = case _ of
  Op1 op1 x ->
    case op1, x of
      OpBooleanNot, _
        | NeutLit (LitBoolean bool) <- deref x ->
            liftBoolean (not bool)
      OpBooleanNot, _
        | NeutPrimOp op <- x ->
            evalPrimOpNot op
      OpIntBitNot, _
        | NeutLit (LitInt a) <- deref x ->
            liftInt (complement a)
      OpIsTag a, _
        | NeutData b _ _ _ _ <- deref x ->
            liftBoolean (a == b)
      OpArrayLength, _
        | NeutLit (LitArray arr) <- deref x ->
            liftInt (Array.length arr)
      OpIntNegate, _
        | NeutLit (LitInt a) <- deref x ->
            liftInt (negate a)
      OpNumberNegate, _
        | NeutLit (LitNumber a) <- deref x ->
            liftNumber (negateNumber a)
      _, _ -> case unwrapSemTyped x of
        SemRef ref spine sem ->
          evalRef env ref spine (ExternPrimOp op1) sem
        _ -> case unwrapSemTyped x of
          NeutFail err ->
            NeutFail err
          _ ->
            floatLet x (NeutPrimOp <<< Op1 op1)
  Op2 op2 x y ->
    case op2 of
      OpBooleanAnd
        | NeutLit (LitBoolean false) <- deref x ->
            x
        | NeutLit (LitBoolean false) <- deref y ->
            y
        | NeutLit (LitBoolean true) <- deref x ->
            y
        | NeutLit (LitBoolean true) <- deref y ->
            x
      OpBooleanOr
        | NeutLit (LitBoolean false) <- deref x ->
            y
        | NeutLit (LitBoolean false) <- deref y ->
            x
        | NeutLit (LitBoolean true) <- deref x ->
            x
        | NeutLit (LitBoolean true) <- deref y ->
            y
      OpBooleanOrd OpEq
        | NeutLit (LitBoolean bool) <- deref x ->
            if bool then y else evalPrimOp env (Op1 OpBooleanNot y)
        | NeutLit (LitBoolean bool) <- deref y ->
            if bool then x else evalPrimOp env (Op1 OpBooleanNot x)
      OpBooleanOrd op
        | NeutLit (LitBoolean a) <- deref x
        , NeutLit (LitBoolean b) <- deref y ->
            liftBoolean (evalPrimOpOrd op a b)
      OpCharOrd op
        | NeutLit (LitChar a) <- deref x
        , NeutLit (LitChar b) <- deref y ->
            liftBoolean (evalPrimOpOrd op a b)
      OpIntBitAnd
        | NeutLit (LitInt a) <- deref x
        , NeutLit (LitInt b) <- deref y ->
            liftInt (a .&. b)
      OpIntBitOr
        | NeutLit (LitInt a) <- deref x
        , NeutLit (LitInt b) <- deref y ->
            liftInt (a .|. b)
      OpIntBitShiftLeft
        | NeutLit (LitInt a) <- deref x
        , NeutLit (LitInt b) <- deref y ->
            liftInt (shl a b)
      OpIntBitShiftRight
        | NeutLit (LitInt a) <- deref x
        , NeutLit (LitInt b) <- deref y ->
            liftInt (shr a b)
      OpIntBitXor
        | NeutLit (LitInt a) <- deref x
        , NeutLit (LitInt b) <- deref y ->
            liftInt (xor a b)
      OpIntBitZeroFillShiftRight
        | NeutLit (LitInt a) <- deref x
        , NeutLit (LitInt b) <- deref y ->
            liftInt (zshr a b .|. 0)
      OpIntNum OpSubtract
        | NeutLit (LitInt 0) <- deref x ->
            evalPrimOp env (Op1 OpIntNegate y)
      OpIntNum op
        | Just result <- evalPrimOpNumInt op x y ->
            result
      OpIntOrd op
        | NeutLit (LitInt a) <- deref x
        , NeutLit (LitInt b) <- deref y ->
            liftBoolean (evalPrimOpOrd op a b)
      OpNumberNum OpSubtract
        | NeutLit (LitNumber a) <- deref x
        , a == 0.0 && (1.0 / a) < 0.0 ->
            evalPrimOp env (Op1 OpNumberNegate y)
      OpNumberNum op
        | Just result <- evalPrimOpNumNumber op x y ->
            result
      OpNumberOrd op
        | NeutLit (LitNumber a) <- deref x
        , NeutLit (LitNumber b) <- deref y ->
            liftBoolean (evalPrimOpOrdNumber op a b)
      OpStringOrd op
        | NeutLit (LitString a) <- deref x
        , NeutLit (LitString b) <- deref y ->
            liftBoolean (evalPrimOpOrd op a b)
      OpStringAppend
        | NeutLit (LitString a) <- deref x
        , NeutLit (LitString b) <- deref y ->
            liftString (a <> b)
      OpArrayIndex
        | NeutLit (LitInt n) <- deref y ->
            evalAccessor env x (GetIndex n)
      OpBooleanAnd -> -- Lazy operator should not be reassociated

        case x, y of
          NeutFail err, _ -> NeutFail err
          _, NeutFail err -> NeutFail err
          _, _ -> NeutPrimOp (Op2 op2 x y)
      OpBooleanOr -> -- Lazy operator should not be reassociated

        case x, y of
          NeutFail err, _ -> NeutFail err
          _, NeutFail err -> NeutFail err
          _, _ -> NeutPrimOp (Op2 op2 x y)
      _ ->
        case x, y of
          NeutFail err, _ -> NeutFail err
          _, NeutFail err -> NeutFail err
          _, _ ->
            floatLet x \x' ->
              floatLet y \y' ->
                if isAssocPrimOp op2 then
                  evalAssocOp env (Right op2) x' y'
                else
                  NeutPrimOp (Op2 op2 x' y')

-- | Évalue statiquement une opération de comparaison (Ord) entre deux valeurs connues.
evalPrimOpOrd :: forall a. Ord a => BackendOperatorOrd -> a -> a -> Boolean
evalPrimOpOrd op x y = case op of
  OpEq -> x == y
  OpNotEq -> x /= y
  OpGt -> x > y
  OpGte -> x >= y
  OpLt -> x < y
  OpLte -> x <= y

-- Duplicate because inlined operators behave differently with NaN.
-- This just ensures we get the same behavior for const eval.
-- | Évalue statiquement une comparaison entre deux nombres flottants (Number).
evalPrimOpOrdNumber :: BackendOperatorOrd -> Number -> Number -> Boolean
evalPrimOpOrdNumber op x y = case op of
  OpEq -> x == y
  OpNotEq -> x /= y
  OpGt -> x > y
  OpGte -> x >= y
  OpLt -> x < y
  OpLte -> x <= y

-- | Évalue statiquement une opération arithmétique entre deux nombres flottants (Number).
evalPrimOpNumNumber :: BackendOperatorNum -> BackendSemantics -> BackendSemantics -> Maybe BackendSemantics
evalPrimOpNumNumber op x y
  | NeutLit (LitNumber a) <- deref x
  , NeutLit (LitNumber b) <- deref y =
      Just $ liftNumber case op of
        OpAdd -> a + b
        OpMultiply -> a * b
        OpSubtract -> a - b
        OpDivide -> a / b
        OpMod -> 0.0
  | otherwise =
      Nothing

-- | Évalue statiquement une opération arithmétique entre deux entiers (Int).
evalPrimOpNumInt :: BackendOperatorNum -> BackendSemantics -> BackendSemantics -> Maybe BackendSemantics
evalPrimOpNumInt op x y
  | NeutLit (LitInt a) <- deref x
  , NeutLit (LitInt b) <- deref y =
      case op of
        OpAdd -> do
          let res = a + b
          if b > 0 && res < a || b < 0 && res > a then Nothing
          else Just $ liftInt res
        OpMultiply -> do
          let res = a * b
          if a /= (res / b) then Nothing
          else Just $ liftInt res
        OpSubtract -> do
          let res = a - b
          if b > 0 && res > a || b < 0 && res < a then Nothing
          else Just $ liftInt res
        OpDivide ->
          if a == (-2147483648) && b == (-1) then Nothing
          else Just $ liftInt (a / b)
        OpMod ->
          Just $ liftInt (a `mod` b)
  | otherwise =
      Nothing

-- | Évalue statiquement la négation logique (Not) ou la négation de comparaison (ex: transformer == en !=).
evalPrimOpNot :: BackendOperator BackendSemantics -> BackendSemantics
evalPrimOpNot = case _ of
  Op1 op x ->
    case op of
      OpBooleanNot ->
        x
      _ ->
        liftOp1 OpBooleanNot (liftOp1 op x)
  Op2 op x y ->
    case op of
      OpIntOrd ord ->
        liftOp2 (OpIntOrd (primOpOrdNot ord)) x y
      OpNumberOrd ord ->
        case ord of
          OpEq -> liftOp2 (OpNumberOrd OpNotEq) x y
          OpNotEq -> liftOp2 (OpNumberOrd OpEq) x y
          _ -> liftOp1 OpBooleanNot (liftOp2 op x y)
      OpStringOrd ord ->
        liftOp2 (OpStringOrd (primOpOrdNot ord)) x y
      OpCharOrd ord ->
        liftOp2 (OpCharOrd (primOpOrdNot ord)) x y
      OpBooleanOrd ord ->
        liftOp2 (OpBooleanOrd (primOpOrdNot ord)) x y
      _ ->
        liftOp1 OpBooleanNot (liftOp2 op x y)

-- | Inverse un opérateur de comparaison (ex: transforme Eq en NotEq, Lt en Gte).
primOpOrdNot :: BackendOperatorOrd -> BackendOperatorOrd
primOpOrdNot = case _ of
  OpEq -> OpNotEq
  OpNotEq -> OpEq
  OpLt -> OpGte
  OpLte -> OpGt
  OpGt -> OpLte
  OpGte -> OpLt

-- | Détermine si un opérateur binaire primitif est associatif (utile pour la réorganisation des expressions).
-- | Les opérations flottantes IEEE-754 (`OpNumberNum`) ne sont pas associatives :
-- | ex. `(x + (-1e16)) + 1.0 /= x + ((-1e16) + 1.0)`.
-- | De même, `OpIntNum OpMultiply` n'est pas associatif sous la sémantique JS `(x * y) | 0`
-- | dès qu'un produit dépasse 2^53 (perte de précision flottante 64 bits avant troncature),
-- | ex. `(3 * 100000007) * 100000007 == 1234823828 /= 1234823824 == 3 * (100000007 * 100000007)`.
-- | En revanche, `OpIntNum OpAdd` est strictement associatif (sommes dans [-2^32, 2^32 - 2] exactes en double).
isAssocPrimOp :: BackendOperator2 -> Boolean
isAssocPrimOp = case _ of
  OpIntNum OpAdd -> true
  OpStringAppend -> true
  _ -> false

-- | Évalue ou réorganise une opération associative (comme l'addition ou la concaténation de chaînes) pour maximiser le repliage de constantes (constant folding).
evalAssocOp :: Env -> Either (Qualified Ident) BackendOperator2 -> BackendSemantics -> BackendSemantics -> BackendSemantics
evalAssocOp env op1 = case _, _ of
  SemTyped _ a, b ->
    evalAssocOp env op1 a b
  a, SemTyped _ b ->
    evalAssocOp env op1 a b
  SemForAll vars _ run, b ->
    evalAssocOp env op1 (run (eraseTypeVars vars)) b
  a, SemForAll vars _ run ->
    evalAssocOp env op1 a (run (eraseTypeVars vars))
  SemAssocOp op2 as, SemAssocOp op3 bs
    | op1 == op2
    , op2 == op3 ->
        case evalAssocOp' env op1 (NonEmptyArray.last as) (NonEmptyArray.head bs) of
          SemAssocOp op4 cs
            | op3 == op4 ->
                SemAssocOp op1 $ NonEmptyArray.prependArray (NonEmptyArray.init as) (NonEmptyArray.appendArray cs (NonEmptyArray.tail bs))
          c ->
            SemAssocOp op1 $ NonEmptyArray.prependArray (NonEmptyArray.init as) (NonEmptyArray.cons' c (NonEmptyArray.tail bs))
  a, SemAssocOp op2 bs
    | op1 == op2 ->
        case evalAssocOp' env op1 a (NonEmptyArray.head bs) of
          SemAssocOp op3 cs
            | op2 == op3 ->
                SemAssocOp op1 $ NonEmptyArray.appendArray cs (NonEmptyArray.tail bs)
          a' ->
            SemAssocOp op1 $ NonEmptyArray.cons' a' (NonEmptyArray.tail bs)
  SemAssocOp op2 as, b
    | op1 == op2 ->
        case evalAssocOp' env op1 (NonEmptyArray.last as) b of
          SemAssocOp op3 cs
            | op2 == op3 ->
                SemAssocOp op1 $ NonEmptyArray.prependArray (NonEmptyArray.init as) cs
          b' ->
            SemAssocOp op1 $ NonEmptyArray.snoc' (NonEmptyArray.init as) b'
  a, b ->
    SemAssocOp op1 $ NonEmptyArray.cons' a [ b ]

evalAssocOp' :: Env -> Either (Qualified Ident) BackendOperator2 -> BackendSemantics -> BackendSemantics -> BackendSemantics
evalAssocOp' env@(Env e) op a b = case op of
  Left qual ->
    case e.evalExternSpine env qual [ ExternApp [ a, b ] ] of
      Just res ->
        res
      Nothing ->
        SemAssocOp op $ NonEmptyArray.cons' a [ b ]
  Right primOp ->
    evalPrimOp env (Op2 primOp a b)

-- | Évalue une référence à une définition globale, en décidant s'il faut l'inliner ou la conserver comme référence neutre.
evalRef :: Env -> EvalRef -> Array ExternSpine -> ExternSpine -> Lazy BackendSemantics -> BackendSemantics
evalRef env@(Env e) ref spine last sem = case ref of
  EvalExtern qual
    | Just sem' <- e.evalExternSpine env qual spine' ->
        sem'
  EvalLocal _ _
    | Just (Tuple qual outerSpine) <- neutAppToExternRef (force sem)
    , isTrivialExternSpine (Array.take (Array.length outerSpine - Array.length spine) outerSpine) ->
        let
          combinedSpine = snocSpine outerSpine last
          -- Never bypass a Let-bound runtime value on ADT field / array index / primop
          -- projections (e.g. `let t = traverse f x in Tuple t.0 t.1`): re-evaluating
          -- `qual` independently for each field duplicates the call. Still record
          -- `combinedSpine` in the lazy thunk so a subsequent `GetProp` on a wrapped
          -- dictionary constructor (`[ExternApp _, GetCtorField, GetProp]`) still resolves.
          allowExternCombine = case last of
            ExternApp _ -> true
            ExternTypeApp _ -> true
            ExternDictType _ -> true
            ExternAccessor (GetProp _) -> true
            _ -> false
        in
          if allowExternCombine then
            case e.evalExternSpine env qual combinedSpine of
              Just sem' -> sem'
              Nothing ->
                SemRef ref spine' $ defer \_ ->
                  neutralSpine (NeutVar qual) combinedSpine
          else
            SemRef ref spine' $ defer \_ ->
              neutralSpine (NeutVar qual) combinedSpine
  _ ->
    SemRef ref spine' $ defer \_ ->
      deref $ evalRefSpine env ref spine' sem last
  where
  spine' = snocSpine spine last

isTrivialExternSpine :: Array ExternSpine -> Boolean
isTrivialExternSpine = Array.all case _ of
  ExternApp args -> Array.all isTrivialArg args
  ExternTypeApp _ -> true
  ExternDictType _ -> true
  ExternAccessor _ -> true
  _ -> false
  where
  isTrivialArg = case _ of
    SemTyped _ a -> isTrivialArg a
    SemTypeApp _ a -> isTrivialArg a
    SemRef _ [] _ -> true
    NeutVar _ -> true
    NeutStop _ -> true
    NeutLocal _ _ -> true
    NeutData _ _ _ _ [] -> true
    NeutCtorDef _ _ _ _ [] -> true
    NeutLit (LitInt _) -> true
    NeutLit (LitNumber _) -> true
    NeutLit (LitString _) -> true
    NeutLit (LitChar _) -> true
    NeutLit (LitBoolean _) -> true
    _ -> false

neutAppToExternRef :: BackendSemantics -> Maybe (Tuple (Qualified Ident) (Array ExternSpine))
neutAppToExternRef = case _ of
  SemTyped _ inner -> neutAppToExternRef inner
  SemTypeApp ty inner -> (\(Tuple q sp) -> Tuple q (snocSpine sp (ExternTypeApp ty))) <$> neutAppToExternRef inner
  NeutVar qual -> Just (Tuple qual [])
  NeutApp fn args -> (\(Tuple q sp) -> Tuple q (snocSpine sp (ExternApp args))) <$> neutAppToExternRef fn
  NeutAccessor lhs acc -> (\(Tuple q sp) -> Tuple q (snocSpine sp (ExternAccessor acc))) <$> neutAppToExternRef lhs
  _ -> Nothing

-- | Évalue une référence globale appliquée à une épine d'arguments.
evalRefSpine :: Env -> EvalRef -> Array ExternSpine -> Lazy BackendSemantics -> ExternSpine -> BackendSemantics
evalRefSpine env ref spine sem = case _ of
  ExternApp _ ->
    neutralSpine (evalEvalRef ref) spine
  ExternUncurriedApp _ ->
    neutralSpine (evalEvalRef ref) spine
  ExternAccessor acc ->
    evalAccessor env (force sem) acc
  ExternPrimOp op ->
    evalPrimOp env (Op1 op (force sem))
  ExternTypeApp ty ->
    SemTypeApp ty (force sem)
  ExternDictType _ ->
    force sem

-- | Convertit une référence d'évaluation (EvalRef) en sémantique de backend.
evalEvalRef :: EvalRef -> BackendSemantics
evalEvalRef = case _ of
  EvalExtern qual ->
    NeutVar qual
  EvalLocal ident lvl ->
    NeutLocal ident lvl

-- | Ajoute un élément à la fin d'une épine d'arguments externes.
snocSpine :: Array ExternSpine -> ExternSpine -> Array ExternSpine
snocSpine spine = case _ of
  ExternApp apps ->
    foldl snocApp spine apps
  other ->
    Array.snoc spine other

-- | Prépare l'environnement pour l'évaluation d'un groupe de définitions mutuellement récursives.
envForGroup :: Env -> EvalRef -> InlineAccessor -> Array (Qualified Ident) -> Env
envForGroup env@(Env e) ref acc group =
  let
    -- Inlined constructor definitions belong to the imported implementation,
    -- even while their arguments originate in the caller.
    scopedEnv = case ref of
      EvalExtern (Qualified (Just moduleName) _) -> Env (e { currentModule = moduleName })
      _ -> env
  in
    if Array.null group then scopedEnv
    else foldl (\accEnv q -> addStop accEnv (EvalExtern q) acc) (addStop scopedEnv ref acc) group

-- | Tente d'évaluer une fonction externe (FFI) si une implémentation sémantique (ForeignEval) est fournie pour elle.
classAccessorField :: NeutralExpr -> Maybe String
classAccessorField = go
  where
  go (NeutralExpr (Typed _ inner)) = go inner
  go (NeutralExpr (Abs _ body)) = case strip body of
    NeutralExpr (Accessor (NeutralExpr (Local _ _)) (GetProp member)) -> Just member
    _ -> Nothing
  go _ = Nothing

  strip (NeutralExpr (Typed _ inner)) = strip inner
  strip other = other

knownInstanceDictionary :: BackendSemantics -> Maybe { qual :: Qualified Ident, dictTys :: Array ExprType }
knownInstanceDictionary = go []
  where
  go tys = case _ of
    SemTyped _ inner -> go tys inner
    SemTypeApp ty inner -> go (Array.cons ty tys) inner
    NeutVar qual -> Just { qual, dictTys: tys }
    -- Instances are usually still references when the accessor is applied;
    -- accept references carrying at most type applications so no value spine
    -- or type argument is dropped.
    SemRef (EvalExtern qual) refSpine _
      | Array.all (not <<< isNotTypeApp) refSpine ->
          let refTys = Array.mapMaybe extractExternTypeApp refSpine
          in Just { qual, dictTys: refTys <> tys }
      | otherwise -> Nothing
    _ -> Nothing


-- The class-accessor shortcut only pays off when the member actually resolves
-- to a known reference (an instance member, a literal, a primitive). A neutral
-- accessor on a dictionary that is not inlined keeps a runtime field read and
-- skips the constant folding of the generic rules (e.g. `negate` on the Int
-- instance); leave those to the generic rules.
memberResolved :: BackendSemantics -> Boolean
memberResolved = go
  where
  go (SemTyped _ inner) = go inner
  go (SemTypeApp _ inner) = go inner
  go (NeutAccessor _ _) = false
  go _ = true

-- | Release preserves the historical heuristics. Dev keeps the normalization
-- | machinery and explicit directives, but does not expand ordinary imported
-- | implementations just because a size/call-site heuristic allows it.
data OptimizationProfile = Release | Dev

evalExternFromImpl :: Env -> Qualified Ident -> Tuple BackendAnalysis ExternImpl -> Array ExternSpine -> Maybe BackendSemantics
evalExternFromImpl = evalExternFromImplWithProfile Release

evalExternFromImplWithProfile :: OptimizationProfile -> Env -> Qualified Ident -> Tuple BackendAnalysis ExternImpl -> Array ExternSpine -> Maybe BackendSemantics
evalExternFromImplWithProfile _ (Env e) qual (Tuple _ (ExternExpr _ _)) spine
  | Just { head: ExternTypeApp _ } <- Array.uncons spine
  , Just InlineNever <- e.lookupDirective (EvalExtern qual) e.directives >>= Map.lookup InlineRef =
      Just $ neutralSpine (NeutStop qual) spine
-- An identity (including newtype constructors like ReaderT/StateT/ExceptT/Identity)
-- only returns its caller's value. Reduce it before running type substitution
-- on leading TypeApps so no wasted TypeSubstitution traversal runs.
evalExternFromImplWithProfile _ env@(Env e) qual (Tuple _ (ExternExpr _ expr)) spine
  | isIdentityImplementation expr
  , Just { head: ExternApp args, tail } <- Array.uncons (Array.dropWhile (not <<< isNotTypeApp) spine)
  , Array.all isNotTypeApp tail
  , Just { head: arg, tail: restArgs } <- Array.uncons args =
      case e.lookupDirective (EvalExtern qual) e.directives >>= Map.lookup InlineRef of
        Just InlineNever -> Just $ neutralSpine (NeutStop qual) spine
        Just (InlineArity n) | n > 1 -> Nothing
        _ ->
          let applied = if Array.null restArgs then arg else evalApp env arg restArgs
          in Just (evalSpine env applied tail)
-- A class accessor is an outer lambda projecting one dictionary field.
-- Forward both the instantiated dictionary type (for polymorphic instances like
-- `Functor (Either e)`) and the method's own quantified type arguments onto
-- `dictionary.member` in a single spine evaluation so neither instance nor
-- method `ForAll` variables leak and method TypeApps arrive before inlining.
evalExternFromImplWithProfile _ env@(Env e) qual (Tuple _ (ExternExpr group expr)) spine
  | Just member <- classAccessorField expr
  , leadingTys <- Array.mapMaybe extractExternTypeApp (Array.takeWhile (not <<< isNotTypeApp) spine)
  , Just { head: ExternApp args, tail: afterApp } <- Array.uncons (Array.dropWhile (not <<< isNotTypeApp) spine)
  , Just { head: dictionary, tail: rest } <- Array.uncons args
  , Just dictInfo <- knownInstanceDictionary dictionary
  , (e.lookupDirective (EvalExtern qual) e.directives >>= Map.lookup InlineRef) /= Just InlineNever =
      let
        info = extractClassMethodInfo expr leadingTys
        dictPrefix =
          map ExternTypeApp dictInfo.dictTys
            <> case info.dictInstTy of
              Just dty -> [ ExternDictType dty ]
              Nothing -> []
        baseMemberSpine =
          dictPrefix
            <> [ ExternAccessor (GetProp member) ]
            <> map ExternTypeApp info.methodTys
            <> (if Array.null rest then [] else [ ExternApp rest ])
        memberSpine = foldl snocSpine baseMemberSpine afterApp
        dictEnv = if Array.null group then env else addStop env (EvalExtern qual) InlineRef
      in
        case e.evalExternSpine dictEnv dictInfo.qual memberSpine of
          Just resolved | memberResolved resolved -> Just resolved
          _ -> Nothing
evalExternFromImplWithProfile profile env qual (Tuple analysis (ExternExpr group expr@(NeutralExpr (Typed (ForAll _ _) _)))) spine
  | Just { head: ExternTypeApp (ADT "Prim.Type" _ _), tail } <- Array.uncons spine
  , countLeadingTypeApps spine > countForAllVars expr =
      evalExternFromImplWithProfile profile env qual (Tuple analysis (ExternExpr group expr)) tail
evalExternFromImplWithProfile profile env@(Env e) qual (Tuple analysis (ExternExpr group expr@(NeutralExpr (Typed (ForAll vars _) _)))) spine
  | leadingTys <- Array.mapMaybe extractExternTypeApp (Array.takeWhile (not <<< isNotTypeApp) spine)
  , not (Array.null leadingTys)
  , k <- min (Array.length vars) (Array.length leadingTys)
  , tail <- Array.drop k spine
  , shouldInstantiateForSpine (Array.null group) profile env qual analysis expr tail
  , Just instantiated <-
      if k == 1 then
        case Array.head leadingTys of
          Just ty -> e.instantiateNeutral ty expr
          Nothing -> Nothing
      else
        instantiateNeutralTypesWith e.typeInfoMemo (Array.take k leadingTys) expr =
      evalExternFromImplWithProfile profile env qual (Tuple analysis (ExternExpr group instantiated)) tail
-- A directive-authorized value application of a `ForAll`-quantified external
-- (e.g. compiler-synthesized dictionary applications like `bindStateT monad`
-- or `genericEq genericDict eqDict`, which carry no `TypeApp` nodes in CoreFn)
-- instantiates its quantifiers from argument types and erases any remaining
-- uninstantiated callee variables to `Any` so no unbound callee type variable
-- can ever enter or be captured by the caller.
evalExternFromImplWithProfile Release env@(Env e) qual (Tuple analysis (ExternExpr group expr@(NeutralExpr (Typed (ForAll _ _) _)))) spine
  | Array.all (not <<< isRealTypeApp) (Array.takeWhile isNotAccessor spine)
  , Just { head: ExternApp args, tail } <- Array.uncons (Array.filter isNotDictType spine)
  , mbDirs <- lookupMonoExprDirective env group analysis expr (EvalExtern qual)
  , hasExplicitInlineForApp (Array.null group) (unwrap analysis).size mbDirs args tail
      || ( case mbDirs >>= Map.lookup InlineRef of
             Just InlineNever -> false
             Just (InlineArity _) -> false
             Just InlineAlways ->
               allowHeuristicInlining Release env qual
                 && ( (Array.null tail && Array.any isSemLambdaArg args)
                        || (Array.null group && returnsRecord expr)
                    )
                 && shouldInlineExternApp env (Array.null group) qual analysis expr args
             _ ->
               allowHeuristicInlining Release env qual
                 && shouldInlineExternApp env (Array.null group) qual analysis expr args
         )
  , Just instantiated <- instantiateForValueCall e.typeInfoMemo expr args =
      evalExternFromImplWithProfile Release env qual (Tuple analysis (ExternExpr group instantiated)) spine
-- A value application does not instantiate the implementation's quantifiers.
-- Inlining it would attach its generic annotations to caller expressions; a
-- later caller substitution could capture those still-unbound type names.
evalExternFromImplWithProfile _ _ _ (Tuple _ (ExternExpr _ (NeutralExpr (Typed (ForAll _ _) _)))) _ = Nothing
evalExternFromImplWithProfile _ _ _ (Tuple _ (ExternExpr _ _)) spine
  | Array.any isRealTypeApp (Array.takeWhile isNotAccessor spine) = Nothing
-- Instance dictionary member projection with optional dictionary TypeApps/type
-- instantiation, optional trailing method TypeApps, and optional value
-- application. Instantiate both the dictionary's own `ForAll` parameters (e.g.
-- `e` in `Functor (Either e)`) and the method's `ForAll` parameters so no
-- unbound type variable can ever leak into callers.
evalExternFromImplWithProfile profile env@(Env e) qual (Tuple _ (ExternDict group mbDictTy props)) spine
  | dictPrefix <- Array.takeWhile (not <<< isNotTypeApp) spine
  , Just { head: ExternAccessor acc@(GetProp prop), tail: afterProp } <- Array.uncons (Array.dropWhile (not <<< isNotTypeApp) spine)
  , Just (Tuple analysis' rawBody) <- findProp prop props =
      let
        ref = EvalExtern qual
        dictTys = Array.mapMaybe extractExternTypeApp dictPrefix
        dictInstTy = Array.findMap extractExternDictType dictPrefix
        rawMemberTys = Array.mapMaybe extractExternTypeApp (Array.takeWhile (not <<< isNotTypeApp) afterProp)
        restSpine = Array.dropWhile (not <<< isNotTypeApp) afterProp
        stripExtraKindTysCount n tys
          | Array.length tys > n
          , Just { head: ADT "Prim.Type" _ _, tail } <- Array.uncons tys = stripExtraKindTysCount n tail
          | otherwise = tys
        instantiateDictOwner body mbArgs = case mbDictTy of
          Just (ForAll dictVars dictHeadTy) ->
            let
              info = (unwrap env).typeInfoMemo
              alignedDictTys = stripExtraKindTysCount (Array.length dictVars) dictTys
            in
              if Array.length alignedDictTys >= Array.length dictVars then
                let sub = Map.fromFoldable (Array.zip dictVars (Array.take (Array.length dictVars) alignedDictTys))
                in Just (substituteNeutralTypesWith info sub body)
              else case dictInstTy of
                Just actualDictTy ->
                  let
                    unified = unifyType dictHeadTy actualDictTy Map.empty
                    sub = foldl
                      (\m v -> Map.insert v (fromMaybe Any (Map.lookup v unified)) m)
                      Map.empty
                      dictVars
                  in Just (substituteNeutralTypesWith info sub body)
                Nothing ->
                  case mbArgs of
                    Just args ->
                      let sub = inferDictVarsFromCall dictVars body args
                      in Just (substituteNeutralTypesWith info sub body)
                    Nothing ->
                      let sub = foldl (\m v -> Map.insert v Any m) Map.empty dictVars
                      in Just (substituteNeutralTypesWith info sub body)
          _ -> Just body
        instantiateDictBody body tys mbArgs = case body of
          NeutralExpr (Typed (ForAll vars _) _) ->
            let
              info = (unwrap env).typeInfoMemo
              aligned = stripExtraKindTysCount (countForAllVars body) tys
              k = min (Array.length vars) (Array.length aligned)
            in
              if k > 0 then
                case instantiateNeutralTypesWith info (Array.take k aligned) body of
                  Just body1 ->
                    let
                      remTys = Array.drop k aligned
                    in
                      case body1 of
                        NeutralExpr (Typed (ForAll _ _) _) -> instantiateDictBody body1 remTys mbArgs
                        _ -> Just (Tuple body1 remTys)
                  Nothing -> Nothing
              else case mbArgs of
                Just args -> map (\b -> Tuple b []) (instantiateForValueCall info body args)
                Nothing -> Just (Tuple (eraseForAllToAny info body) [])
          _ -> Just (Tuple body tys)
        instantiateFull mbArgs = do
          bodyAfterDict <- instantiateDictOwner rawBody mbArgs
          instantiateDictBody bodyAfterDict rawMemberTys mbArgs
        evalInstantiated body remTys =
          let base = evalNeutralExpr (envForGroup env ref (InlineProp prop) group) body
          in foldl (evalTypeApp env) base remTys
        evalInstantiatedWeighted w body remTys =
          let base = evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineProp prop) group)) body
          in foldl (evalTypeApp env) base remTys
        dir = case e.lookupDirective ref e.directives of
          Just dirs -> case Map.lookup (InlineProp prop) dirs of
            Just propDir -> Just propDir
            Nothing -> case Map.lookup InlineRef dirs of
              Just InlineNever -> Just InlineNever
              _ -> Nothing
          Nothing -> Nothing
      in
        case restSpine of
          [] ->
            case dir of
              Just InlineNever -> Just $ neutralSpine (NeutStop qual) spine
              Just InlineAlways | withinDirectedBudget env analysis' [] ->
                let w = nextInlineWeight env analysis' []
                in map (\(Tuple b rem) -> evalInstantiatedWeighted w b rem) (instantiateFull Nothing)
              Just InlineAlways -> Nothing
              Just (InlineArity _) -> Nothing
              _ | shouldInlineExternAccessor qual analysis' rawBody acc ->
                map (\(Tuple b rem) -> evalInstantiated b rem) (instantiateFull Nothing)
              _ -> Nothing
          [ ExternApp args ] ->
            case dir of
              Just InlineNever -> Just $ neutralSpine (NeutStop qual) spine
              Just InlineAlways | withinDirectedBudget env analysis' args ->
                let w = nextInlineWeight env analysis' args
                in map (\(Tuple b rem) -> evalApp env (evalInstantiatedWeighted w b rem) args) (instantiateFull (Just args))
              Just InlineAlways -> Nothing
              Just (InlineArity n) | Array.length args >= n && withinDirectedBudget env analysis' args ->
                let w = nextInlineWeight env analysis' args
                in map (\(Tuple b rem) -> evalApp env (evalInstantiatedWeighted w b rem) args) (instantiateFull (Just args))
              Just (InlineArity _) -> Nothing
              _ | shouldInlineExternApp env (Array.null group) qual analysis' rawBody args ->
                let w = nextInlineWeight env analysis' args
                in map (\(Tuple b rem) -> evalApp env (evalInstantiatedWeighted w b rem) args) (instantiateFull (Just args))
              _ -> Nothing
          otherSpine ->
            let
              leadingArgs = spineLeadingAppArgs otherSpine
              mbArgs = case Array.head otherSpine of
                Just (ExternApp args) -> Just args
                _ -> Nothing
            in
              case dir of
                Just InlineNever -> Just $ neutralSpine (NeutStop qual) spine
                Just InlineAlways | withinDirectedBudget env analysis' leadingArgs ->
                  let w = nextInlineWeight env analysis' leadingArgs
                  in map (\(Tuple b rem) -> evalSpine env (evalInstantiatedWeighted w b rem) otherSpine) (instantiateFull mbArgs)
                Just InlineAlways -> Nothing
                Just (InlineArity n) | spineLeadingAppArity otherSpine >= n && withinDirectedBudget env analysis' leadingArgs ->
                  let w = nextInlineWeight env analysis' leadingArgs
                  in map (\(Tuple b rem) -> evalSpine env (evalInstantiatedWeighted w b rem) otherSpine) (instantiateFull mbArgs)
                Just (InlineArity _) -> Nothing
                _ | allowHeuristicInlining profile env qual ->
                  case Array.head (Array.filter isNotTypeApp otherSpine) of
                    Just (ExternApp args)
                      | effectiveArgs <- if Array.all isNotTypeApp otherSpine then leadingArgs else args
                      , isDictProjectionSpine rawBody otherSpine
                          || shouldInlineExternApp env (Array.null group) qual analysis' rawBody effectiveArgs ->
                          let w = nextInlineWeight env analysis' effectiveArgs
                          in map (\(Tuple b rem) -> evalSpine env (evalInstantiatedWeighted w b rem) otherSpine) (instantiateFull (Just args))
                    Just (ExternAccessor _)
                      | shouldInlineExternAccessor qual analysis' rawBody acc ->
                          map (\(Tuple b rem) -> evalSpine env (evalInstantiated b rem) otherSpine) (instantiateFull Nothing)
                    _ -> Nothing
                _ -> Nothing
evalExternFromImplWithProfile profile env qual (Tuple analysis impl) spine =
  let
    nonTypeSpine = filterNotTypeApp spine
  in
    case nonTypeSpine of
  [] ->
    case impl of
      ExternExpr group expr -> do
        let ref = EvalExtern qual
        case lookupMonoExprDirective env group analysis expr ref >>= Map.lookup InlineRef of
          Just InlineNever ->
            Just $ NeutStop qual
          Just InlineAlways | withinDirectedBudget env analysis [] ->
            let w = nextInlineWeight env analysis []
            in Just $ evalNeutralExpr (withInlineWeight w (envForGroup env ref InlineRef group)) expr
          Just InlineAlways ->
            Nothing
          Just (InlineArity _) ->
            Nothing
          _ ->
            case unwrapNeutralTyped expr of
              NeutralExpr (Lit lit) | shouldInlineExternLiteral lit ->
                Just $ evalNeutralExpr (envForGroup env ref InlineRef group) expr
              _ | allowHeuristicInlining profile env qual && shouldInlineExternReference qual analysis expr ->
                Just $ evalNeutralExpr (envForGroup env ref InlineRef group) expr
              _ ->
                Nothing
      ExternCtor _ ct ty tag [] ->
        Just $ NeutData qual ct ty tag []
      _ ->
        Nothing
  [ ExternAccessor (GetProp prop) ] ->
    case impl of
      ExternExpr group expr -> do
        let ref = EvalExtern qual
        let dirs = lookupMonoExprDirective env group analysis expr ref
        case (dirs >>= Map.lookup (InlineProp prop)) of
          Just InlineNever ->
            Just $ neutralSpine (NeutStop qual) spine
          Just InlineAlways | withinDirectedBudget env analysis [] ->
            let w = nextInlineWeight env analysis []
            in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineProp prop) group)) expr) spine
          Just InlineAlways ->
            Nothing
          _ -> case dirs >>= Map.lookup InlineRef of
            Just InlineAlways | isAliasNeutral expr ->
              Just $ evalSpine env (evalNeutralExpr (envForGroup env ref InlineRef group) expr) spine
            _ ->
              Nothing
      _ ->
        Nothing
  [ ExternAccessor (GetProp prop), ExternApp args ] ->
    case impl of
      ExternExpr group expr -> do
        let ref = EvalExtern qual
        let dirs = lookupMonoExprDirective env group analysis expr ref
        case dirs >>= Map.lookup (InlineProp prop) of
          Just InlineNever ->
            Just $ neutralSpine (NeutStop qual) spine
          Just InlineAlways | withinDirectedBudget env analysis args ->
            let w = nextInlineWeight env analysis args
            in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineProp prop) group)) expr) spine
          Just InlineAlways ->
            Nothing
          Just (InlineArity n)
            | Array.length args >= n && withinDirectedBudget env analysis args ->
                let w = nextInlineWeight env analysis args
                in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineProp prop) group)) expr) spine
            | otherwise ->
                Nothing
          _ -> case dirs >>= Map.lookup InlineRef of
            Just InlineAlways | isAliasNeutral expr ->
              Just $ evalSpine env (evalNeutralExpr (envForGroup env ref InlineRef group) expr) spine
            _ ->
              Nothing
      _ ->
        Nothing
  [ ExternApp args ] ->
    case impl of
      ExternExpr group expr -> do
        let ref = EvalExtern qual
        case lookupMonoExprDirective env group analysis expr ref >>= Map.lookup InlineRef of
          Just InlineNever ->
            Just $ neutralSpine (NeutStop qual) spine
          Just InlineAlways | withinDirectedBudget env analysis args ->
            let w = nextInlineWeight env analysis args
            in Just $ evalApp env (evalNeutralExpr (withInlineWeight w (envForGroup env ref InlineRef group)) expr) args
          Just InlineAlways ->
            Nothing
          Just (InlineArity n)
            | Array.length args >= n && withinDirectedBudget env analysis args ->
                let w = nextInlineWeight env analysis args
                in Just $ evalApp env (evalNeutralExpr (withInlineWeight w (envForGroup env ref InlineRef group)) expr) args
            | otherwise ->
                Nothing
          _ | allowHeuristicInlining profile env qual && shouldInlineExternApp env (Array.null group) qual analysis expr args ->
            let w = nextInlineWeight env analysis args
            in Just $ evalApp env (evalNeutralExpr (withInlineWeight w (envForGroup env ref InlineRef group)) expr) args
          _ ->
            Nothing
      ExternCtor _ ct ty tag fields | Array.length fields == Array.length args ->
        Just $ NeutData qual ct ty tag $ Array.zip fields args
      _ ->
        Nothing
  [ ExternApp appArgs, ExternAccessor (GetProp prop) ] ->
    case impl of
      ExternExpr group fn -> do
        let ref = EvalExtern qual
        case lookupMonoExprDirective env group analysis fn ref >>= Map.lookup (InlineSpineProp prop) of
          Just InlineNever ->
            Just $ neutralSpine (NeutStop qual) spine
          Just InlineAlways | withinDirectedBudget env analysis appArgs ->
            let w = nextInlineWeight env analysis appArgs
            in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineSpineProp prop) group)) fn) spine
          _ ->
            Nothing
      _ ->
        Nothing
  [ ExternApp appArgs, ExternAccessor (GetCtorField _ _ _ _ _ _), ExternAccessor (GetProp prop) ] ->
    case impl of
      ExternExpr group fn -> do
        let ref = EvalExtern qual
        case lookupMonoExprDirective env group analysis fn ref >>= Map.lookup (InlineSpineProp prop) of
          Just InlineNever ->
            Just $ neutralSpine (NeutStop qual) spine
          Just InlineAlways | withinDirectedBudget env analysis appArgs ->
            let w = nextInlineWeight env analysis appArgs
            in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineSpineProp prop) group)) fn) spine
          _ ->
            Nothing
      _ ->
        Nothing
  [ ExternApp appArgs, ExternAccessor (GetCtorField _ _ _ _ _ _), ExternAccessor (GetProp prop), ExternApp args2 ] ->
    case impl of
      ExternExpr group fn -> do
        let ref = EvalExtern qual
        case lookupMonoExprDirective env group analysis fn ref >>= Map.lookup (InlineSpineProp prop) of
          Just InlineNever ->
            Just $ neutralSpine (NeutStop qual) spine
          Just InlineAlways | withinDirectedBudget env analysis appArgs ->
            let w = nextInlineWeight env analysis appArgs
            in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineSpineProp prop) group)) fn) spine
          Just (InlineArity n) | Array.length args2 >= n && withinDirectedBudget env analysis appArgs ->
            let w = nextInlineWeight env analysis appArgs
            in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineSpineProp prop) group)) fn) spine
          _ ->
            Nothing
      _ ->
        Nothing
  [ ExternApp appArgs, ExternAccessor (GetProp prop), ExternApp args2 ] ->
    case impl of
      ExternExpr group fn -> do
        let ref = EvalExtern qual
        case lookupMonoExprDirective env group analysis fn ref >>= Map.lookup (InlineSpineProp prop) of
          Just InlineNever ->
            Just $ neutralSpine (NeutStop qual) spine
          Just InlineAlways | withinDirectedBudget env analysis appArgs ->
            let w = nextInlineWeight env analysis appArgs
            in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineSpineProp prop) group)) fn) spine
          Just (InlineArity n) | Array.length args2 >= n && withinDirectedBudget env analysis appArgs ->
            let w = nextInlineWeight env analysis appArgs
            in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineSpineProp prop) group)) fn) spine
          _ ->
            Nothing
      _ ->
        Nothing
  _ | Just { head: ExternAccessor (GetProp prop), tail } <- Array.uncons nonTypeSpine ->
    case impl of
      ExternExpr group expr -> do
        let ref = EvalExtern qual
        let dirs = lookupMonoExprDirective env group analysis expr ref
        let leading = spineLeadingAppArgs tail
        case dirs >>= Map.lookup (InlineProp prop) of
          Just InlineNever ->
            Just $ neutralSpine (NeutStop qual) spine
          Just InlineAlways | withinDirectedBudget env analysis leading ->
            let w = nextInlineWeight env analysis leading
            in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineProp prop) group)) expr) spine
          Just InlineAlways ->
            Nothing
          Just (InlineArity n) | spineLeadingAppArity tail >= n && withinDirectedBudget env analysis leading ->
            let w = nextInlineWeight env analysis leading
            in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineProp prop) group)) expr) spine
          Just (InlineArity _) ->
            Nothing
          _ -> case dirs >>= Map.lookup InlineRef of
            Just InlineAlways | isAliasNeutral expr ->
              Just $ evalSpine env (evalNeutralExpr (envForGroup env ref InlineRef group) expr) spine
            _ -> Nothing
      _ -> Nothing
  _
    | Just { prop, tail: tail2 } <- matchAppliedProp nonTypeSpine ->
        case impl of
          ExternExpr group fn -> do
            let ref = EvalExtern qual
            let leading = spineLeadingAppArgs nonTypeSpine
            case lookupMonoExprDirective env group analysis fn ref >>= Map.lookup (InlineSpineProp prop) of
              Just InlineNever ->
                Just $ neutralSpine (NeutStop qual) spine
              Just InlineAlways | withinDirectedBudget env analysis leading ->
                let w = nextInlineWeight env analysis leading
                in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineSpineProp prop) group)) fn) spine
              Just (InlineArity n) | spineLeadingAppArity tail2 >= n && withinDirectedBudget env analysis leading ->
                let w = nextInlineWeight env analysis leading
                in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref (InlineSpineProp prop) group)) fn) spine
              _ -> Nothing
          _ -> Nothing
  _ | Just { head: ExternApp _ } <- Array.uncons nonTypeSpine ->
    case impl of
      ExternExpr group expr -> do
        let ref = EvalExtern qual
        let leading = spineLeadingAppArgs nonTypeSpine
        case lookupMonoExprDirective env group analysis expr ref >>= Map.lookup InlineRef of
          Just InlineNever ->
            Just $ neutralSpine (NeutStop qual) spine
          Just InlineAlways | withinDirectedBudget env analysis leading ->
            let w = nextInlineWeight env analysis leading
            in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref InlineRef group)) expr) spine
          Just InlineAlways ->
            Nothing
          Just (InlineArity n) | spineLeadingAppArity nonTypeSpine >= n && withinDirectedBudget env analysis leading ->
            let w = nextInlineWeight env analysis leading
            in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref InlineRef group)) expr) spine
          Just (InlineArity _) -> Nothing
          _
            | Array.all (not <<< isRealTypeApp) spine
            , allowHeuristicInlining profile env qual
            , shouldInlineExternApp env (Array.null group) qual analysis expr leading ->
              let w = nextInlineWeight env analysis leading
              in Just $ evalSpine env (evalNeutralExpr (withInlineWeight w (envForGroup env ref InlineRef group)) expr) spine
          _ -> Nothing
      _ -> Nothing
  _ ->
    Nothing

spineLeadingAppArity :: Array ExternSpine -> Int
spineLeadingAppArity = go 0
  where
  go acc arr = case Array.uncons arr of
    Just { head: ExternApp args, tail } -> go (acc + Array.length args) tail
    Just { head: ExternTypeApp _, tail } -> go acc tail
    Just { head: ExternDictType _, tail } -> go acc tail
    _ -> acc

spineLeadingAppArgs :: Array ExternSpine -> Array BackendSemantics
spineLeadingAppArgs = go []
  where
  go acc arr = case Array.uncons arr of
    Just { head: ExternApp args, tail } -> go (acc <> args) tail
    Just { head: ExternTypeApp _, tail } -> go acc tail
    Just { head: ExternDictType _, tail } -> go acc tail
    _ -> acc

matchAppliedProp :: Array ExternSpine -> Maybe { prop :: String, tail :: Array ExternSpine }
matchAppliedProp arr = case Array.uncons arr of
  Just { head: ExternApp _, tail } -> go tail
  _ -> Nothing
  where
  go rest = case Array.uncons rest of
    Just { head: ExternApp _, tail } -> go tail
    Just { head: ExternAccessor (GetProp prop), tail } -> Just { prop, tail }
    _ -> Nothing

isNotAccessor :: ExternSpine -> Boolean
isNotAccessor = case _ of
  ExternAccessor _ -> false
  _ -> true

-- Dictionary member projections above deliberately keep their own heuristics:
-- resolving a known dictionary is also needed by typed native backends. The
-- current-module check preserves local simplification while imported ordinary
-- functions keep a call boundary in dev mode. The profile is immutable and
-- belongs to the conversion closure, so parallel attempts cannot interfere.
allowHeuristicInlining :: OptimizationProfile -> Env -> Qualified Ident -> Boolean
allowHeuristicInlining Release _ _ = true
allowHeuristicInlining Dev (Env env) (Qualified owner _) =
  case owner of
    Just moduleName -> moduleName == env.currentModule
    Nothing -> true

-- | Avoid running expensive `TypeSubstitution` across a polymorphic callee body
-- | for leading `TypeApp`s unless the remaining value spine can actually reduce
-- | or inline the binding.
shouldInstantiateForSpine :: Boolean -> OptimizationProfile -> Env -> Qualified Ident -> BackendAnalysis -> NeutralExpr -> Array ExternSpine -> Boolean
shouldInstantiateForSpine isNonRec profile env qual analysis expr tail =
  let
    valSpine = Array.dropWhile (not <<< isNotTypeApp) tail
  in
    if Array.any (not <<< isNotTypeApp) valSpine then false
    else case lookupMonoExprDirective env (if isNonRec then [] else [ qual ]) analysis expr (EvalExtern qual) of
      Just dirs
        | Map.size dirs == 1 && Map.lookup (InlineProp "$gopurs$devOpaque") dirs == Just InlineNever ->
            heuristicCanReduce valSpine
        | otherwise ->
            withinDirectedBudget env analysis (spineLeadingAppArgs valSpine)
      Nothing ->
        heuristicCanReduce valSpine
  where
  heuristicCanReduce = case _ of
    [] ->
      case unwrapNeutralTyped expr of
        NeutralExpr (Lit lit) -> shouldInlineExternLiteral lit
        _ -> allowHeuristicInlining profile env qual && shouldInlineExternReference qual analysis expr
    valApps
      | Just { head: ExternApp _ } <- Array.uncons valApps ->
          allowHeuristicInlining profile env qual && shouldInlineExternApp env isNonRec qual analysis expr (spineLeadingAppArgs valApps)
    _ ->
      false

-- | True when a dictionary member (typically a superclass thunk `\_ -> dict`)
-- | is immediately projected through one or more record fields down to a
-- | non-record leaf (such as a class method), discarding sibling superclass
-- | bindings rather than materializing an intermediate dictionary record.
isDictProjectionSpine :: NeutralExpr -> Array ExternSpine -> Boolean
isDictProjectionSpine rawBody spine =
  walk false Map.empty (Array.filter isNotTypeApp spine) rawBody
  where
  walk projected lets rest (NeutralExpr syn) = case syn of
    Typed _ inner ->
      walk projected lets rest inner
    Let _ lvl rhs body | isCheapDictLet rhs ->
      walk projected (Map.insert lvl rhs lets) rest body
    Local _ lvl
      | Just rhs <- Map.lookup lvl lets ->
          walk projected lets rest rhs
    Abs params body
      | Just { head: ExternApp args, tail } <- Array.uncons rest
      , Array.length args >= NonEmptyArray.length params ->
          let
            remArgs = Array.drop (NonEmptyArray.length params) args
            nextRest = if Array.null remArgs then tail else Array.cons (ExternApp remArgs) tail
          in
            walk projected lets nextRest body
    Lit (LitRecord props)
      | Just { head: ExternAccessor (GetProp prop), tail } <- Array.uncons rest
      , Just fieldBody <- Array.findMap (\(Prop k v) -> if k == prop then Just v else Nothing) props ->
          walk true lets tail fieldBody
      | otherwise ->
          false
    _ ->
      projected

  isCheapDictLet (NeutralExpr s) = case s of
    Typed _ inner -> isCheapDictLet inner
    Syn.TypeApp inner _ -> isCheapDictLet inner
    Var _ -> true
    Local _ _ -> true
    Abs _ _ -> true
    UncurriedAbs _ _ -> true
    Lit (LitRecord props) -> Array.all (isCheapDictLet <<< propValue) props
    Lit _ -> true
    Accessor inner _ -> isCheapDictLet inner
    CtorSaturated _ _ _ _ fields -> Array.all (isCheapDictLet <<< snd) fields
    _ -> false

isIdentityImplementation :: NeutralExpr -> Boolean
isIdentityImplementation expr = case stripTyped expr of
  Abs params body -> case NonEmptyArray.toArray params, stripTyped body of
    [ Tuple _ parameter ], Local _ result -> parameter == result
    _, _ -> false
  _ -> false
  where
  stripTyped (NeutralExpr (Typed _ inner)) = stripTyped inner
  stripTyped (NeutralExpr syntax) = syntax

extractExternTypeApp :: ExternSpine -> Maybe ExprType
extractExternTypeApp = case _ of
  ExternTypeApp ty -> Just ty
  _ -> Nothing

extractExternDictType :: ExternSpine -> Maybe ExprType
extractExternDictType = case _ of
  ExternDictType ty -> Just ty
  _ -> Nothing

extractClassMethodInfo :: NeutralExpr -> Array ExprType -> { dictInstTy :: Maybe ExprType, methodTys :: Array ExprType }
extractClassMethodInfo (NeutralExpr (Typed outerTy _)) rawLeadingTys =
  let
    peelVars (ForAll vs inner) acc = peelVars inner (acc <> vs)
    peelVars ty acc = Tuple acc ty
    Tuple outerVars afterOuter = peelVars outerTy []
    Tuple classConstraint innerVars = case afterOuter of
      ConstrainedType constraints rest ->
        let
          Tuple moreVars _ = peelVars rest []
        in Tuple (Array.head constraints) moreVars
      _ -> Tuple Nothing []
    cVars = case classConstraint of
      Just (Tuple _ cArgs) -> foldl (\s ty -> Set.union s (TypeSubstitution.typeVariables ty)) Set.empty cArgs
      Nothing -> Set.empty
    allVars = outerVars <> innerVars
    stripKindArgs tys
      | Array.length tys > Array.length allVars
      , Just { head: ADT "Prim.Type" _ _, tail } <- Array.uncons tys = stripKindArgs tail
      | otherwise = tys
    alignedTys = stripKindArgs rawLeadingTys
  in
    if Array.length allVars == 0 || Array.length alignedTys < Array.length allVars then
      { dictInstTy: Nothing, methodTys: [] }
    else
      let
        pairs = Array.zip allVars alignedTys
        classSub = Map.fromFoldable (Array.filter (\(Tuple v _) -> Set.member v cVars) pairs)
        dictInstTy = case classConstraint of
          Just (Tuple cPath cArgs) ->
            Just (ADT (String.joinWith "." cPath) cPath (map (TypeSubstitution.substitute classSub) cArgs))
          Nothing -> Nothing
        methodTys = Array.mapMaybe
          (\(Tuple v ty) -> if Set.member v cVars then Nothing else Just ty)
          pairs
      in
        { dictInstTy, methodTys }
extractClassMethodInfo _ _ = { dictInstTy: Nothing, methodTys: [] }

countLeadingTypeApps :: Array ExternSpine -> Int
countLeadingTypeApps = Array.length <<< Array.mapMaybe extractExternTypeApp <<< Array.takeWhile (not <<< isNotTypeApp)

countForAllVars :: NeutralExpr -> Int
countForAllVars (NeutralExpr (Typed ty _)) = go ty
  where
  go (ForAll vars inner) = Array.length vars + go inner
  go _ = 0
countForAllVars _ = 0

eraseForAllToAny :: TypeSubstitution.TypeInfoMemo -> NeutralExpr -> NeutralExpr
eraseForAllToAny info (NeutralExpr (Typed outerTy@(ForAll _ _) inner)) =
  let
    peel (ForAll vs b) acc = peel b (acc <> vs)
    peel ty acc = Tuple acc ty
    Tuple allVars strippedTy = peel outerTy []
    sub = foldl (\m v -> Map.insert v Any m) Map.empty allVars
  in
    substituteNeutralTypesWith info sub (NeutralExpr (Typed strippedTy inner))
eraseForAllToAny _ expr = expr

-- | Tente d'évaluer une référence externe (FFI) si une implémentation sémantique est fournie.
evalExternRefFromImpl :: Env -> Qualified Ident -> Tuple BackendAnalysis ExternImpl -> BackendSemantics
evalExternRefFromImpl env qual (Tuple _ impl) = case impl of
  ExternExpr group (NeutralExpr expr)
    | isRefExpr expr ->
        evalSyntaxNeutral (envForGroup env (EvalExtern qual) InlineRef group) expr
  ExternDict group mbDictTy props ->
    let
      info = (unwrap env).typeInfoMemo
      dictEraseSub = case mbDictTy of
        Just (ForAll dictVars _) -> foldl (\m v -> Map.insert v Any m) Map.empty dictVars
        _ -> Map.empty
      sanitizeBody expr = eraseForAllToAny info (substituteNeutralTypesWith info dictEraseSub expr)
    in
      NeutLit $ LitRecord $ map
        ( \(Prop prop (Tuple _ expr)) ->
            let NeutralExpr cleanExpr = sanitizeBody expr
            in Prop prop $ evalSyntaxNeutral (envForGroup env (EvalExtern qual) (InlineProp prop) group) cleanExpr
        )
        props
  _ ->
    NeutVar qual

-- | True when an external binding can never reduce across module boundaries
-- | under the Dev profile (not a constructor, dictionary, identity, class
-- | accessor, or simple ref/literal alias). Callers can skip reading its
-- | implementation body entirely, avoiding unnecessary cross-module reads.
isDevOpaqueImpl :: ExternImpl -> Boolean
isDevOpaqueImpl = case _ of
  ExternExpr _ expr ->
    not (isIdentityImplementation expr)
      && isNothing (classAccessorField expr)
      && not (isRefOrLitNeutral expr)
  ExternDict _ _ _ -> false
  ExternCtor _ _ _ _ _ -> false
  where
  isRefOrLitNeutral (NeutralExpr (Typed _ inner)) = isRefOrLitNeutral inner
  isRefOrLitNeutral (NeutralExpr (Syn.TypeApp inner _)) = isRefOrLitNeutral inner
  isRefOrLitNeutral (NeutralExpr syntax) = isRefExpr syntax

-- | Vérifie si une expression syntaxique est une simple référence (identifiant).
isRefExpr :: forall a. BackendSyntax a -> Boolean
isRefExpr = case _ of
  Var _ -> true
  Lit _ -> true
  CtorSaturated _ _ _ _ _ -> true
  Accessor _ _ -> true
  Update _ _ -> true
  PrimOp _ -> true
  _ -> false

-- | Lève une valeur booléenne native (True/False) dans le domaine sémantique du compilateur.
liftBoolean :: Boolean -> BackendSemantics
liftBoolean = NeutLit <<< LitBoolean

-- | Lève une valeur entière native dans le domaine sémantique du compilateur.
liftInt :: Int -> BackendSemantics
liftInt = NeutLit <<< LitInt

-- | Lève une valeur flottante native dans le domaine sémantique du compilateur.
liftNumber :: Number -> BackendSemantics
liftNumber = NeutLit <<< LitNumber

-- | Lève une chaîne de caractères native dans le domaine sémantique du compilateur.
liftString :: String -> BackendSemantics
liftString = NeutLit <<< LitString

-- | Lève un opérateur unaire primitif dans le domaine sémantique.
liftOp1 :: BackendOperator1 -> BackendSemantics -> BackendSemantics
liftOp1 op a = NeutPrimOp (Op1 op a)

-- | Lève un opérateur binaire primitif dans le domaine sémantique.
liftOp2 :: BackendOperator2 -> BackendSemantics -> BackendSemantics -> BackendSemantics
liftOp2 op a b = NeutPrimOp (Op2 op a b)

-- | Contexte utilisé durant la phase de reconstruction (quote), gérant la profondeur (De Bruijn) et la pureté.
newtype Ctx = Ctx
  { currentModule :: ModuleName
  , currentLevel :: Int
  , lookupExtern :: Qualified Ident -> Maybe String -> Maybe BackendAnalysis
  , analyze :: Ctx -> BackendSyntax BackendExpr -> BackendAnalysis
  , effect :: Boolean
  }

-- | Incrémente le niveau de De Bruijn dans le contexte courant pour la gestion des variables liées.
nextLevel :: Ctx -> Tuple Level Ctx
nextLevel (Ctx ctx) = Tuple (Level ctx.currentLevel) $ Ctx ctx { currentLevel = ctx.currentLevel + 1 }

-- | Marque le contexte d'évaluation comme contenant des effets de bord.
effectfully :: Ctx -> Ctx
effectfully (Ctx ctx)
  | ctx.effect = Ctx ctx
  | otherwise = Ctx ctx { effect = true }

-- | Marque le contexte d'évaluation comme étant pur (sans effet de bord).
purely :: Ctx -> Ctx
purely (Ctx ctx)
  | ctx.effect = Ctx ctx { effect = false }
  | otherwise = Ctx ctx

-- | Convertit une valeur du domaine sémantique (BackendSemantics) vers l'arbre de syntaxe optimisé (BackendExpr). C'est la phase de 'réification'.
quote :: Ctx -> BackendSemantics -> BackendExpr
quote = go
  where
  go ctx@(Ctx { currentModule }) = case _ of
    SemTyped ty a ->
      build ctx $ Typed ty (go ctx a)
    SemForAll vars bodyTy run ->
      build ctx $ Typed (ForAll vars bodyTy) (go ctx (run Map.empty))
    SemTypeApp ty a ->
      build ctx $ Syn.TypeApp (go ctx a) ty
    -- Block constructors
    SemLet ident _ binding k -> do
      let Tuple level ctx' = nextLevel ctx
      let body = go ctx' $ k $ SemRef (EvalLocal ident level) [] $ defer \_ -> deref binding
      let BackendAnalysis s2 = analysisOf body
      let
        isUnused =
          if Map.isEmpty s2.usages then true
          else isNothing (Map.lookup level s2.usages)
      if isUnused && isDeadEliminableSem binding && (not s2.rewrite || not (mentionsLevel level body)) then
        build ctx $ Let ident level (build ctx PrimUndefined) body
      else
        build ctx $ Let ident level (go (purely ctx) binding) body
    SemLetRec bindings k -> do
      let Tuple level ctx' = nextLevel ctx
      -- We are not currently propagating references
      -- to recursive bindings. The language requires
      -- a runtime check for strictly recursive bindings
      -- which we don't currently implement.
      let neutBindings = (\(Tuple ident _) -> Tuple ident $ defer \_ -> NeutLocal (Just ident) level) <$> bindings
      build ctx $ LetRec level
        (map (\b -> quote (purely ctx') $ b neutBindings) <$> bindings)
        (quote ctx' $ k neutBindings)
    SemEffectBind ident binding k -> do
      let ctx' = effectfully ctx
      let Tuple level ctx'' = nextLevel ctx'
      build ctx $ EffectBind ident level (quote ctx' binding) $ quote ctx'' $ k $ NeutLocal ident level
    SemEffectPure sem ->
      build ctx $ EffectPure (quote (purely ctx) sem)
    SemEffectDefer sem ->
      build ctx $ EffectDefer (quote (effectfully ctx) sem)
    SemBranch branches def -> do
      let ctx' = purely ctx
      let branches' = map (\(SemConditional a b) -> Pair (go ctx' (force a)) (go ctx (force b))) (NonEmptyArray.toArray branches)
      buildBranchList ctx branches' (go ctx (force def))

    -- Non-block constructors
    SemRef ref sp _ ->
      case ref of
        EvalExtern qual ->
          go ctx $ neutralSpine (NeutVar qual) sp
        EvalLocal ident lvl ->
          go ctx $ neutralSpine (NeutLocal ident lvl) sp
    SemLam ident _ k ->
      let
        Tuple lvl0 ctx1 = nextLevel ctx
        goLam ctx' acc = case _ of
          SemLam id2 _ k2 ->
            let Tuple lvl ctx'' = nextLevel ctx'
            in goLam ctx'' (Array.snoc acc (Tuple id2 lvl)) (k2 (NeutLocal id2 lvl))
          bodySem ->
            build ctx $ Abs (NonEmptyArray.cons' (Tuple ident lvl0) acc) (go (purely ctx') bodySem)
      in
        goLam ctx1 [] (k (NeutLocal ident lvl0))
    SemMkFn pro -> do
      let
        loop ctx' idents = case _ of
          MkFnNext ident k -> do
            let Tuple lvl ctx'' = nextLevel ctx'
            loop ctx'' (Array.snoc idents (Tuple ident lvl)) (k (NeutLocal ident lvl))
          MkFnApplied body ->
            build ctx' $ UncurriedAbs idents $ quote (purely ctx') body
      loop ctx [] pro
    SemMkEffectFn pro -> do
      let
        loop ctx' idents = case _ of
          MkFnNext ident k -> do
            let Tuple lvl ctx'' = nextLevel ctx'
            loop ctx'' (Array.snoc idents (Tuple ident lvl)) (k (NeutLocal ident lvl))
          MkFnApplied body ->
            build ctx' $ UncurriedEffectAbs idents $ quote (purely ctx') body
      loop ctx [] pro
    SemAssocOp op spine ->
      foldl1Array
        ( \a b -> case op of
            Left qual ->
              build ctx $ App (build ctx (Var qual)) $ NonEmptyArray.cons' a [ quote ctx b ]
            Right primOp ->
              build ctx $ PrimOp (Op2 primOp a (quote ctx b))
        )
        (quote ctx)
        spine
    NeutLocal ident level ->
      build ctx $ Local ident level
    NeutVar qual ->
      build ctx $ Var qual
    NeutStop qual ->
      buildStop ctx qual
    NeutData qual ct ty tag values ->
      build ctx $ CtorSaturated qual ct ty tag (map (\(Tuple k v) -> Tuple k (go ctx v)) values)
    NeutCtorDef qual@(Qualified mn _) ct ty tag fields
      -- A definition re-evaluates in the current module; imported constructors
      -- must remain qualified references across optimization passes.
      | mn /= Just currentModule ->
          build ctx $ Var qual
      | otherwise ->
          build ctx $ CtorDef ct ty tag fields
    NeutUncurriedApp hd spine -> do
      let ctx' = purely ctx
      let hd' = go ctx' hd
      build ctx $ UncurriedApp hd' (map (go ctx') spine)
    NeutUncurriedEffectApp hd spine -> do
      let ctx' = purely ctx
      let hd' = go ctx' hd
      build ctx $ UncurriedEffectApp hd' (map (go ctx') spine)
    NeutApp hd spine -> do
      let ctx' = purely ctx
      let hd' = go ctx' hd
      case NonEmptyArray.fromArray (map (go ctx') spine) of
        Nothing ->
          hd'
        Just args ->
          build ctx $ App hd' args
    NeutAccessor lhs accessor ->
      build ctx $ Accessor (go ctx lhs) accessor
    NeutUpdate lhs props ->
      build ctx $ Update (go ctx lhs) (map (\(Prop k v) -> Prop k (go ctx v)) props)
    NeutLit lit ->
      build ctx $ Lit (mapLitDirect (go ctx) lit)
    NeutPrimOp op ->
      build ctx $ PrimOp (mapPrimOpDirect (go ctx) op)
    NeutPrimEffect eff ->
      build ctx $ PrimEffect (mapPrimEffectDirect (go (purely ctx)) eff)
    NeutPrimUndefined ->
      build ctx PrimUndefined
    NeutFail err ->
      build ctx $ Fail err

-- | Reconstruit une expression optimisée à partir de la syntaxe de base.
build :: Ctx -> BackendSyntax BackendExpr -> BackendExpr
build ctx = case _ of
  App (ExprSyntax _ (App hd tl1)) tl2 ->
    build ctx $ App hd (tl1 <> tl2)
  Abs ids1 (ExprSyntax _ (Abs ids2 body)) ->
    build ctx $ Abs (ids1 <> ids2) body
  Let ident level binding body
    | shouldInlineLet ctx level binding body ->
        rewriteInline ident level binding body
    | Just expr <- shouldUncurryAbs ident level binding body ->
        expr
    | Just expr <- shouldUnpackRecord ident level binding body ->
        expr
    | Just expr <- shouldUnpackUpdate ident level binding body ->
        expr
    | Just expr <- shouldUnpackCtor ident level binding body ->
        expr
    | Just expr <- shouldUnpackArray ident level binding body ->
        expr
    | Just expr <- shouldDistributeBranches ident level binding body ->
        expr
    | Just expr <- shouldEtaReduce level binding body ->
        expr
  App expr tl
    | ExprSyntax _ (Branch bs def) <- untypedExpr expr
    , Just expr' <- shouldDistributeBranchApps (analysisOf expr) bs def tl ->
        expr'
  UncurriedApp expr tl
    | ExprSyntax _ (Branch bs def) <- untypedExpr expr
    , Just expr' <- shouldDistributeBranchUncurriedApps (analysisOf expr) bs def tl ->
        expr'
  Accessor expr acc
    | ExprSyntax _ (Branch bs def) <- untypedExpr expr
    , Just expr' <- shouldDistributeBranchAccessor (analysisOf expr) bs def acc ->
        expr'
  PrimOp (Op1 op1 expr)
    | ExprSyntax _ (Branch bs def) <- untypedExpr expr
    , Just expr' <- shouldDistributeBranchPrimOp1 (analysisOf expr) bs def op1 ->
        expr'
  PrimOp (Op2 op2 expr rhs)
    | ExprSyntax _ (Branch bs def) <- untypedExpr expr
    , Just expr' <- shouldDistributeBranchPrimOp2L (analysisOf expr) bs def op2 rhs ->
        expr'
  PrimOp (Op2 op2 lhs expr)
    | ExprSyntax _ (Branch bs def) <- untypedExpr expr
    , Just expr' <- shouldDistributeBranchPrimOp2R (analysisOf expr) bs def lhs op2 ->
        expr'
  EffectBind ident level binding1 body
    | ExprSyntax _ (EffectPure binding) <- unwrapBackendExpr binding1 ->
        build ctx $ EffectDefer $ build ctx $ Let ident level binding body
    | ExprSyntax _ (EffectDefer binding) <- unwrapBackendExpr binding1 ->
        build ctx $ EffectBind ident level binding body
  EffectBind ident level binding body1
    | ExprSyntax _ (EffectDefer body) <- unwrapBackendExpr body1 ->
        build ctx $ EffectBind ident level binding body
  EffectBind _ level binding body1
    | ExprSyntax _ (EffectPure expr) <- unwrapBackendExpr body1
    , ExprSyntax _ (Local _ level2) <- unwrapBackendExpr expr
    , level == level2 ->
        binding
  EffectDefer expr | ExprSyntax _ (EffectDefer _) <- unwrapBackendExpr expr ->
    expr
  PrimOp (Op1 OpBooleanNot (ExprSyntax _ (PrimOp (Op1 OpBooleanNot expr)))) ->
    expr
  PrimOp (Op2 op2 lhs rhs)
    | Just folded <- simplifyReflexiveOp2 ctx op2 lhs rhs ->
        folded
  expr ->
    buildDefault ctx expr

-- | Fold reflexive comparisons and idempotent/annihilating binary operations
-- | when both operands are pure, total, and syntactically identical (ignoring
-- | type wrappers). Explicitly excludes `OpNumberOrd` and `OpNumberNum` to
-- | preserve IEEE-754 `NaN`, `-0.0`, and `+/-Infinity` semantics.
simplifyReflexiveOp2 :: Ctx -> BackendOperator2 -> BackendExpr -> BackendExpr -> Maybe BackendExpr
simplifyReflexiveOp2 ctx op2 lhs rhs =
  if isPureTotalExpr lhs && eqUntypedBackendExpr lhs rhs then
    case op2 of
      OpIntOrd ord -> Just $ build ctx $ Lit $ LitBoolean (reflexiveOrdResult ord)
      OpStringOrd ord -> Just $ build ctx $ Lit $ LitBoolean (reflexiveOrdResult ord)
      OpCharOrd ord -> Just $ build ctx $ Lit $ LitBoolean (reflexiveOrdResult ord)
      OpBooleanOrd ord -> Just $ build ctx $ Lit $ LitBoolean (reflexiveOrdResult ord)
      OpIntNum OpSubtract -> Just $ build ctx $ Lit $ LitInt 0
      OpIntBitXor -> Just $ build ctx $ Lit $ LitInt 0
      OpIntBitAnd -> Just lhs
      OpIntBitOr -> Just lhs
      OpBooleanAnd -> Just lhs
      OpBooleanOr -> Just lhs
      _ -> Nothing
  else
    Nothing
  where
  reflexiveOrdResult = case _ of
    OpEq -> true
    OpLte -> true
    OpGte -> true
    OpNotEq -> false
    OpLt -> false
    OpGt -> false

-- | Conservative purity and totality predicate for algebraic simplifications
-- | that drop duplicate evaluations. Never admits effects, `Fail`, unchecked
-- | indexing, integer division/modulo, or unknown functions.
isPureTotalExpr :: BackendExpr -> Boolean
isPureTotalExpr = go
  where
  go = case _ of
    ExprSyntax _ (Typed _ inner) -> go inner
    ExprSyntax _ (Syn.TypeApp inner _) -> go inner
    ExprSyntax _ (Local _ _) -> true
    ExprSyntax _ (Lit lit) -> case lit of
      LitInt _ -> true
      LitNumber _ -> true
      LitString _ -> true
      LitChar _ -> true
      LitBoolean _ -> true
      LitArray xs -> Array.all go xs
      LitRecord ps -> Array.all (\(Prop _ v) -> go v) ps
    ExprSyntax _ (Var qual) -> not (isUnsafeEffectQual qual)
    ExprSyntax _ (Accessor base acc) -> case acc of
      GetProp _ -> go base
      GetCtorField _ _ _ _ _ _ -> go base
      GetIndex _ -> false
    ExprSyntax _ (CtorSaturated _ _ _ _ fs) -> Array.all (go <<< snd) fs
    ExprSyntax _ (PrimOp op) -> case op of
      Op1 _ a -> go a
      Op2 op2 a b -> case op2 of
        OpArrayIndex -> false
        OpIntNum OpDivide -> false
        OpIntNum OpMod -> false
        _ -> go a && go b
    ExprSyntax _ (App fn args) ->
      isKnownTotalPureFn fn && NonEmptyArray.all go args
    _ -> false

  isKnownTotalPureFn e = case unwrapBackendExpr e of
    ExprSyntax _ (Var (Qualified (Just (ModuleName mn)) (Ident nm))) ->
      case mn, nm of
        "Data.String.CodeUnits", "length" -> true
        "Data.String.CodeUnits", "take" -> true
        "Data.String.CodeUnits", "drop" -> true
        "Data.String.CodeUnits", "singleton" -> true
        "Data.String.CodePoints", "length" -> true
        "Data.String.CodePoints", "singleton" -> true
        "Data.String.CodePoints", "toCodePointArray" -> true
        "Data.String.Common", "toLower" -> true
        "Data.String.Common", "toUpper" -> true
        "Data.String.Common", "trim" -> true
        "Data.Array", "length" -> true
        "Data.Array", "null" -> true
        "Data.Int", "toNumber" -> true
        "Data.Enum", "fromEnum" -> true
        "Data.Semigroup", "concatString" -> true
        "Data.Semigroup", "concatArray" -> true
        _, _ -> false
    _ -> false

-- | Structural equality on pure `BackendExpr` nodes ignoring `Typed`/`TypeApp`
-- | wrappers and `BackendAnalysis` caches (with alpha-equivalence for binders).
eqUntypedBackendExpr :: BackendExpr -> BackendExpr -> Boolean
eqUntypedBackendExpr = alphaEqBackendExpr

alphaEqBackendExpr :: BackendExpr -> BackendExpr -> Boolean
alphaEqBackendExpr = go Map.empty
  where
  go :: Map Level Level -> BackendExpr -> BackendExpr -> Boolean
  go ren a0 b0 = case unwrapBackendExpr a0, unwrapBackendExpr b0 of
    ExprSyntax _ sa, ExprSyntax _ sb -> goSyntax ren sa sb
    ExprRewrite _ ra, ExprRewrite _ rb -> Map.isEmpty ren && ra == rb
    _, _ -> false

  goLevel ren l1 l2 = fromMaybe l1 (Map.lookup l1 ren) == l2

  goArray ren xs ys =
    Array.length xs == Array.length ys
      && Foldable.and (Array.zipWith (go ren) xs ys)

  goNea ren xs ys =
    NonEmptyArray.length xs == NonEmptyArray.length ys
      && Foldable.and (NonEmptyArray.zipWith (go ren) xs ys)

  goProps ren xs ys =
    Array.length xs == Array.length ys
      && Foldable.and (Array.zipWith (\(Prop k1 v1) (Prop k2 v2) -> k1 == k2 && go ren v1 v2) xs ys)

  goFields ren xs ys =
    Array.length xs == Array.length ys
      && Foldable.and (Array.zipWith (\(Tuple k1 v1) (Tuple k2 v2) -> k1 == k2 && go ren v1 v2) xs ys)

  bindArgs ren a1 a2 =
    foldl (\m (Tuple (Tuple _ l1) (Tuple _ l2)) -> Map.insert l1 l2 m) ren (Array.zip a1 a2)

  goSyntax ren sa sb = case sa, sb of
    Var q1, Var q2 -> eqQualifiedIdent q1 q2
    Local _ l1, Local _ l2 -> goLevel ren l1 l2
    Lit la, Lit lb -> case la, lb of
      LitInt x, LitInt y -> x == y
      LitNumber x, LitNumber y -> x == y
      LitString x, LitString y -> x == y
      LitChar x, LitChar y -> x == y
      LitBoolean x, LitBoolean y -> x == y
      LitArray xs, LitArray ys -> goArray ren xs ys
      LitRecord xs, LitRecord ys -> goProps ren xs ys
      _, _ -> false
    App f1 as1, App f2 as2 -> go ren f1 f2 && goNea ren as1 as2
    UncurriedApp f1 as1, UncurriedApp f2 as2 -> go ren f1 f2 && goArray ren as1 as2
    UncurriedEffectApp f1 as1, UncurriedEffectApp f2 as2 -> go ren f1 f2 && goArray ren as1 as2
    Abs a1 b1, Abs a2 b2 ->
      NonEmptyArray.length a1 == NonEmptyArray.length a2
        && go (bindArgs ren (NonEmptyArray.toArray a1) (NonEmptyArray.toArray a2)) b1 b2
    UncurriedAbs a1 b1, UncurriedAbs a2 b2 ->
      Array.length a1 == Array.length a2
        && go (bindArgs ren a1 a2) b1 b2
    UncurriedEffectAbs a1 b1, UncurriedEffectAbs a2 b2 ->
      Array.length a1 == Array.length a2
        && go (bindArgs ren a1 a2) b1 b2
    Accessor e1 ac1, Accessor e2 ac2 -> ac1 == ac2 && go ren e1 e2
    Update e1 ps1, Update e2 ps2 -> go ren e1 e2 && goProps ren ps1 ps2
    CtorSaturated q1 ct1 ty1 tag1 fs1, CtorSaturated q2 ct2 ty2 tag2 fs2 ->
      eqQualifiedIdent q1 q2 && ct1 == ct2 && ty1 == ty2 && eqIdents tag1 tag2 && goFields ren fs1 fs2
    CtorDef ct1 ty1 tag1 fs1, CtorDef ct2 ty2 tag2 fs2 ->
      ct1 == ct2 && ty1 == ty2 && eqIdents tag1 tag2 && fs1 == fs2
    Let _ l1 v1 b1, Let _ l2 v2 b2 ->
      go ren v1 v2 && go (Map.insert l1 l2 ren) b1 b2
    LetRec l1 bs1 b1, LetRec l2 bs2 b2 ->
      let
        ren' = Map.insert l1 l2 ren
        bsA = NonEmptyArray.toArray bs1
        bsB = NonEmptyArray.toArray bs2
      in
        Array.length bsA == Array.length bsB
          && Foldable.and (Array.zipWith (\(Tuple k1 v1) (Tuple k2 v2) -> eqIdents k1 k2 && go ren' v1 v2) bsA bsB)
          && go ren' b1 b2
    EffectBind _ l1 v1 b1, EffectBind _ l2 v2 b2 ->
      go ren v1 v2 && go (Map.insert l1 l2 ren) b1 b2
    EffectPure e1, EffectPure e2 -> go ren e1 e2
    EffectDefer e1, EffectDefer e2 -> go ren e1 e2
    Branch ps1 d1, Branch ps2 d2 ->
      NonEmptyArray.length ps1 == NonEmptyArray.length ps2
        && Foldable.and (NonEmptyArray.zipWith (\(Pair c1 b1) (Pair c2 b2) -> go ren c1 c2 && go ren b1 b2) ps1 ps2)
        && go ren d1 d2
    PrimOp op1, PrimOp op2 -> case op1, op2 of
      Op1 o1 a1, Op1 o2 a2 -> o1 == o2 && go ren a1 a2
      Op2 o1 a1 b1, Op2 o2 a2 b2 -> o1 == o2 && go ren a1 a2 && go ren b1 b2
      _, _ -> false
    PrimEffect ef1, PrimEffect ef2 -> case ef1, ef2 of
      EffectRefNew a1, EffectRefNew a2 -> go ren a1 a2
      EffectRefRead a1, EffectRefRead a2 -> go ren a1 a2
      EffectRefWrite a1 b1, EffectRefWrite a2 b2 -> go ren a1 a2 && go ren b1 b2
      _, _ -> false
    PrimUndefined, PrimUndefined -> true
    Fail m1, Fail m2 -> m1 == m2
    _, _ -> false

-- | O(N) branch-list builder equivalent to `foldr (buildBranchCond ctx) def0 pairs`:
-- | accumulates consecutive unsimplified arms before calling `build ctx (Branch ...)` once,
-- | avoiding O(N^2) `analyze` and `NonEmptyArray.cons` copies on large `case` expressions.
buildBranchList :: Ctx -> Array (Pair BackendExpr) -> BackendExpr -> BackendExpr
buildBranchList ctx pairs def0 =
  let
    unpack :: BackendExpr -> Tuple (List.List (Pair BackendExpr)) BackendExpr
    unpack = case _ of
      ExprSyntax _ (Branch ps d') -> Tuple (List.fromFoldable ps) d'
      other -> Tuple List.Nil other

    flush :: List.List (Pair BackendExpr) -> BackendExpr -> BackendExpr
    flush List.Nil d = d
    flush (List.Cons p ps) d =
      build ctx (Branch (NonEmptyArray.cons' p (Array.fromFoldable ps)) d)

    isSingleArmBranch :: BackendExpr -> Boolean
    isSingleArmBranch = case _ of
      ExprSyntax _ (Branch ps _) -> NonEmptyArray.length ps == 1
      _ -> false

    go i acc curDef
      | i < 0 = flush acc curDef
      | otherwise = case Array.index pairs i of
          Nothing -> flush acc curDef
          Just pair@(Pair expr1 body1) -> case untypedExpr expr1 of
            ExprSyntax _ (Lit (LitBoolean true)) ->
              let Tuple a d = unpack body1 in go (i - 1) a d
            ExprSyntax _ (Lit (LitBoolean false)) ->
              go (i - 1) acc curDef
            _ -> case acc of
              List.Nil ->
                case simplifyCondIsTag ctx pair curDef of
                  Just expr -> let Tuple a d = unpack expr in go (i - 1) a d
                  Nothing -> case simplifyCondBoolean ctx pair curDef of
                    Just expr -> let Tuple a d = unpack expr in go (i - 1) a d
                    Nothing -> case simplifyCondLiftAnd ctx pair curDef of
                      Just expr -> let Tuple a d = unpack expr in go (i - 1) a d
                      Nothing -> case simplifyCondRedundantElse ctx pair curDef of
                        Just expr -> let Tuple a d = unpack expr in go (i - 1) a d
                        Nothing -> go (i - 1) (List.Cons pair List.Nil) curDef
              List.Cons (Pair pHead body2) _ ->
                if isSingleArmBranch (untypedExpr body1) then
                  let Tuple a d = unpack (buildBranchCond ctx pair (flush acc curDef))
                  in go (i - 1) a d
                else
                  case untypedExpr pHead of
                    ExprSyntax _ (PrimOp (Op1 OpBooleanNot expr2)) | expr1 == expr2 ->
                      let Tuple a d = unpack (buildBranchCond ctx pair body2)
                      in go (i - 1) a d
                    _ ->
                      go (i - 1) (List.Cons pair acc) curDef

    Tuple initAcc initDef = unpack def0
  in
    go (Array.length pairs - 1) initAcc initDef

-- | Reconstruit une condition de branche (case) tout en essayant de la simplifier.
buildBranchCond :: Ctx -> Pair BackendExpr -> BackendExpr -> BackendExpr
buildBranchCond ctx pair@(Pair cond body) def
  | ExprSyntax _ (Lit (LitBoolean true)) <- untypedExpr cond =
      body
  | ExprSyntax _ (Lit (LitBoolean false)) <- untypedExpr cond =
      def
  | Just expr <- simplifyCondIsTag ctx pair def =
      expr
  | Just expr <- simplifyCondBoolean ctx pair def =
      expr
  | Just expr <- simplifyCondLiftAnd ctx pair def =
      expr
  | Just expr <- simplifyCondRedundantElse ctx pair def =
      expr
  | ExprSyntax _ (Branch pairs def') <- def =
      build ctx (Branch (NonEmptyArray.cons pair pairs) def')
  | otherwise =
      build ctx (Branch (NonEmptyArray.singleton pair) def)

-- | Tente de simplifier statiquement une condition vérifiant le constructeur (tag) d'un type algébrique.
simplifyCondIsTag :: Ctx -> Pair BackendExpr -> BackendExpr -> Maybe BackendExpr
simplifyCondIsTag _ (Pair p1 p2) def
  | ExprSyntax _ (PrimOp (Op1 (OpIsTag _) x1)) <- untypedExpr p1
  , ExprSyntax _ (Lit (LitBoolean false)) <- untypedExpr p2
  , ExprSyntax _ (PrimOp (Op1 (OpIsTag _) x2)) <- untypedExpr def
  , x1 == x2 = Just def
  | otherwise = Nothing

-- | Tente de simplifier statiquement une condition booléenne connue.
simplifyCondBoolean :: Ctx -> Pair BackendExpr -> BackendExpr -> Maybe BackendExpr
simplifyCondBoolean ctx (Pair expr body) other =
  case untypedExpr body, untypedExpr other of
    ExprSyntax _ (Lit (LitBoolean body')), ExprSyntax _ (Lit (LitBoolean other'))
      | body' == other' ->
          Just body
      | body' && not other' ->
          Just expr
      | not body' && other' ->
          Just $ build ctx $ PrimOp (Op1 OpBooleanNot expr)
    ExprSyntax _ (Lit (LitBoolean true)), _
      | isSimplePredicate other ->
          Just $ build ctx $ PrimOp (Op2 OpBooleanOr expr other)
    _, ExprSyntax _ (Lit (LitBoolean false)) ->
      Just $ build ctx $ PrimOp (Op2 OpBooleanAnd expr body)
    _, _ ->
      Nothing

-- | Vérifie si une expression est un simple prédicat sans effets de bord.
isSimplePredicate :: BackendExpr -> Boolean
isSimplePredicate e = case untypedExpr e of
  ExprSyntax _ expr ->
    case expr of
      Lit _ -> true
      Var _ -> true
      Local _ _ -> true
      PrimOp _ -> true
      _ -> false
  _ ->
    false

-- | Élimine la branche 'else' (par défaut) si les autres branches couvrent déjà de manière exhaustive les cas possibles statiquement.
simplifyCondRedundantElse :: Ctx -> Pair BackendExpr -> BackendExpr -> Maybe BackendExpr
simplifyCondRedundantElse ctx (Pair expr1 body1) def
  | ExprSyntax _ (Branch pairs _) <- untypedExpr def
  , Pair p body2 <- NonEmptyArray.head pairs
  , ExprSyntax _ (PrimOp (Op1 OpBooleanNot expr2)) <- untypedExpr p
  , expr1 == expr2 =
      Just $ buildBranchCond ctx (Pair expr1 body1) body2
  | otherwise =
      Nothing

-- | Remonte (lift) les opérateurs logiques 'Et' hors des branches conditionnelles pour simplifier le flot de contrôle.
simplifyCondLiftAnd :: Ctx -> Pair BackendExpr -> BackendExpr -> Maybe BackendExpr
simplifyCondLiftAnd ctx (Pair x yExpr) def1
  | ExprSyntax _ (Branch pairs def2) <- untypedExpr yExpr
  , [ Pair y z ] <- NonEmptyArray.toArray pairs
  , alphaEqBackendExpr def1 def2 =
      Just $ buildBranchCond ctx (Pair (build ctx (PrimOp (Op2 OpBooleanAnd x y))) z) def1
  | otherwise =
      Nothing

-- | Reconstruit une référence marquée comme 'stoppée' pour empêcher son inlining infini.
buildStop :: Ctx -> Qualified Ident -> BackendExpr
buildStop ctx@(Ctx { analyze }) stop = ExprRewrite (analyze ctx (Var stop)) (RewriteStop stop)

-- | Reconstruction par défaut (fallback) d'une expression syntaxique.
buildDefault :: Ctx -> BackendSyntax BackendExpr -> BackendExpr
buildDefault ctx@(Ctx { analyze }) expr = ExprSyntax (analyze ctx expr) expr

-- | Réécrit une expression inlinée en s'assurant que les noms de variables ne rentrent pas en conflit (alpha-renommage) avec le scope courant.
rewriteInline :: Maybe Ident -> Level -> BackendExpr -> BackendExpr -> BackendExpr
rewriteInline ident level binding body = do
  let
    s2 = analysisOf body
    powAnalysis = case Map.lookup level (unwrap s2).usages of
      Just (Usage { total, captured }) | total > 0 ->
        -- TODO: There may be more work to be done here wrt size.
        s2 <> capture captured (power (analysisOf binding) total)
      _ ->
        -- If `optimize` stops before applying this rewrite (e.g. size > 2000),
        -- `foldBackendExpr` falls back to emitting `Let ident level binding body`.
        -- Retain `binding`'s external deps so dead-binding elimination never
        -- drops a top-level declaration still referenced by the unapplied Let.
        let
          BackendAnalysis a2 = s2
          BackendAnalysis a1 = analysisOf binding
        in
          BackendAnalysis (a2 { deps = Set.union a2.deps a1.deps })
  ExprRewrite (withRewrite (bound level powAnalysis)) $ RewriteInline ident level binding body

-- | Décide si une fonction peut subir une eta-réduction (ex: transformer \x -> f x en f).
shouldEtaReduce :: Level -> BackendExpr -> BackendExpr -> Maybe BackendExpr
shouldEtaReduce level1 binding body = case untypedExpr body of
  ExprSyntax _ (Abs args1 inner)
    | ExprSyntax _ (App fn args2) <- untypedExpr inner
    , ExprSyntax _ (Local _ level2) <- untypedExpr fn
    , level1 == level2
    , NonEmptyArray.length args1 == NonEmptyArray.length args2
    , and $ NonEmptyArray.zipWith isSameArg args1 args2 ->
        Just binding
  _ ->
    Nothing
  where
  isSameArg (Tuple _ l1) arg = case untypedExpr arg of
    ExprSyntax _ (Local _ l2) -> l1 == l2
    _ -> false

-- | Décide s'il faut inliner l'allocation d'un constructeur de type algébrique.
shouldUnpackCtor :: Maybe Ident -> Level -> BackendExpr -> BackendExpr -> Maybe BackendExpr
shouldUnpackCtor ident level a body = do
  let BackendAnalysis s2 = analysisOf body
  case untypedExpr a of
    ExprSyntax _ (CtorSaturated qual ct ty tag fields)
      | Just (Usage us) <- Map.lookup level s2.usages
      , us.total == us.access + us.case -> do
          -- TODO: Not sure what to do about analysis, or if it matters.
          let BackendAnalysis s = foldr (append <<< analysisOf <<< snd) (complex NonTrivial (bound level (BackendAnalysis s2))) fields
          let analysis = BackendAnalysis s { deps = Set.insert qual s.deps }
          Just $ ExprRewrite (withRewrite analysis) $ RewriteUnpackOp ident level (UnpackData qual ct ty tag fields) body
    _ ->
      Nothing

-- | Décide s'il faut inliner l'allocation d'un enregistrement (record).
shouldUnpackRecord :: Maybe Ident -> Level -> BackendExpr -> BackendExpr -> Maybe BackendExpr
shouldUnpackRecord ident level binding body = do
  let BackendAnalysis s2 = analysisOf body
  case untypedExpr binding of
    ExprSyntax _ (Lit (LitRecord props))
      | Just (Usage us) <- Map.lookup level s2.usages
      , us.total == us.access + us.update -> do
          -- TODO: Not sure what to do about analysis, or if it matters.
          let analysis = foldr (append <<< analysisOf <<< propValue) (complex NonTrivial (bound level (BackendAnalysis s2))) props
          Just $ ExprRewrite (withRewrite analysis) $ RewriteUnpackOp ident level (UnpackRecord props) body
    _ ->
      Nothing

-- | Décide s'il faut inliner la mise à jour d'un enregistrement.
shouldUnpackUpdate :: Maybe Ident -> Level -> BackendExpr -> BackendExpr -> Maybe BackendExpr
shouldUnpackUpdate ident level binding body = do
  let BackendAnalysis s2 = analysisOf body
  case untypedExpr binding of
    ExprSyntax _ (Update hd props)
      | Just (Usage us) <- Map.lookup level s2.usages
      , us.total == us.access + us.update -> do
          -- TODO: Not sure what to do about analysis, or if it matters.
          let analysis = updated level $ analysisOf hd <> foldr (append <<< analysisOf <<< propValue) (complex NonTrivial (bound level (BackendAnalysis s2))) props
          Just $ ExprRewrite (withRewrite analysis) $ RewriteUnpackOp ident level (UnpackUpdate hd props) body
    _ ->
      Nothing

-- | Décide s'il faut inliner l'allocation d'un tableau (array).
shouldUnpackArray :: Maybe Ident -> Level -> BackendExpr -> BackendExpr -> Maybe BackendExpr
shouldUnpackArray ident level binding body = do
  let BackendAnalysis s2 = analysisOf body
  case untypedExpr binding of
    ExprSyntax _ (Lit (LitArray exprs))
      | Just (Usage us) <- Map.lookup level s2.usages
      , us.total == us.access -> do
          -- TODO: Not sure what to do about analysis, or if it matters.
          let analysis = foldr (append <<< analysisOf) (complex NonTrivial (bound level (BackendAnalysis s2))) exprs
          Just $ ExprRewrite (withRewrite analysis) $ RewriteUnpackOp ident level (UnpackArray exprs) body
    _ ->
      Nothing

-- | Maximum extra duplicated AST nodes permitted when distributing a branch
-- | whose multiple arms reach the same consumer arm (preventing exponential
-- | O(k^n) blowup in chained Maybe/Either binds while keeping disjoint 1-to-1
-- | fusion and tiny single-level fusion intact).
maxDistBranchDuplication :: Int
maxDistBranchDuplication = 32

-- | Décide si une expression conditionnelle (case) doit être distribuée à travers son application.
-- | Lorsque le corps est un `Let` dont la suite n'utilise pas la variable liée, distribue d'abord
-- | la branche dans le seul consommateur immédiat afin d'éviter de dupliquer toute la suite et
-- | de permettre la fusion case-of-case même au milieu d'une grande fonction.
shouldDistributeBranches :: Maybe Ident -> Level -> BackendExpr -> BackendExpr -> Maybe BackendExpr
shouldDistributeBranches ident level a body =
  case untypedExpr a of
    ExprSyntax (BackendAnalysis s1) (Branch branches def)
      | s1.result == KnownNeutral ->
          let
            BackendAnalysis s2 = analysisOf body
            analysis = analysisOf a <> bound level (analysisOf body)
          in
            case Map.lookup level s2.usages of
              Just (Usage us) | us.total == us.access + us.case ->
                case splitTypedLet body of
                  Just { tys, ident2, level2, binding2, rest }
                    | level /= level2
                    , not (Map.member level (unwrap (analysisOf rest)).usages)
                    , BackendAnalysis sb <- analysisOf binding2
                    , Just (Usage usb) <- Map.lookup level sb.usages
                    , usb.total == usb.access + usb.case
                    , withinBranchDistBudget level branches def sb.size binding2 ->
                        Just $ ExprRewrite (withRewrite analysis) $
                          RewriteDistBranchesLetBinding ident level branches def tys ident2 level2 binding2 rest
                  _
                    | withinBranchDistBudget level branches def s2.size body ->
                        Just $ ExprRewrite (withRewrite analysis) $ RewriteDistBranchesLet ident level branches def body
                    | otherwise ->
                        Nothing
              _ ->
                Nothing
    _ ->
      Nothing
  where
  splitTypedLet = go []
    where
    go tys = case _ of
      ExprSyntax _ (Typed ty inner) -> go (Array.snoc tys ty) inner
      ExprSyntax _ (Let ident2 level2 binding2 rest) ->
        Just { tys, ident2, level2, binding2, rest }
      _ -> Nothing

-- | Estimate continuation duplication when pushing `consumer` (scrutinizing
-- | `level`) to every non-`Fail` leaf of `Branch branches def`.
-- | - Disjoint tag dispatch (`extraDup == 0`) or single non-`Fail` leaf
-- |   (`totalLeaves <= 1`) duplicates 0 AST nodes and passes up to size 2000.
-- | - Multi-arm duplication (`extraDup > 0`) is capped at `consumerSize <= 128`,
-- |   `maxDistBranchDuplication` extra nodes, `expanded <= 128`, and forbids
-- |   duplicating consumer arms that themselves contain nested `Branch`es.
withinBranchDistBudget :: Level -> NonEmptyArray (Pair BackendExpr) -> BackendExpr -> Int -> BackendExpr -> Boolean
withinBranchDistBudget level branches def consumerSize consumer =
  let
    summary = collectBranchLeaves branches def
  in
    if summary.overflow then
      false
    else if summary.totalLeaves <= 1 then
      consumerSize <= 2000
    else
      case untypedExpr consumer of
        ExprSyntax _ (Branch cBranches cDef)
          | NonEmptyArray.any (\(Pair cond _) -> isTagCheckOnLevel level cond) cBranches ->
              evalTagConsumer summary cBranches cDef
        _ ->
          let
            scSize = (unwrap (analysisOf consumer)).size
            extraDup = (summary.totalLeaves - 1) * scSize
            expanded = summary.totalLeaves * scSize
          in
            consumerSize <= 128 && extraDup <= maxDistBranchDuplication && expanded <= 128
  where
  maxTrackedLeaves = 64

  collectBranchLeaves bs d =
    let
      init = { totalLeaves: 0, ctorCounts: Map.empty, ctorAllAlphaEq: Map.empty, otherLeaves: 0, overflow: false }
      afterBs = Foldable.foldl (\st (Pair _ arm) -> visitLeaf st arm) init bs
    in
      visitLeaf afterBs d

  visitLeaf st expr
    | st.overflow = st
    | st.totalLeaves >= maxTrackedLeaves = st { overflow = true }
    | otherwise = case expr of
        ExprSyntax _ (Typed _ inner) -> visitLeaf st inner
        ExprSyntax _ (Syn.TypeApp inner _) -> visitLeaf st inner
        ExprSyntax _ (Let _ _ _ inner) -> visitLeaf st inner
        ExprSyntax _ (LetRec _ _ inner) -> visitLeaf st inner
        ExprSyntax _ (Branch bs d) ->
          visitLeaf (Foldable.foldl (\acc (Pair _ arm) -> visitLeaf acc arm) st bs) d
        ExprSyntax _ (Fail _) -> st
        ExprSyntax _ (CtorSaturated qual _ _ _ _) ->
          st
            { totalLeaves = st.totalLeaves + 1
            , ctorCounts = Map.alter
                ( case _ of
                    Nothing -> Just 1
                    Just n -> Just (n + 1)
                )
                qual
                st.ctorCounts
            , ctorAllAlphaEq = Map.alter
                ( case _ of
                    Nothing -> Just (Just expr)
                    Just (Just prev) ->
                      if alphaEqBackendExpr prev expr then Just (Just prev) else Just Nothing
                    Just Nothing -> Just Nothing
                )
                qual
                st.ctorAllAlphaEq
            }
        _ ->
          st
            { totalLeaves = st.totalLeaves + 1
            , otherLeaves = st.otherLeaves + 1
            }

  matchExactIsTag lvl expr = case untypedExpr expr of
    ExprSyntax _ (PrimOp (Op1 (OpIsTag tag) scrut))
      | ExprSyntax _ (Local _ l) <- untypedExpr scrut
      , l == lvl -> Just tag
    _ -> Nothing

  matchGuardedIsTag lvl expr = case untypedExpr expr of
    ExprSyntax _ (PrimOp (Op2 OpBooleanAnd lhs _)) ->
      matchExactIsTag lvl lhs
    _ -> Nothing

  isTagCheckOnLevel lvl expr =
    not (isNothing (matchExactIsTag lvl expr)) || not (isNothing (matchGuardedIsTag lvl expr))

  sumMapValues m = Foldable.foldl (+) 0 m

  evalTagConsumer summary cBranches cDef =
    let
      init =
        { remaining: summary.ctorCounts
        , extraDup: 0
        , expanded: 0
        , dupNestedBranch: false
        , allDupAlphaFallback: true
        }
      isAlphaEqPair tag k =
        k == 2
          && summary.otherLeaves == 0
          && case Map.lookup tag summary.ctorAllAlphaEq of
              Just (Just _) -> true
              _ -> false
      step st (Pair cond armBody) =
        let
          armSize = (unwrap (analysisOf armBody)).size
        in
          case matchExactIsTag level cond of
            Just tag ->
              let
                kCtor = fromMaybe 0 (Map.lookup tag st.remaining)
                k = kCtor + summary.otherLeaves
                alphaPairOk = k <= 1 || (isAlphaEqPair tag k && not (containsChainedBranchDist armBody))
              in
                st
                  { remaining = Map.delete tag st.remaining
                  , extraDup = st.extraDup + (if k > 1 then (k - 1) * armSize else 0)
                  , expanded = st.expanded + k * armSize
                  , dupNestedBranch = st.dupNestedBranch || (k > 1 && containsBranch armBody)
                  , allDupAlphaFallback = st.allDupAlphaFallback && alphaPairOk
                  }
            Nothing ->
              case matchGuardedIsTag level cond of
                Just tag ->
                  let
                    kCtor = fromMaybe 0 (Map.lookup tag st.remaining)
                    k = kCtor + summary.otherLeaves
                  in
                    st
                      { extraDup = st.extraDup + (if k > 1 then (k - 1) * armSize else 0)
                      , expanded = st.expanded + k * armSize
                      , dupNestedBranch = st.dupNestedBranch || (k > 1 && containsBranch armBody)
                      , allDupAlphaFallback = st.allDupAlphaFallback && k <= 1
                      }
                Nothing ->
                  let
                    k = sumMapValues st.remaining + summary.otherLeaves
                  in
                    st
                      { extraDup = st.extraDup + (if k > 1 then (k - 1) * armSize else 0)
                      , expanded = st.expanded + k * armSize
                      , dupNestedBranch = st.dupNestedBranch || (k > 1 && containsBranch armBody)
                      , allDupAlphaFallback = st.allDupAlphaFallback && k <= 1
                      }
      afterArms = Foldable.foldl step init cBranches
      kDef = sumMapValues afterArms.remaining + summary.otherLeaves
      defSize = (unwrap (analysisOf cDef)).size
      totalExtra = afterArms.extraDup + (if kDef > 1 then (kDef - 1) * defSize else 0)
      totalExpanded = afterArms.expanded + kDef * defSize
      dupNested = afterArms.dupNestedBranch || (kDef > 1 && containsBranch cDef)
      alphaFallbackOk =
        afterArms.allDupAlphaFallback
          && kDef <= 1
          && consumerSize <= 128
          && totalExpanded <= 256
    in
      (totalExtra == 0 && consumerSize <= 2000)
        || alphaFallbackOk
        || (consumerSize <= 128 && not dupNested && totalExtra <= maxDistBranchDuplication && totalExpanded <= 128)

  -- True when `expr` contains a nested `Let _ _ (Branch >=2 leaves) (Branch _ _)`
  -- (a chained multi-step bind/alt that could multiply duplication across steps).
  containsChainedBranchDist = go
    where
    isMultiLeafBranchExpr e = case untypedExpr e of
      ExprSyntax _ (Branch bs d) ->
        let s = collectBranchLeaves bs d
        in s.overflow || s.totalLeaves >= 2
      _ -> false
    isBranchExpr e = case untypedExpr e of
      ExprSyntax _ (Branch _ _) -> true
      _ -> false
    go = case _ of
      ExprSyntax _ (Typed _ inner) -> go inner
      ExprSyntax _ (Syn.TypeApp inner _) -> go inner
      ExprSyntax _ (Let _ _ a b) ->
        (isMultiLeafBranchExpr a && isBranchExpr b) || go a || go b
      ExprSyntax _ (LetRec _ bs b) -> Foldable.any (go <<< snd) bs || go b
      ExprSyntax _ (Branch ps d) ->
        Foldable.any (\(Pair c b) -> go c || go b) ps || go d
      ExprSyntax _ (EffectBind _ _ a b) -> go a || go b
      ExprSyntax _ (EffectDefer a) -> go a
      ExprSyntax _ (EffectPure a) -> go a
      ExprSyntax _ (App fn args) -> go fn || Foldable.any go args
      ExprSyntax _ (UncurriedApp fn args) -> go fn || Foldable.any go args
      ExprSyntax _ (UncurriedEffectApp fn args) -> go fn || Foldable.any go args
      ExprSyntax _ (Accessor a _) -> go a
      ExprSyntax _ (Update a ps) -> go a || Foldable.any (go <<< propValue) ps
      ExprSyntax _ (CtorSaturated _ _ _ _ fs) -> Foldable.any (go <<< snd) fs
      ExprSyntax _ (PrimOp op) -> Foldable.any go op
      ExprSyntax _ (PrimEffect eff) -> Foldable.any go eff
      ExprSyntax _ (Lit lit) -> Foldable.any go lit
      ExprSyntax _ (Abs _ b) -> go b
      ExprSyntax _ (UncurriedAbs _ b) -> go b
      ExprSyntax _ (UncurriedEffectAbs _ b) -> go b
      ExprSyntax _ _ -> false
      ExprRewrite _ rw -> case rw of
        RewriteDistBranchesLet _ _ _ _ _ -> true
        RewriteDistBranchesLetBinding _ _ _ _ _ _ _ _ _ -> true
        RewriteInline _ _ a b -> go a || go b
        RewriteUncurry _ _ _ a b -> go a || go b
        RewriteUnpackOp _ _ _ b -> go b
        _ -> false

  containsBranch = go
    where
    go = case _ of
      ExprSyntax _ (Branch _ _) -> true
      ExprSyntax _ (Typed _ inner) -> go inner
      ExprSyntax _ (Syn.TypeApp inner _) -> go inner
      ExprSyntax _ (Let _ _ a b) -> go a || go b
      ExprSyntax _ (LetRec _ bs b) -> Foldable.any (go <<< snd) bs || go b
      ExprSyntax _ (EffectBind _ _ a b) -> go a || go b
      ExprSyntax _ (EffectDefer a) -> go a
      ExprSyntax _ (EffectPure a) -> go a
      ExprSyntax _ (App fn args) -> go fn || Foldable.any go args
      ExprSyntax _ (UncurriedApp fn args) -> go fn || Foldable.any go args
      ExprSyntax _ (UncurriedEffectApp fn args) -> go fn || Foldable.any go args
      ExprSyntax _ (Accessor a _) -> go a
      ExprSyntax _ (Update a ps) -> go a || Foldable.any (go <<< propValue) ps
      ExprSyntax _ (CtorSaturated _ _ _ _ fs) -> Foldable.any (go <<< snd) fs
      ExprSyntax _ (PrimOp op) -> Foldable.any go op
      ExprSyntax _ (PrimEffect eff) -> Foldable.any go eff
      ExprSyntax _ (Lit lit) -> Foldable.any go lit
      ExprSyntax _ (Abs _ b) -> go b
      ExprSyntax _ (UncurriedAbs _ b) -> go b
      ExprSyntax _ (UncurriedEffectAbs _ b) -> go b
      ExprSyntax _ _ -> false
      ExprRewrite _ rw -> case rw of
        RewriteInline _ _ a b -> go a || go b
        RewriteUncurry _ _ _ a b -> go a || go b
        RewriteStop _ -> false
        RewriteUnpackOp _ _ _ b -> go b
        RewriteDistBranchesLet _ _ _ _ _ -> true
        RewriteDistBranchesLetBinding _ _ _ _ _ _ _ _ _ -> true
        RewriteDistBranchesOp _ _ _ -> true

-- | Distribue les applications régulières sur les branches d'une conditionnelle.
shouldDistributeBranchApps :: BackendAnalysis -> NonEmptyArray (Pair BackendExpr) -> BackendExpr -> NonEmptyArray BackendExpr -> Maybe BackendExpr
shouldDistributeBranchApps analysis1 branches def spine =
  if NonEmptyArray.all ((_ <= Deref) <<< _.complexity <<< unwrap <<< analysisOf) spine then do
    -- TODO: Not sure what what to do about analysis, or if it matters.
    let analysis = analysis1 <> capture CaptureBranch (foldMap analysisOf spine)
    Just $ ExprRewrite (withRewrite analysis) $ RewriteDistBranchesOp branches def (DistApp spine)
  else
    Nothing

-- | Distribue les applications décurryfiées sur les branches d'une conditionnelle.
shouldDistributeBranchUncurriedApps :: BackendAnalysis -> NonEmptyArray (Pair BackendExpr) -> BackendExpr -> Array BackendExpr -> Maybe BackendExpr
shouldDistributeBranchUncurriedApps analysis1 branches def spine =
  if Array.all ((_ <= Deref) <<< _.complexity <<< unwrap <<< analysisOf) spine then do
    -- TODO: Not sure what what to do about analysis, or if it matters.
    let analysis = analysis1 <> capture CaptureBranch (foldMap analysisOf spine)
    Just $ ExprRewrite (withRewrite analysis) $ RewriteDistBranchesOp branches def (DistUncurriedApp spine)
  else
    Nothing

-- | Distribue l'accès à une propriété sur les branches d'une conditionnelle.
shouldDistributeBranchAccessor :: BackendAnalysis -> NonEmptyArray (Pair BackendExpr) -> BackendExpr -> BackendAccessor -> Maybe BackendExpr
shouldDistributeBranchAccessor analysis1 branches def acc = do
  -- TODO: Not sure what what to do about analysis, or if it matters.
  let analysis = bump analysis1
  Just $ ExprRewrite (withRewrite analysis) $ RewriteDistBranchesOp branches def (DistAccessor acc)

-- | Distribue un opérateur primitif unaire sur les branches d'une conditionnelle.
shouldDistributeBranchPrimOp1 :: BackendAnalysis -> NonEmptyArray (Pair BackendExpr) -> BackendExpr -> BackendOperator1 -> Maybe BackendExpr
shouldDistributeBranchPrimOp1 analysis1 branches def op = do
  -- TODO: Not sure what what to do about analysis, or if it matters.
  let analysis = bump analysis1
  Just $ ExprRewrite (withRewrite analysis) $ RewriteDistBranchesOp branches def (DistPrimOp1 op)

-- | Distribue un opérateur primitif binaire (argument gauche) sur les branches d'une conditionnelle.
shouldDistributeBranchPrimOp2L :: BackendAnalysis -> NonEmptyArray (Pair BackendExpr) -> BackendExpr -> BackendOperator2 -> BackendExpr -> Maybe BackendExpr
shouldDistributeBranchPrimOp2L analysis1 branches def op2 rhs =
  if (unwrap (analysisOf rhs)).complexity <= Deref then do
    -- TODO: Not sure what what to do about analysis, or if it matters.
    let analysis = bump $ analysis1 <> capture CaptureBranch (analysisOf rhs)
    Just $ ExprRewrite (withRewrite analysis) $ RewriteDistBranchesOp branches def (DistPrimOp2L op2 rhs)
  else
    Nothing

-- | Distribue un opérateur primitif binaire (argument droit) sur les branches d'une conditionnelle.
shouldDistributeBranchPrimOp2R :: BackendAnalysis -> NonEmptyArray (Pair BackendExpr) -> BackendExpr -> BackendExpr -> BackendOperator2 -> Maybe BackendExpr
shouldDistributeBranchPrimOp2R analysis1 branches def lhs op2 =
  if op2 /= OpBooleanAnd && op2 /= OpBooleanOr && (unwrap (analysisOf lhs)).complexity <= Deref then do
    -- TODO: Not sure what what to do about analysis, or if it matters.
    let analysis = bump $ analysis1 <> capture CaptureBranch (analysisOf lhs)
    Just $ ExprRewrite (withRewrite analysis) $ RewriteDistBranchesOp branches def (DistPrimOp2R lhs op2)
  else
    Nothing

-- | Décide si une abstraction curryfiée imbriquée doit être transformée en une seule abstraction multi-arguments (décurryfication).
shouldUncurryAbs :: Maybe Ident -> Level -> BackendExpr -> BackendExpr -> Maybe BackendExpr
shouldUncurryAbs _ _ _ _ = Nothing

unsafePerformEffectQual :: Qualified Ident
unsafePerformEffectQual =
  Qualified (Just (ModuleName "Effect.Unsafe")) (Ident "unsafePerformEffect")

isUnsafeEffectQual :: Qualified Ident -> Boolean
isUnsafeEffectQual = case _ of
  Qualified (Just (ModuleName "Effect.Unsafe")) (Ident "unsafePerformEffect") -> true
  Qualified (Just (ModuleName "Debug")) _ -> true
  _ -> false

qualReachesUnsafeEffect :: (Qualified Ident -> Maybe String -> Maybe BackendAnalysis) -> Qualified Ident -> Boolean
qualReachesUnsafeEffect lookupExtern root =
  if isUnsafeEffectQual root then true
  else go 0 Set.empty (List.singleton root)
  where
  go steps visited = case _ of
    List.Nil -> false
    List.Cons qual rest
      | isUnsafeEffectQual qual -> true
      | steps >= 64 -> false
      | Set.member qual visited -> go steps visited rest
      | otherwise ->
          let
            visited' = Set.insert qual visited
          in
            case lookupExtern qual Nothing of
              Just (BackendAnalysis ext)
                | Set.member unsafePerformEffectQual ext.deps -> true
                | otherwise ->
                    let
                      queue' = Foldable.foldr
                        (\q acc -> if Set.member q visited' then acc else List.Cons q acc)
                        rest
                        ext.deps
                    in
                      go (steps + 1) visited' queue'
              Nothing -> go (steps + 1) visited' rest

hasEagerUnsafeEffect :: (Qualified Ident -> Maybe String -> Maybe BackendAnalysis) -> BackendExpr -> Boolean
hasEagerUnsafeEffect lookupExtern = go
  where
  peelHead = case _ of
    ExprSyntax _ (Typed _ inner) -> peelHead inner
    ExprSyntax _ (Syn.TypeApp inner _) -> peelHead inner
    other -> other

  headReachesUnsafe hd = case peelHead hd of
    ExprSyntax _ (Var qual) ->
      qualReachesUnsafeEffect lookupExtern qual
    ExprRewrite _ (RewriteStop qual) ->
      qualReachesUnsafeEffect lookupExtern qual
    ExprSyntax _ (Accessor base (GetProp prop)) -> case peelHead base of
      ExprSyntax _ (Var qual) -> case lookupExtern qual (Just prop) of
        Just (BackendAnalysis ext) ->
          Set.member unsafePerformEffectQual ext.deps
            || Foldable.any (qualReachesUnsafeEffect lookupExtern) ext.deps
        Nothing -> false
      _ -> false
    _ -> false

  go = case _ of
    ExprSyntax _ syn -> goSyntax syn
    ExprRewrite _ rw -> case rw of
      RewriteInline _ _ binding body -> go binding || go body
      RewriteUncurry _ _ _ _ body -> go body
      RewriteStop _ -> false
      RewriteUnpackOp _ _ _ body -> go body
      RewriteDistBranchesLet _ _ branches def body ->
        Foldable.any (\(Pair cond br) -> go cond || go br) branches || go def || go body
      RewriteDistBranchesLetBinding _ _ branches def _ _ _ binding2 rest ->
        Foldable.any (\(Pair cond br) -> go cond || go br) branches || go def || go binding2 || go rest
      RewriteDistBranchesOp branches def _ ->
        Foldable.any (\(Pair cond br) -> go cond || go br) branches || go def

  goSyntax = case _ of
    Var qual -> isUnsafeEffectQual qual
    App hd tl -> headReachesUnsafe hd || go hd || Foldable.any go tl
    UncurriedApp hd tl -> headReachesUnsafe hd || go hd || Foldable.any go tl
    Let _ _ binding body -> go binding || go body
    LetRec _ bs body -> Foldable.any (go <<< snd) bs || go body
    Branch branches def ->
      Foldable.any (\(Pair cond br) -> go cond || go br) branches || go def
    Typed _ inner -> go inner
    Syn.TypeApp inner _ -> go inner
    UncurriedEffectApp hd tl -> headReachesUnsafe hd || go hd || Foldable.any go tl
    Accessor inner _ -> go inner
    Update inner props -> go inner || Foldable.any (\(Prop _ v) -> go v) props
    CtorSaturated _ _ _ _ fields -> Foldable.any (go <<< snd) fields
    PrimOp op -> Foldable.any go op
    Lit lit -> Foldable.any go lit
    Abs _ _ -> false
    UncurriedAbs _ _ -> false
    UncurriedEffectAbs _ _ -> false
    EffectBind _ _ _ _ -> false
    EffectPure _ -> false
    EffectDefer _ -> false
    _ -> false

-- | Décide s'il est bénéfique d'inliner complètement le contenu d'un bloc 'let' à ses points d'utilisation.
shouldInlineLet :: Ctx -> Level -> BackendExpr -> BackendExpr -> Boolean
shouldInlineLet (Ctx { lookupExtern }) level a b = do
  let BackendAnalysis s1 = analysisOf a
  let BackendAnalysis s2 = analysisOf b
  case Map.lookup level s2.usages of
    Nothing ->
      not (not (Set.isEmpty s1.deps) && hasEagerUnsafeEffect lookupExtern a)
    Just (Usage { captured, total, call }) ->
      (s1.complexity == Trivial)
        || (captured == CaptureNone && total == 1)
        || (captured <= CaptureBranch && s1.complexity <= Deref && s1.size < 5 && (total == 1 || isCtorFieldDeref a || (total <= 2 && s1.size <= 2 && not (hasIndexAccessor a))))
        || (s1.complexity == Deref && call == total)
        || (s1.complexity == KnownSize && total == 1)
        || (isPureAbs a && (total == 1 || (s1.size < 16 && s1.size * total <= 256) || (Map.isEmpty s1.usages && s1.size < 48 && s1.size * total <= 192)))
        || (isEffectAbs a && (total == 1 || (call == total && ((s1.size < 16 && s1.size * total <= 256) || (Map.isEmpty s1.usages && s1.size < 48 && s1.size * total <= 192)))))
        || (isCheapPartialApp a && total == 1)
        || (isKnownEffect a && total == 1)

hasIndexAccessor :: BackendExpr -> Boolean
hasIndexAccessor expr = case untypedExpr expr of
  ExprSyntax _ (Accessor _ (GetIndex _)) -> true
  ExprSyntax _ (Accessor inner _) -> hasIndexAccessor inner
  _ -> false

isCtorFieldDeref :: BackendExpr -> Boolean
isCtorFieldDeref expr = case untypedExpr expr of
  ExprSyntax _ (Accessor inner (GetCtorField _ _ _ _ _ _)) -> not (hasIndexAccessor inner)
  _ -> false

-- | True for an unsaturated partial application whose head and arguments do no
-- | work when evaluated (only trivial/known-size values, lambdas, or nested
-- | cheap partial applications). Like `isAbs`, single-use inlining across a
-- | closure boundary saturates composed calls without sinking real work.
isCheapPartialApp :: BackendExpr -> Boolean
isCheapPartialApp expr = case untypedExpr expr of
  ExprSyntax (BackendAnalysis s) (App hd tl)
    | not (Array.null s.args) ->
        isCheapOperand hd && NonEmptyArray.all isCheapOperand tl
  _ -> false
  where
  isCheapOperand e =
    let BackendAnalysis se = analysisOf e
    in se.complexity <= KnownSize || isAbs e || isCheapPartialApp e

-- | Décide s'il faut inliner une référence externe en se basant sur son heuristique de taille et d'usage.
shouldInlineExternReference :: Qualified Ident -> BackendAnalysis -> NeutralExpr -> Boolean
shouldInlineExternReference _ (BackendAnalysis s) _ =
  s.complexity <= Deref && s.size < 16

-- | Cap chained expansions of non-tiny (`size >= 24`) `InlineAlways` / `InlineArity`
-- | directives (e.g. synthesized `RowToList` / `Generic` / `Variant` dictionary
-- | instances) so small/medium chains inline completely while 20-40 field chains
-- | stop cleanly before blowing up codegen. Linear single-use continuation
-- | lambdas (`u.total <= 1`) are exempt from `argsInlineWeightFor` because
-- | inlining the combinator never duplicates the continuation body.
withinDirectedBudget :: Env -> BackendAnalysis -> Spine BackendSemantics -> Boolean
withinDirectedBudget (Env e) (BackendAnalysis s) args =
  s.size < 24
    || ( e.inlineWeight + s.size <= maxHeuristicInlineWeight
           && argsInlineWeightFor (maxHeuristicInlineWeight - s.size) s.args args + s.size <= maxHeuristicInlineWeight
       )

-- | Cap cumulative AST weight across chained heuristic dict/record/lambda
-- | inlinings (e.g. 40-field RowToList instances) so small/medium chains inline
-- | completely while massive chains stop cleanly before blowing up codegen.
maxHeuristicInlineWeight :: Int
maxHeuristicInlineWeight = 1200

withInlineWeight :: Int -> Env -> Env
withInlineWeight w (Env e) = Env (e { inlineWeight = w })

nextInlineWeight :: Env -> BackendAnalysis -> Spine BackendSemantics -> Int
nextInlineWeight (Env e) (BackendAnalysis s) args =
  let
    argsW = argsInlineWeightFor (maxHeuristicInlineWeight + 1) s.args args
  in
    min (maxHeuristicInlineWeight + 1) (max e.inlineWeight argsW + s.size)

-- | Sum argument inline weights while exempting linear/dead continuation
-- | lambdas (`u.total <= 1`, or trailing lambdas beyond the callee's formal
-- | parameters) whose bodies are never duplicated by inlining this callee.
argsInlineWeightFor :: Int -> Array Usage -> Spine BackendSemantics -> Int
argsInlineWeightFor limit usages args = loop 0 0
  where
  n = Array.length args
  loop i acc
    | i >= n || acc > limit = acc
    | otherwise = case Array.index args i of
        Nothing -> acc
        Just arg
          | isSemLambdaArg arg ->
              case Array.index usages i of
                Just (Usage u) | u.total > 1 ->
                  loop (i + 1) (semInlineWeight limit acc arg)
                _ ->
                  loop (i + 1) acc
          | otherwise ->
              loop (i + 1) (semInlineWeight limit acc arg)

semInlineWeight :: Int -> Int -> BackendSemantics -> Int
semInlineWeight limit = go 0
  where
  go depth acc sem
    | acc > limit || depth > 24 = acc
    | otherwise = case sem of
        SemTyped _ inner -> go depth acc inner
        SemTypeApp _ inner -> go depth acc inner
        SemLam _ w _ -> acc + w
        SemLet _ w binding _ ->
          let acc' = acc + w
          in if acc' > limit then acc' else max acc' (go (depth + 1) acc binding)
        NeutLit (LitRecord props) -> goProps (depth + 1) acc props
        NeutData _ _ _ _ fields -> goFields (depth + 1) acc fields
        NeutApp fn appArgs -> goArray (depth + 1) (go (depth + 1) acc fn) appArgs
        SemRef ref sp lazySem
          | Array.all (not <<< isNotTypeApp) sp -> case ref of
              EvalLocal _ _ -> go (depth + 1) acc (force lazySem)
              EvalExtern _ -> acc
          | otherwise -> goSpine (depth + 1) acc sp
        _ -> acc

  goArray depth acc0 xs = loop 0 acc0
    where
    n = Array.length xs
    loop i acc
      | i >= n || acc > limit = acc
      | otherwise = case Array.index xs i of
          Nothing -> acc
          Just x -> loop (i + 1) (go depth acc x)

  goProps depth acc0 xs = loop 0 acc0
    where
    n = Array.length xs
    loop i acc
      | i >= n || acc > limit = acc
      | otherwise = case Array.index xs i of
          Nothing -> acc
          Just (Prop _ v) -> loop (i + 1) (go depth acc v)

  goFields depth acc0 xs = loop 0 acc0
    where
    n = Array.length xs
    loop i acc
      | i >= n || acc > limit = acc
      | otherwise = case Array.index xs i of
          Nothing -> acc
          Just (Tuple _ v) -> loop (i + 1) (go depth acc v)

  goSpine depth acc0 sp = loop 0 acc0
    where
    n = Array.length sp
    loop i acc
      | i >= n || acc > limit = acc
      | otherwise = case Array.index sp i of
          Nothing -> acc
          Just (ExternApp appArgs) -> loop (i + 1) (goArray depth acc appArgs)
          Just _ -> loop (i + 1) acc

-- | Décide s'il faut inliner l'application d'une fonction externe en analysant le coût et le contexte de l'application.
shouldInlineExternApp :: Env -> Boolean -> Qualified Ident -> BackendAnalysis -> NeutralExpr -> Spine BackendSemantics -> Boolean
shouldInlineExternApp (Env e) isNonRec _ an@(BackendAnalysis s) body args =
  (s.complexity <= Deref && s.size < 16)
    || (Map.isEmpty s.usages && not s.externs && s.size < 64)
    || (delayed && Array.length s.args <= Array.length args && s.size < 16)
    || (delayed && s.size < 16 && anyZipWith shouldInlineExternAppArg s.args args)
    || (withinBudget && isNonRec && not delayed && s.size <= 16 && Array.length args > 0 && isTinyTrivialPartialApp body)
    || (withinBudget && isNonRec && delayed &&
          let
            dictCandidate =
              (s.size < 256 || (s.size < 256 && returnsRecord body))
                && anyZipWith shouldInlineExternDictArg s.args args
            lambdaCandidate =
              not dictCandidate
                && Array.length s.args <= Array.length args
                && ( (s.size < 128 && anyZipWith shouldInlineExternSingleLambdaArg s.args args)
                       || (s.size < 64 && anyZipWith shouldInlineExternSinglePartialAppArg s.args args)
                   )
          in
            (dictCandidate || lambdaCandidate) && not (hasLocalRecFast e.hasLocalRecMemo an body)
       )
  where
  delayed = Array.length s.args > 0
  withinBudget =
    e.inlineWeight + s.size <= maxHeuristicInlineWeight
      && argsInlineWeightFor (maxHeuristicInlineWeight - s.size) s.args args + s.size <= maxHeuristicInlineWeight

anyZipWith :: forall a b. (a -> b -> Boolean) -> Array a -> Array b -> Boolean
anyZipWith p xs ys = loop 0
  where
  n = min (Array.length xs) (Array.length ys)
  loop i
    | i >= n = false
    | otherwise = case Array.index xs i, Array.index ys i of
        Just a, Just b -> p a b || loop (i + 1)
        _, _ -> false

returnsRecord :: NeutralExpr -> Boolean
returnsRecord (NeutralExpr syn) = case syn of
  Typed _ inner -> returnsRecord inner
  Abs _ body -> returnsRecord body
  UncurriedAbs _ body -> returnsRecord body
  Let _ _ _ body -> returnsRecord body
  Lit (LitRecord _) -> true
  _ -> false

-- | Fast guard before scanning for `LetRec`: `analyze` marks every `LetRec`
-- | `NonTrivial` (absorbing under `max`), so non-`NonTrivial` terms never have one.
hasLocalRecFast :: (NeutralExpr -> Boolean) -> BackendAnalysis -> NeutralExpr -> Boolean
hasLocalRecFast memo (BackendAnalysis s) expr = s.complexity == NonTrivial && memo expr

hasLocalRec :: NeutralExpr -> Boolean
hasLocalRec (NeutralExpr syn) = case syn of
  LetRec _ _ _ -> true
  Var _ -> false
  Local _ _ -> false
  CtorDef _ _ _ _ -> false
  PrimUndefined -> false
  Fail _ -> false
  Lit lit -> case lit of
    LitArray xs -> anyExpr xs
    LitRecord ps -> anyProp ps
    _ -> false
  App f xs -> hasLocalRec f || anyExprNea xs
  Syn.TypeApp e _ -> hasLocalRec e
  Typed _ e -> hasLocalRec e
  Abs _ b -> hasLocalRec b
  UncurriedAbs _ b -> hasLocalRec b
  UncurriedEffectAbs _ b -> hasLocalRec b
  UncurriedApp f xs -> hasLocalRec f || anyExpr xs
  UncurriedEffectApp f xs -> hasLocalRec f || anyExpr xs
  Accessor e _ -> hasLocalRec e
  Update e ps -> hasLocalRec e || anyProp ps
  CtorSaturated _ _ _ _ fs -> anyTuple fs
  Let _ _ v b -> hasLocalRec v || hasLocalRec b
  EffectBind _ _ v b -> hasLocalRec v || hasLocalRec b
  EffectPure e -> hasLocalRec e
  EffectDefer e -> hasLocalRec e
  Branch ps d -> anyPair ps || hasLocalRec d
  PrimOp op -> case op of
    Op1 _ a -> hasLocalRec a
    Op2 _ a b -> hasLocalRec a || hasLocalRec b
  PrimEffect eff -> case eff of
    EffectRefNew a -> hasLocalRec a
    EffectRefRead a -> hasLocalRec a
    EffectRefWrite a b -> hasLocalRec a || hasLocalRec b
  where
  anyExpr xs = loop 0
    where
    loop i = case Array.index xs i of
      Nothing -> false
      Just x -> hasLocalRec x || loop (i + 1)
  anyExprNea xs = anyExpr (NonEmptyArray.toArray xs)
  anyProp ps = loop 0
    where
    loop i = case Array.index ps i of
      Nothing -> false
      Just (Prop _ v) -> hasLocalRec v || loop (i + 1)
  anyTuple fs = loop 0
    where
    loop i = case Array.index fs i of
      Nothing -> false
      Just (Tuple _ v) -> hasLocalRec v || loop (i + 1)
  anyPair ps = loop 0 (NonEmptyArray.toArray ps)
    where
    loop i arr = case Array.index arr i of
      Nothing -> false
      Just (Pair c b) -> hasLocalRec c || hasLocalRec b || loop (i + 1) arr

-- | Analyse un argument d'application externe pour déterminer son impact sur la décision d'inlining.
shouldInlineExternAppArg :: Usage -> BackendSemantics -> Boolean
shouldInlineExternAppArg (Usage u) = unwrapSemTyped >>> case _ of
  SemLam _ _ _ -> u.captured <= CaptureBranch && u.total > 0 && u.call == u.total
  _ -> false

-- | Inline small non-recursive higher-order combinators applied to a known
-- | lambda parameter used exactly once (no duplication of the lambda body).
shouldInlineExternSingleLambdaArg :: Usage -> BackendSemantics -> Boolean
shouldInlineExternSingleLambdaArg (Usage u) = unwrapSemTyped >>> case _ of
  SemTypeApp _ inner -> shouldInlineExternSingleLambdaArg (Usage u) inner
  SemLam _ _ _ -> u.total == 1
  _ -> false

-- | Inline small non-recursive higher-order combinators applied to a known
-- | partial application used strictly once in call position so the call
-- | saturates directly without allocating intermediate curried closures.
shouldInlineExternSinglePartialAppArg :: Usage -> BackendSemantics -> Boolean
shouldInlineExternSinglePartialAppArg (Usage u) = unwrapSemTyped >>> case _ of
  SemTypeApp _ inner -> shouldInlineExternSinglePartialAppArg (Usage u) inner
  SemRef _ spine _ -> u.total == 1 && u.call == 1 && Array.any isExternApp spine
  _ -> false
  where
  isExternApp = case _ of
    ExternApp _ -> true
    _ -> false

-- | True for a tiny pure partial-application alias `f = g a1 ... ak` whose
-- | head is a top-level `Var` and whose arguments are all syntactically trivial
-- | values (e.g. CSE'd dictionary applications like `gDecodeJsonCons $ddict`).
-- | Inlining `f` when applied to additional arguments re-exposes the full
-- | saturated call `(g a1 ... ak b1 ...)` with zero work duplication.
isTinyTrivialPartialApp :: NeutralExpr -> Boolean
isTinyTrivialPartialApp = go
  where
  go (NeutralExpr syn) = case syn of
    Typed _ inner -> go inner
    Syn.TypeApp inner _ -> go inner
    App fn appArgs -> isVarHead fn && NonEmptyArray.all isTrivialArg appArgs
    _ -> false
  isVarHead (NeutralExpr syn) = case syn of
    Typed _ inner -> isVarHead inner
    Syn.TypeApp inner _ -> isVarHead inner
    Var _ -> true
    _ -> false
  isTrivialArg (NeutralExpr syn) = case syn of
    Typed _ inner -> isTrivialArg inner
    Syn.TypeApp inner _ -> isTrivialArg inner
    Var _ -> true
    Local _ _ -> true
    PrimUndefined -> true
    CtorDef _ _ _ _ -> true
    Lit (LitInt _) -> true
    Lit (LitNumber _) -> true
    Lit (LitBoolean _) -> true
    Lit (LitChar _) -> true
    Lit (LitString _) -> true
    CtorSaturated _ _ _ _ [] -> true
    _ -> false

-- | Inline small combinators applied to a known record/dictionary/constructor
-- | whose parameter is projected or forwarded as a static record dictionary.
shouldInlineExternDictArg :: Usage -> BackendSemantics -> Boolean
shouldInlineExternDictArg (Usage u) arg =
  u.total > 0 && ((u.access == u.total && isKnownStructArg arg) || isKnownRecordArg arg)
  where
  isKnownStructArg = goStruct 8
  goStruct d = unwrapSemTyped >>> case _ of
    SemTypeApp _ inner -> goStruct d inner
    SemLet ident _ _ k | d > 0 -> goStruct (d - 1) (k (NeutLocal ident (Level (-1))))
    NeutLit (LitRecord _) -> true
    NeutData _ _ _ _ _ -> true
    SemRef _ refSpine sem | Array.all (not <<< isNotTypeApp) refSpine ->
      case unwrapSemTyped (force sem) of
        NeutLit (LitRecord _) -> true
        NeutData _ _ _ _ _ -> true
        _ -> false
    _ -> false

  isKnownRecordArg = goRec 8
  goRec d = unwrapSemTyped >>> case _ of
    SemTypeApp _ inner -> goRec d inner
    SemLet ident _ _ k | d > 0 -> goRec (d - 1) (k (NeutLocal ident (Level (-1))))
    NeutLit (LitRecord _) -> true
    SemRef _ refSpine sem | Array.all (not <<< isNotTypeApp) refSpine ->
      case unwrapSemTyped (force sem) of
        NeutLit (LitRecord _) -> true
        _ -> false
    _ -> false

-- | Vérifie si la sémantique d'une expression implique des effets de bord.
isEffectSemantics :: BackendSemantics -> Boolean
isEffectSemantics = case _ of
  SemTyped _ a ->
    isEffectSemantics a
  SemForAll vars _ run ->
    isEffectSemantics (run (eraseTypeVars vars))
  SemMkEffectFn _ ->
    true
  SemEffectBind _ _ _ ->
    true
  SemEffectPure _ ->
    true
  SemEffectDefer _ ->
    true
  _ ->
    false

-- | Vérifie si une expression est l'application partielle d'un opérateur associatif.
isPartialAssocOp :: BackendSemantics -> Boolean
isPartialAssocOp = case _ of
  SemTyped _ a ->
    isPartialAssocOp a
  SemForAll vars _ run ->
    isPartialAssocOp (run (eraseTypeVars vars))
  SemAssocOp _ _ ->
    true
  _ ->
    false

-- | Décide s'il faut inliner l'accès externe à un enregistrement.
shouldInlineExternAccessor :: Qualified Ident -> BackendAnalysis -> NeutralExpr -> BackendAccessor -> Boolean
shouldInlineExternAccessor _ (BackendAnalysis s) _ _ =
  (s.complexity <= Deref && s.size < 16)
    || (s.complexity <= KnownSize && s.size < 8 && Map.isEmpty s.usages)

unwrapNeutralTyped :: NeutralExpr -> NeutralExpr
unwrapNeutralTyped = case _ of
  NeutralExpr (Typed _ inner) -> unwrapNeutralTyped inner
  other -> other

-- | Décide s'il faut inliner un littéral externe (souvent toujours vrai).
shouldInlineExternLiteral :: Literal NeutralExpr -> Boolean
shouldInlineExternLiteral = case _ of
  LitInt _ -> true
  LitNumber _ -> true
  LitString s -> String.length s <= 32
  LitChar _ -> true
  LitBoolean _ -> true
  LitArray a -> Array.null a
  LitRecord r -> Array.null r

-- | Vérifie si l'expression est une abstraction (fonction).
isPureAbs :: BackendExpr -> Boolean
isPureAbs = untypedExpr >>> syntaxOf >>> case _ of
  Just (Abs _ _) -> true
  Just (UncurriedAbs _ _) -> true
  _ -> false

isEffectAbs :: BackendExpr -> Boolean
isEffectAbs = untypedExpr >>> syntaxOf >>> case _ of
  Just (UncurriedEffectAbs _ _) -> true
  Just (EffectDefer _) -> true
  _ -> false

isAbs :: BackendExpr -> Boolean
isAbs = untypedExpr >>> syntaxOf >>> case _ of
  Just (Abs _ _) -> true
  Just (UncurriedAbs _ _) -> true
  Just (UncurriedEffectAbs _ _) -> true
  Just (EffectDefer _) -> true
  _ -> false

-- | Vérifie si l'expression correspond à un effet de bord connu et inlinable.
isKnownEffect :: BackendExpr -> Boolean
isKnownEffect = untypedExpr >>> syntaxOf >>> case _ of
  Just (PrimEffect _) -> true
  Just (UncurriedEffectApp _ _) -> true
  Just (EffectBind _ _ _ _) -> true
  Just (EffectDefer _) -> true
  _ -> false

-- | Une expression syntaxique neutre (normale), qui ne peut plus être réduite ou évaluée statiquement.
newtype NeutralExpr = NeutralExpr (BackendSyntax NeutralExpr)

derive instance Newtype NeutralExpr _

derive instance Generic ExternImpl _
derive instance Generic EvalRef _
derive instance Generic InlineAccessor _
derive instance Generic InlineDirective _
derive instance Generic NeutralExpr _

-- | Le point d'entrée principal de l'optimisation pour une fonction donnée. Orchestre l'évaluation partielle, l'inlining et la réification (quote).
optimize :: Boolean -> Ctx -> Env -> Qualified Ident -> Int -> BackendExpr -> Tuple (Array BackendExpr) BackendExpr
optimize traceSteps ctx env (Qualified mn (Ident id)) initN originalExpr =
  go (if traceSteps then pure originalExpr else List.Nil) initN 0 originalExpr
  where
  go steps n prevSize expr1 = do
    let BackendAnalysis { size: curSize } = analysisOf expr1
    let Tuple rewrite expr2 = goStep n prevSize expr1
    let newSteps = if traceSteps then List.Cons expr2 steps else steps
    if rewrite then
      go newSteps (n - 1) curSize expr2
    else
      Tuple (Array.reverse (List.toUnfoldable newSteps)) expr2

  goStep :: Int -> Int -> BackendExpr -> Tuple Boolean BackendExpr
  goStep n prevSize expr1
    | n == 0 = do
        let name = foldMap ((_ <> ".") <<< unwrap) mn <> id
        unsafeCrashWith $ name <> ": Possible infinite optimization loop."
    | (BackendAnalysis { size, rewrite }) <- analysisOf expr1
    , size > 2000 && (not rewrite || size > 4000 || (prevSize > 2000 && size >= prevSize)) =
        let
          expr2 = optimizeChunk ctx env expr1
          BackendAnalysis { size: size2, rewrite: rewrite2 } = analysisOf expr2
          shouldContinue =
            size2 < size
              && (size2 <= 2000 || (size2 <= 4000 && rewrite2))
        in
          Tuple shouldContinue expr2
    | otherwise = do
        let expr2 = quote ctx (evalBackendExpr env expr1)
        let BackendAnalysis { rewrite } = analysisOf expr2
        Tuple rewrite expr2

  bindChunkParams
    :: Ctx
    -> Env
    -> Array (Tuple (Maybe Ident) Level)
    -> { c :: Ctx, e :: Env, params :: Array (Tuple (Maybe Ident) Level) }
  bindChunkParams c0 e0 = Foldable.foldl step { c: c0, e: e0, params: [] }
    where
    step acc (Tuple ident _) =
      let
        Tuple outLvl cNext = nextLevel acc.c
      in
        { c: cNext
        , e: bindLocal acc.e (One (NeutLocal ident outLvl))
        , params: Array.snoc acc.params (Tuple ident outLvl)
        }

  -- `e` maps input De Bruijn levels (`0 .. e.localsSize - 1`) to output
  -- semantics (`< c.currentLevel`), while `c.currentLevel` allocates fresh
  -- contiguous output levels even when `rebuildChunkContinuation` flattens
  -- multi-bind effects right-associatively.
  optimizeChunk :: Ctx -> Env -> BackendExpr -> BackendExpr
  optimizeChunk c e expr =
    let
      BackendAnalysis { size } = analysisOf expr
    in
      if size <= 2000 then
        quote c (evalBackendExpr e expr)
      else
        case expr of
          ExprSyntax _ (Typed ty a) ->
            build c (Typed ty (optimizeChunk c e a))
          ExprSyntax _ syntax ->
            let
              rebuild = build c
            in
              case syntax of
                App _ _ | Just reduced <- tryReduceChunkApp c e expr ->
                  reduced

                Let ident _ binding body ->
                  let
                    Tuple outLvl c' = nextLevel c
                    binding' = optimizeChunk (purely c) e binding
                    e' = bindLocal e (One (NeutLocal ident outLvl))
                    body' = optimizeChunk c' e' body
                  in
                    rebuild (Let ident outLvl binding' body')

                LetRec _ bindings body ->
                  let
                    Tuple outLvl c' = nextLevel c
                    neutBindings = (\(Tuple ident _) -> Tuple ident $ defer \_ -> NeutLocal (Just ident) outLvl) <$> bindings
                    e' = bindLocal e (Group neutBindings)
                    bindings' = map (\(Tuple ident b) -> Tuple ident (optimizeChunk (purely c') e' b)) bindings
                    body' = optimizeChunk c' e' body
                  in
                    rebuild (LetRec outLvl bindings' body')

                EffectBind ident _ binding body ->
                  let
                    cEff = effectfully c
                    Tuple outLvl c' = nextLevel cEff
                    binding' = optimizeChunk cEff e binding
                    e' = bindLocal e (One (NeutLocal ident outLvl))
                    body' = optimizeChunk c' e' body
                  in
                    rebuild (EffectBind ident outLvl binding' body')

                Abs idents body ->
                  let
                    res = bindChunkParams c e (NonEmptyArray.toArray idents)
                    outIdents = fromMaybe idents (NonEmptyArray.fromArray res.params)
                    body' = optimizeChunk (purely res.c) res.e body
                  in
                    rebuild (Abs outIdents body')

                UncurriedAbs idents body ->
                  let
                    res = bindChunkParams c e idents
                    body' = optimizeChunk (purely res.c) res.e body
                  in
                    rebuild (UncurriedAbs res.params body')

                UncurriedEffectAbs idents body ->
                  let
                    res = bindChunkParams c e idents
                    body' = optimizeChunk (purely res.c) res.e body
                  in
                    rebuild (UncurriedEffectAbs res.params body')

                Branch branches def ->
                  let
                    branches' = map (\(Pair cond b) -> Pair (optimizeChunk (purely c) e cond) (optimizeChunk c e b)) branches
                    def' = optimizeChunk c e def
                  in
                    rebuild (Branch branches' def')

                EffectDefer b ->
                  rebuild (EffectDefer (optimizeChunk (effectfully c) e b))

                EffectPure b ->
                  rebuild (EffectPure (optimizeChunk (purely c) e b))

                _ -> rebuild (mapSyntaxDirect (optimizeChunk c e) syntax)

          ExprRewrite _ _ ->
            quote c (evalBackendExpr e expr)

  -- Top-down O(1) head reduction for large (> 2000 node) linear-continuation
  -- applications (e.g. `Control.Bind.bind`, `Control.Bind.discard`, `bind_`,
  -- `bindE`, `unsafePartial`) inside `optimizeChunk`. Evaluates only the small
  -- head and prefix arguments with a zero-cost probe lambda, never walking the
  -- large continuation body until after reducing the outer bind into
  -- `EffectBind` / `Let`, keeping total work strictly O(N).
  tryReduceChunkApp :: Ctx -> Env -> BackendExpr -> Maybe BackendExpr
  tryReduceChunkApp c e expr = do
    let peeled = peelChunkApp expr
    lastItem <- Array.last peeled.items
    lastArg <- case lastItem of
      Left _ -> Nothing
      Right arg -> Just arg
    Tuple params absBody <- case untypedExpr lastArg of
      ExprSyntax _ (Abs ps b) -> Just (Tuple ps b)
      _ -> Nothing
    let
      Tuple ident lvl = NonEmptyArray.head params
      prefixItems = Array.dropEnd 1 peeled.items
      prefixSize =
        (unwrap (analysisOf peeled.head)).size
          + Foldable.foldl
              ( \acc item -> case item of
                  Left _ -> acc
                  Right a -> acc + (unwrap (analysisOf a)).size
              )
              0
              prefixItems
    if unwrap lvl /= (unwrap e).localsSize || prefixSize > 2000 then
      Nothing
    else
      let
        contBody = case NonEmptyArray.fromArray (NonEmptyArray.tail params) of
          Nothing -> absBody
          Just restParams -> build (purely c) (Abs restParams absBody)
        markerLevel = Level (-1)
        probeLam = SemLam ident 0 (\v -> NeutApp (NeutLocal Nothing markerLevel) [ v ])
        res = evalChunkSpine e peeled.head prefixItems probeLam
      in
        rebuildChunkContinuation markerLevel c e ident contBody res

  peelChunkApp :: BackendExpr -> { head :: BackendExpr, items :: Array (Either ExprType BackendExpr) }
  peelChunkApp = peel []
    where
    peel acc = case _ of
      ExprSyntax _ (Typed _ inner) -> peel acc inner
      ExprSyntax _ (Syn.TypeApp inner ty) -> peel (Array.cons (Left ty) acc) inner
      ExprSyntax _ (App hd tl) ->
        let args = map Right (NonEmptyArray.toArray tl)
        in peel (args <> acc) hd
      other -> { head: other, items: acc }

  evalChunkSpine :: Env -> BackendExpr -> Array (Either ExprType BackendExpr) -> BackendSemantics -> BackendSemantics
  evalChunkSpine e@(Env envRec) hd prefixItems lastSem =
    applyBatches (evalBackendExpr e hd) [] 0
    where
    n = Array.length prefixItems
    flush cur batch =
      if Array.null batch then cur
      else evalApp e cur batch
    applyBatches cur batch i
      | i >= n =
          evalApp e cur (Array.snoc batch lastSem)
      | otherwise = case Array.index prefixItems i of
          Nothing -> evalApp e cur (Array.snoc batch lastSem)
          Just (Left ty) ->
            let
              cur' = flush cur batch
              ty' = if Map.isEmpty envRec.typeSubst then ty else TypeSubstitution.substituteWith envRec.typeInfoMemo envRec.typeSubst ty
            in
              applyBatches (evalTypeApp e cur' ty') [] (i + 1)
          Just (Right argExpr) ->
            applyBatches cur (Array.snoc batch (evalBackendExpr e argExpr)) (i + 1)

  matchProbeCall :: Level -> BackendSemantics -> Maybe BackendSemantics
  matchProbeCall markerLevel sem = case unwrapSemTyped sem of
    NeutApp fn [ arg ]
      | NeutLocal _ l1 <- unwrapSemTyped fn
      , l1 == markerLevel -> Just arg
    _ -> Nothing

  matchProbeIdentity :: Level -> Level -> BackendSemantics -> Boolean
  matchProbeIdentity markerLevel targetLvl sem = case matchProbeCall markerLevel sem of
    Just arg | NeutLocal _ l2 <- unwrapSemTyped arg -> l2 == targetLvl
    _ -> false

  isPureEffectCtor :: BackendSemantics -> Boolean
  isPureEffectCtor = unwrapSemTyped >>> case _ of
    SemTypeApp _ inner -> isPureEffectCtor inner
    NeutPrimEffect _ -> true
    NeutUncurriedEffectApp _ _ -> true
    NeutVar _ -> true
    NeutLocal _ _ -> true
    SemRef _ sp _ | Array.all (not <<< isNotTypeApp) sp -> true
    SemEffectPure _ -> true
    SemEffectDefer _ -> true
    SemEffectBind _ _ _ -> true
    _ -> false

  -- Rebuilds linear continuation shapes while maintaining contiguous output
  -- De Bruijn levels (`c.currentLevel`), right-associating any nested
  -- `SemEffectBind` (e.g. `STRef.modify`), and rejecting any quoted expression
  -- that leaks a negative probe level (`markerLevel`, `probeEffLvl`,
  -- `probeArgLvl`).
  rebuildChunkContinuation :: Level -> Ctx -> Env -> Maybe Ident -> BackendExpr -> BackendSemantics -> Maybe BackendExpr
  rebuildChunkContinuation markerLevel = walk 16
    where
    probeEffLvl = Level (-2)
    probeArgLvl = Level (-3)

    noLeakedProbe :: BackendExpr -> Boolean
    noLeakedProbe expr =
      not (mentionsLevel markerLevel expr)
        && not (mentionsLevel probeEffLvl expr)
        && not (mentionsLevel probeArgLvl expr)

    isEffectContainer :: BackendSemantics -> Boolean
    isEffectContainer = unwrapSemTyped >>> case _ of
      SemTypeApp _ inner -> isEffectContainer inner
      SemEffectDefer _ -> true
      SemEffectBind _ _ _ -> true
      SemEffectPure _ -> true
      SemLet _ _ _ _ -> true
      _ -> false

    isNestedEffectBind :: BackendExpr -> Boolean
    isNestedEffectBind = unwrapBackendExpr >>> case _ of
      ExprSyntax _ (EffectBind _ _ _ _) -> true
      ExprSyntax _ (EffectDefer inner) -> isNestedEffectBind inner
      _ -> false

    flattenEffectBind
      :: Int
      -> Ctx
      -> Env
      -> Maybe Ident
      -> BackendExpr
      -> BackendSemantics
      -> Maybe BackendExpr
    flattenEffectBind maxDepth c0 e finalIdent contBody rootAct =
      goAct maxDepth c0 rootAct finalIdent \cFinal outLvl ->
        Just $ optimizeChunk cFinal (bindLocal e (One (NeutLocal finalIdent outLvl))) contBody
      where
      isEffectCtx (Ctx rec) = rec.effect

      goAct :: Int -> Ctx -> BackendSemantics -> Maybe Ident -> (Ctx -> Level -> Maybe BackendExpr) -> Maybe BackendExpr
      goAct depth cCur sem bindIdent kCont
        | depth <= 0 = Nothing
        | otherwise = case sem of
            SemTyped _ inner | isEffectContainer inner ->
              goAct (depth - 1) cCur inner bindIdent kCont
            SemTypeApp _ inner | isEffectContainer inner ->
              goAct (depth - 1) cCur inner bindIdent kCont
            SemEffectDefer inner ->
              map (\b -> build cCur (EffectDefer b)) (goAct (depth - 1) (effectfully cCur) inner bindIdent kCont)
            SemEffectBind innerIdent innerAct kInner ->
              goAct (depth - 1) cCur innerAct innerIdent \cMid innerLvl ->
                goAct (depth - 1) cMid (kInner (NeutLocal innerIdent innerLvl)) bindIdent kCont
            SemLet innerIdent _ innerVal kInner ->
              let
                innerVal' = quote (purely cCur) innerVal
              in
                if not (noLeakedProbe innerVal') || isNestedEffectBind innerVal' then
                  Nothing
                else
                  let
                    cEff = effectfully cCur
                    Tuple innerLvl cMid = nextLevel cEff
                    wrapLet b =
                      if isEffectCtx cCur then
                        build cCur (Let innerIdent innerLvl innerVal' b)
                      else
                        build cCur (EffectDefer (build cEff (Let innerIdent innerLvl innerVal' b)))
                  in
                    map wrapLet (goAct (depth - 1) cMid (kInner (NeutLocal innerIdent innerLvl)) bindIdent kCont)
            SemEffectPure val ->
              let
                val' = quote (purely cCur) val
              in
                if not (noLeakedProbe val') then
                  Nothing
                else
                  let
                    cEff = effectfully cCur
                    Tuple outLvl cNext = nextLevel cEff
                    wrapPure b =
                      if isEffectCtx cCur then
                        build cCur (Let bindIdent outLvl val' b)
                      else
                        build cCur (EffectDefer (build cEff (Let bindIdent outLvl val' b)))
                  in
                    map wrapPure (kCont cNext outLvl)
            _ ->
              let
                cEff = effectfully cCur
                act' = quote cEff sem
              in
                if not (noLeakedProbe act') || isNestedEffectBind act' then
                  Nothing
                else
                  let
                    Tuple outLvl cNext = nextLevel cEff
                  in
                    map (\b -> build cCur (EffectBind bindIdent outLvl act' b)) (kCont cNext outLvl)

    walk depth c e ident body = case _ of
      SemTyped ty inner ->
        map (\b -> build c (Typed ty b)) (walk depth c e ident body inner)
      SemEffectDefer inner ->
        map (\b -> build c (EffectDefer b)) (walk depth (effectfully c) e ident body inner)
      SemEffectBind ebIdent ebAct k
        | matchProbeIdentity markerLevel probeArgLvl (k (NeutLocal ebIdent probeArgLvl)) ->
            flattenEffectBind 32 c e ebIdent body ebAct
      SemLet letIdent _ letVal kLet
        | matchProbeIdentity markerLevel probeArgLvl (kLet (NeutLocal letIdent probeArgLvl)) ->
            let
              letVal' = quote (purely c) letVal
            in
              if not (noLeakedProbe letVal') then
                Nothing
              else
                let
                  Tuple outLvl c' = nextLevel c
                  body' = optimizeChunk c' (bindLocal e (One (NeutLocal letIdent outLvl))) body
                in
                  Just $ build c (Let letIdent outLvl letVal' body')
        | isPureEffectCtor letVal
        , SemEffectBind ebIdent ebAct kBind <- unwrapSemTyped (kLet (NeutLocal letIdent probeEffLvl))
        , NeutLocal _ refLvl <- unwrapSemTyped ebAct
        , refLvl == probeEffLvl
        , matchProbeIdentity markerLevel probeArgLvl (kBind (NeutLocal ebIdent probeArgLvl)) ->
            flattenEffectBind 32 c e ebIdent body letVal
        | depth > 0 ->
            let
              letVal' = quote (purely c) letVal
            in
              if not (noLeakedProbe letVal') || isNestedEffectBind letVal' then
                Nothing
              else
                let
                  Tuple letLvl c' = nextLevel c
                in
                  map (\b -> build c (Let letIdent letLvl letVal' b))
                    (walk (depth - 1) c' e ident body (kLet (NeutLocal letIdent letLvl)))
      sem
        | Just passedVal <- matchProbeCall markerLevel sem ->
            let
              val' = quote (purely c) passedVal
            in
              if not (noLeakedProbe val') then
                Nothing
              else
                let
                  Tuple outLvl c' = nextLevel c
                  body' = optimizeChunk c' (bindLocal e (One (NeutLocal ident outLvl))) body
                in
                  Just $ build c (Let ident outLvl val' body')
      _ ->
        Nothing

-- | Final post-inlining cleanup on emitted `NeutralExpr` bindings (never applied
-- | to `ExternImpl` bodies stored for inlining, so inlined combinators like `alt`
-- | preserve `us.total == us.access + us.case` for `shouldDistributeBranches` at
-- | call sites). Inside a `Branch` arm guarded by `OpIsTag qual (Local id lvl)`,
-- | eliminates redundant same-type identity constructor reconstructions
-- | `CtorSaturated qual [GetCtorField qual lvl 0..k-1]` in favor of `Local id lvl`.
elimIdentityCtorsNeutral :: NeutralExpr -> NeutralExpr
elimIdentityCtorsNeutral = go Map.empty Map.empty Nothing
  where
  outerTyOf :: NeutralExpr -> Maybe ExprType
  outerTyOf = case _ of
    NeutralExpr (Typed ty _) -> Just ty
    _ -> Nothing

  unwrapNeutral :: NeutralExpr -> NeutralExpr
  unwrapNeutral = case _ of
    NeutralExpr (Typed _ inner) -> unwrapNeutral inner
    NeutralExpr (Syn.TypeApp inner _) -> unwrapNeutral inner
    other -> other

  extractFuncParamTys :: Maybe ExprType -> Array ExprType
  extractFuncParamTys = case _ of
    Just (ForAll _ inner) -> extractFuncParamTys (Just inner)
    Just (ConstrainedType _ inner) -> extractFuncParamTys (Just inner)
    Just (Func ps _) -> ps
    _ -> []

  bindParamTys :: Array (Tuple (Maybe Ident) Level) -> Maybe ExprType -> Map Level ExprType -> Map Level ExprType
  bindParamTys params mbTy m =
    foldl
      (\acc (Tuple (Tuple _ lvl) ty) -> Map.insert lvl ty acc)
      m
      (Array.zip params (extractFuncParamTys mbTy))

  collectKnownTags :: NeutralExpr -> Map Level (Tuple (Qualified Ident) (Maybe Ident)) -> Map Level (Tuple (Qualified Ident) (Maybe Ident))
  collectKnownTags cond acc = case unwrapNeutral cond of
    NeutralExpr (PrimOp (Op1 (OpIsTag qual) scrut)) ->
      case unwrapNeutral scrut of
        NeutralExpr (Local id lvl) -> Map.insert lvl (Tuple qual id) acc
        _ -> acc
    NeutralExpr (PrimOp (Op2 OpBooleanAnd lhs rhs)) ->
      collectKnownTags rhs (collectKnownTags lhs acc)
    _ -> acc

  matchIdentityCtor
    :: Map Level (Tuple (Qualified Ident) (Maybe Ident))
    -> Map Level ExprType
    -> Maybe ExprType
    -> Qualified Ident
    -> Array (Tuple String NeutralExpr)
    -> Maybe (Tuple (Maybe Ident) Level)
  matchIdentityCtor knownTag localTys expectedTy qual fields
    | Array.null fields = Nothing
    | otherwise = checkFields 0 Nothing
        where
        n = Array.length fields
        checkFields i mbLvl
          | i >= n = case mbLvl of
              Nothing -> Nothing
              Just lvl -> case Map.lookup lvl knownTag of
                Just (Tuple knownQual id) | eqQualifiedIdent knownQual qual ->
                  case Map.lookup lvl localTys, expectedTy of
                    Nothing, Nothing -> Just (Tuple id lvl)
                    Just t1, Just t2 | t1 == t2 -> Just (Tuple id lvl)
                    _, _ -> Nothing
                _ -> Nothing
          | otherwise = case Array.index fields i of
              Just (Tuple _ fExpr) -> case unwrapNeutral fExpr of
                NeutralExpr (Accessor base (GetCtorField qf _ _ _ _ idx))
                  | idx == i
                  , eqQualifiedIdent qf qual
                  , NeutralExpr (Local _ lvl) <- unwrapNeutral base ->
                      case mbLvl of
                        Nothing -> checkFields (i + 1) (Just lvl)
                        Just prev | prev == lvl -> checkFields (i + 1) mbLvl
                        _ -> Nothing
                _ -> Nothing
              Nothing -> Nothing

  go
    :: Map Level (Tuple (Qualified Ident) (Maybe Ident))
    -> Map Level ExprType
    -> Maybe ExprType
    -> NeutralExpr
    -> NeutralExpr
  go knownTag localTys expectedTy expr@(NeutralExpr syn) = case syn of
    Typed ty inner ->
      NeutralExpr (Typed ty (go knownTag localTys (Just ty) inner))
    Syn.TypeApp inner ty ->
      NeutralExpr (Syn.TypeApp (go knownTag localTys Nothing inner) ty)
    CtorSaturated qual ct ty tag fields ->
      case matchIdentityCtor knownTag localTys expectedTy qual fields of
        Just (Tuple id lvl) ->
          NeutralExpr (Local id lvl)
        Nothing ->
          NeutralExpr (CtorSaturated qual ct ty tag (map (\(Tuple k v) -> Tuple k (go knownTag localTys Nothing v)) fields))
    Let ident lvl binding body ->
      let
        binding' = go knownTag localTys Nothing binding
        localTys' = case outerTyOf binding of
          Just ty -> Map.insert lvl ty localTys
          Nothing -> localTys
        body' = go knownTag localTys' expectedTy body
      in
        NeutralExpr (Let ident lvl binding' body')
    LetRec lvl bs body ->
      let
        bs' = map (\(Tuple k v) -> Tuple k (go knownTag localTys Nothing v)) bs
        body' = go knownTag localTys expectedTy body
      in
        NeutralExpr (LetRec lvl bs' body')
    Abs params body ->
      let
        localTys' = bindParamTys (NonEmptyArray.toArray params) expectedTy localTys
      in
        NeutralExpr (Abs params (go knownTag localTys' Nothing body))
    UncurriedAbs params body ->
      let
        localTys' = bindParamTys params expectedTy localTys
      in
        NeutralExpr (UncurriedAbs params (go knownTag localTys' Nothing body))
    UncurriedEffectAbs params body ->
      let
        localTys' = bindParamTys params expectedTy localTys
      in
        NeutralExpr (UncurriedEffectAbs params (go knownTag localTys' Nothing body))
    EffectBind ident lvl binding body ->
      NeutralExpr (EffectBind ident lvl (go knownTag localTys Nothing binding) (go knownTag localTys Nothing body))
    EffectPure inner ->
      NeutralExpr (EffectPure (go knownTag localTys Nothing inner))
    EffectDefer inner ->
      NeutralExpr (EffectDefer (go knownTag localTys Nothing inner))
    Branch pairs def ->
      let
        pairs' = map
          ( \(Pair c b) ->
              let
                c' = go knownTag localTys Nothing c
                knownTag' = collectKnownTags c' knownTag
                b' = go knownTag' localTys expectedTy b
              in
                Pair c' b'
          )
          pairs
        def' = go knownTag localTys expectedTy def
      in
        NeutralExpr (Branch pairs' def')
    App fn args ->
      NeutralExpr (App (go knownTag localTys Nothing fn) (map (go knownTag localTys Nothing) args))
    UncurriedApp fn args ->
      NeutralExpr (UncurriedApp (go knownTag localTys Nothing fn) (map (go knownTag localTys Nothing) args))
    UncurriedEffectApp fn args ->
      NeutralExpr (UncurriedEffectApp (go knownTag localTys Nothing fn) (map (go knownTag localTys Nothing) args))
    Accessor inner acc ->
      NeutralExpr (Accessor (go knownTag localTys Nothing inner) acc)
    Update inner ps ->
      NeutralExpr (Update (go knownTag localTys Nothing inner) (map (\(Prop k v) -> Prop k (go knownTag localTys Nothing v)) ps))
    PrimOp op ->
      NeutralExpr (PrimOp (mapPrimOpDirect (go knownTag localTys Nothing) op))
    PrimEffect eff ->
      NeutralExpr (PrimEffect (mapPrimEffectDirect (go knownTag localTys Nothing) eff))
    Lit lit ->
      NeutralExpr (Lit (mapLitDirect (go knownTag localTys Nothing) lit))
    _ ->
      expr

-- | Gèle (freeze) une expression optimisée pour la transformer en sémantique neutre, prête à être utilisée ou inlinée par d'autres modules.
freeze :: BackendExpr -> Tuple BackendAnalysis NeutralExpr
freeze init =
  let
    neut = foldBackendExpr NeutralExpr (\_ neutExpr -> neutExpr) init
    analysis = case analysisOf init of
      a@(BackendAnalysis s)
        | not s.rewrite -> a
        | otherwise ->
            let
              extraDeps = pendingRewriteDeps init
            in
              if Set.isEmpty extraDeps then a
              else BackendAnalysis s { deps = Set.union s.deps extraDeps }
  in
    Tuple analysis neut

-- | Collect dependencies that `foldBackendExpr` materializes back into syntax
-- | when pending `ExprRewrite` nodes remain unfired at `freeze` time (for
-- | example after `optimizeChunk` stops on a `size > 2000` binding). In
-- | particular, `rewriteInline` omits a dead `Let` binding's `deps` expecting a
-- | subsequent pass to drop the binding, whereas `freeze` emits the `Let`.
pendingRewriteDeps :: BackendExpr -> Set (Qualified Ident)
pendingRewriteDeps = go
  where
  go = case _ of
    ExprSyntax (BackendAnalysis s) syn
      | not s.rewrite -> Set.empty
      | otherwise -> Foldable.foldMap go syn
    ExprRewrite _ rw -> case rw of
      RewriteInline _ _ binding body ->
        Set.union (unwrap (analysisOf binding)).deps (Set.union (go binding) (go body))
      RewriteUncurry _ _ _ binding body ->
        Set.union (unwrap (analysisOf binding)).deps (Set.union (go binding) (go body))
      RewriteStop qual ->
        Set.singleton qual
      RewriteUnpackOp _ _ op body ->
        Set.union (goUnpack op) (go body)
      RewriteDistBranchesLet _ _ branches def body ->
        Set.union
          (Foldable.foldMap (\(Pair c b) -> Set.union (go c) (go b)) branches)
          (Set.union (go def) (go body))
      RewriteDistBranchesLetBinding _ _ branches def _ _ _ binding2 rest ->
        Set.union
          (Foldable.foldMap (\(Pair c b) -> Set.union (go c) (go b)) branches)
          (Set.union (go def) (Set.union (go binding2) (go rest)))
      RewriteDistBranchesOp branches def op ->
        Set.union
          (Foldable.foldMap (\(Pair c b) -> Set.union (go c) (go b)) branches)
          (Set.union (go def) (goDist op))

  goUnpack = case _ of
    UnpackRecord props -> Foldable.foldMap (\(Prop _ v) -> go v) props
    UnpackUpdate hd props -> Set.union (go hd) (Foldable.foldMap (\(Prop _ v) -> go v) props)
    UnpackArray exprs -> Foldable.foldMap go exprs
    UnpackData qual _ _ _ fields -> Set.insert qual (Foldable.foldMap (go <<< snd) fields)

  goDist = case _ of
    DistApp spine -> Foldable.foldMap go spine
    DistUncurriedApp spine -> Foldable.foldMap go spine
    DistAccessor _ -> Set.empty
    DistPrimOp1 _ -> Set.empty
    DistPrimOp2L _ rhs -> go rhs
    DistPrimOp2R lhs _ -> go lhs

-- | Parcourt de manière récursive (fold) un arbre d'expressions optimisées (BackendExpr).
foldBackendExpr :: forall a. (BackendSyntax a -> a) -> (BackendRewrite BackendExpr -> a -> a) -> BackendExpr -> a
foldBackendExpr foldSyntax foldRewrite = go
  where
  go = case _ of
    ExprSyntax _ expr ->
      foldSyntax (mapSyntaxDirect go expr)
    ExprRewrite _ rewrite -> foldRewrite rewrite
      case rewrite of
        RewriteInline ident level binding body ->
          foldSyntax $ Let ident level (go binding) (go body)
        RewriteUncurry ident level args binding body ->
          foldSyntax $ Let ident level (foldSyntax (Abs args (go binding))) (go body)
        RewriteStop qual ->
          foldSyntax $ Var qual
        RewriteUnpackOp ident level op body ->
          case op of
            UnpackRecord props ->
              foldSyntax $ Let ident level (foldSyntax (Lit (LitRecord (map (\(Prop k v) -> Prop k (go v)) props)))) (go body)
            UnpackUpdate hd props ->
              foldSyntax $ Let ident level (foldSyntax (Update (go hd) (map (\(Prop k v) -> Prop k (go v)) props))) (go body)
            UnpackArray exprs ->
              foldSyntax $ Let ident level (foldSyntax (Lit (LitArray (map go exprs)))) (go body)
            UnpackData qual ct ty tag values ->
              foldSyntax $ Let ident level (foldSyntax (CtorSaturated qual ct ty tag (map (\(Tuple k v) -> Tuple k (go v)) values))) (go body)
        RewriteDistBranchesLet ident level branches def body ->
          foldSyntax $ Let ident level (foldSyntax (Branch (map (\(Pair c b) -> Pair (go c) (go b)) branches) (go def))) (go body)
        RewriteDistBranchesLetBinding ident level branches def tys ident2 level2 binding2 rest ->
          foldSyntax $ Let ident level (foldSyntax (Branch (map (\(Pair c b) -> Pair (go c) (go b)) branches) (go def)))
            (foldr (\ty acc -> foldSyntax (Typed ty acc)) (foldSyntax (Let ident2 level2 (go binding2) (go rest))) tys)
        RewriteDistBranchesOp branches def op -> do
          let branches' = foldSyntax $ Branch (map (\(Pair c b) -> Pair (go c) (go b)) branches) (go def)
          case op of
            DistApp spine ->
              foldSyntax $ App branches' (map go spine)
            DistUncurriedApp spine ->
              foldSyntax $ UncurriedApp branches' (map go spine)
            DistAccessor acc ->
              foldSyntax $ Accessor branches' acc
            DistPrimOp1 op1 ->
              foldSyntax $ PrimOp $ Op1 op1 branches'
            DistPrimOp2L op2 rhs ->
              foldSyntax $ PrimOp $ Op2 op2 branches' (go rhs)
            DistPrimOp2R lhs op2 ->
              foldSyntax $ PrimOp $ Op2 op2 (go lhs) branches'

-- | Évalue et construit une fonction décurryfiée (MkFn) dans le domaine sémantique.
evalMkFn :: Env -> Int -> BackendSemantics -> MkFn BackendSemantics
evalMkFn env n sem
  | n == 0 = MkFnApplied sem
  | otherwise =
      case unwrapSemTyped sem of
        SemLam ident _ k -> do
          MkFnNext ident (evalMkFn env (n - 1) <<< k)
        _ ->
          MkFnNext Nothing \nextArg -> do
            let env' = bindLocal env (One nextArg)
            evalMkFn env' (n - 1) (evalApp env' sem [ nextArg ])

-- | Réécrit une application décurryfiée en ajustant l'arité et les arguments selon le contexte.
mkUncurriedAppRewrite :: Env -> BackendSemantics -> Int -> BackendSemantics
mkUncurriedAppRewrite env hd = go []
  where
  go acc n
    | n == 0 = evalUncurriedApp env hd acc
    | otherwise =
        SemLam Nothing 0 \arg ->
          go (Array.snoc acc arg) (n - 1)

-- | Construit une fonction décurryfiée (MkFn) à partir d'une liste d'arguments extraits.
mkFnFromArgsBackend :: Env -> Array (Tuple (Maybe Ident) Level) -> BackendExpr -> BackendSemantics
mkFnFromArgsBackend env args body =
  SemMkFn $ foldr
    ( \(Tuple ident _) next env' ->
        MkFnNext ident (\arg -> next (bindLocal env' (One arg)))
    )
    (\env' -> MkFnApplied (evalBackendExpr env' body))
    args
    env

-- | Gestionnaire d'échec silencieux lors de l'évaluation sémantique. Renvoie l'expression non évaluée si l'optimisation échoue.
guardFail :: BackendSemantics -> (BackendSemantics -> BackendSemantics) -> BackendSemantics
guardFail sem k = case sem of
  NeutFail err -> NeutFail err
  _ -> k sem

-- | Gestionnaire d'échec sur une structure itérable lors de l'évaluation sémantique.
guardFailOver :: forall f a. Foldable f => (a -> BackendSemantics) -> f a -> (f a -> BackendSemantics) -> BackendSemantics
guardFailOver f as k =
  case Foldable.findMap (toFail <<< f) as of
    Just err -> err
    Nothing -> k as
  where
  toFail expr = case expr of
    NeutFail _ -> Just expr
    _ -> Nothing

unwrapSemTyped :: BackendSemantics -> BackendSemantics
unwrapSemTyped = case _ of
  SemTyped _ a -> unwrapSemTyped a
  SemForAll vars _ run -> unwrapSemTyped (run (eraseTypeVars vars))
  a -> a

isDeadEliminableSem :: BackendSemantics -> Boolean
isDeadEliminableSem = unwrapSemTyped >>> case _ of
  SemLam _ _ _ -> true
  SemMkFn _ -> true
  SemMkEffectFn _ -> true
  SemEffectBind _ _ _ -> true
  SemEffectPure _ -> true
  SemEffectDefer _ -> true
  _ -> false

-- | Conservative syntactic check for references to `target`, including inside
-- | pending `ExprRewrite` bindings whose usages are omitted from `s.usages`.
mentionsLevel :: Level -> BackendExpr -> Boolean
mentionsLevel target = go
  where
  go = case _ of
    ExprSyntax (BackendAnalysis s) syn
      | not s.rewrite -> Map.member target s.usages
      | otherwise -> case syn of
          Local _ lvl -> lvl == target
          Let _ lvl a b -> go a || (lvl /= target && go b)
          LetRec lvl bs b -> lvl /= target && (Foldable.any (go <<< snd) bs || go b)
          Abs args b -> not (Foldable.any (eq target <<< snd) args) && go b
          UncurriedAbs args b -> not (Foldable.any (eq target <<< snd) args) && go b
          UncurriedEffectAbs args b -> not (Foldable.any (eq target <<< snd) args) && go b
          EffectBind _ lvl a b -> go a || (lvl /= target && go b)
          _ -> syntaxAnySem go syn
    ExprRewrite _ rw -> case rw of
      RewriteInline _ lvl a b -> go a || (lvl /= target && go b)
      RewriteUncurry _ lvl args a b ->
        (not (Foldable.any (eq target <<< snd) args) && go a) || (lvl /= target && go b)
      RewriteStop _ -> false
      RewriteUnpackOp _ lvl op b -> goUnpack op || (lvl /= target && go b)
      RewriteDistBranchesLet _ lvl branches def b ->
        Foldable.any (\(Pair c br) -> go c || go br) branches || go def || (lvl /= target && go b)
      RewriteDistBranchesLetBinding _ lvl branches def _ _ lvl2 binding2 rest ->
        Foldable.any (\(Pair c br) -> go c || go br) branches || go def
          || (lvl /= target && (go binding2 || (lvl2 /= target && go rest)))
      RewriteDistBranchesOp branches def op ->
        Foldable.any (\(Pair c br) -> go c || go br) branches || go def || goDist op

  goUnpack = case _ of
    UnpackRecord props -> Foldable.any (\(Prop _ v) -> go v) props
    UnpackUpdate a props -> go a || Foldable.any (\(Prop _ v) -> go v) props
    UnpackArray arr -> Foldable.any go arr
    UnpackData _ _ _ _ fields -> Foldable.any (go <<< snd) fields

  goDist = case _ of
    DistApp spine -> Foldable.any go spine
    DistUncurriedApp spine -> Foldable.any go spine
    DistAccessor _ -> false
    DistPrimOp1 _ -> false
    DistPrimOp2L _ rhs -> go rhs
    DistPrimOp2R lhs _ -> go lhs

unwrapBackendExpr :: BackendExpr -> BackendExpr
unwrapBackendExpr expr@(ExprSyntax _ syn) = case syn of
  Typed _ inner -> unwrapBackendExpr inner
  Syn.TypeApp inner _ -> unwrapBackendExpr inner
  _ -> expr
unwrapBackendExpr expr = expr

untypedExpr :: BackendExpr -> BackendExpr
untypedExpr = case _ of
  ExprSyntax _ (Typed _ a) -> untypedExpr a
  a -> a


isNotTypeApp :: ExternSpine -> Boolean
isNotTypeApp (ExternTypeApp _) = false
isNotTypeApp (ExternDictType _) = false
isNotTypeApp _ = true

isRealTypeApp :: ExternSpine -> Boolean
isRealTypeApp (ExternTypeApp _) = true
isRealTypeApp _ = false

isNotDictType :: ExternSpine -> Boolean
isNotDictType (ExternDictType _) = false
isNotDictType _ = true

filterNotTypeApp :: Array ExternSpine -> Array ExternSpine
filterNotTypeApp spine =
  if Array.all isNotTypeApp spine then spine
  else Array.filter isNotTypeApp spine
