// Reusable PBO Pass Instrumentation, Compilation, Metrics, and Oracle Harness.
//
// Instruments a temporary ESM copy of the Semantics reverse-dependency closure
// from `output/` (zero changes and zero overhead to production `src/`),
// compiles the multi-type PureScript corpus with both official `purs` (ground-
// truth JS oracle) and `mu` (typed tcorefn), runs PBO + backend-es under any
// pass ablation / pass-order / staged random-pipeline configuration, and
// measures exact deterministic IR metrics + bit-for-bit runtime parity.

import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import {
  copyFileSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { extname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

export const REPO_ROOT = fileURLToPath(new URL("../", import.meta.url));
export const DEFAULT_CORPUS_DIR = join(REPO_ROOT, "tools", "corpus", "src");
export const PURS_BIN = "/opt/homebrew/bin/purs";
export const MU_BIN = "/Users/0x1/Documents/htdocs/mu/bin/mu";

export const CORPUS_PACKAGES = [
  "prelude-6.0.3",
  "maybe-6.0.1",
  "either-6.1.1",
  "tuples-7.0.1",
  "arrays-7.3.1",
  "foldable-traversable-6.0.1",
  "control-6.0.1",
  "invariant-6.0.1",
  "bifunctors-6.1.1",
  "functors-5.0.1",
  "distributive-6.0.1",
  "contravariant-6.0.1",
  "profunctor-6.0.2",
  "profunctor-lenses-8.1.0",
  "identity-6.0.1",
  "const-6.0.1",
  "newtype-5.0.1",
  "safe-coerce-2.0.1",
  "unsafe-coerce-6.0.1",
  "type-equality-4.0.2",
  "typelevel-prelude-7.0.1",
  "record-4.0.1",
  "functions-6.0.1",
  "partial-4.0.1",
  "effect-4.0.1",
  "console-6.1.1",
  "refs-6.0.1",
  "exceptions-6.1.1",
  "st-6.2.1",
  "strings-6.1.0",
  "integers-6.0.2",
  "numbers-9.0.2",
  "orders-6.0.1",
  "enums-6.0.2",
  "unfoldable-6.0.1",
  "nonempty-7.0.1",
  "lists-7.0.1",
  "tailrec-6.1.1",
  "transformers-6.1.1",
  "exists-6.0.1",
  "foreign-object-4.1.1",
  "ordered-collections-3.3.0",
  "gen-4.0.1",
  "lazy-6.0.1",
];

// Complete catalog of 27 real PBO passes across pipeline and Semantics layers.
export const PASS_CATALOG = [
  // Macro pipeline passes (5)
  { id: "monomorphize", group: "pipeline", description: "Whole-program monomorphization & DPE (Monomorphize.purs)" },
  { id: "defaultDirectives", group: "pipeline", description: "Default @inline directive table (Directives.Defaults)" },
  { id: "foreignSemantics", group: "pipeline", description: "Core + ES foreign intrinsic lowering & constant folding" },
  { id: "releaseProfile", group: "pipeline", description: "Release cross-module heuristic inlining (vs Dev profile)" },
  { id: "multiRoundFixpoint", group: "pipeline", description: "Iterated rewrite fixpoint (vs single-round eval+quote)" },

  // `build` Let rewrite rules (9, priority-reorderable)
  { id: "inlineLet", group: "build-let", description: "shouldInlineLet -> RewriteInline (dead/trivial/single-use/lambda let inlining)" },
  { id: "uncurryAbs", group: "build-let", description: "shouldUncurryAbs -> RewriteUncurry (currently stubbed Nothing in Semantics.purs)" },
  { id: "unpackRecord", group: "build-let", description: "shouldUnpackRecord -> RewriteUnpackOp UnpackRecord" },
  { id: "unpackUpdate", group: "build-let", description: "shouldUnpackUpdate -> RewriteUnpackOp UnpackUpdate" },
  { id: "unpackCtor", group: "build-let", description: "shouldUnpackCtor -> RewriteUnpackOp UnpackData" },
  { id: "unpackArray", group: "build-let", description: "shouldUnpackArray -> RewriteUnpackOp UnpackArray" },
  { id: "distBranchesLet", group: "build-let", description: "shouldDistributeBranches -> RewriteDistBranchesLet (full-body case-of-case)" },
  { id: "distBranchesLetBinding", group: "build-let", description: "shouldDistributeBranches -> RewriteDistBranchesLetBinding (mid-let case-of-case)" },
  { id: "etaReduce", group: "build-let", description: "shouldEtaReduce (\\x -> f x => f)" },

  // `build` Branch-op & structural passes (4)
  { id: "distBranchesOp", group: "build-struct", description: "RewriteDistBranchesOp (apps, accessors, primops across branches)" },
  { id: "effectSimplify", group: "build-struct", description: "EffectBind/EffectPure/EffectDefer monad-law simplifications in build" },
  { id: "appAbsMerge", group: "build-struct", description: "App/Abs flattening and double-negation elimination in build" },
  { id: "deadLetQuote", group: "build-struct", description: "isDeadEliminableSem dead SemLet placeholder pruning during quote" },

  // `buildBranchCond` conditional rules (4, priority-reorderable)
  { id: "condIsTag", group: "build-cond", description: "simplifyCondIsTag (redundant tag check elimination)" },
  { id: "condBoolean", group: "build-cond", description: "simplifyCondBoolean (boolean branch -> && / || / not / ident)" },
  { id: "condLiftAnd", group: "build-cond", description: "simplifyCondLiftAnd (nested if with shared else -> &&)" },
  { id: "condRedundantElse", group: "build-cond", description: "simplifyCondRedundantElse (if c then a else if !c then b ...)" },

  // Semantic evaluation & cross-module fast-path passes (5)
  { id: "externInlineHeuristic", group: "sem-eval", description: "shouldInlineExtern{App,Reference,Accessor} heuristic cross-module inlining" },
  { id: "externInlineLiteral", group: "sem-eval", description: "shouldInlineExternLiteral cross-module literal propagation" },
  { id: "identityFastPath", group: "sem-eval", description: "isIdentityImplementation fast-path newtype/identity erasure" },
  { id: "classAccessorFastPath", group: "sem-eval", description: "classAccessorField direct known-instance dictionary method projection" },
  { id: "assocOp", group: "sem-eval", description: "isAssocPrimOp associative operator reassociation (Int/String/Array/Boolean)" },
];

export const DEFAULT_LET_ORDER = [
  "inlineLet",
  "uncurryAbs",
  "unpackRecord",
  "unpackUpdate",
  "unpackCtor",
  "unpackArray",
  "distBranches",
  "etaReduce",
];

export const DEFAULT_COND_ORDER = [
  "condIsTag",
  "condBoolean",
  "condLiftAnd",
  "condRedundantElse",
];

export const MUTANT_CATALOG = [
  {
    id: "num-assoc",
    pass: "assocOp",
    description: "Marks OpNumberNum OpAdd as associative (violates IEEE-754 non-associativity).",
  },
  {
    id: "int-sub-assoc",
    pass: "assocOp",
    description: "Marks OpIntNum OpSubtract as associative (turns a - (b - c) into (a - b) - c).",
  },
  {
    id: "flip-cond-bool",
    pass: "condBoolean",
    description: "Replaces `if c then false else true` with `c` instead of `not c`.",
  },
  {
    id: "negate-zero-sub",
    pass: "evalPrimOp",
    description: "Replaces `negateNumber x` with `0 - x` (destroys -0.0 sign on +0.0).",
  },
  {
    id: "drop-effect-bind-order",
    pass: "effectSimplify",
    description: "Drops `EffectBind` left action when simplifying `EffectBind (EffectDefer a) b`.",
  },
  {
    id: "eta-drop-arg-check",
    pass: "etaReduce",
    description: "Drops `isSameArg` in shouldEtaReduce (reduces `\\x y -> f y x` to `f`).",
  },
  {
    id: "unpack-array-reverse",
    pass: "unpackArray",
    description: "Reverses unpacked array literal elements in shouldUnpackArray.",
  },
  {
    id: "cond-istag-drop-eq",
    pass: "condIsTag",
    description: "Drops `x1 == x2` scrutinee equality check in simplifyCondIsTag.",
  },
];

// Deterministic xorshift32 PRNG.
export function makeRng(seed) {
  let state = (seed >>> 0) || 0x9e3779b9;
  return {
    nextU32() {
      state ^= (state << 13) >>> 0;
      state ^= state >>> 17;
      state ^= (state << 5) >>> 0;
      return state >>> 0;
    },
    nextInt(max) {
      return this.nextU32() % max;
    },
    shuffle(items) {
      const arr = items.slice();
      for (let i = arr.length - 1; i > 0; i--) {
        const j = this.nextInt(i + 1);
        [arr[i], arr[j]] = [arr[j], arr[i]];
      }
      return arr;
    },
  };
}

export function defaultPassConfig(overrides = {}) {
  const enabled = {};
  for (const p of PASS_CATALOG) enabled[p.id] = true;
  if (overrides.enabled) Object.assign(enabled, overrides.enabled);
  return {
    name: overrides.name || "full",
    enabled,
    letOrder: overrides.letOrder || DEFAULT_LET_ORDER.slice(),
    condOrder: overrides.condOrder || DEFAULT_COND_ORDER.slice(),
    distBranchesPreference: overrides.distBranchesPreference || "let-binding-first",
    stagedSchedule: overrides.stagedSchedule || null,
    mutant: overrides.mutant || null,
    rewriteLimit: overrides.rewriteLimit ?? 200,
  };
}

export function noOptPassConfig() {
  const enabled = {};
  for (const p of PASS_CATALOG) enabled[p.id] = false;
  return defaultPassConfig({
    name: "no-opt",
    enabled,
    rewriteLimit: 1,
  });
}

function collectPursFiles(dir) {
  const out = [];
  if (!existsSync(dir)) return out;
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = join(dir, entry.name);
    if (entry.isDirectory()) out.push(...collectPursFiles(full));
    else if (entry.name.endsWith(".purs")) out.push(full);
  }
  return out.sort();
}

function hashCorpusFiles(files) {
  const h = createHash("sha256");
  for (const f of files) {
    h.update(f);
    h.update("\0");
    h.update(readFileSync(f));
    h.update("\0");
  }
  return h.digest("hex").slice(0, 16);
}

// Compiles the multi-type corpus with both official `purs` (ground-truth JS)
// and `mu` (tcorefn), caching by content hash under /tmp so repeated runs are fast.
export function compileCorpus(corpusDir = DEFAULT_CORPUS_DIR) {
  const corpusFiles = collectPursFiles(corpusDir);
  if (corpusFiles.length === 0) {
    throw new Error(`No .purs files found under ${corpusDir}`);
  }
  const pkgFiles = [];
  for (const pkg of CORPUS_PACKAGES) {
    const dir = join(REPO_ROOT, ".spago", "p", pkg, "src");
    if (!existsSync(dir)) {
      throw new Error(`Missing spago package directory: ${dir}. Run \`spago build\` first.`);
    }
    pkgFiles.push(...collectPursFiles(dir));
  }
  const allSrcs = [...pkgFiles, ...corpusFiles];
  const hash = hashCorpusFiles(corpusFiles);
  const cacheBase = join(tmpdir(), "pbo-ablation-corpus-cache");
  const cacheRoot = join(cacheBase, hash);
  const outPurs = join(cacheRoot, "out-purs");
  const outMu = join(cacheRoot, "out-mu");
  const stamp = join(cacheRoot, "ready.json");

  if (!existsSync(stamp)) {
    mkdirSync(cacheBase, { recursive: true });
    const tmpRoot = mkdtempSync(join(cacheBase, `.tmp-${hash}-`));
    const tmpOutPurs = join(tmpRoot, "out-purs");
    const tmpOutMu = join(tmpRoot, "out-mu");
    const env = {
      ...process.env,
      CARGO_BUILD_JOBS: process.env.CARGO_BUILD_JOBS || "2",
      GOMAXPROCS: process.env.GOMAXPROCS || "2",
      RAYON_NUM_THREADS: process.env.RAYON_NUM_THREADS || "2",
    };

    try {
      const pursRes = spawnSync(PURS_BIN, ["compile", "-g", "js,corefn", "-o", tmpOutPurs, ...allSrcs], {
        cwd: REPO_ROOT,
        env,
        encoding: "utf8",
        timeout: 180_000,
        maxBuffer: 32 * 1024 * 1024,
      });
      if (pursRes.status !== 0) {
        throw new Error(`purs compile failed:\n${pursRes.stdout}\n${pursRes.stderr}`);
      }

      const muRes = spawnSync(MU_BIN, ["compile", ...allSrcs, "-o", tmpOutMu], {
        cwd: REPO_ROOT,
        env,
        encoding: "utf8",
        timeout: 180_000,
        maxBuffer: 32 * 1024 * 1024,
      });
      if (muRes.status !== 0) {
        throw new Error(`mu compile failed:\n${muRes.stdout}\n${muRes.stderr}`);
      }

      writeFileSync(join(tmpRoot, "ready.json"), JSON.stringify({ hash, corpusFiles, moduleCount: allSrcs.length }, null, 2));

      try {
        renameSync(tmpRoot, cacheRoot);
      } catch (renameErr) {
        if (existsSync(stamp)) {
          rmSync(tmpRoot, { recursive: true, force: true });
        } else {
          rmSync(cacheRoot, { recursive: true, force: true });
          renameSync(tmpRoot, cacheRoot);
        }
      }
    } catch (err) {
      rmSync(tmpRoot, { recursive: true, force: true });
      throw err;
    }
  }

  return { hash, cacheRoot, outPurs, outMu, corpusFiles };
}

// Diverse deterministic runtime inputs exercised against every compiled variant.
export const DYNAMIC_INPUT_VECTORS = [
  {
    label: "pos-true-ascii",
    input: { seed: 7, n: 5, zero: 0.0, negZero: -0.0, nan: Number.NaN, inf: Number.POSITIVE_INFINITY, flag: true, text: "alpha" },
  },
  {
    label: "neg-false-unicode",
    input: { seed: -4, n: 3, zero: 0.0, negZero: -0.0, nan: Number.NaN, inf: Number.POSITIVE_INFINITY, flag: false, text: "delta-é🚀" },
  },
  {
    label: "zero-true-beta",
    input: { seed: 0, n: 0, zero: 0.0, negZero: -0.0, nan: Number.NaN, inf: Number.POSITIVE_INFINITY, flag: true, text: "beta" },
  },
  {
    label: "large-false-astral",
    input: { seed: 1023, n: 9, zero: 0.0, negZero: -0.0, nan: Number.NaN, inf: Number.POSITIVE_INFINITY, flag: false, text: "𐐀-gamma-🚀" },
  },
];

export async function runCorpusModule(modulePath) {
  const url = pathToFileURL(modulePath).href + `?t=${Date.now()}_${Math.random().toString(36).slice(2)}`;
  const mod = await import(url);
  const staticOut = mod.runStatic();
  const dynamicOut = {};
  for (const vec of DYNAMIC_INPUT_VECTORS) {
    dynamicOut[vec.label] = mod.runDynamic(vec.input)();
  }
  return { staticOut, dynamicOut };
}

// Builds an isolated temporary ESM mirror of the Semantics reverse-dependency
// closure from `outputDir` with live pass toggles, fire counters, reorderable
// rewrite dispatch, GRIN-style staged random-pipeline scheduling, and opt-in
// mutant hooks.
export async function loadInstrumentedPbo(outputDir = join(REPO_ROOT, "output")) {
  const rev = new Map();
  for (const dir of readdirSync(outputDir)) {
    for (const fileName of ["index.js", "foreign.js"]) {
      const f = join(outputDir, dir, fileName);
      if (!existsSync(f)) continue;
      const src = readFileSync(f, "utf8");
      for (const m of src.matchAll(/from\s+["']\.\.\/([^/"']+)\/index\.js["']/g)) {
        const dep = m[1];
        if (!rev.has(dep)) rev.set(dep, new Set());
        rev.get(dep).add(dir);
      }
    }
  }

  const closure = new Set(["PureScript.Backend.Optimizer.Semantics"]);
  const queue = ["PureScript.Backend.Optimizer.Semantics"];
  while (queue.length) {
    const cur = queue.shift();
    for (const next of rev.get(cur) || []) {
      if (!closure.has(next)) {
        closure.add(next);
        queue.push(next);
      }
    }
  }

  const workDir = mkdtempSync(join(tmpdir(), "pbo-instrumented-"));

  for (const modName of closure) {
    const srcDir = join(outputDir, modName);
    const dstDir = join(workDir, modName);
    mkdirSync(dstDir, { recursive: true });
    for (const entry of readdirSync(srcDir)) {
      if (!entry.endsWith(".js")) continue;
      let code = readFileSync(join(srcDir, entry), "utf8");
      code = code.replace(/from\s+(["'])\.\.\/([^/"']+)\/index\.js\1/g, (full, _q, dep) => {
        if (closure.has(dep)) {
          return `from "../${dep}/index.js"`;
        }
        return `from ${JSON.stringify(pathToFileURL(join(outputDir, dep, "index.js")).href)}`;
      });
      if (modName === "PureScript.Backend.Optimizer.Semantics" && entry === "index.js") {
        code = instrumentSemanticsJs(code);
      }
      writeFileSync(join(dstDir, entry), code);
    }
  }

  const loadFrom = (modName) => {
    const target = closure.has(modName)
      ? join(workDir, modName, "index.js")
      : join(outputDir, modName, "index.js");
    return import(pathToFileURL(target).href);
  };

  const [
    Semantics,
    Builder,
    Convert,
    CoreFn,
    Syntax,
    Sort,
    Directives,
    Defaults,
    Foreign,
    EsForeign,
    Es,
    Monomorphize,
    Usage,
    JsonText,
    Dodo,
    DataMap,
    DataSet,
    DataList,
    DataMaybe,
    DataOrd,
    DataFoldable,
    DataUnfoldable,
    EffectClass,
    DataTuple,
  ] = await Promise.all([
    "PureScript.Backend.Optimizer.Semantics",
    "PureScript.Backend.Optimizer.Builder",
    "PureScript.Backend.Optimizer.Convert",
    "PureScript.Backend.Optimizer.CoreFn",
    "PureScript.Backend.Optimizer.Syntax",
    "PureScript.Backend.Optimizer.CoreFn.Sort",
    "PureScript.Backend.Optimizer.Directives",
    "PureScript.Backend.Optimizer.Directives.Defaults",
    "PureScript.Backend.Optimizer.Semantics.Foreign",
    "PureScript.Backend.Optimizer.Codegen.EcmaScript.Foreign",
    "PureScript.Backend.Optimizer.Codegen.EcmaScript",
    "PureScript.Backend.Optimizer.Monomorphize",
    "PureScript.Backend.Optimizer.CoreFn.Usage",
    "PureScript.Backend.Optimizer.CoreFn.Json.Text",
    "Dodo",
    "Data.Map",
    "Data.Set",
    "Data.List",
    "Data.Maybe",
    "Data.Ord",
    "Data.Foldable",
    "Data.Unfoldable",
    "Effect.Class",
    "Data.Tuple",
  ].map(loadFrom));

  return {
    workDir,
    cleanup() {
      rmSync(workDir, { recursive: true, force: true });
    },
    mods: {
      Semantics,
      Builder,
      Convert,
      CoreFn,
      Syntax,
      Sort,
      Directives,
      Defaults,
      Foreign,
      EsForeign,
      Es,
      Monomorphize,
      Usage,
      JsonText,
      Dodo,
      DataMap,
      DataSet,
      DataList,
      DataMaybe,
      DataOrd,
      DataFoldable,
      DataUnfoldable,
      EffectClass,
      DataTuple,
    },
  };
}

function instrumentSemanticsJs(source) {
  const suffix = `
// === PBO Ablation & Confluence Instrumentation Hooks ===
const __pboAppendNea = Data_Semigroup.append(Data_Array_NonEmpty_Internal.semigroupNonEmptyArray);
const __pboEqLevel = Data_Eq.eq(PureScript_Backend_Optimizer_Syntax.eqLevel);
const __pboEvalBackendExpr = evalBackendExpr;

const __pboOrig = {
  shouldInlineLet,
  shouldUncurryAbs,
  shouldUnpackRecord,
  shouldUnpackUpdate,
  shouldUnpackCtor,
  shouldUnpackArray,
  shouldDistributeBranches,
  shouldDistributeBranchApps,
  shouldDistributeBranchUncurriedApps,
  shouldDistributeBranchAccessor,
  shouldDistributeBranchPrimOp1,
  shouldDistributeBranchPrimOp2L,
  shouldDistributeBranchPrimOp2R,
  shouldEtaReduce,
  simplifyCondIsTag,
  simplifyCondBoolean,
  simplifyCondLiftAnd,
  simplifyCondRedundantElse,
  shouldInlineExternApp,
  shouldInlineExternReference,
  shouldInlineExternAccessor,
  shouldInlineExternLiteral,
  isIdentityImplementation,
  classAccessorField,
  isAssocPrimOp,
  isDeadEliminableSem,
  build,
  buildBranchCond,
  buildBranchList,
  optimize,
  evalPrimOp,
};

let __pboCfg = null;
let __pboStats = null;

function __pboResetStats() {
  __pboStats = {
    fires: Object.create(null),
    roundsTotal: 0,
    maxBindingRounds: 0,
    maxBindingName: "",
    bindingsOptimized: 0,
    nonConvergedBindings: [],
  };
}
__pboResetStats();

function __pboEnabled(id) {
  if (!__pboCfg || !__pboCfg.enabled) return true;
  return __pboCfg.enabled[id] !== false;
}

function __pboFire(id) {
  __pboStats.fires[id] = (__pboStats.fires[id] || 0) + 1;
}

export function __pboSetConfig(cfg) {
  __pboCfg = cfg;
  __pboResetStats();
}

export function __pboGetStats() {
  return {
    fires: { ...__pboStats.fires },
    roundsTotal: __pboStats.roundsTotal,
    maxBindingRounds: __pboStats.maxBindingRounds,
    maxBindingName: __pboStats.maxBindingName,
    bindingsOptimized: __pboStats.bindingsOptimized,
    nonConvergedBindings: __pboStats.nonConvergedBindings.slice(),
  };
}

shouldInlineLet = function (ctx) {
  return function (level) {
    return function (a) {
      return function (b) {
        if (!__pboEnabled("inlineLet")) return false;
        const ok = __pboOrig.shouldInlineLet(ctx)(level)(a)(b);
        if (ok) __pboFire("inlineLet");
        return ok;
      };
    };
  };
};

shouldUncurryAbs = function (ident) {
  return function (level) {
    return function (a) {
      return function (b) {
        if (!__pboEnabled("uncurryAbs")) return Data_Maybe.Nothing.value;
        const res = __pboOrig.shouldUncurryAbs(ident)(level)(a)(b);
        if (res instanceof Data_Maybe.Just) __pboFire("uncurryAbs");
        return res;
      };
    };
  };
};

shouldUnpackRecord = function (ident) {
  return function (level) {
    return function (a) {
      return function (b) {
        if (!__pboEnabled("unpackRecord")) return Data_Maybe.Nothing.value;
        const res = __pboOrig.shouldUnpackRecord(ident)(level)(a)(b);
        if (res instanceof Data_Maybe.Just) __pboFire("unpackRecord");
        return res;
      };
    };
  };
};

shouldUnpackUpdate = function (ident) {
  return function (level) {
    return function (a) {
      return function (b) {
        if (!__pboEnabled("unpackUpdate")) return Data_Maybe.Nothing.value;
        const res = __pboOrig.shouldUnpackUpdate(ident)(level)(a)(b);
        if (res instanceof Data_Maybe.Just) __pboFire("unpackUpdate");
        return res;
      };
    };
  };
};

shouldUnpackCtor = function (ident) {
  return function (level) {
    return function (a) {
      return function (b) {
        if (!__pboEnabled("unpackCtor")) return Data_Maybe.Nothing.value;
        const res = __pboOrig.shouldUnpackCtor(ident)(level)(a)(b);
        if (res instanceof Data_Maybe.Just) __pboFire("unpackCtor");
        return res;
      };
    };
  };
};

shouldUnpackArray = function (ident) {
  return function (level) {
    return function (a) {
      return function (b) {
        if (!__pboEnabled("unpackArray")) return Data_Maybe.Nothing.value;
        const res = __pboOrig.shouldUnpackArray(ident)(level)(a)(b);
        if (res instanceof Data_Maybe.Just) {
          __pboFire("unpackArray");
          if (
            __pboCfg && __pboCfg.mutant === "unpack-array-reverse" &&
            res.value0 instanceof ExprRewrite &&
            res.value0.value1 instanceof RewriteUnpackOp &&
            res.value0.value1.value2 instanceof UnpackArray
          ) {
            const rw = res.value0.value1;
            const reversed = rw.value2.value0.slice().reverse();
            return new Data_Maybe.Just(
              new ExprRewrite(res.value0.value0, new RewriteUnpackOp(rw.value0, rw.value1, new UnpackArray(reversed), rw.value3))
            );
          }
        }
        return res;
      };
    };
  };
};

shouldDistributeBranches = function (ident) {
  return function (level) {
    return function (a) {
      return function (body) {
        const allowLet = __pboEnabled("distBranchesLet");
        const allowBinding = __pboEnabled("distBranchesLetBinding");
        if (!allowLet && !allowBinding) return Data_Maybe.Nothing.value;
        const res = __pboOrig.shouldDistributeBranches(ident)(level)(a)(body);
        if (!(res instanceof Data_Maybe.Just)) return res;
        const rw = res.value0.value1;
        const preferLetFirst = __pboCfg && __pboCfg.distBranchesPreference === "let-first";
        if (rw instanceof RewriteDistBranchesLetBinding) {
          if (allowBinding && !(preferLetFirst && allowLet && analysisOf(body).size <= 128)) {
            __pboFire("distBranchesLetBinding");
            return res;
          }
          if (allowLet && analysisOf(body).size <= 128) {
            __pboFire("distBranchesLet");
            return new Data_Maybe.Just(
              new ExprRewrite(res.value0.value0, new RewriteDistBranchesLet(ident, level, rw.value2, rw.value3, body))
            );
          }
          return Data_Maybe.Nothing.value;
        }
        if (rw instanceof RewriteDistBranchesLet) {
          if (!allowLet) return Data_Maybe.Nothing.value;
          __pboFire("distBranchesLet");
          return res;
        }
        return res;
      };
    };
  };
};

shouldEtaReduce = function (level1) {
  return function (binding) {
    return function (body) {
      if (!__pboEnabled("etaReduce")) return Data_Maybe.Nothing.value;
      if (__pboCfg && __pboCfg.mutant === "eta-drop-arg-check") {
        const uBody = untypedExpr(body);
        if (uBody instanceof ExprSyntax && uBody.value1 instanceof PureScript_Backend_Optimizer_Syntax.Abs) {
          const uInner = untypedExpr(uBody.value1.value1);
          if (uInner instanceof ExprSyntax && uInner.value1 instanceof PureScript_Backend_Optimizer_Syntax.App) {
            const uFn = untypedExpr(uInner.value1.value0);
            if (
              uFn instanceof ExprSyntax &&
              uFn.value1 instanceof PureScript_Backend_Optimizer_Syntax.Local &&
              __pboEqLevel(level1)(uFn.value1.value1) &&
              uBody.value1.value0.length === uInner.value1.value1.length
            ) {
              __pboFire("etaReduce");
              return new Data_Maybe.Just(binding);
            }
          }
        }
      }
      const res = __pboOrig.shouldEtaReduce(level1)(binding)(body);
      if (res instanceof Data_Maybe.Just) __pboFire("etaReduce");
      return res;
    };
  };
};

function __wrapDistOp(origFn, arity) {
  const wrap = (args) => {
    if (args.length < arity) return (x) => wrap([...args, x]);
    if (!__pboEnabled("distBranchesOp")) return Data_Maybe.Nothing.value;
    let cur = origFn;
    for (const a of args) cur = cur(a);
    if (cur instanceof Data_Maybe.Just) __pboFire("distBranchesOp");
    return cur;
  };
  return wrap([]);
}

shouldDistributeBranchApps = __wrapDistOp(__pboOrig.shouldDistributeBranchApps, 4);
shouldDistributeBranchUncurriedApps = __wrapDistOp(__pboOrig.shouldDistributeBranchUncurriedApps, 4);
shouldDistributeBranchAccessor = __wrapDistOp(__pboOrig.shouldDistributeBranchAccessor, 4);
shouldDistributeBranchPrimOp1 = __wrapDistOp(__pboOrig.shouldDistributeBranchPrimOp1, 4);
shouldDistributeBranchPrimOp2L = __wrapDistOp(__pboOrig.shouldDistributeBranchPrimOp2L, 5);
shouldDistributeBranchPrimOp2R = __wrapDistOp(__pboOrig.shouldDistributeBranchPrimOp2R, 5);

simplifyCondIsTag = function (ctx) {
  return function (pair) {
    return function (def) {
      if (!__pboEnabled("condIsTag")) return Data_Maybe.Nothing.value;
      if (__pboCfg && __pboCfg.mutant === "cond-istag-drop-eq") {
        const p1 = untypedExpr(pair.value0);
        const p2 = untypedExpr(pair.value1);
        const uDef = untypedExpr(def);
        if (
          p1 instanceof ExprSyntax && p1.value1 instanceof PureScript_Backend_Optimizer_Syntax.PrimOp &&
          p1.value1.value0 instanceof PureScript_Backend_Optimizer_Syntax.Op1 &&
          p1.value1.value0.value0 instanceof PureScript_Backend_Optimizer_Syntax.OpIsTag &&
          p2 instanceof ExprSyntax && p2.value1 instanceof PureScript_Backend_Optimizer_Syntax.Lit &&
          p2.value1.value0 instanceof PureScript_Backend_Optimizer_CoreFn.LitBoolean &&
          !p2.value1.value0.value0 &&
          uDef instanceof ExprSyntax && uDef.value1 instanceof PureScript_Backend_Optimizer_Syntax.PrimOp &&
          uDef.value1.value0 instanceof PureScript_Backend_Optimizer_Syntax.Op1 &&
          uDef.value1.value0.value0 instanceof PureScript_Backend_Optimizer_Syntax.OpIsTag
        ) {
          __pboFire("condIsTag");
          return new Data_Maybe.Just(def);
        }
      }
      const res = __pboOrig.simplifyCondIsTag(ctx)(pair)(def);
      if (res instanceof Data_Maybe.Just) __pboFire("condIsTag");
      return res;
    };
  };
};

simplifyCondBoolean = function (ctx) {
  return function (pair) {
    return function (other) {
      if (!__pboEnabled("condBoolean")) return Data_Maybe.Nothing.value;
      if (__pboCfg && __pboCfg.mutant === "flip-cond-bool") {
        const v1 = untypedExpr(other);
        const v2 = untypedExpr(pair.value1);
        if (
          v2 instanceof ExprSyntax && v2.value1 instanceof PureScript_Backend_Optimizer_Syntax.Lit &&
          v2.value1.value0 instanceof PureScript_Backend_Optimizer_CoreFn.LitBoolean &&
          v1 instanceof ExprSyntax && v1.value1 instanceof PureScript_Backend_Optimizer_Syntax.Lit &&
          v1.value1.value0 instanceof PureScript_Backend_Optimizer_CoreFn.LitBoolean &&
          !v2.value1.value0.value0 && v1.value1.value0.value0
        ) {
          __pboFire("condBoolean");
          return new Data_Maybe.Just(pair.value0);
        }
      }
      const res = __pboOrig.simplifyCondBoolean(ctx)(pair)(other);
      if (res instanceof Data_Maybe.Just) __pboFire("condBoolean");
      return res;
    };
  };
};

simplifyCondLiftAnd = function (ctx) {
  return function (pair) {
    return function (def1) {
      if (!__pboEnabled("condLiftAnd")) return Data_Maybe.Nothing.value;
      const res = __pboOrig.simplifyCondLiftAnd(ctx)(pair)(def1);
      if (res instanceof Data_Maybe.Just) __pboFire("condLiftAnd");
      return res;
    };
  };
};

simplifyCondRedundantElse = function (ctx) {
  return function (pair) {
    return function (def) {
      if (!__pboEnabled("condRedundantElse")) return Data_Maybe.Nothing.value;
      const res = __pboOrig.simplifyCondRedundantElse(ctx)(pair)(def);
      if (res instanceof Data_Maybe.Just) __pboFire("condRedundantElse");
      return res;
    };
  };
};

shouldInlineExternApp = function (env) {
  return function (isNonRec) {
    return function (qual) {
      return function (an) {
        return function (body) {
          return function (args) {
            if (!__pboEnabled("externInlineHeuristic")) return false;
            const ok = __pboOrig.shouldInlineExternApp(env)(isNonRec)(qual)(an)(body)(args);
            if (ok) __pboFire("externInlineHeuristic");
            return ok;
          };
        };
      };
    };
  };
};

shouldInlineExternReference = function (qual) {
  return function (an) {
    return function (expr) {
      if (!__pboEnabled("externInlineHeuristic")) return false;
      const ok = __pboOrig.shouldInlineExternReference(qual)(an)(expr);
      if (ok) __pboFire("externInlineHeuristic");
      return ok;
    };
  };
};

shouldInlineExternAccessor = function (qual) {
  return function (an) {
    return function (expr) {
      return function (acc) {
        if (!__pboEnabled("externInlineHeuristic")) return false;
        const ok = __pboOrig.shouldInlineExternAccessor(qual)(an)(expr)(acc);
        if (ok) __pboFire("externInlineHeuristic");
        return ok;
      };
    };
  };
};

shouldInlineExternLiteral = function (lit) {
  if (!__pboEnabled("externInlineLiteral")) return false;
  const ok = __pboOrig.shouldInlineExternLiteral(lit);
  if (ok) __pboFire("externInlineLiteral");
  return ok;
};

isIdentityImplementation = function (expr) {
  if (!__pboEnabled("identityFastPath")) return false;
  const ok = __pboOrig.isIdentityImplementation(expr);
  if (ok) __pboFire("identityFastPath");
  return ok;
};

classAccessorField = function (expr) {
  if (!__pboEnabled("classAccessorFastPath")) return Data_Maybe.Nothing.value;
  const res = __pboOrig.classAccessorField(expr);
  if (res instanceof Data_Maybe.Just) __pboFire("classAccessorFastPath");
  return res;
};

isAssocPrimOp = function (op) {
  if (__pboCfg && __pboCfg.mutant === "num-assoc") {
    if (op instanceof PureScript_Backend_Optimizer_Syntax.OpNumberNum && op.value0 instanceof PureScript_Backend_Optimizer_Syntax.OpAdd) {
      __pboFire("assocOp");
      return true;
    }
  }
  if (__pboCfg && __pboCfg.mutant === "int-sub-assoc") {
    if (op instanceof PureScript_Backend_Optimizer_Syntax.OpIntNum && op.value0 instanceof PureScript_Backend_Optimizer_Syntax.OpSubtract) {
      __pboFire("assocOp");
      return true;
    }
  }
  if (!__pboEnabled("assocOp")) return false;
  const ok = __pboOrig.isAssocPrimOp(op);
  if (ok) __pboFire("assocOp");
  return ok;
};

isDeadEliminableSem = function (sem) {
  if (!__pboEnabled("deadLetQuote")) return false;
  const ok = __pboOrig.isDeadEliminableSem(sem);
  if (ok) __pboFire("deadLetQuote");
  return ok;
};

evalPrimOp = function (env) {
  return function (op) {
    if (__pboCfg && __pboCfg.mutant === "negate-zero-sub") {
      if (
        op instanceof PureScript_Backend_Optimizer_Syntax.Op1 &&
        op.value0 instanceof PureScript_Backend_Optimizer_Syntax.OpNumberNegate
      ) {
        const arg = deref(op.value1);
        if (arg instanceof NeutLit && arg.value0 instanceof PureScript_Backend_Optimizer_CoreFn.LitNumber) {
          return new NeutLit(new PureScript_Backend_Optimizer_CoreFn.LitNumber(0.0 - arg.value0.value0));
        }
      }
    }
    return __pboOrig.evalPrimOp(env)(op);
  };
};

// Reorderable + ablatable build() supporting arbitrary letOrder priority permutations.
build = function (ctx) {
  return function (v) {
    if (__pboEnabled("appAbsMerge")) {
      if (v instanceof PureScript_Backend_Optimizer_Syntax.App && v.value0 instanceof ExprSyntax && v.value0.value1 instanceof PureScript_Backend_Optimizer_Syntax.App) {
        __pboFire("appAbsMerge");
        return build(ctx)(new PureScript_Backend_Optimizer_Syntax.App(v.value0.value1.value0, __pboAppendNea(v.value0.value1.value1)(v.value1)));
      }
      if (v instanceof PureScript_Backend_Optimizer_Syntax.Abs && v.value1 instanceof ExprSyntax && v.value1.value1 instanceof PureScript_Backend_Optimizer_Syntax.Abs) {
        __pboFire("appAbsMerge");
        return build(ctx)(new PureScript_Backend_Optimizer_Syntax.Abs(__pboAppendNea(v.value0)(v.value1.value1.value0), v.value1.value1.value1));
      }
      if (
        v instanceof PureScript_Backend_Optimizer_Syntax.PrimOp &&
        v.value0 instanceof PureScript_Backend_Optimizer_Syntax.Op1 &&
        v.value0.value0 instanceof PureScript_Backend_Optimizer_Syntax.OpBooleanNot &&
        v.value0.value1 instanceof ExprSyntax &&
        v.value0.value1.value1 instanceof PureScript_Backend_Optimizer_Syntax.PrimOp &&
        v.value0.value1.value1.value0 instanceof PureScript_Backend_Optimizer_Syntax.Op1 &&
        v.value0.value1.value1.value0.value0 instanceof PureScript_Backend_Optimizer_Syntax.OpBooleanNot
      ) {
        __pboFire("appAbsMerge");
        return v.value0.value1.value1.value0.value1;
      }
    }

    if (v instanceof PureScript_Backend_Optimizer_Syntax.Let) {
      const order = (__pboCfg && __pboCfg.letOrder) || [
        "inlineLet", "uncurryAbs", "unpackRecord", "unpackUpdate",
        "unpackCtor", "unpackArray", "distBranches", "etaReduce",
      ];
      for (const rule of order) {
        if (rule === "inlineLet") {
          if (shouldInlineLet(ctx)(v.value1)(v.value2)(v.value3)) {
            return rewriteInline(v.value0)(v.value1)(v.value2)(v.value3);
          }
        } else if (rule === "uncurryAbs") {
          const r = shouldUncurryAbs(v.value0)(v.value1)(v.value2)(v.value3);
          if (r instanceof Data_Maybe.Just) return r.value0;
        } else if (rule === "unpackRecord") {
          const r = shouldUnpackRecord(v.value0)(v.value1)(v.value2)(v.value3);
          if (r instanceof Data_Maybe.Just) return r.value0;
        } else if (rule === "unpackUpdate") {
          const r = shouldUnpackUpdate(v.value0)(v.value1)(v.value2)(v.value3);
          if (r instanceof Data_Maybe.Just) return r.value0;
        } else if (rule === "unpackCtor") {
          const r = shouldUnpackCtor(v.value0)(v.value1)(v.value2)(v.value3);
          if (r instanceof Data_Maybe.Just) return r.value0;
        } else if (rule === "unpackArray") {
          const r = shouldUnpackArray(v.value0)(v.value1)(v.value2)(v.value3);
          if (r instanceof Data_Maybe.Just) return r.value0;
        } else if (rule === "distBranches") {
          const r = shouldDistributeBranches(v.value0)(v.value1)(v.value2)(v.value3);
          if (r instanceof Data_Maybe.Just) return r.value0;
        } else if (rule === "etaReduce") {
          const r = shouldEtaReduce(v.value1)(v.value2)(v.value3);
          if (r instanceof Data_Maybe.Just) return r.value0;
        }
      }
      return buildDefault(ctx)(v);
    }

    if (v instanceof PureScript_Backend_Optimizer_Syntax.App) {
      const inner = untypedExpr(v.value0);
      if (inner instanceof ExprSyntax && inner.value1 instanceof PureScript_Backend_Optimizer_Syntax.Branch) {
        const r = shouldDistributeBranchApps(analysisOf(v.value0))(inner.value1.value0)(inner.value1.value1)(v.value1);
        if (r instanceof Data_Maybe.Just) return r.value0;
      }
    } else if (v instanceof PureScript_Backend_Optimizer_Syntax.UncurriedApp) {
      const inner = untypedExpr(v.value0);
      if (inner instanceof ExprSyntax && inner.value1 instanceof PureScript_Backend_Optimizer_Syntax.Branch) {
        const r = shouldDistributeBranchUncurriedApps(analysisOf(v.value0))(inner.value1.value0)(inner.value1.value1)(v.value1);
        if (r instanceof Data_Maybe.Just) return r.value0;
      }
    } else if (v instanceof PureScript_Backend_Optimizer_Syntax.Accessor) {
      const inner = untypedExpr(v.value0);
      if (inner instanceof ExprSyntax && inner.value1 instanceof PureScript_Backend_Optimizer_Syntax.Branch) {
        const r = shouldDistributeBranchAccessor(analysisOf(v.value0))(inner.value1.value0)(inner.value1.value1)(v.value1);
        if (r instanceof Data_Maybe.Just) return r.value0;
      }
    } else if (v instanceof PureScript_Backend_Optimizer_Syntax.PrimOp) {
      if (v.value0 instanceof PureScript_Backend_Optimizer_Syntax.Op1) {
        const inner = untypedExpr(v.value0.value1);
        if (inner instanceof ExprSyntax && inner.value1 instanceof PureScript_Backend_Optimizer_Syntax.Branch) {
          const r = shouldDistributeBranchPrimOp1(analysisOf(v.value0.value1))(inner.value1.value0)(inner.value1.value1)(v.value0.value0);
          if (r instanceof Data_Maybe.Just) return r.value0;
        }
      } else if (v.value0 instanceof PureScript_Backend_Optimizer_Syntax.Op2) {
        const innerL = untypedExpr(v.value0.value1);
        if (innerL instanceof ExprSyntax && innerL.value1 instanceof PureScript_Backend_Optimizer_Syntax.Branch) {
          const r = shouldDistributeBranchPrimOp2L(analysisOf(v.value0.value1))(innerL.value1.value0)(innerL.value1.value1)(v.value0.value0)(v.value0.value2);
          if (r instanceof Data_Maybe.Just) return r.value0;
        }
        const innerR = untypedExpr(v.value0.value2);
        if (innerR instanceof ExprSyntax && innerR.value1 instanceof PureScript_Backend_Optimizer_Syntax.Branch) {
          const r = shouldDistributeBranchPrimOp2R(analysisOf(v.value0.value2))(innerR.value1.value0)(innerR.value1.value1)(v.value0.value1)(v.value0.value0);
          if (r instanceof Data_Maybe.Just) return r.value0;
        }
      }
    } else if (v instanceof PureScript_Backend_Optimizer_Syntax.EffectBind && __pboEnabled("effectSimplify")) {
      const b1 = unwrapBackendExpr(v.value2);
      if (b1 instanceof ExprSyntax && b1.value1 instanceof PureScript_Backend_Optimizer_Syntax.EffectPure) {
        __pboFire("effectSimplify");
        if (__pboCfg && __pboCfg.mutant === "drop-effect-bind-order") {
          return build(ctx)(new PureScript_Backend_Optimizer_Syntax.EffectDefer(build(ctx)(new PureScript_Backend_Optimizer_Syntax.Let(v.value0, v.value1, buildDefault(ctx)(PureScript_Backend_Optimizer_Syntax.PrimUndefined.value), v.value3))));
        }
        return build(ctx)(new PureScript_Backend_Optimizer_Syntax.EffectDefer(build(ctx)(new PureScript_Backend_Optimizer_Syntax.Let(v.value0, v.value1, b1.value1.value0, v.value3))));
      }
      if (b1 instanceof ExprSyntax && b1.value1 instanceof PureScript_Backend_Optimizer_Syntax.EffectDefer) {
        __pboFire("effectSimplify");
        if (__pboCfg && __pboCfg.mutant === "drop-effect-bind-order") {
          return build(ctx)(new PureScript_Backend_Optimizer_Syntax.EffectDefer(build(ctx)(new PureScript_Backend_Optimizer_Syntax.Let(v.value0, v.value1, buildDefault(ctx)(PureScript_Backend_Optimizer_Syntax.PrimUndefined.value), v.value3))));
        }
        return build(ctx)(new PureScript_Backend_Optimizer_Syntax.EffectBind(v.value0, v.value1, b1.value1.value0, v.value3));
      }
      const b2 = unwrapBackendExpr(v.value3);
      if (b2 instanceof ExprSyntax && b2.value1 instanceof PureScript_Backend_Optimizer_Syntax.EffectDefer) {
        __pboFire("effectSimplify");
        return build(ctx)(new PureScript_Backend_Optimizer_Syntax.EffectBind(v.value0, v.value1, v.value2, b2.value1.value0));
      }
      if (b2 instanceof ExprSyntax && b2.value1 instanceof PureScript_Backend_Optimizer_Syntax.EffectPure) {
        const inner = unwrapBackendExpr(b2.value1.value0);
        if (inner instanceof ExprSyntax && inner.value1 instanceof PureScript_Backend_Optimizer_Syntax.Local && __pboEqLevel(v.value1)(inner.value1.value1)) {
          __pboFire("effectSimplify");
          return v.value2;
        }
      }
    } else if (v instanceof PureScript_Backend_Optimizer_Syntax.EffectDefer && __pboEnabled("effectSimplify")) {
      const d = unwrapBackendExpr(v.value0);
      if (d instanceof ExprSyntax && d.value1 instanceof PureScript_Backend_Optimizer_Syntax.EffectDefer) {
        __pboFire("effectSimplify");
        return v.value0;
      }
    }

    return buildDefault(ctx)(v);
  };
};

// Reorderable + ablatable buildBranchCond() supporting arbitrary condOrder permutations.
buildBranchCond = function (ctx) {
  return function (pair) {
    return function (def) {
      const order = (__pboCfg && __pboCfg.condOrder) || [
        "condIsTag", "condBoolean", "condLiftAnd", "condRedundantElse",
      ];
      for (const rule of order) {
        let r = Data_Maybe.Nothing.value;
        if (rule === "condIsTag") r = simplifyCondIsTag(ctx)(pair)(def);
        else if (rule === "condBoolean") r = simplifyCondBoolean(ctx)(pair)(def);
        else if (rule === "condLiftAnd") r = simplifyCondLiftAnd(ctx)(pair)(def);
        else if (rule === "condRedundantElse") r = simplifyCondRedundantElse(ctx)(pair)(def);
        if (r instanceof Data_Maybe.Just) return r.value0;
      }
      if (def instanceof ExprSyntax && def.value1 instanceof PureScript_Backend_Optimizer_Syntax.Branch) {
        return build(ctx)(new PureScript_Backend_Optimizer_Syntax.Branch(Data_Array_NonEmpty.cons(pair)(def.value1.value0), def.value1.value1));
      }
      return build(ctx)(new PureScript_Backend_Optimizer_Syntax.Branch(Data_Array_NonEmpty.singleton(pair), def));
    };
  };
};

// Delegate buildBranchList through buildBranchCond when condOrder is customized.
buildBranchList = function (ctx) {
  return function (pairs) {
    return function (def0) {
      if (__pboCfg && __pboCfg.condOrder) {
        let acc = def0;
        for (let i = pairs.length - 1; i >= 0; i--) {
          acc = buildBranchCond(ctx)(pairs[i])(acc);
        }
        return acc;
      }
      return __pboOrig.buildBranchList(ctx)(pairs)(def0);
    };
  };
};

// Round-counted + single-round + GRIN-style staged random-pipeline optimize().
optimize = function (traceSteps) {
  return function (ctx) {
    return function (env) {
      return function (qual) {
        return function (initN) {
          return function (originalExpr) {
            __pboStats.bindingsOptimized++;
            const qualName = (qual.value0 instanceof Data_Maybe.Just ? qual.value0.value0 + "." : "") + qual.value1;
            const multiRound = __pboEnabled("multiRoundFixpoint");

            // Single-round mode (multiRoundFixpoint ablated or no-opt): run one eval+quote cleanly.
            if (!multiRound) {
              __pboStats.roundsTotal += 1;
              if (1 > __pboStats.maxBindingRounds) {
                __pboStats.maxBindingRounds = 1;
                __pboStats.maxBindingName = qualName;
              }
              const expr2 = quote(ctx)(__pboEvalBackendExpr(env)(originalExpr));
              return new Data_Tuple.Tuple(traceSteps ? [originalExpr, expr2] : [], expr2);
            }

            // GRIN randomPipeline-style staged schedule: execute K seeded pass subsets/orders,
            // then run full normalization to fixpoint.
            let current = originalExpr;
            let rounds = 0;
            if (__pboCfg && Array.isArray(__pboCfg.stagedSchedule) && __pboCfg.stagedSchedule.length > 0) {
              const savedEnabled = { ...__pboCfg.enabled };
              const savedLetOrder = __pboCfg.letOrder;
              const savedCondOrder = __pboCfg.condOrder;
              try {
                for (const stage of __pboCfg.stagedSchedule) {
                  __pboCfg.enabled = { ...savedEnabled, ...(stage.enabled || {}) };
                  if (stage.letOrder) __pboCfg.letOrder = stage.letOrder;
                  if (stage.condOrder) __pboCfg.condOrder = stage.condOrder;
                  const sz = analysisOf(current).size;
                  if (sz > 2000) break;
                  current = quote(ctx)(__pboEvalBackendExpr(env)(current));
                  rounds++;
                  if (!analysisOf(current).rewrite) continue;
                }
              } finally {
                __pboCfg.enabled = savedEnabled;
                __pboCfg.letOrder = savedLetOrder;
                __pboCfg.condOrder = savedCondOrder;
              }
            }

            // Finish with standard fixpoint loop, tracking exact rounds and convergence.
            const limit = Math.min(initN, (__pboCfg && __pboCfg.rewriteLimit) || initN);
            const res = __pboOrig.optimize(true)(ctx)(env)(qual)(limit)(current);
            const stepCount = Math.max(1, res.value0.length - 1);
            const totalForBinding = rounds + stepCount;
            __pboStats.roundsTotal += totalForBinding;
            if (totalForBinding > __pboStats.maxBindingRounds) {
              __pboStats.maxBindingRounds = totalForBinding;
              __pboStats.maxBindingName = qualName;
            }
            if (analysisOf(res.value1).rewrite) {
              __pboStats.nonConvergedBindings.push({ qualName, rounds: totalForBinding, size: analysisOf(res.value1).size });
            }
            return new Data_Tuple.Tuple(traceSteps ? res.value0 : [], res.value1);
          };
        };
      };
    };
  };
};
`;
  return source + "\n" + suffix;
}

// Compute exact deterministic IR metrics and collision-resistant full-AST hash
// over an array of BackendModule objects.
const __float64Buf = new ArrayBuffer(8);
const __float64View = new DataView(__float64Buf);

function hashFloat64(hash, n) {
  if (Number.isNaN(n)) {
    hash.update("NaN;");
    return;
  }
  __float64View.setFloat64(0, n, false);
  hash.update(__float64View.getBigUint64(0, false).toString(16).padStart(16, "0") + ";");
}

function hashStr(hash, s) {
  const str = String(s);
  hash.update(str.length + ":" + str + ";");
}

function hashQual(hash, q) {
  if (q && q.value0 && q.value0.value0 !== undefined) {
    hash.update("M:");
    hashStr(hash, q.value0.value0);
  } else {
    hash.update("L;");
  }
  hashStr(hash, q ? q.value1 : "");
}

export function measureIrMetrics(backendModules, Syn, CoreFn) {
  const m = {
    bindings: 0,
    irNodes: 0,
    allocNodes: 0,
    closureNodes: 0,
    branchNodes: 0,
    letNodes: 0,
    appNodes: 0,
    primOpNodes: 0,
    ctorNodes: 0,
    recordNodes: 0,
    arrayNodes: 0,
    updateNodes: 0,
    accessorNodes: 0,
  };
  const hash = createHash("sha256");

  function visit(node) {
    if (!node || typeof node !== "object") return;
    if (node instanceof Syn.Typed) {
      // Unwrap Typed wrappers without double-counting type annotations as runtime nodes.
      visit(node.value1);
      return;
    }
    if (node instanceof Syn.TypeApp) {
      visit(node.value0);
      return;
    }
    m.irNodes++;
    const tag = node.constructor.name;
    hashStr(hash, tag);

    if (node instanceof Syn.Var) {
      hashQual(hash, node.value0);
    } else if (node instanceof Syn.Local) {
      hash.update("L" + node.value1 + ";");
    } else if (node instanceof Syn.Lit) {
      const lit = node.value0;
      hashStr(hash, lit.constructor.name);
      if (lit instanceof CoreFn.LitRecord) {
        m.allocNodes++;
        m.recordNodes++;
        hash.update(lit.value0.length + ";");
        for (const p of lit.value0) {
          hashStr(hash, p.value0);
          visit(p.value1);
        }
      } else if (lit instanceof CoreFn.LitArray) {
        m.allocNodes++;
        m.arrayNodes++;
        hash.update(lit.value0.length + ";");
        for (const el of lit.value0) visit(el);
      } else if (lit instanceof CoreFn.LitNumber) {
        hashFloat64(hash, lit.value0);
      } else if (lit instanceof CoreFn.LitBoolean) {
        hash.update(lit.value0 ? "1;" : "0;");
      } else if (lit instanceof CoreFn.LitInt) {
        hash.update(String(lit.value0) + ";");
      } else {
        hashStr(hash, lit.value0);
      }
    } else if (node instanceof Syn.App || node instanceof Syn.UncurriedApp || node instanceof Syn.UncurriedEffectApp) {
      m.appNodes++;
      hash.update(node.value1.length + ";");
      visit(node.value0);
      for (const a of node.value1) visit(a);
    } else if (node instanceof Syn.Abs || node instanceof Syn.UncurriedAbs || node instanceof Syn.UncurriedEffectAbs) {
      m.closureNodes++;
      hash.update("A" + node.value0.length + ";");
      for (const param of node.value0) hash.update(param.value1 + ",");
      hash.update(";");
      visit(node.value1);
    } else if (node instanceof Syn.EffectDefer) {
      m.closureNodes++;
      visit(node.value0);
    } else if (node instanceof Syn.EffectPure) {
      visit(node.value0);
    } else if (node instanceof Syn.EffectBind) {
      m.letNodes++;
      hash.update("EB" + node.value1 + ";");
      visit(node.value2);
      visit(node.value3);
    } else if (node instanceof Syn.Let) {
      m.letNodes++;
      hash.update("LT" + node.value1 + ";");
      visit(node.value2);
      visit(node.value3);
    } else if (node instanceof Syn.LetRec) {
      m.letNodes++;
      hash.update("LR" + node.value0 + ":" + node.value1.length + ";");
      for (const b of node.value1) {
        hashStr(hash, b.value0);
        visit(b.value1);
      }
      visit(node.value2);
    } else if (node instanceof Syn.Branch) {
      m.branchNodes++;
      hash.update(node.value0.length + ";");
      for (const pair of node.value0) {
        visit(pair.value0);
        visit(pair.value1);
      }
      visit(node.value1);
    } else if (node instanceof Syn.CtorSaturated) {
      m.allocNodes++;
      m.ctorNodes++;
      hashQual(hash, node.value0);
      hashStr(hash, node.value1.constructor.name);
      hashStr(hash, node.value2);
      hashStr(hash, node.value3);
      hash.update(node.value4.length + ";");
      for (const f of node.value4) {
        hashStr(hash, f.value0);
        visit(f.value1);
      }
    } else if (node instanceof Syn.CtorDef) {
      hashStr(hash, node.value0.constructor.name);
      hashStr(hash, node.value1);
      hashStr(hash, node.value2);
      hash.update(node.value3.length + ";");
      for (const f of node.value3) hashStr(hash, f);
    } else if (node instanceof Syn.Update) {
      m.allocNodes++;
      m.updateNodes++;
      visit(node.value0);
      hash.update(node.value1.length + ";");
      for (const p of node.value1) {
        hashStr(hash, p.value0);
        visit(p.value1);
      }
    } else if (node instanceof Syn.Accessor) {
      m.accessorNodes++;
      const acc = node.value1;
      hashStr(hash, acc.constructor.name);
      if (acc instanceof Syn.GetProp) {
        hashStr(hash, acc.value0);
      } else if (acc instanceof Syn.GetIndex) {
        hash.update(String(acc.value0) + ";");
      } else if (acc instanceof Syn.GetCtorField) {
        hashQual(hash, acc.value0);
        hashStr(hash, acc.value1.constructor.name);
        hashStr(hash, acc.value2);
        hashStr(hash, acc.value3);
        hashStr(hash, acc.value4);
        hash.update(String(acc.value5) + ";");
      }
      visit(node.value0);
    } else if (node instanceof Syn.PrimOp) {
      m.primOpNodes++;
      const op = node.value0;
      if (op instanceof Syn.Op1) {
        const op1 = op.value0;
        hash.update("Op1;");
        hashStr(hash, op1.constructor.name);
        if (op1 instanceof Syn.OpIsTag) {
          hashQual(hash, op1.value0);
        }
        visit(op.value1);
      } else if (op instanceof Syn.Op2) {
        const op2 = op.value0;
        hash.update("Op2;");
        hashStr(hash, op2.constructor.name);
        if (op2.value0 && op2.value0.constructor) {
          hashStr(hash, op2.value0.constructor.name);
        }
        visit(op.value1);
        visit(op.value2);
      }
    } else if (node instanceof Syn.PrimEffect) {
      m.primOpNodes++;
      const eff = node.value0;
      hashStr(hash, eff.constructor.name);
      if (eff.value0 !== undefined) visit(eff.value0);
      if (eff.value1 !== undefined) visit(eff.value1);
    } else if (node instanceof Syn.Fail) {
      hashStr(hash, node.value0);
    }
  }

  for (const bm of backendModules) {
    hash.update("MOD:");
    hashStr(hash, bm.name);
    for (const grp of bm.bindings) {
      for (const b of grp.bindings) {
        m.bindings++;
        hash.update("BIND:");
        hashStr(hash, b.value0);
        visit(b.value1);
      }
    }
  }

  return {
    ...m,
    irHash: hash.digest("hex").slice(0, 16),
  };
}

// Decode all `tcorefn` modules from `outMu` and prune to transitive import closure of `entryMod`.
export function loadReachableCoreFnModules(outMu, entryMod, mods) {
  const { JsonText } = mods;
  const byName = new Map();
  for (const entry of readdirSync(outMu)) {
    const f = join(outMu, entry, "corefn.json");
    if (!existsSync(f)) continue;
    const parsed = JsonText.parseModule(readFileSync(f, "utf8"));
    if (parsed.constructor.name !== "Right") {
      throw new Error(`CoreFn decode failed for ${entry}: ${parsed.value0}`);
    }
    byName.set(entry, parsed.value0);
  }

  const reachable = new Set();
  const queue = [entryMod];
  while (queue.length) {
    const name = queue.shift();
    if (reachable.has(name) || !byName.has(name)) continue;
    reachable.add(name);
    const mod = byName.get(name);
    for (const imp of mod.imports) {
      const impName = imp.value1;
      if (!reachable.has(impName) && byName.has(impName)) {
        queue.push(impName);
      }
    }
  }

  return [...reachable].sort().map((n) => byName.get(n));
}

function collectReferencedModules(expr, out) {
  if (!expr || typeof expr !== "object") return;
  if (expr.constructor && expr.constructor.name === "Qualified") {
    if (expr.value0 && expr.value0.value0) out.add(expr.value0.value0);
    return;
  }
  for (const v of Object.values(expr)) {
    if (Array.isArray(v)) {
      for (const el of v) collectReferencedModules(el, out);
    } else if (v && typeof v === "object") {
      collectReferencedModules(v, out);
    }
  }
}

const __monoCache = new WeakMap();

function runMonomorphize(coreFnModules, mods) {
  let byMod = __monoCache.get(coreFnModules);
  if (byMod && byMod.has(mods.Monomorphize)) {
    return byMod.get(mods.Monomorphize);
  }
  const { CoreFn, Monomorphize, Usage, Sort, DataMap, DataMaybe, DataOrd, DataFoldable, DataUnfoldable } = mods;
  const cleaned = coreFnModules.map(Usage.invalidateSourceUsageModule);
  const sortedList = Sort.sortModules(DataFoldable.foldableArray)(cleaned);
  const sortedArr = [];
  let cur = sortedList;
  while (cur && cur.value0 !== undefined && cur.value1 !== undefined) {
    sortedArr.push(cur.value0);
    cur = cur.value1;
  }
  const rankByMod = new Map();
  sortedArr.forEach((m, idx) => rankByMod.set(m.name, idx));

  const insert = DataMap.insert(DataOrd.ordString);
  let global = DataMap.empty;
  const polymorphic = new Set();

  for (const mod of cleaned) {
    for (const group of mod.decls) {
      const list = group instanceof CoreFn.NonRec ? [group.value0] : group.value0;
      for (const b of list) {
        const key = mod.name + "." + b.value1;
        global = insert(key)(b)(global);
        if (b.value0.type instanceof DataMaybe.Just) {
          const ty = b.value0.type.value0;
          if (ty instanceof CoreFn.ForAll || ty instanceof CoreFn.ConstrainedType) {
            polymorphic.add(key);
          }
        }
      }
    }
  }

  let raw = DataMap.empty;
  for (const mod of cleaned) {
    raw = Monomorphize.collectInstantiations(global)(raw)(mod);
  }
  const transitive = Monomorphize.transitiveCollect(global)(raw);

  // Filter specializations so modular ESM never introduces cyclic module imports:
  // a specialization emitted into defining module D may only reference modules at
  // topological rank <= rank(D). (Flat AOT packages like Go do not need this constraint.)
  const toArr = DataMap.toUnfoldable(DataUnfoldable.unfoldableArray);
  let eligible = DataMap.empty;
  for (const entry of toArr(transitive)) {
    const qualName = entry.value0;
    if (!polymorphic.has(qualName)) continue;
    const lastDot = qualName.lastIndexOf(".");
    const defMod = lastDot >= 0 ? qualName.slice(0, lastDot) : "";
    const defRank = rankByMod.get(defMod) ?? -1;
    let kept = DataMap.empty;
    for (const specEntry of toArr(entry.value1)) {
      const info = specEntry.value1;
      const refs = new Set();
      for (const arg of info.dictArgs) collectReferencedModules(arg, refs);
      for (const arg of info.normalArgs) collectReferencedModules(arg, refs);
      let acyclic = true;
      for (const refMod of refs) {
        const refRank = rankByMod.get(refMod);
        if (refRank !== undefined && refRank > defRank) {
          acyclic = false;
          break;
        }
      }
      if (acyclic) {
        kept = insert(specEntry.value0)(info)(kept);
      }
    }
    if (!DataMap.isEmpty(kept)) {
      eligible = insert(qualName)(kept)(eligible);
    }
  }

  const result = cleaned.map(Monomorphize.monomorphize(global)(eligible));
  if (!byMod) {
    byMod = new WeakMap();
    __monoCache.set(coreFnModules, byMod);
  }
  byMod.set(mods.Monomorphize, result);
  return result;
}

// Run PBO + backend-es under a given `passConfig`, collect deterministic IR metrics
// + JS byte counts, execute the generated JS against static + dynamic inputs,
// and return everything cleanly (cleaning up temp files automatically).
export async function runPassConfig(coreFnModules, passConfig, pbo, options = {}) {
  const {
    entryMod = "Corpus.Main",
    focusPrefix = "Corpus.",
    execute = true,
  } = options;
  const { mods } = pbo;
  const {
    Semantics,
    Builder,
    CoreFn,
    Syntax,
    Sort,
    Directives,
    Defaults,
    Foreign,
    EsForeign,
    Es,
    Dodo,
    DataMap,
    DataSet,
    DataMaybe,
    DataFoldable,
    EffectClass,
  } = mods;

  const inputModules = passConfig.enabled.monomorphize
    ? runMonomorphize(coreFnModules, mods)
    : coreFnModules;

  const sorted = Sort.sortModules(DataFoldable.foldableArray)(inputModules);
  const directives = passConfig.enabled.defaultDirectives
    ? Directives.parseDirectiveFile(Defaults.defaultDirectives).directives
    : DataMap.empty;

  const ordQual = CoreFn.ordQualified(CoreFn.ordIdent);
  const foreignSemantics = passConfig.enabled.foreignSemantics
    ? DataMap.union(ordQual)(Foreign.coreForeignSemantics)(EsForeign.esForeignSemantics)
    : DataMap.empty;

  const profile = passConfig.enabled.releaseProfile
    ? Semantics.Release.value
    : Semantics.Dev.value;

  Semantics.__pboSetConfig(passConfig);

  const runRoot = mkdtempSync(join(tmpdir(), "pbo-run-"));
  const outEs = join(runRoot, "out-es");
  const cwdTmp = join(runRoot, "cwd");
  mkdirSync(outEs, { recursive: true });
  mkdirSync(cwdTmp, { recursive: true });
  copyFileSync(join(REPO_ROOT, "backend-es", "runtime.js"), join(outEs, "runtime.js"));

  let allImpls = DataMap.empty;
  const focusBackendMods = [];
  const allBackendMods = [];
  let focusJsBytes = 0;
  let totalJsBytes = 0;
  let compileError = null;

  const prevCwd = process.cwd();
  process.chdir(cwdTmp);
  try {
    Builder.buildModulesWithObservationAndProfile(EffectClass.monadEffectEffect)(profile)(DataMaybe.Nothing.value)(
      () => () => () => () => {}
    )({
      directives,
      analyzeCustom: () => () => DataMaybe.Nothing.value,
      foreignSemantics,
      traceIdents: DataSet.empty,
      rewriteLimit: passConfig.rewriteLimit,
      onPrepareModule: () => (mod) => () => mod,
      onSkipModule: () => () => () => DataMaybe.Nothing.value,
      onCodegenModule: (build) => (coreFnMod) => (backendMod) => (_steps) => () => {
        allImpls = DataMap.union(ordQual)(build.implementations)(allImpls);
        allBackendMods.push(backendMod);
        if (coreFnMod.name.startsWith(focusPrefix)) {
          focusBackendMods.push(backendMod);
        }
        const doc = Es.codegenModule({ intTags: false })(allImpls)(backendMod);
        const formatted = Dodo.print(Dodo.plainText)(Dodo.twoSpaces)(doc);
        const bytes = Buffer.byteLength(formatted, "utf8");
        totalJsBytes += bytes;
        if (coreFnMod.name.startsWith(focusPrefix)) {
          focusJsBytes += bytes;
        }
        const dir = join(outEs, coreFnMod.name);
        mkdirSync(dir, { recursive: true });
        writeFileSync(join(dir, "index.js"), formatted);
        if (!DataMap.isEmpty(backendMod.foreign)) {
          const srcPath = coreFnMod.path.startsWith("/")
            ? coreFnMod.path
            : join(REPO_ROOT, coreFnMod.path);
          const jsPath = srcPath.slice(0, -extname(srcPath).length) + ".js";
          copyFileSync(jsPath, join(dir, "foreign.js"));
        }
      },
    })(sorted)();
  } catch (err) {
    compileError = err;
  } finally {
    process.chdir(prevCwd);
  }

  const stats = Semantics.__pboGetStats();
  const focusMetrics = compileError ? null : {
    ...measureIrMetrics(focusBackendMods, Syntax, CoreFn),
    jsBytes: focusJsBytes,
  };
  const allMetrics = compileError ? null : {
    ...measureIrMetrics(allBackendMods, Syntax, CoreFn),
    jsBytes: totalJsBytes,
  };

  let runtime = null;
  let runtimeError = null;
  if (!compileError && execute) {
    try {
      runtime = await runCorpusModule(join(outEs, entryMod, "index.js"));
    } catch (err) {
      runtimeError = err;
    }
  }

  rmSync(runRoot, { recursive: true, force: true });

  return {
    name: passConfig.name,
    compileError: compileError ? (compileError.stack || String(compileError)) : null,
    runtimeError: runtimeError ? (runtimeError.stack || String(runtimeError)) : null,
    runtime,
    stats,
    focusMetrics,
    allMetrics,
    focusBackendMods,
    allBackendMods,
  };
}

export function diffRuntime(expected, actual) {
  const diffs = [];
  if (!actual) return ["No runtime output produced."];
  if (expected.staticOut.length !== actual.staticOut.length) {
    diffs.push(`staticOut length mismatch: expected ${expected.staticOut.length}, got ${actual.staticOut.length}`);
  } else {
    for (let i = 0; i < expected.staticOut.length; i++) {
      if (expected.staticOut[i] !== actual.staticOut[i]) {
        diffs.push(`staticOut[${i}]: expected ${JSON.stringify(expected.staticOut[i])}, got ${JSON.stringify(actual.staticOut[i])}`);
      }
    }
  }
  for (const vec of DYNAMIC_INPUT_VECTORS) {
    const exp = expected.dynamicOut[vec.label];
    const act = actual.dynamicOut[vec.label];
    if (!act || exp.length !== act.length) {
      diffs.push(`dynamicOut[${vec.label}] length mismatch`);
      continue;
    }
    for (let i = 0; i < exp.length; i++) {
      if (exp[i] !== act[i]) {
        diffs.push(`dynamicOut[${vec.label}][${i}]: expected ${JSON.stringify(exp[i])}, got ${JSON.stringify(act[i])}`);
      }
    }
  }
  return diffs;
}
