-- | Whole-program Post-PBO `Purlog.Demand` analysis and `BackendModule` pruning
-- | (100 % pure PureScript, zero-FFI, target-agnostic).
-- |
-- | Runs after PBO optimization (`Semantics` / `Convert`) so cross-module inlining,
-- | dictionary projection elimination, beta-reduction, and local specialization
-- | expose newly dead bindings and dead cross-module `exports` before target codegen.
module PureScript.Backend.Optimizer.PostPboDemand
  ( CachedPostPboState
  , extractBackendDeclRefs
  , extractCoreFnCtorNames
  , isCtorNeutralExpr
  , overrideModuleFactsDeclRefs
  , solvePostPboDemand
  , pruneBackendModule
  , cachedPostPboStateFor
  , isCachedPostPboSound
  , findWokenCachedModules
  , formatPostPboDemandSummary
  ) where

import Prelude

import Data.Array as Array
import Data.Foldable (foldl)
import Data.Map (Map)
import Data.Map as Map
import Data.Maybe (Maybe(..), fromMaybe)
import Data.Newtype (unwrap)
import Data.Set (Set)
import Data.Set as Set
import Data.Tuple (Tuple(..))
import PureScript.Backend.Optimizer.Convert (BackendModule)
import PureScript.Backend.Optimizer.CoreFn
  ( Ann
  , Bind(..)
  , Binding(..)
  , Expr(..)
  , Ident(..)
  , Module(..)
  , ModuleName(..)
  , Qualified(..)
  )
import PureScript.Backend.Optimizer.Semantics (NeutralExpr(..))
import PureScript.Backend.Optimizer.Syntax
  ( BackendAccessor(..)
  , BackendOperator(..)
  , BackendOperator1(..)
  , BackendSyntax(..)
  )
import Purlog.Demand
  ( DeclRef
  , DemandPolicy
  , DemandResult
  , ModuleFacts
  , solveDemand
  )

type CachedPostPboState =
  { postPboWhole :: Boolean
  , postPboLiveDecls :: Set String
  , postPboExtDecls :: Set String
  }

isCtorExpr :: Expr Ann -> Boolean
isCtorExpr = case _ of
  ExprConstructor _ _ _ _ -> true
  ExprTypeApp _ inner _ -> isCtorExpr inner
  _ -> false

-- | Return `true` when a post-PBO `NeutralExpr` is a constructor factory (`CtorDef`).
isCtorNeutralExpr :: NeutralExpr -> Boolean
isCtorNeutralExpr (NeutralExpr syn) = case syn of
  CtorDef _ _ _ _ -> true
  Typed _ inner -> isCtorNeutralExpr inner
  _ -> false

-- | Collect all top-level constructor binding names from a CoreFn module's declarations
-- | so both nullary and non-nullary constructors are always preserved.
extractCoreFnCtorNames :: Array (Bind Ann) -> Set String
extractCoreFnCtorNames = foldl collectCtors Set.empty
  where
  collectCtors acc = case _ of
    NonRec (Binding _ (Ident nm) e) -> if isCtorExpr e then Set.insert nm acc else acc
    Rec bs -> foldl (\a (Binding _ (Ident nm) e) -> if isCtorExpr e then Set.insert nm a else a) acc bs

-- | Extract exact post-PBO global value references from an optimized `BackendModule`
-- | (after cross-module inlining, dictionary projection elimination, beta-reduction,
-- | and local specialization).
extractBackendDeclRefs :: BackendModule -> Map String (Array DeclRef)
extractBackendDeclRefs backendMod =
  let
    selfMod = unwrap backendMod.name
    addQual mbMod (Ident nm) acc =
      Set.insert { mod: fromMaybe selfMod (map unwrap mbMod), ident: nm } acc
    collectNeutral acc (NeutralExpr syn) =
      let
        acc1 = case syn of
          Var (Qualified mbMod id_) -> addQual mbMod id_ acc
          CtorSaturated (Qualified mbMod id_) _ _ _ _ -> addQual mbMod id_ acc
          Accessor _ (GetCtorField (Qualified mbMod id_) _ _ _ _ _) -> addQual mbMod id_ acc
          PrimOp (Op1 (OpIsTag (Qualified mbMod id_)) _) -> addQual mbMod id_ acc
          _ -> acc
      in
        foldl collectNeutral acc1 syn
  in
    foldl
      ( \acc grp ->
          foldl
            ( \m (Tuple (Ident nm) expr) ->
                Map.insert nm (Array.fromFoldable (collectNeutral Set.empty expr)) m
            )
            acc
            grp.bindings
      )
      Map.empty
      backendMod.bindings

-- | Replace a module's `declRefs` with post-PBO references while keeping its
-- | original `name`, `exports`, and `foreignNames`.
overrideModuleFactsDeclRefs :: Map String (Array DeclRef) -> ModuleFacts -> ModuleFacts
overrideModuleFactsDeclRefs refs facts = facts { declRefs = refs }

-- | Solve whole-program post-PBO declaration reachability and cross-module
-- | export demand using the shared `Purlog.Demand` SoA semi-naive Datalog engine.
solvePostPboDemand :: DemandPolicy -> Array ModuleFacts -> DemandResult
solvePostPboDemand = solveDemand

-- | Prune unreachable post-PBO bindings from an optimized `BackendModule` and
-- | narrow both `BackendModule.exports` and `CoreFn.Module.exports` to the
-- | surviving externally demanded symbols before target code generation.
pruneBackendModule
  :: DemandResult
  -> Module Ann
  -> BackendModule
  -> { coreFnMod :: Module Ann, backendMod :: BackendModule }
