module PureScript.Backend.Optimizer.CoreFn.Json.Text (parseModule) where

import Prelude

import Data.Argonaut.Decode.Error (JsonDecodeError, printJsonDecodeError)
import Data.Argonaut.Parser (jsonParser)
import Data.Bifunctor (lmap)
import Data.Either (Either(..))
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
  , tuple :: forall a b. a -> b -> Tuple a b
  , prop :: forall a. String -> a -> Prop a
  , ident :: String -> Ident
  , moduleName :: String -> ModuleName
  , properName :: String -> ProperName
  , qualified :: forall a. Maybe ModuleName -> a -> Qualified a
  , sourcePos :: Int -> Int -> SourcePos
  , sourceSpan :: String -> SourcePos -> SourcePos -> SourceSpan
  , emptySpan :: SourceSpan
  , ann :: SourceSpan -> Maybe Meta -> Maybe ExprType -> Maybe SourceUsage -> Ann
  , annTypeOnly :: Maybe ExprType -> Ann
  , sourceBindingId :: ModuleName -> Int -> SourceBindingId
  , bindingUsage :: SourceBindingId -> Maybe Int -> Maybe Boolean -> BindingUsage
  , variableUse :: SourceBindingId -> Maybe Boolean -> VariableUse
  , sourceUsage :: Maybe BindingUsage -> Maybe VariableUse -> SourceUsage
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
  , tAdt :: String -> Array String -> Array ExprType -> ExprType
  , tTypeApp :: ExprType -> Array ExprType -> ExprType
  , tFunc :: Array ExprType -> ExprType -> ExprType
  , tRow :: Array (Tuple String ExprType) -> Maybe ExprType -> ExprType
  , tRecord :: ExprType -> ExprType
  , tForAll :: Array String -> ExprType -> ExprType
  , tTypeLam :: Array String -> ExprType -> ExprType
  , tConstrainedType :: Array (Tuple (Array String) (Array ExprType)) -> ExprType -> ExprType
  , productType :: ConstructorType
  , sumType :: ConstructorType
  , isConstructor :: ConstructorType -> Array Ident -> Meta
  , isNewtype :: Meta
  , isTypeClassConstructor :: Meta
  , isForeign :: Meta
  , isWhere :: Meta
  , isSyntheticApp :: Meta
  , lineComment :: String -> Comment
  , blockComment :: String -> Comment
  , dataConstructor :: String -> Array ExprType -> DataConstructor
  , dataDecl :: String -> Array String -> Array DataConstructor -> DataDecl
  , classDecl :: String -> Array String -> Array (Tuple (Array String) (Array ExprType)) -> Array (Tuple String ExprType) -> ClassDecl
  , imp :: Ann -> ModuleName -> Import Ann
  , reExport :: ModuleName -> Ident -> ReExport
  , nonRec :: Binding Ann -> Bind Ann
  , rec :: Array (Binding Ann) -> Bind Ann
  , binding :: Ann -> Ident -> Expr Ann -> Binding Ann
  , exprVar :: Ann -> Qualified Ident -> Expr Ann
  , exprVarLocal :: Ann -> String -> Expr Ann
  , exprVarQual :: Ann -> String -> String -> Expr Ann
  , exprLit :: Ann -> Literal (Expr Ann) -> Expr Ann
  , exprConstructor :: Ann -> ProperName -> Ident -> Array String -> Expr Ann
  , exprAccessor :: Ann -> Expr Ann -> String -> Expr Ann
  , exprUpdate :: Ann -> Expr Ann -> Array (Prop (Expr Ann)) -> Expr Ann
  , exprAbs :: Ann -> Ident -> Expr Ann -> Expr Ann
  , exprApp :: Ann -> Expr Ann -> Expr Ann -> Expr Ann
  , exprCase :: Ann -> Array (Expr Ann) -> Array (CaseAlternative Ann) -> Expr Ann
  , exprLet :: Ann -> Array (Bind Ann) -> Expr Ann -> Expr Ann
  , exprTypeApp :: Ann -> Expr Ann -> ExprType -> Expr Ann
  , caseAlternative :: Array (Binder Ann) -> CaseGuard Ann -> CaseAlternative Ann
  , unconditional :: Expr Ann -> CaseGuard Ann
  , guarded :: Array (Guard Ann) -> CaseGuard Ann
  , guard :: Expr Ann -> Expr Ann -> Guard Ann
  , litInt :: forall a. Int -> Literal a
  , litNumber :: forall a. Number -> Literal a
  , litString :: forall a. String -> Literal a
  , litChar :: forall a. Char -> Literal a
  , litBoolean :: forall a. Boolean -> Literal a
  , litArray :: forall a. Array a -> Literal a
  , litRecord :: forall a. Array (Prop a) -> Literal a
  , binderNull :: Ann -> Binder Ann
  , binderVar :: Ann -> Ident -> Binder Ann
  , binderNamed :: Ann -> Ident -> Binder Ann -> Binder Ann
  , binderLit :: Ann -> Literal (Binder Ann) -> Binder Ann
  , binderConstructor :: Ann -> Qualified ProperName -> Qualified Ident -> Array (Binder Ann) -> Binder Ann
  , mkForeignMap :: Array (Tuple Ident (Maybe ExprType)) -> Map.Map Ident (Maybe ExprType)
  , mkModule
      :: ModuleName
      -> String
      -> SourceSpan
      -> Array (Import Ann)
      -> Array Ident
      -> Array ReExport
      -> Array DataDecl
      -> Array ClassDecl
      -> Array (Bind Ann)
      -> Map.Map Ident (Maybe ExprType)
      -> Array Comment
      -> Module Ann
  , isValid :: Module Ann -> Boolean
  }

