module PureScript.Backend.Optimizer.CoreFn.Json.Text (parseModule) where

import Prelude

import Data.Argonaut.Decode.Error (JsonDecodeError, printJsonDecodeError)
import Data.Argonaut.Parser (jsonParser)
import Data.Bifunctor (lmap)
import Data.Either (Either(..))
import Data.Function.Uncurried (Fn2, Fn3, Fn4, Fn5, Fn6, mkFn2, mkFn3, mkFn4, mkFn5, mkFn6)
import Data.Map as Map
import Data.Maybe (Maybe(..))
import Data.Tuple (Tuple(..))
import PureScript.Backend.Optimizer.CoreFn
  ( Ann(..)
  , Bind(..)
  , Binder(..)
  , Binding(..)
  , BindingUsage
  , CaseAlternative(..)
  , CaseGuard(..)
  , ClassDecl
  , Comment(..)
  , ConstructorType(..)
  , DataConstructor
  , DataDecl
  , Expr(..)
  , ExprType(..)
  , Guard(..)
  , Ident(..)
  , Import(..)
  , Literal(..)
  , Meta(..)
  , Module(..)
  , ModuleName(..)
  , Prop(..)
  , ProperName(..)
  , Qualified(..)
  , ReExport(..)
  , SourceBindingId(..)
  , SourcePos
  , SourceSpan
  , SourceUsage
  , VariableUse
  , emptySpan
  )
import PureScript.Backend.Optimizer.CoreFn.Json (decodeModule)
import PureScript.Backend.Optimizer.CoreFn.Usage (validateSourceUsageModule)

-- | Parse a complete document into an owned module, including type-table
-- | resolution and source-usage validation. Errors match parsing followed by
-- | decodeModule. Native backends construct final values through typed cursors
-- | or zero-leak PureScript constructor callbacks.
parseModule :: String -> Either String (Module Ann)
parseModule =
  parseModuleTextImpl
    parseModulePS
    validateSourceUsageModule
    printJsonDecodeError
    coreFnBuilders

parseModulePS :: String -> Either String (Module Ann)
parseModulePS input = jsonParser input >>= (lmap printJsonDecodeError <<< decodeModule)

