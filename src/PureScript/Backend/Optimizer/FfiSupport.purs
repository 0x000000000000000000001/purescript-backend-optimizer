-- | FFI Support (FfiSupport.purs)
-- | La couche PureScript du FFI Support. Fournit les fonctions permettant d'analyser et de manipuler les références vers le code écrit dans le langage cible (JS, Go, PHP) depuis PureScript.

module PureScript.Backend.Optimizer.FfiSupport
  ( findFfiFile
  , hashString
  , hashStringWithSuffix
  , StringBuilder
  , newStringBuilderImpl
  , newCompactBuilderImpl
  , pushStringBuilderImpl
  , finishStringBuilderImpl
  , finishCompactSpecKeyImpl
  , compareStringImpl
  , compareIntImpl
  ) where

import Prelude

import Effect (Effect)
import Data.Maybe (Maybe)
import Data.Nullable (Nullable, toNullable, toMaybe)

foreign import findFfiFileImpl :: String -> Array String -> Nullable String -> String -> Nullable String -> Effect (Nullable String)
foreign import hashString :: String -> String
foreign import hashStringWithSuffix :: String -> String -> String
foreign import data StringBuilder :: Type
foreign import newStringBuilderImpl :: Effect StringBuilder
foreign import newCompactBuilderImpl :: Effect StringBuilder
foreign import pushStringBuilderImpl :: StringBuilder -> String -> StringBuilder
foreign import finishStringBuilderImpl :: StringBuilder -> String
foreign import finishCompactSpecKeyImpl :: StringBuilder -> String

-- | Comparaison native de chaînes : rend l'un des trois ordres fournis.
-- | Les dictionnaires `Ord String`/`Ord Int` boxent leurs arguments à chaque
-- | appel ; cette FFI est appelée nativement (motif `OrdStringImpl`).
foreign import compareStringImpl :: forall a. a -> a -> a -> String -> String -> a

-- | Idem pour les entiers (niveau des variables locales `EvalLocal`).
foreign import compareIntImpl :: forall a. a -> a -> a -> Int -> Int -> a

-- | Finds the FFI file corresponding to a PureScript module
-- | extension: e.g. ".go" or ".php"
-- | extraSpagoDirs: optional extra directories to scan like "bak/spago.d/php/p"
-- | mbFfiDir: optional directory to search in (if not provided, searches .spago and local dirs)
-- | modName: the PureScript module name (e.g. "Data.Show")
-- | mbModulePath: the path to the original .purs file if known
findFfiFile :: String -> Array String -> Maybe String -> String -> Maybe String -> Effect (Maybe String)
findFfiFile extension extraSpagoDirs mbFfiDir modName mbModulePath = do
  path <- findFfiFileImpl extension extraSpagoDirs (toNullable mbFfiDir) modName (toNullable mbModulePath)
  pure (toMaybe path)
