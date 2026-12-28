# Plan de nettoyage et de mise au propre : `purescript-backend-optimizer`

Objectif : transformer le fork `purescript-backend-optimizer` en une base de code irréprochable, homogène, modulaire, sans code mort ni fioritures, synchronisée sur tous les worktrees `edge-*`, et avec un historique Git propre au-dessus du dernier commit upstream (`53d0a14`).

## État des lieux vérifié (base de travail)

- **Ancêtre upstream :** `53d0a14` (*Upgrade to spago@next (#120)*).
- **Delta du fork :** `204` commits au-dessus d'upstream (`247` fichiers, `+44 031 / -4 271` lignes), dont **`169` commits nommés `misc`**.
- **Divergence actuelle des branches :**
  - `main` (`025023c`) : contient les 8 commits de `blitz-fix/pbo` (dont `test:all`, 11 fixes sémantiques IEEE-754/Int32, harnais 27 passes ablation/confluence, `aff2eee`, `b93747b`, `b1766f2`).
  - `edge-purust` (`251347e`) : **1 commit hors `main`** (`perf(semantics): avoid duplicating multi-use deref and index accessors in shouldInlineLet`), mais sans les 8 commits de `main`.
  - `edge-pypurs` (`e2c2f59`) : **1 commit hors `main`** (`perf(cache): drop previous purmeta implementations asynchronously off critical path`), sans les 8 commits de `main`.
  - `edge-gopurs`, `edge-phpurs`, `edge-purjs`, `edge-purwgsl`, `edge-javapurs`, `edge-sharpurs`, `edge-router` : `0` commit hors `main` (tous ancêtres ou égaux à `main`).
  - Branches mortes à purger après vérification : `tmp` (`52fb575`), `inline-lab` (`5cf9130`, expérience régressive archivée), `edge-router` (`b3244b2`).
- **Dette de lisibilité et de structure :**
  - Gros fichiers monolithiques : `Semantics.purs` (`4 549` L), `Monomorphize.purs` (`2 392` L), `Convert.purs` (`1 791` L), `Builder.purs` (`1 098` L), décodeurs FFI natifs (`Json/Text.go` `3 932` L, `Json.go` `3 408` L, `Json.php` `3 025` L, `Json/Text.rs` `1 329` L, `Json.rs` `1 179` L).
  - `230` lignes contenant des commentaires/docstrings en français dans `src/` mélangés à l'anglais upstream.
  - Documentation et scripts ad hoc à trier/actualiser : `docs/diff.md` et `docs/flow.md` (en français et datés d'août 2026), `tools/audit-chantier3-4a.mjs`.

---

## Phase 0 : Garde-fous et préparation

- [ ] Vérifier qu'aucun agent ou build actif (`typurs`, `purust`, `gopurs`, `phpurs`, `purjs`, `pypurs`, `purwgsl`) ne modifie ni ne compile contre un worktree `purescript-backend-optimizer*`.
- [ ] Vérifier `git status` propre dans le checkout principal et dans chacun des 6 worktrees (`edge-gopurs`, `edge-phpurs`, `edge-purjs`, `edge-purust`, `edge-purwgsl`, `edge-pypurs`).
- [ ] Poser des tags d'archive locaux avant toute réécriture d'historique (`archive/pre-clean-main`, `archive/pre-clean-edge-purust`, `archive/pre-clean-edge-pypurs`).
- [ ] Travailler dans une branche dédiée `clean/pbo-v1` (sans toucher `main` tant que 100 % des gates ne sont pas verts).

---

## Phase 1 : Convergence des branches en une base unique

- [ ] Partir de `main` (`025023c`) dans `clean/pbo-v1`.
- [ ] Porter proprement les 2 seuls commits manquants issus des autres branches :
  - `251347e` (`edge-purust` : borne multi-usage dans `shouldInlineLet` + `hasIndexAccessor`).
  - `e2c2f59` (`edge-pypurs` : drop asynchrone des anciennes implémentations `purmeta` hors chemin critique).
- [ ] Vérifier une dernière fois que `tmp` (`52fb575`) et `inline-lab` (`5cf9130`) ne contiennent aucun fix utile manquant dans `main`.
- [ ] Valider la baseline unifiée avant tout refactoring :
  - `npm run build` (`0` erreur, `0` warning)
  - `npm test` (`spago test -p backend-es`)
  - `npm run test:all`
  - `npm run check:ablation`
  - `npm run check:confluence`
  - `npm run check:mutants`

---

## Phase 2 : Nettoyage des fichiers, scripts et documentation

- [ ] Auditer `tools/audit-chantier3-4a.mjs` : vérifier s'il est référencé par un test ou script ; sinon le supprimer (les checks pérennes vivent dans `tools/ablation-confluence.mjs`, `tools/pbo-pass-harness.mjs` et `tools/run-all-tests.mjs`).
- [ ] Nettoyer `docs/` :
  - Remplacer `docs/diff.md` et `docs/flow.md` (français, chiffres obsolètes) par une documentation concise, à jour et en anglais (ex. `docs/architecture.md` + `docs/purmeta-cache.md` + `docs/optimized-pattern-matching.md`).
  - Vérifier que `CORE_FN_USAGE.md` reste 100 % cohérent avec `CoreFn/Json.purs` et les décodeurs natifs.
- [ ] Mettre à jour `README.md` : documenter clairement, sobrement et en anglais le rôle du fork (IR typé `tcorefn`, `Monomorphize`, `Builder` parallèle + cache `purmeta`, FFI multi-backends, suite `test:all` et harnais 27 passes) sans jargon temporaire.
- [ ] Vérifier `.gitignore` et le suivi des fichiers de build : s'assurer qu'aucun `.DS_Store`, dossier `run/`, `output/`, `output-es/` ou rapport temporaire (`FIX_REPORT.md`, `*.log`) n'est suivi.
- [ ] Vérifier l'utilité résiduelle de `packages.dhall` / `spago.dhall` (legacy upstream) vs `spago.yaml` / `spago.lock` et supprimer tout fichier de config réellement mort.

---

## Phase 3 : Hygiène et uniformisation du code source (`src/` et `backend-es/`)

- [ ] Traduire en anglais concis les ~230 lignes de commentaires/docstrings en français dans `src/` (`Semantics.purs`, `Monomorphize.purs`, `Builder.purs`, `Convert.purs`, `Cache.purs`, `CoreFn.purs`, `Directives.purs`, `Directives/Defaults.purs`, `FfiSupport.purs`, `FfiSupport.js`, `App.purs`, `App.js`, `NativeMaps.purs`, `NativeMaps.js`, `Reachability.purs`, `Substitute.purs`, `Codegen/Tco.purs`, `CoreFn/Json.purs`, `Tracer/Printer.purs`, `Semantics/Foreign.purs`).
- [ ] Supprimer tout commentaire narratif temporaire (références `Wave`, `Chantier`, `hack`, `WIP`, `TODO` obsolètes), tout code commenté et tout log de debug résiduel.
- [ ] Éliminer tous les warnings `spago build` (imports inutilisés, shadowed bindings, fonctions mortes, exports superflus).
- [ ] Auditer les FFI natifs (`CoreFn/Json*.go`, `CoreFn/Json.php`, `CoreFn/Json*.rs`, `NativeMaps.*`, `FfiSupport.*`, `App.*`) : supprimer helpers inutilisés, vérifier la cohérence des erreurs et exécuter les tests natifs (`go test`, tests Rust/Node présents dans `test/`).
- [ ] Formater tout le dépôt avec `npm run format` (`purs-tidy`) et vérifier `npm run format:check` 100 % vert.

---

## Phase 4 : Découpage modulaire des fichiers monolithiques (isomorphisme strict)

Règle absolue : zéro changement de comportement, zéro casse d'API publique pour les backends consommateurs (le module historique reste la façade qui ré-exporte les symboles existants).

- [ ] Découper `src/PureScript/Backend/Optimizer/Semantics.purs` (`4 549` L) en sous-modules clairs de taille raisonnable (`< 700-900` L), par exemple :
  - `Semantics/Types.purs` (types d'environnement, état, profils d'optimisation)
  - `Semantics/Inlining.purs` (`shouldInlineLet`, `shouldInlineExternReference`, budgets `inlineWeight`)
  - `Semantics/Branches.purs` (distribution de branches, garde-fous anti-explosion)
  - `Semantics/Effects.purs` (aplatissement `EffectBind` / `ST` / continuations)
  - `Semantics/Chunks.purs` (`optimizeChunk`, `rebuildChunkContinuation`, DFA)
  - `Semantics.purs` (orchestration principale et ré-exports publics complets)
- [ ] Évaluer et, si pertinent sans alourdir, découper `Monomorphize.purs` (`2 392` L) et `Convert.purs` (`1 791` L) selon leurs responsabilités naturelles.
- [ ] Valider après chaque découpage :
  - `npm run format:check`
  - `npm run build` (`0` warning)
  - `npm test` (snapshots `backend-es` strictement identiques)
  - `npm run test:all`
  - `npm run check:ablation && npm run check:confluence && npm run check:mutants`

---

## Phase 5 : Validation croisée sur les backends consommateurs

Avant de réécrire l'historique et de basculer `main`, prouver que l'arbre nettoyé (`clean/pbo-v1`) ne régresse aucun backend :

- [ ] **`purust` + `typurs` :** compiler `purust` sur `clean/pbo-v1`, passer `npm run test:runtime` et `npm run test:codegen`, puis vérifier `typurs` (`drizzle-orm` `32/32`, `vscode` `371/371` avec `DIFF=0` et zéro régression d'instructions).
- [ ] **`gopurs` :** build + suite de tests de régression.
- [ ] **`purjs` :** build + suite de tests de régression (incluant `backend-es`).
- [ ] **`phpurs`, `pypurs`, `sharpurs`, `javapurs`, `purwgsl` :** vérifier au minimum la compilation et les smoke tests respectifs (en particulier les FFI natifs Go/PHP/Rust/Python de PBO).

---

## Phase 6 : Reconstruction de l'historique propre et synchronisation

Trancher le format d'historique avant d'appliquer (les deux partent exactement d'upstream `53d0a14`) :

- [ ] **Option A (recommandée, 1 socle propre en 5 à 7 commits thématiques) :** permet `git bisect` et l'extraction facile de PRs vers upstream (`shouldInlineLet`, fixes IEEE-754/Int32, etc.) :
  1. `feat(ir): add typed CoreFn (tcorefn), source usage facts, and TypeTable`
  2. `feat(opt): add monomorphization, type specialization, and FreeVars/TypeSubstitution`
  3. `feat(semantics): modularize Semantics with inlining, branch/effect passes, and IEEE-754/Int32 fixes`
  4. `feat(builder): add parallel scheduling, purmeta build cache, and reachability`
  5. `feat(ffi): add native multi-backend FFI adapters (JS, Go, Rust, PHP, Python)`
  6. `test(verify): add unified test:all runner, multi-type corpus, and 27-pass ablation/confluence harness`
  7. `docs: refresh architecture docs, CORE_FN_USAGE, and fork README`
- [ ] **Option B (1 seul commit plat au-dessus d'upstream `53d0a14`) :** si la priorité absolue est un unique commit monolithique propre pour lecture directe du diff fork vs upstream :
  - `feat: typed AOT optimizer fork (tcorefn, monomorphization, parallel builder, multi-backend FFI, verification harness)`

Puis finaliser atomiquement :

- [ ] Vérifier `git diff clean/pbo-v1 <branche-finale>` = **strictement vide (0 octet)**.
- [ ] Re-exécuter la grille complète sur la branche finale : `npm run format:check && npm run build && npm test && npm run test:all && npm run check:ablation && npm run check:confluence && npm run check:mutants`.
- [ ] Basculer `main` sur la branche finale (et pousser avec `--force-with-lease` si demandé par l'utilisateur).
- [ ] Réaligner en fast-forward / reset propre les worktrees `edge-purust`, `edge-gopurs`, `edge-phpurs`, `edge-purjs`, `edge-purwgsl`, `edge-pypurs` (ainsi que `edge-javapurs`, `edge-sharpurs`) sur le nouveau `main`.
- [ ] Supprimer les branches mortes (`tmp`, `inline-lab`, `edge-router`) et `clean/pbo-v1` (en conservant les tags `archive/pre-clean-*` localement le temps de confirmer que tout est stable).
- [ ] Mettre à jour si nécessaire les `spago.lock` ou références de SHA dans les dépôts consommateurs qui épingleraient un ancien commit PBO.