type CoreFnBuilders =
  { nothing :: forall a. Maybe a
  , just :: forall a. a -> Maybe a
  , right :: forall e a. a -> Either e a
  , tuple :: forall a b. Fn2 a b (Tuple a b)
  , prop :: forall a. Fn2 String a (Prop a)
  , ident :: String -> Ident
  , moduleName :: String -> ModuleName
  , properName :: String -> ProperName
  , qualified :: forall a. Fn2 (Maybe ModuleName) a (Qualified a)
  , sourcePos :: Fn2 Int Int SourcePos
  , sourceSpan :: Fn3 String SourcePos SourcePos SourceSpan
  , emptySpan :: SourceSpan
  , ann :: Fn4 SourceSpan (Maybe Meta) (Maybe ExprType) (Maybe SourceUsage) Ann
  , annTypeOnly :: Maybe ExprType -> Ann
  , sourceBindingId :: Fn2 ModuleName Int SourceBindingId
  , bindingUsage :: Fn3 SourceBindingId (Maybe Int) (Maybe Boolean) BindingUsage
  , variableUse :: Fn2 SourceBindingId (Maybe Boolean) VariableUse
  , sourceUsage :: Fn2 (Maybe BindingUsage) (Maybe VariableUse) SourceUsage
  , tInt :: ExprType
  , tNumber :: ExprType
  , tString :: ExprType
  , tChar :: ExprType
  , tBoolean :: ExprType
  , tUnit :: ExprType
  , tAny :: ExprType
  , tTypeLevelString :: String -> ExprType
  , tArray :: ExprType -> ExprType
  , tTypeVar :: String -> ExprType
  , tAdt :: Fn3 String (Array String) (Array ExprType) ExprType
  , tTypeApp :: Fn2 ExprType (Array ExprType) ExprType
  , tFunc :: Fn2 (Array ExprType) ExprType ExprType
  , tRow :: Fn2 (Array (Tuple String ExprType)) (Maybe ExprType) ExprType
  , tRecord :: ExprType -> ExprType
  , tForAll :: Fn2 (Array String) ExprType ExprType
  , tTypeLam :: Fn2 (Array String) ExprType ExprType
  , tConstrainedType :: Fn2 (Array (Tuple (Array String) (Array ExprType))) ExprType ExprType
  , productType :: ConstructorType
  , sumType :: ConstructorType
  , isConstructor :: Fn2 ConstructorType (Array Ident) Meta
  , isNewtype :: Meta
  , isTypeClassConstructor :: Meta
  , isForeign :: Meta
  , isWhere :: Meta
  , isSyntheticApp :: Meta
  , lineComment :: String -> Comment
  , blockComment :: String -> Comment
  , dataConstructor :: Fn2 String (Array ExprType) DataConstructor
  , dataDecl :: Fn3 String (Array String) (Array DataConstructor) DataDecl
  , classDecl :: Fn4 String (Array String) (Array (Tuple (Array String) (Array ExprType))) (Array (Tuple String ExprType)) ClassDecl
  , imp :: Fn2 Ann ModuleName (Import Ann)
  , reExport :: Fn2 ModuleName Ident ReExport
  , nonRec :: Binding Ann -> Bind Ann
  , rec :: Array (Binding Ann) -> Bind Ann
  , binding :: Fn3 Ann Ident (Expr Ann) (Binding Ann)
  , exprVar :: Fn2 Ann (Qualified Ident) (Expr Ann)
  , exprVarLocal :: Fn2 Ann String (Expr Ann)
  , exprVarQual :: Fn3 Ann String String (Expr Ann)
  , exprVarQ :: Fn3 Ann (Maybe ModuleName) Ident (Expr Ann)
  , exprLit :: Fn2 Ann (Literal (Expr Ann)) (Expr Ann)
  , exprConstructor :: Fn4 Ann ProperName Ident (Array String) (Expr Ann)
  , exprAccessor :: Fn3 Ann (Expr Ann) String (Expr Ann)
  , exprUpdate :: Fn3 Ann (Expr Ann) (Array (Prop (Expr Ann))) (Expr Ann)
  , exprAbs :: Fn3 Ann Ident (Expr Ann) (Expr Ann)
  , exprApp :: Fn3 Ann (Expr Ann) (Expr Ann) (Expr Ann)
  , exprCase :: Fn3 Ann (Array (Expr Ann)) (Array (CaseAlternative Ann)) (Expr Ann)
  , exprLet :: Fn3 Ann (Array (Bind Ann)) (Expr Ann) (Expr Ann)
  , exprTypeApp :: Fn3 Ann (Expr Ann) ExprType (Expr Ann)
  , caseAlternative :: Fn2 (Array (Binder Ann)) (CaseGuard Ann) (CaseAlternative Ann)
  , unconditional :: Expr Ann -> CaseGuard Ann
  , guarded :: Array (Guard Ann) -> CaseGuard Ann
  , guard :: Fn2 (Expr Ann) (Expr Ann) (Guard Ann)
  , litInt :: forall a. Int -> Literal a
  , litNumber :: forall a. Number -> Literal a
  , litString :: forall a. String -> Literal a
  , litChar :: forall a. Char -> Literal a
  , litBoolean :: forall a. Boolean -> Literal a
  , litArray :: forall a. Array a -> Literal a
  , litRecord :: forall a. Array (Prop a) -> Literal a
  , binderNull :: Ann -> Binder Ann
  , binderVar :: Fn2 Ann Ident (Binder Ann)
  , binderNamed :: Fn3 Ann Ident (Binder Ann) (Binder Ann)
  , binderLit :: Fn2 Ann (Literal (Binder Ann)) (Binder Ann)
  , binderConstructor :: Fn4 Ann (Qualified ProperName) (Qualified Ident) (Array (Binder Ann)) (Binder Ann)
  , mkForeignMap :: Array (Tuple Ident (Maybe ExprType)) -> Map.Map Ident (Maybe ExprType)
  , mkModule
      :: Fn6
          ModuleName
          String
          SourceSpan
          (Array (Import Ann))
          (Array Ident)
          (Array ReExport)
          (Fn5
            (Array DataDecl)
            (Array ClassDecl)
            (Array (Bind Ann))
            (Map.Map Ident (Maybe ExprType))
            (Array Comment)
            (Module Ann))
  , isValid :: Module Ann -> Boolean
  }

