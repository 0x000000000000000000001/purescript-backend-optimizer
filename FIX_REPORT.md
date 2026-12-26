# PBO Fix Report (`blitz-fix/pbo`)

**Worktree:** `/Users/0x1/Documents/htdocs/blitz-24h/fix-pbo`  
**Branch:** `blitz-fix/pbo` (branched from `faaa1e9`)  
**Sibling FFI Patches:** None required (all fixes live in PBO core and `backend-es`).

---

## 1. Executive Summary

All four mission objectives are complete, empirically reproduced before fixing, verified against official `/opt/homebrew/bin/purs` JS (and `no-opt` baselines), covered by permanent regression tests, and committed cleanly on `blitz-fix/pbo`:

1. **Rebased 11 Semantic Fixes + Unified `test:all` + 27-Pass Ablation & Confluence Harness onto `faaa1e9`:**
   - Ported all 5 `backend-es` semantic fixes and 6 PBO core semantic fixes (cleaning up duplicate `data_ord_*` entries in `Semantics/Foreign.purs` and preserving `faaa1e9`'s `partial_unsafe_unsafePartial` fix).
   - Ported `tools/run-all-tests.mjs` (`npm run test:all`), stale test harness updates, `test/pass-confluence.mjs`, `tools/pbo-pass-harness.mjs`, `tools/ablation-confluence.mjs`, `tools/audit-chantier3-4a.mjs`, and the 4-module multi-type `tools/corpus/` suite.
2. **Perf Cliff 1 (`purs-csv` §1: Linear Continuation Inline Weight & Large `ST`/`Effect` DFA Flattening):**
   - Diagnosed TWO interacting cliffs: (A) `argsInlineWeight` / `withArrayArgsWeight` / `withListArgsWeight` penalizing linear single-use continuation lambdas (`u.total <= 1`) against `maxHeuristicInlineWeight = 1200`, and (B) `optimize` / `optimizeChunk` bailing out on `> 4000`-node raw `ST`/`Effect` DFAs without reducing outer linear `Control.Bind.bind` / `discard` calls or continuing after chunk shrinkage.
   - Implemented a general, zero-hardcoded-name fix in `Semantics.purs` (`argsInlineWeightFor`, `nonLambdaArgsWeight`, `optimize` shrink continuation, and top-down $O(N)$ `tryReduceChunkApp` preserving contiguous De Bruijn levels).
   - Verified 0 residual `bindST` calls on 8-state and 14-state (5,772 IR nodes) multi-type `ST` DFAs and 26-arm `> 1200`-node combinators, while preserving the `maxHeuristicInlineWeight = 1200` cap on 40-to-55-step dictionary chains and multi-use lambdas, with 0 code-size blowup on the 175-module corpus.
3. **Perf Cliff 2 (`purs-toml` §3.1: Exponential Branch Duplication in Chained `Maybe`/`Either` Binds):**
   - Diagnosed `shouldDistributeBranches` (`RewriteDistBranchesLet` and `RewriteDistBranchesLetBinding`) duplicating continuations $k^n$ times across multi-arm same-tag producers (`3` `Just` / `Right` arms) because it only checked `body.size <= 128`.
   - Implemented `withinBranchDistBudget` (`maxDistBranchDuplication = 32`), tracking exact leaf constructor counts (`OpIsTag` dispatch and guarded tag checks): disjoint 1-to-1 fusion (`extraDup == 0`) stays 100% fused up to `size <= 128`, tiny single-level fusion (`extraDup <= 32`, no duplicated nested `Branch`) stays fused, and multi-arm chained continuations stay strictly $O(N)$ linear.
   - Verified `-75.0%` IR reduction on 4-step direct `Maybe` chains (`853 -> 213` IR nodes), `-43.2%` on `Array.index >>= hexVal` 4-step chains (`458 -> 260`), linear scaling through length 6 for `Maybe`, `Either`, and multi-type `Record`/`ADT`/`Number`/`String`/`Boolean` chains, and bit-for-bit parity against official `purs` JS.
4. **Adversarial Hardening Fixes (3 Post-Audit Defects Fixed & Covered by Permanent Regression Tests):**
   - **Negative Probe-Level Leak Guard in `rebuildChunkContinuation` (`Semantics.purs`):** Guarded every quoted subexpression across all branches of `rebuildChunkContinuation` and `flattenEffectBind` with `noLeakedProbe` (`mentionsLevel` over `markerLevel = Level (-1)`, `probeEffLvl = Level (-2)`, and `probeArgLvl = Level (-3)`), returning `Nothing` on any leak. Prevents `Error: Unbound local at level -1` crashes from backend-supplied `foreignSemantics` handlers that invoke their trailing callback more than once (e.g., `k (k x)`, `bind (k x) k`, `let a = k x in k a`, `k (\y -> k y)`, etc.).
   - **IEEE-754 `Data.Ord` `compare` `NaN` `GT` & Manual `newtype Ord` Semantics (`Semantics/Foreign.purs`):** Split `primOrdOperator` and `primOrdImplOperator` by total-order vs partial-order (`isTotalOrder :: Boolean`). Total orders (`Int`, `Boolean`, `Char`, `String`) continue lowering `OpIsTag Data.Ordering.GT` directly to `OpGt` (`a > b`). For IEEE-754 `Number` (`ordNumber` / `ordNumberImpl`), `OpIsTag Data.Ordering.GT` now lowers via `makeLet` (zero operand duplication) to exact `!(a < b) && a /= b`, preserving official PureScript `ordNumberImpl` (`x < y ? lt : x === y ? eq : gt`) semantics on `NaN` across plain `Number` `case compare NaN 0.0 of GT -> ...`, static `0.0 / 0.0` folding, and manual `newtype Ord` instances (`MyNum NaN <= MyNum 0.0 == false`, `MyNum NaN > MyNum 0.0 == true`).
   - **Canonical Right-Associated `EffectBind` Flattening in `rebuildChunkContinuation` (`Semantics.purs`):** Upgraded `optimizeChunk` to allocate strictly contiguous output De Bruijn levels via `nextLevel c` (separating input depth `e.localsSize` from output depth `c.currentLevel`) and added right-associative `flattenEffectBind` with final `isNestedEffectBind` invariant enforcement. `STRef.modify` (with top-level functions, inline lambdas, or computed functions) in `> 4000`-node ST DFAs now flattens directly into flat `const $0 = r; const v = r = ...;` with 0 nested LHS `EffectBind` nodes, 0 extra IIFE closures, 0 residual `bindST` calls, and 100% contiguous De Bruijn levels.
5. **End-to-End Verification:**
   - `npm run test:all`: **55/55 PASS** (including `test/pass-confluence.mjs` 9/9, `test/st-dfa-inline-cliff.mjs` 5/5, `test/branch-dist-duplication-guard.mjs`, `purs:Test.App`, `rust:cargo-test`).
   - `npm run check:ablation`: **0 semantic bugs, 0 convergence issues** across all 27 passes on the expanded 175-module corpus (`hash=fcb2bc90f6e5d638`).
   - `npm run check:confluence`: **0 semantic bugs, 0 convergence issues** across all 12 seeded schedules (`seed=20260401`, 8/12 exact focus confluence).
   - `npm run check:mutants`: **8/8 mutants CAUGHT** on the 175-module corpus.

---

## 2. Rebased Semantic Fixes (11 Bugs Reproduced Before & Verified After on `faaa1e9`)

### Empirical Before-Fix Repro on Unpatched `faaa1e9`

Running `node test/pass-confluence.mjs` and `node tools/ablation-confluence.mjs --mode baseline` on unpatched `faaa1e9` (before applying commit `3bfcc9b`) failed immediately with **4/8 failing CI tests** and **59 diffs against official `purs` JS** on the 175-module corpus:

- `test/pass-confluence.mjs`:
  - `doubleNeg`: got `'6'` / `'-3'` instead of `'7'` / `'-2'` (JS `--inp.n` pre-decrement mutation).
  - `modNeg`: got `'-3'` / `'-4'` instead of `'2'` / `'1'` (JS truncated `%` instead of Euclidean `intMod`).
  - `mulLargeR`: got `'1234823828'` instead of `'1234823824'` (`OpIntNum OpMultiply` marked associative).
  - `negMinDyn`: got `'2147483648'` instead of `'-2147483648'`; `negZeroDyn`: got `'-0.0'` instead of `'0'` (`OpIntNegate` missing `| 0`).
  - `negZeroStatic`: got `'0'` instead of `'-0.0'` (`esNumber` dropping `-0.0` sign).
  - `nonAssocR`: got `'1'` instead of `'0'` (`EsAdd` marked associative).
  - `zeroSubZ` (`RC-S2`): got `'-0.0'` instead of `'0'` (`0.0 - y` rewritten to `-y`).
  - `shouldInlineExternLiteral` on `tcorefn` `Typed` literals: `0 !== 2` in `Dev` profile.
  - Mutant `num-assoc` escaped detection because broken `EsAdd` associativity masked it.
- `ablation-confluence.mjs --mode baseline`: `FAIL: full PBO diverged from official purs oracle (59 diffs)!`

### Summary of the 11 Ported Fixes (Commit `3bfcc9b`)

| # | Area | Root Cause | Fix |
|---:|---|---|---|
| 1 | `backend-es` (`Syntax.purs`) | `EsUnary EsNegate` printed nested negation as `--x` (JS pre-decrement mutation). | Parenthesize negative literals and nested `EsNegate` as `-(-x)`. |
| 2 | `backend-es` (`Syntax.purs`) | `EsAdd` / `EsMultiply` marked `associative: true`, dropping parens on `1e16 + (-1e16 + 1.0)`. | Set `associative: false` for `EsAdd` and `EsMultiply`. |
| 3 | `backend-es` (`runtime.js`, `Syntax.purs`, `Convert.purs`) | `OpIntNum OpMod` emitted JS truncated `%` instead of Euclidean remainder. | Added `$runtime.intMod(x, y)` and `EsIntMod`. |
| 4 | `backend-es` (`Common.purs`) | `esNumber` used `show (-0.0) == "0.0"`, dropping `-0.0` sign bit. | Explicitly emit `"-0.0"` when `n == 0.0 && (1.0 / n) < 0.0`. |
| 5 | `backend-es` (`Convert.purs`) | `OpIntNegate` omitted `| 0`, breaking `negate (-2147483648)` and `negate 0`. | Emit `(-x) | 0`. |
| 6 | PBO (`Semantics.purs`) | `evalPrimOpNot` inverted `OpNumberOrd` `Lt`/`Lte`/`Gt`/`Gte`, breaking `not (NaN < 0.0)`. | Restrict `OpNumberOrd` negation in `evalPrimOpNot` to `OpEq`/`OpNotEq`. |
| 7 | PBO (`Semantics.purs`) | `RC-S2`: `0.0 - y` rewritten to `-y`, turning `0.0 - 0.0` into `-0.0`. | Restrict rewrite strictly to `-0.0 - y` (`a == 0.0 && 1.0 / a < 0.0`). |
| 8 | PBO (`Semantics.purs`) | `OpIntNum OpMultiply` marked associative despite float64 > `2^53` precision loss before `| 0`; `(-2147483648) / (-1)` constant-folded out of Int32. | Remove `OpIntNum OpMultiply` from `isAssocPrimOp` and guard `OpDivide` on `INT32_MIN / -1`. |
| 9 | PBO (`Defaults.purs`, `Semantics/Foreign.purs`, `Monomorphize.purs`) | `Data.Ring.negate` and `Data.Ord.{lessThan,lessThanOrEq,greaterThan,greaterThanOrEq}` bypassed `coreForeignSemantics` via `always` directives, missing direct `Ord` intrinsics, or monomorphized clones. | Changed directives to `arity=1`, added direct `Ord` & multi-arg/inlined-dict `negate` foreign semantics (without duplicate list entries), and excluded these 5 intrinsics in `Monomorphize.purs`. |
| 10 | PBO (`Semantics.purs`) | `shouldInlineExternLiteral` missed `Typed`-wrapped literals on `tcorefn`. | Unwrap nested `Typed` via `unwrapNeutralTyped`. |
| 11 | PBO (`Semantics.purs`) | `OpArrayIndex` and `OpStringAppend` missed `deref` on `tcorefn` `SemTyped` operands. | Call `deref` consistently on both operators. |

Also ported `Convert.purs`'s standard CoreFn fallback (`ExprConstructor` scan when `mod.dataDecls` is empty) in commit `e85fd8c`.

### After-Fix Verification

- `npm run test:all` (before Cliffs 1 & 2): **53/53 PASS**.
- `tools/ablation-confluence.mjs --mode baseline`: **PASS (0 diffs vs official `purs`)**, `focus irNodes=6501 allocs=387 closures=549 jsBytes=80285 hash=256ac9f7b36ac9a8`.

---

## 3. Perf Cliff 1: `maxHeuristicInlineWeight = 1200` & `optimizeChunk` Cliff on Multi-State `ST` DFAs (`purs-csv` §1)

### Root Cause Analysis

Empirical sweeps across 2-to-14-state multi-type `ST` DFAs and a 26-arm `ST` continuation combinator (`runWhileWithState`, `size = 43`) isolated **two interacting causes** in `src/PureScript/Backend/Optimizer/Semantics.purs`:

1. **Cliff 1A (Linear single-use continuation lambdas penalized by `maxHeuristicInlineWeight = 1200`):**
   - `withArrayArgsWeight`, `withListArgsWeight`, `withinDirectedBudget`, `shouldInlineExternApp`, and `nextInlineWeight` charged the full `semInlineWeight` of `SemLam` arguments even when the callee uses that continuation parameter at most once (`u.total <= 1`) or does not bind it as a formal parameter (trailing continuation passed to `Control.Bind.bind` / `discard`).
   - Example: `BothCliffs.cliffInlineWeight` (26 arms, raw size `3960 <= 4000`, shrunk lambda size `1208 > 1200`) passed a single-use lambda to `runWhileWithState` (`size = 43`, `u.total == 1`). Because `1208 + 43 > 1200`, `withinBudget` rejected inlining even though inlining adds only 43 nodes with zero duplication of the 1,208-node continuation.
2. **Cliff 1B (`optimize` / `optimizeChunk` bailout on `> 4000`-node raw `ST`/`Effect` DFAs):**
   - Raw unoptimized CoreFn of an 8-state multi-type `ST` DFA (`DfaSweep8`: raw `size = 4684`; `Cliff1Dfa.largeDfa`: raw `size = 7195`) exceeds `optimize`'s `size > 4000` chunk threshold on step 0 before dictionary/monad desugaring runs.
   - `goStep` ran `optimizeChunk` once (shrinking `DfaSweep8` from `4684 -> 1537` and `largeDfa` from `7195 -> 2444`) and unconditionally returned `Tuple false expr2`, abandoning optimization even though the AST dropped below `2000` / `4000` with `rewrite = true`.
   - Furthermore, inside `optimizeChunk` itself, `App` nodes with `size > 2000` fell into `_ -> rebuild (map (optimizeChunk c e) syntax)`, never reducing outer `Control.Bind.bind` / `discard` / `bindST` calls on ultra-large DFAs (e.g., 14-state `dfa14`, `5772` IR nodes even after chunking).

### General Fix Implemented (Commit `aff2eee`)

In `src/PureScript/Backend/Optimizer/Semantics.purs`:

1. **`argsInlineWeightFor` & `nonLambdaArgsWeight`:**
   - Exempts single-use / unused `SemLam` arguments (`u.total <= 1` in `s.args`, or trailing `SemLam` beyond `s.args`) from `argsInlineWeightFor` in `withinDirectedBudget`, `shouldInlineExternApp`, and `nextInlineWeight`.
   - Multi-use lambdas (`u.total > 1`) and all non-lambda structures (`LitRecord` dictionaries, `NeutData`, `NeutApp`, `SemRef`) still incur their full `semInlineWeight`, keeping `maxHeuristicInlineWeight = 1200` intact for 40-to-55-field `RowToList` / dictionary chains and preventing large lambda duplication.
   - `withArrayArgsWeight` and `withListArgsWeight` skip top-level `SemLam` arguments (`nonLambdaArgsWeight`) so pre-application head weight is not poisoned before the callee checks its own `s.args`.
2. **`optimize` shrink continuation & top-down $O(N)$ `tryReduceChunkApp`:**
   - When `optimizeChunk` shrinks `size2 < size` into `size2 <= 2000 || (size2 <= 4000 && rewrite2)`, `goStep` returns `Tuple true expr2` so fixpoint optimization completes cleanly (non-shrinking `> 4000` bindings such as `test/freeze-pending-rewrite-deps.mjs`'s 1,400-element opaque array still stop immediately).
   - Inside `optimizeChunk`, `tryReduceChunkApp` peels curried `App`/`Typed`/`TypeApp` spines ending in a large `Abs`, evaluates only the small (`<= 2000`) head and prefix arguments using a zero-cost probe lambda (`SemLam ident 0 (\v -> NeutApp probeMarker [v])`), and rebuilds linear `EffectBind` / `Let` / `EffectDefer` shapes top-down while strictly preserving contiguous De Bruijn levels (`lvl == env.localsSize`). Zero hardcoded module or function names are used.

### Empirical Before vs After Measurements & Generated-Code Inspection

| Fixture | Metric | Before (`faaa1e9`) | After (`aff2eee`) | Delta |
|---|---|---:|---:|---:|
| `Cliff1Dfa.largeDfa` (8-state multi-type ST DFA) | IR nodes | 2,827 | 1,733 | **-38.7%** |
| `Cliff1Dfa.largeDfa` | Closures / `bindCalls` | 13 / 18 | 5 / **0** | **-100% binds** |
| `Cliff1Dfa.largeDfa` | JS lines / `bindST` | 739 / 9 | 465 / **0** | **-37.1% LOC, -100% `bindST`** |
| `DfaSweep8.dfa8` (8-state ST DFA) | JS lines / `bindST` / boxed refs | 488 / 9 / 4 | 248 / **0** / **0** | **-49.2% LOC, -100% `bindST`/refs** |
| `BothCliffs.cliffInlineWeight` (26-arm `>1200` combinator) | Residual `runWhileWithState` / `bindST` | 1 / 0 | **0** / **0** | **Inlined cleanly** |
| `Cliff1Suite.dfa14` (14-state, 5,772 IR nodes `> 4000`) | Residual `bindST` in JS | 9+ | **0** | **-100% `bindST`** |
| `Cliff1Suite.multiUseControl` (`>1200` lambda, `u.total == 2`) | Branches (no duplication check) | 84 | **84** | **0 duplication** |
| `RowCtrl.eqRec40` (40-field `RowToList` control) | Steps / JS lines | `[12 -> 241]` / 3 | `[12 -> 241]` / 3 | **0% (cap intact)** |
| 175-module corpus (`ablation-confluence.mjs`) | Focus IR / JS bytes | 6,501 / 80,285 | **6,501 / 80,285** | **0% blowup** |

Generated JS inspection of `Cliff1Dfa.largeDfa` confirmed all 8 `STRef`s collapsed from 9-deep `Control$dBind.bind(bindST)(() => ({value: ...}))` pyramids into unboxed stack `let` declarations (`let pRef = 0; let stRef = 0; ...`) with a flat `while (...)` loop, matching official `purs` JS bit-for-bit across `Int`, `Number` (`0.0`, `-0.0`, `NaN`, `+Inf`, `1e16 + (-1e16 + 1.0)`), `String`, `Boolean`, `Record`, `ADT`, `newtype`, `STRef` aliasing, and escaping closures.

**Permanent regression test:** [test/st-dfa-inline-cliff.mjs](file:///Users/0x1/Documents/htdocs/blitz-24h/fix-pbo/test/st-dfa-inline-cliff.mjs) (3 test cases, ~600ms).

---

## 4. Perf Cliff 2: Exponential Branch Duplication in Chained `Maybe` / `Either` Binds (`purs-toml` §3.1)

### Root Cause Analysis

In `src/PureScript/Backend/Optimizer/Semantics.purs`, `shouldDistributeBranches` (`RewriteDistBranchesLet` and `RewriteDistBranchesLetBinding`) previously checked only `body.size <= 128` (or `binding2.size <= 128`), ignoring how many leaves of the producer `Branch` carried the **same** constructor tag into the same consumer arm.

On chained `Maybe` / `Either` binds over a multi-arm producer (`hexVal` with 3 `Just` arms + 1 `Nothing` arm, or `hexValEither` with 3 `Right` arms + 1 `Left` arm), each bind duplicated the entire remaining nested `Branch` continuation 3 times ($3 \to 9 \to 27 \to 81$) until `body.size` crossed `128`, producing 4x+ IR blowup (`chainDirectMaybe4`: 853 IR nodes, 254 JS lines for a 5-line function).

### General Fix Implemented (Commit `b93747b`)

Added `withinBranchDistBudget` and `maxDistBranchDuplication = 32` to `shouldDistributeBranches` in `src/PureScript/Backend/Optimizer/Semantics.purs`:

1. **Exact Producer Leaf Summary (`collectBranchLeaves`):** Traverses the exact same structure as `rewriteBranches` (`Typed`, `TypeApp`, `Let`, `LetRec`, `Branch`, skipping `Fail`), counting leaves per `CtorSaturated` constructor tag plus non-constructor leaves (bounded at 64 leaves).
2. **Exact Consumer Arm Duplication Estimate (`evalTagConsumer`):**
   - For `Branch` consumers dispatching via `OpIsTag tag (Local _ level)` (including guarded `OpBooleanAnd (OpIsTag tag (Local _ level)) guard` arms), computes exact per-arm multiplicity `k` from matching remaining constructor counts.
   - **Disjoint 1-to-1 fusion (`totalExtra == 0`):** Always permitted up to the existing `size <= 128` cap (preserves `Array.index >>= hexVal`, 1-`Just`/1-`Nothing`, 1-`Right`/1-`Left`, and disjoint ADT `Step` fusion with 0 duplication).
   - **Multi-arm duplication (`totalExtra > 0`):** Permitted only when `not dupNestedBranch && totalExtra <= 32 && totalExpanded <= 128`. Tiny single-level fusion (`case hexVal c of Just d -> d + 1; Nothing -> -1`) stays 100% fused (0 allocations), while duplicating a continuation arm containing a nested `Branch` is blocked cleanly, emitting a linear join-point `let`.
   - Non-`OpIsTag` consumers (e.g., record projections) require `extraDup <= 32 && expanded <= 128`.

### Empirical Before vs After Measurements & Linear Scaling Proof

| Function | Before `irNodes` (branches / allocs) | After `irNodes` (branches / allocs) | Delta | Notes |
|---|---:|---:|---:|---|
| `singleFuse` (`case hexVal c of Just d -> d+1; Nothing -> -1`) | 39 (1 / 0) | **39** (1 / **0**) | **0%** | Single-level fusion 100% preserved |
| `chainMaybe2` (`Array.index >>= hexVal` x2) | 246 (8 / 17) | **127** (5 / 11) | **-48.4%** | `Array.index` fused (0 intermediate allocs) |
| `chainMaybe3` (x3) | 352 (11 / 23) | **203** (8 / 17) | **-42.3%** | Linear (+76) |
| `chainMaybe4` (x4, `parseHex4`) | 458 (14 / 29) | **260** (12 / 25) | **-43.2%** | Linear (+57) |
| `chainMaybe5` (x5) | 564 (17 / 35) | **326** (15 / 31) | **-42.2%** | Linear (+66) |
| `chainMaybe6` (x6) | N/A | **392** (18 / 37) | Linear | +132 for +2 steps |
| `chainDirectMaybe4` (`hexVal` x4) | **853** (15 / 45) | **213** (7 / 19) | **-75.0%** | 27x duplication eliminated |
| `chainDirectMaybe6` (`hexVal` x6) | exponential | **292** (12 / 31) | Linear | Strictly $O(N)$ |
| `chainEither4` (`hexValEither` x4) | 372 (8 / 23) | **250** (8 / 21) | **-32.8%** | Strictly $O(N)$ |
| `chainEither6` (`hexValEither` x6) | exponential | **376** (12 / 31) | Linear | Strictly $O(N)$ |
| `chainMultiType4` (`Record`/`ADT`/`Number`/`String`/`Bool` x4) | 359 (8 / 44) | **217** (8 / 40) | **-39.6%** | 0 record/ADT arm duplication |
| `Cliff2Chains` total JS lines | 979 | **626** | **-36.1%** | Bit-for-bit parity vs official `purs` JS |
| 175-module corpus (`All 175`) | 49,404 IR / 612,144 JS bytes | **49,412 IR / 612,466 JS bytes** | **+0.016% / +0.05%** | 0 IR explosion; Focus hash identical (`256ac9f7b36ac9a8`) |

**Permanent regression test:** [test/branch-dist-duplication-guard.mjs](file:///Users/0x1/Documents/htdocs/blitz-24h/fix-pbo/test/branch-dist-duplication-guard.mjs) (~150ms).

---

## 5. Adversarial Hardening Fixes (Post-Audit)

Three subtle edge cases surfaced by adversarial probing were reproduced empirically before fixing, resolved cleanly, and locked down with permanent regression tests:

### 5.1 Negative Probe-Level Leak Guard in `rebuildChunkContinuation`

- **Before-Fix Repro:** Passing a custom `foreignSemantics` handler invoking its trailing callback twice (`k (k x)`) on a `> 4000`-node continuation lambda crashed PBO with `Error: Unbound local at level -1`.
- **Root Cause:** `rebuildChunkContinuation` quoted non-tail subexpressions (`ebAct'`, `letVal'`, `val'`) without checking whether negative probe levels (`markerLevel = Level (-1)`, `probeEffLvl = Level (-2)`) had leaked into them.
- **Fix (`src/PureScript/Backend/Optimizer/Semantics.purs`):** Added `noLeakedProbe` using `mentionsLevel` across `markerLevel = Level (-1)`, `probeEffLvl = Level (-2)`, and `probeArgLvl = Level (-3)` on every quoted subexpression in `rebuildChunkContinuation` and `flattenEffectBind`, returning `Nothing` on any leak.
- **After-Fix Verification:** Verified 0 crashes, 0 leaked negative levels, and contiguous De Bruijn levels across 8 adversarial handlers (`twice` `k (k x)`, `bind (k x) k`, `let a = k x in k a`, `let eff = EffectPure (k x) in bind eff k`, `let eff = EffectBind _ (k x) _ in bind eff k`, `k (\y -> k y)`, `let eff = read r in bind eff (\_ -> k eff)`, and `bind (write r (k x)) k`) in [test/st-dfa-inline-cliff.mjs](file:///Users/0x1/Documents/htdocs/blitz-24h/fix-pbo/test/st-dfa-inline-cliff.mjs).

### 5.2 IEEE-754 `Data.Ord` `compare` `NaN` `GT` & Manual `newtype Ord`

- **Before-Fix Repro (vs `/opt/homebrew/bin/purs` 0.15.15):** On `NaN` vs `0.0` (and `0.0` vs `NaN`, `NaN` vs `NaN`), PBO diverged from official `purs` JS on:
  - `case compare NaN 0.0 of GT -> true; _ -> false`: `purs=true`, `pbo=false` (emitted `a > b`),
  - `case compare NaN 0.0 of GT -> false; _ -> true`: `purs=false`, `pbo=true` (emitted `!(a > b)`),
  - Manual `newtype ManualNum = ManualNum Number` (`instance Ord ManualNum where compare (ManualNum a) (ManualNum b) = compare a b`): `ManualNum NaN <= ManualNum 0.0` (`purs=false`, `pbo=true`) and `ManualNum NaN > ManualNum 0.0` (`purs=true`, `pbo=false`).
- **Root Cause:** `primOrdOperator` and `primOrdImplOperator` in `Semantics/Foreign.purs` unconditionally lowered `OpIsTag Data.Ordering.GT` to `Op2 (op OpGt) a b` even when `op == OpNumberOrd`. Official PureScript `ordNumberImpl` is `x < y ? lt : x === y ? eq : gt`, so `NaN` falls through to `GT`, whereas IEEE-754 `NaN > b` is `false`.
- **Fix (`src/PureScript/Backend/Optimizer/Semantics/Foreign.purs`):** Parameterized `primOrdOperator` and `primOrdImplOperator` via `primOrdIsTag isTotalOrder`. Total orders (`OpBooleanOrd`, `OpIntOrd`, `OpCharOrd`, `OpStringOrd`) continue lowering `OpIsTag GT` directly to `OpGt` (`a > b`). For `OpNumberOrd` (`isTotalOrder = false`), `OpIsTag GT` lowers through `makeLet` on `a` and `b` to `!(a < b) && a /= b`, preserving exact `ordNumberImpl` semantics on `NaN`, static constant folding (`compare (0.0 / 0.0) 0.0 == GT` folds to `true`), and single evaluation of non-trivial operands.
- **Generated-Code Inspection:**
  - Total orders (`Int`, `String`, `Boolean`, `Char`): `const cmpGtInt = a => b => a > b;` (unchanged).
  - `Number`: `const cmpGtNum = a => b => !(a < b) && a !== b;`, `const cmpNotGtNum = a => b => !(!(a < b) && a !== b);`, and non-trivial `nonDupGt` binds each operand once (`const $0 = opaqueNum(k)(a); const $1 = opaqueNum(k)(b); return !($0 < $1) && $0 !== $1;`).
- **Permanent Regression Tests:** Added to [test/pass-confluence.mjs](file:///Users/0x1/Documents/htdocs/blitz-24h/fix-pbo/test/pass-confluence.mjs), [tools/corpus/src/Corpus/Types.purs](file:///Users/0x1/Documents/htdocs/blitz-24h/fix-pbo/tools/corpus/src/Corpus/Types.purs), and [tools/corpus/src/Corpus/Primitives.purs](file:///Users/0x1/Documents/htdocs/blitz-24h/fix-pbo/tools/corpus/src/Corpus/Primitives.purs) (`|nanCmp=...|`, tested unnormalized against official `purs` JS across `full`, `no-opt`, all 27 ablations, and all 12 confluence schedules).

### 5.3 Canonical Right-Associated `EffectBind` Flattening on `STRef.modify` in `> 4000`-Node ST DFAs

- **Before-Fix Repro:** On a `> 4000`-node ST DFA containing `v <- STRef.modify incInt r`, `rebuildChunkContinuation` quoted `SemEffectBind` directly onto the LHS of the outer `EffectBind` (`nestedLhsEffectBinds = 1`), causing `backend-es` to emit an extra IIFE closure `const v = (() => { const $0 = r; return r = $0 + 1 | 0; })();`.
- **Root Cause:** `isPureEffectCtor` accepted `SemEffectBind`, and `rebuildChunkContinuation` quoted `letVal` directly as `ebAct'` instead of right-associating nested `SemEffectBind`s.
- **Fix (`src/PureScript/Backend/Optimizer/Semantics.purs`):** Updated `optimizeChunk` to allocate strictly contiguous output De Bruijn levels via `nextLevel c` (separating input depth `e.localsSize` from output depth `c.currentLevel` via `bindChunkParams`), and added right-associative `flattenEffectBind` plus an airtight `isNestedEffectBind` guard so `rebuildChunkContinuation` never places an `EffectBind` on the LHS of another `EffectBind`.
- **Generated-Code Inspection:** `probeStModifyBig` and `deferredModify` now emit flat sequential statements (`const $0 = r; const v = r = $0 + 1 | 0;`) with `nestedLhsEffectBinds = 0`, 0 `bindST` calls, 0 `STRef.modify` IIFE closures, 100% contiguous De Bruijn levels, and exact runtime parity vs official `purs` JS and `no-opt` across `Int`, `Number` (`0.0`, `-0.0`, `NaN`, `+Inf`), `String`, `Boolean`, top-level `fn`, inline lambda, computed `fn`, and deferred `ST` actions run twice.
- **Permanent Regression Test:** Added IR invariant validator (`validateIrInvariants`) and full `STRef.modify` `> 4000`-node suite in [test/st-dfa-inline-cliff.mjs](file:///Users/0x1/Documents/htdocs/blitz-24h/fix-pbo/test/st-dfa-inline-cliff.mjs).

---

## 6. Full Test & Verification Results

All commands were executed inside `/Users/0x1/Documents/htdocs/blitz-24h/fix-pbo` with `CARGO_BUILD_JOBS=2 GOMAXPROCS=2 RAYON_NUM_THREADS=2`:

| Suite / Command | Result | Key Metrics |
|---|---|---|
| `spago build --offline` | **PASS** | 0 warnings, 0 errors |
| `npm run test:all` | **55/55 PASS** (0 failed, 10.5s) | 53 standalone `.mjs` tests (including `pass-confluence.mjs` 9/9, `st-dfa-inline-cliff.mjs` 5/5, `branch-dist-duplication-guard.mjs`) + `purs:Test.App` + `rust:cargo-test` |
| `npm run check:ablation` | **PASS** (0 semantic bugs, 0 convergence issues) | 27 passes on 175-module corpus; `full` focus: `6729` IR, `391` allocs, `553` closures, `81805` JS bytes, `hash=fcb2bc90f6e5d638`; 0 diffs vs official `purs` JS |
| `npm run check:confluence` | **PASS** (0 semantic bugs, 0 convergence issues) | 12 seeded schedules (`seed=20260401`); 8/12 exact focus confluence (`fcb2bc90f6e5d638`), 4/12 GRIN staged ordering opportunities |
| `npm run check:mutants` | **8/8 CAUGHT** | `num-assoc`, `int-sub-assoc`, `flip-cond-bool`, `negate-zero-sub`, `drop-effect-bind-order`, `eta-drop-arg-check`, `unpack-array-reverse`, `cond-istag-drop-eq` |
| End-to-end `purs` JS oracle checks (including `OrdProbe`, `OrdTotalProbe`, `StModProbe`, and 9 adversarial leak handlers) | **PASS (0 diffs)** | Verified `dfa8`, `dfa14`, `comb26`, `multiUseControl`, `eqRec40`, `singleFuse`, `chainMaybe2/4/6`, `chainDirectMaybe2/4/6`, `chainEither4/6`, `chainMultiType4`, `OrdProbe`, `OrdTotalProbe`, `StModProbe` against `/opt/homebrew/bin/purs` |

---

## 7. Remaining Items & Merge Notes

### Remaining Upstream / Out-of-Scope Items

- **`mu` frontend `-0.0` literal serialization:** Upstream `/Users/0x1/Documents/htdocs/mu/bin/mu` serializes literal `-0.0` as `0.0` in `tcorefn` JSON (read-only upstream; PBO and `backend-es` preserve `-0.0` once constructed via `negate 0.0` or `(-1.0) * 0.0`).
- **Backend-specific codegen items in `purs-csv` / `purs-toml` reports:** Go/Rust/PHP/Python backend bugs (`gopurs` cold-branch outliner, `purust` `Arc::clone` / `--threaded` / `STRef Boolean`, `phpurs` `Ord String` / `showNumberImpl` / `-0.0` printer, `pypurs` `STRef` boxing) belong to their respective backend tracks, not PBO.
- **Chantier 4A future opportunity:** Disjoint-tag hoisting above `size > 128` and `P2a` phase-ordering (`shouldInlineLet` vs `RewriteDistBranchesLetBinding`) remain optional future optimizations documented in `PBO_ABLATION_CONFLUENCE_REPORT.md`.

### Merge Notes for `blitz-fix/pbo`

Branch `blitz-fix/pbo` is cleanly based on `faaa1e9` (`origin/main`) with atomic, verified commits:

1. `e85fd8c` `test: unify PBO test:all runner and update stale test harnesses`
2. `3bfcc9b` `fix(pbo,backend-es): port 11 semantic fixes for IEEE-754, Int32, unary negation, Euclidean intMod, and tcorefn Typed unwrapping`
3. `199021e` `feat(verify): port 27-pass ablation/confluence harness, CI gate, and multi-type corpus`
4. `aff2eee` `perf(semantics): exempt linear continuation lambdas from inlineWeight and flatten large ST/Effect DFAs in optimizeChunk`
5. `b93747b` `perf(semantics): guard shouldDistributeBranches against exponential branch duplication in chained Maybe/Either binds`
6. `1cdb195` `docs: add FIX_REPORT.md for blitz-fix/pbo`
7. Hardening commit: `fix(semantics,foreign): guard rebuildChunkContinuation probe leaks, right-associate EffectBind flattening, and preserve Number compare NaN GT semantics`

Merge cleanly via fast-forward or standard merge onto `main` (`faaa1e9`). Note: `spago.lock` and `spago.yaml` were intentionally left untouched at `faaa1e9` to avoid Spago 1.0.3 lockfile churn.