pruneBackendModule demand coreFnMod@(Module m) backendMod =
  if not demand.enabled then
    { coreFnMod, backendMod }
  else
    let
      dotted = unwrap backendMod.name
      extSet = fromMaybe Set.empty (Map.lookup dotted demand.extDemandedByMod)
      bindingNamesOf groups =
        foldl (\s grp -> foldl (\acc (Tuple (Ident nm) _) -> Set.insert nm acc) s grp.bindings) Set.empty groups
      existingCoreExports = Set.fromFoldable m.exports
    in
      if Set.member dotted demand.wholeReachableMods then
        let
          allBindingNames = bindingNamesOf backendMod.bindings
          promoted =
            Array.filter (\nm -> Set.member nm allBindingNames && not (Set.member (Ident nm) existingCoreExports))
              (Array.fromFoldable extSet)
        in
          if Array.null promoted then
            { coreFnMod, backendMod }
          else
            let
              promotedIdents = map Ident promoted
            in
              { coreFnMod: Module (m { exports = m.exports <> promotedIdents })
              , backendMod: backendMod { exports = Set.union backendMod.exports (Set.fromFoldable promotedIdents) }
              }
      else
        let
          liveSet = fromMaybe Set.empty (Map.lookup dotted demand.reachableDeclsByMod)
          ctorNames = extractCoreFnCtorNames m.decls
          keepPair (Tuple (Ident nm) expr) =
            Set.member nm liveSet || Set.member nm ctorNames || isCtorNeutralExpr expr
          prunedGroups = Array.mapMaybe
            ( \grp ->
                let
                  kept = Array.filter keepPair grp.bindings
                in
                  if Array.null kept then Nothing else Just (grp { bindings = kept })
            )
            backendMod.bindings
          keptBindingNames = bindingNamesOf prunedGroups
          keepExport id_@(Ident nm) =
            Set.member nm extSet || Map.member id_ backendMod.foreign || Set.member nm ctorNames
          promoted =
            Array.filter (\nm -> Set.member nm keptBindingNames && not (Set.member (Ident nm) existingCoreExports))
              (Array.fromFoldable extSet)
          promotedIdents = map Ident promoted
          prunedCoreExports = Array.filter keepExport m.exports <> promotedIdents
          prunedBackendExports =
            Set.union (Set.filter keepExport backendMod.exports) (Set.fromFoldable promotedIdents)
          survivingRefs = extractBackendDeclRefs (backendMod { bindings = prunedGroups })
          liveImportMods =
            foldl
              ( \s refs ->
                  foldl
                    ( \acc r ->
                        if r.mod /= dotted && r.mod /= "Prim" then Set.insert (ModuleName r.mod) acc else acc
                    )
                    s
                    refs
              )
              Set.empty
              survivingRefs
          prunedImports = Set.intersection backendMod.imports liveImportMods
        in
          { coreFnMod: Module (m { exports = prunedCoreExports })
          , backendMod: backendMod
              { bindings = prunedGroups
              , exports = prunedBackendExports
              , imports = prunedImports
              }
          }

-- | Snapshot the per-module post-PBO demand state to persist alongside cached
-- | target artifacts for sound incremental wake-up checks.
cachedPostPboStateFor :: DemandResult -> String -> CachedPostPboState
cachedPostPboStateFor demand modName =
  { postPboWhole: not demand.enabled || Set.member modName demand.wholeReachableMods
  , postPboLiveDecls: fromMaybe Set.empty (Map.lookup modName demand.reachableDeclsByMod)
  , postPboExtDecls: fromMaybe Set.empty (Map.lookup modName demand.extDemandedByMod)
  }

-- | Verify whether a cached on-disk target artifact compiled with
-- | `(postPboWhole, postPboLiveDecls, postPboExtDecls)` still provides every
-- | binding and public export demanded by the new post-PBO `DemandResult`.
isCachedPostPboSound
  :: forall r
   . DemandResult
  -> String
  -> { postPboWhole :: Boolean, postPboLiveDecls :: Set String, postPboExtDecls :: Set String | r }
  -> Boolean
isCachedPostPboSound demand modName cached =
  if not demand.enabled then
    cached.postPboWhole
  else if cached.postPboWhole then
    true
  else if Set.member modName demand.wholeReachableMods then
    false
  else
    let
      needLive = fromMaybe Set.empty (Map.lookup modName demand.reachableDeclsByMod)
      needExt = fromMaybe Set.empty (Map.lookup modName demand.extDemandedByMod)
    in
      Set.subset needLive cached.postPboLiveDecls
        && Set.subset needExt cached.postPboExtDecls

-- | Return all cached module names whose post-PBO demand grew and therefore
-- | must be re-emitted to maintain incremental soundness.
findWokenCachedModules
  :: forall r
   . DemandResult
  -> Map String { postPboWhole :: Boolean, postPboLiveDecls :: Set String, postPboExtDecls :: Set String | r }
  -> Array String
findWokenCachedModules demand cachedByMod =
  Array.mapMaybe
    ( \(Tuple name st) ->
        if isCachedPostPboSound demand name st then Nothing else Just name
    )
    (Map.toUnfoldable cachedByMod :: Array _)

formatPostPboDemandSummary :: String -> DemandResult -> String
formatPostPboDemandSummary tag demand =
  let
    st = demand.stats
  in
    "[" <> tag <> "] purlog post-pbo demand: live=" <> show st.liveDecls <> "/" <> show st.totalDecls
      <> " dead="
      <> show st.deadDecls
      <> " ext="
      <> show st.liveExtDemanded
      <> " wholeMods="
      <> show st.wholeMods