coreFnBuilders :: CoreFnBuilders
coreFnBuilders =
  { nothing: Nothing
  , just: Just
  , right: Right
  , tuple: mkFn2 (\a b -> Tuple a b)
  , prop: mkFn2 (\k v -> Prop k v)
  , ident: Ident
  , moduleName: ModuleName
  , properName: ProperName
  , qualified: mkFn2 (\m i -> Qualified m i)
  , sourcePos: mkFn2 (\line column -> { line, column })
  , sourceSpan: mkFn3 (\path start end -> { path, start, end })
  , emptySpan
  , ann: mkFn4 (\span meta typ usage -> Ann { span, meta, type: typ, sourceUsage: usage })
  , annTypeOnly: \typ -> Ann { span: emptySpan, meta: Nothing, type: typ, sourceUsage: Nothing }
  , sourceBindingId: mkFn2 (\mn bid -> SourceBindingId { moduleName: mn, bindingId: bid })
  , bindingUsage: mkFn3 (\binding maxUses hasEscapingUseContext -> { binding, maxUses, hasEscapingUseContext })
  , variableUse: mkFn2 (\binding lastLocalUse -> { binding, lastLocalUse })
  , sourceUsage: mkFn2 (\bindingUsage variableUse -> { bindingUsage, variableUse })
  , tInt: Int
  , tNumber: Number
  , tString: String
  , tChar: Char
  , tBoolean: Boolean
  , tUnit: Unit
  , tAny: Any
  , tTypeLevelString: TypeLevelString
  , tArray: Array
  , tTypeVar: TypeVar
  , tAdt: mkFn3 (\n f a -> ADT n f a)
  , tTypeApp: mkFn2 (\c a -> TypeApp c a)
  , tFunc: mkFn2 (\a r -> Func a r)
  , tRow: mkFn2 (\f t -> Row f t)
  , tRecord: Record
  , tForAll: mkFn2 (\v b -> ForAll v b)
  , tTypeLam: mkFn2 (\v b -> TypeLam v b)
  , tConstrainedType: mkFn2 (\c b -> ConstrainedType c b)
  , productType: ProductType
  , sumType: SumType
  , isConstructor: mkFn2 (\ct ids -> IsConstructor ct ids)
  , isNewtype: IsNewtype
  , isTypeClassConstructor: IsTypeClassConstructor
  , isForeign: IsForeign
  , isWhere: IsWhere
  , isSyntheticApp: IsSyntheticApp
  , lineComment: LineComment
  , blockComment: BlockComment
  , dataConstructor: mkFn2 (\name fields -> { name, fields })
  , dataDecl: mkFn3 (\name vars constructors -> { name, vars, constructors })
  , classDecl: mkFn4 (\name vars superclasses methods -> { name, vars, superclasses, methods })
  , imp: mkFn2 (\a m -> Import a m)
  , reExport: mkFn2 (\m i -> ReExport m i)
  , nonRec: NonRec
  , rec: Rec
  , binding: mkFn3 (\a i e -> Binding a i e)
  , exprVar: mkFn2 (\a q -> ExprVar a q)
  , exprVarLocal: mkFn2 (\a id -> ExprVar a (Qualified Nothing (Ident id)))
  , exprVarQual: mkFn3 (\a m id -> ExprVar a (Qualified (Just (ModuleName m)) (Ident id)))
  , exprVarQ: mkFn3 (\a m i -> ExprVar a (Qualified m i))
  , exprLit: mkFn2 (\a l -> ExprLit a l)
  , exprConstructor: mkFn4 (\a t c f -> ExprConstructor a t c f)
  , exprAccessor: mkFn3 (\a e f -> ExprAccessor a e f)
  , exprUpdate: mkFn3 (\a e u -> ExprUpdate a e u)
  , exprAbs: mkFn3 (\a i e -> ExprAbs a i e)
  , exprApp: mkFn3 (\a f x -> ExprApp a f x)
  , exprCase: mkFn3 (\a cs alts -> ExprCase a cs alts)
  , exprLet: mkFn3 (\a bs e -> ExprLet a bs e)
  , exprTypeApp: mkFn3 (\a e t -> ExprTypeApp a e t)
  , caseAlternative: mkFn2 (\bs cg -> CaseAlternative bs cg)
  , unconditional: Unconditional
  , guarded: Guarded
  , guard: mkFn2 (\g e -> Guard g e)
  , litInt: LitInt
  , litNumber: LitNumber
  , litString: LitString
  , litChar: LitChar
  , litBoolean: LitBoolean
  , litArray: LitArray
  , litRecord: LitRecord
  , binderNull: BinderNull
  , binderVar: mkFn2 (\a i -> BinderVar a i)
  , binderNamed: mkFn3 (\a i b -> BinderNamed a i b)
  , binderLit: mkFn2 (\a l -> BinderLit a l)
  , binderConstructor: mkFn4 (\a t c bs -> BinderConstructor a t c bs)
  , mkForeignMap: Map.fromFoldable
  , mkModule: mkFn6 \name path span imports exports reExports ->
      mkFn5 \dataDecls classDecls decls foreignMap comments ->
        Module { name, path, span, imports, exports, reExports, dataDecls, classDecls, decls, foreign: foreignMap, comments }
  , isValid: \mod -> case validateSourceUsageModule mod of
      Right _ -> true
      Left _ -> false
  }

foreign import parseModuleTextImpl
  :: (String -> Either String (Module Ann))
  -> (Module Ann -> Either JsonDecodeError Unit)
  -> (JsonDecodeError -> String)
  -> CoreFnBuilders
  -> String
  -> Either String (Module Ann)