coreFnBuilders :: CoreFnBuilders
coreFnBuilders =
  { nothing: Nothing
  , just: Just
  , right: Right
  , tuple: Tuple
  , prop: Prop
  , ident: Ident
  , moduleName: ModuleName
  , properName: ProperName
  , qualified: Qualified
  , sourcePos: \line column -> { line, column }
  , sourceSpan: \path start end -> { path, start, end }
  , emptySpan
  , ann: \span meta typ usage -> Ann { span, meta, type: typ, sourceUsage: usage }
  , annTypeOnly: \typ -> Ann { span: emptySpan, meta: Nothing, type: typ, sourceUsage: Nothing }
  , sourceBindingId: \mn bid -> SourceBindingId { moduleName: mn, bindingId: bid }
  , bindingUsage: \binding maxUses hasEscapingUseContext -> { binding, maxUses, hasEscapingUseContext }
  , variableUse: \binding lastLocalUse -> { binding, lastLocalUse }
  , sourceUsage: \bindingUsage variableUse -> { bindingUsage, variableUse }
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
  , tAdt: ADT
  , tTypeApp: TypeApp
  , tFunc: Func
  , tRow: Row
  , tRecord: Record
  , tForAll: ForAll
  , tTypeLam: TypeLam
  , tConstrainedType: ConstrainedType
  , productType: ProductType
  , sumType: SumType
  , isConstructor: IsConstructor
  , isNewtype: IsNewtype
  , isTypeClassConstructor: IsTypeClassConstructor
  , isForeign: IsForeign
  , isWhere: IsWhere
  , isSyntheticApp: IsSyntheticApp
  , lineComment: LineComment
  , blockComment: BlockComment
  , dataConstructor: \name fields -> { name, fields }
  , dataDecl: \name vars constructors -> { name, vars, constructors }
  , classDecl: \name vars superclasses methods -> { name, vars, superclasses, methods }
  , imp: Import
  , reExport: ReExport
  , nonRec: NonRec
  , rec: Rec
  , binding: Binding
  , exprVar: ExprVar
  , exprVarLocal: \a id -> ExprVar a (Qualified Nothing (Ident id))
  , exprVarQual: \a m id -> ExprVar a (Qualified (Just (ModuleName m)) (Ident id))
  , exprLit: ExprLit
  , exprConstructor: ExprConstructor
  , exprAccessor: ExprAccessor
  , exprUpdate: ExprUpdate
  , exprAbs: ExprAbs
  , exprApp: ExprApp
  , exprCase: ExprCase
  , exprLet: ExprLet
  , exprTypeApp: ExprTypeApp
  , caseAlternative: CaseAlternative
  , unconditional: Unconditional
  , guarded: Guarded
  , guard: Guard
  , litInt: LitInt
  , litNumber: LitNumber
  , litString: LitString
  , litChar: LitChar
  , litBoolean: LitBoolean
  , litArray: LitArray
  , litRecord: LitRecord
  , binderNull: BinderNull
  , binderVar: BinderVar
  , binderNamed: BinderNamed
  , binderLit: BinderLit
  , binderConstructor: BinderConstructor
  , mkForeignMap: Map.fromFoldable
  , mkModule: \name path span imports exports reExports dataDecls classDecls decls foreignMap comments ->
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
