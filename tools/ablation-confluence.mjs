#!/usr/bin/env node
// PBO Pass Ablation & Seeded Pass-Order Confluence Harness (Chantier 5).
//
// Usage:
//   node tools/ablation-confluence.mjs [--mode ablation|confluence|both]
//     [--seed 20260401] [--permutations 12] [--no-mono]
//     [--mutant <id>] [--self-test-mutants] [--json <path>]
//
// Modes:
//   ablation    Runs official `purs` oracle, `full`, `no-opt`, `baseline-magic`
//               (all optimization passes off except the 2 purs CoreImp magic
//               intrinsics), and every single-pass ablation `-pass` across all
//               27 real PBO passes. Reports semantic parity, pass fire counts,
//               dead/no-op passes, and deterministic IR + JS size deltas.
//   confluence  Runs seeded permutations of `build` Let rule priorities,
//               `buildBranchCond` rule priorities, `distBranches` preference,
//               and GRIN `randomPipeline`-style staged pass schedules, checking
//               semantic preservation, bounded convergence, IR-hash confluence,
//               and structural ordering sensitivity.
//   both        Runs both ablation and confluence (default).

import { writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  DEFAULT_COND_ORDER,
  DEFAULT_LET_ORDER,
  MUTANT_CATALOG,
  PASS_CATALOG,
  compileCorpus,
  defaultPassConfig,
  diffRuntime,
  loadInstrumentedPbo,
  loadReachableCoreFnModules,
  makeRng,
  noOptPassConfig,
  runCorpusModule,
  runPassConfig,
} from "./pbo-pass-harness.mjs";

function parseArgs(argv) {
  const opts = {
    mode: "both",
    seed: 20260401,
    permutations: 12,
    monomorphize: true,
    mutant: null,
    selfTestMutants: false,
    jsonPath: null,
    onlyPasses: null,
  };
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--mode" && argv[i + 1]) opts.mode = argv[++i];
    else if (arg === "--seed" && argv[i + 1]) opts.seed = Number.parseInt(argv[++i], 10);
    else if (arg === "--permutations" && argv[i + 1]) opts.permutations = Number.parseInt(argv[++i], 10);
    else if (arg === "--no-mono") opts.monomorphize = false;
    else if (arg === "--mutant" && argv[i + 1]) opts.mutant = argv[++i];
    else if (arg === "--self-test-mutants") opts.selfTestMutants = true;
    else if (arg === "--json" && argv[i + 1]) opts.jsonPath = resolve(argv[++i]);
    else if (arg === "--passes" && argv[i + 1]) opts.onlyPasses = new Set(argv[++i].split(","));
    else if (arg === "--help" || arg === "-h") {
      console.log([
        "Usage: node tools/ablation-confluence.mjs [options]",
        "",
        "Options:",
        "  --mode <ablation|confluence|both>  Mode to run (default: both)",
        "  --seed <int>                       PRNG seed for confluence permutations (default: 20260401)",
        "  --permutations <int>               Number of seeded permutations (default: 12)",
        "  --no-mono                          Disable Monomorphize in baseline full config",
        "  --passes <id1,id2,...>             Restrict ablation to specific pass IDs",
        "  --mutant <id>                      Run with an intentional semantic mutant injected",
        "  --self-test-mutants                Verify all built-in mutants are detected",
        "  --json <path>                      Write detailed JSON report to <path>",
      ].join("\n"));
      process.exit(0);
    } else {
      console.error(`Unknown argument: ${arg}`);
      process.exit(2);
    }
  }
  return opts;
}

// Exact normalization for the two known official `purs` CoreImp magic-inliner
// semantics that ONLY diverge when PBO's `foreignSemantics` pass is disabled
// (`no-opt` or `-foreignSemantics`):
//   1. `Data.Ring.negate ringNumber 0.0` falls back to `0.0 - 0.0` (+0.0 instead of -0.0)
//      at the exact `negZ=` and `negZLit=` slots of `testNumbersIEEE754`.
//   2. `Data.Ord.{greaterThan,greaterThanOrEq} ordNumber NaN 0.0` fall back to
//      `compare NaN 0.0 == GT` (flipping ONLY `>`, `>=`, `not (>)`, `not (>=)` in
//      the exact `nanOrd=` slot of `testNumbersIEEE754`).
// Every other field in `testNumbersIEEE754` (including `0.0 - z`, `not (<)`,
// `not (<=)`, IEEE-754 non-associativity, and `foldL`) and every other test in
// `staticOut` and `dynamicOut` MUST match byte-for-byte.
function applyKnownForeignMagicFallback(line) {
  if (typeof line !== "string" || !line.startsWith("num[negZ=")) return line;
  return line
    .replace(/^num\[negZ=N:-0\.0,negZLit=N:-0\.0,/, "num[negZ=N:0.0,negZLit=N:0.0,")
    .replace(
      "|nanOrd=false/true/false/false/false/false/true/true/true/true/GT|",
      "|nanOrd=false/true/false/false/true/true/true/true/false/false/GT|"
    );
}

export function isKnownForeignMagicOnlyDiff(expected, actual) {
  if (!expected || !actual) return false;
  const rawDiffs = diffRuntime(expected, actual);
  if (rawDiffs.length === 0) return false;
  const normalizedExpected = {
    staticOut: expected.staticOut.map(applyKnownForeignMagicFallback),
    dynamicOut: Object.fromEntries(
      Object.entries(expected.dynamicOut).map(([k, arr]) => [k, arr.map(applyKnownForeignMagicFallback)])
    ),
  };
  return diffRuntime(normalizedExpected, actual).length === 0;
}

function fmtDelta(a, b) {
  const d = a - b;
  if (d === 0) return "0";
  return d > 0 ? `+${d}` : `${d}`;
}

function padL(s, n) {
  return String(s).padStart(n);
}

function padR(s, n) {
  return String(s).padEnd(n);
}

function buildSeededPermutations(seed, count, monomorphize) {
  const rng = makeRng(seed);
  const perms = [];

  // Fixed adversarial priority orders first (always included for determinism):
  perms.push({
    kind: "priority-reverse-let",
    cfg: defaultPassConfig({
      name: "perm-reverse-let",
      enabled: { monomorphize },
      letOrder: DEFAULT_LET_ORDER.slice().reverse(),
    }),
  });
  perms.push({
    kind: "priority-reverse-cond",
    cfg: defaultPassConfig({
      name: "perm-reverse-cond",
      enabled: { monomorphize },
      condOrder: DEFAULT_COND_ORDER.slice().reverse(),
    }),
  });
  perms.push({
    kind: "dist-branches-let-first",
    cfg: defaultPassConfig({
      name: "perm-dist-let-first",
      enabled: { monomorphize },
      distBranchesPreference: "let-first",
    }),
  });
  perms.push({
    kind: "unpack-before-inline",
    cfg: defaultPassConfig({
      name: "perm-unpack-before-inline",
      enabled: { monomorphize },
      letOrder: [
        "unpackRecord",
        "unpackUpdate",
        "unpackCtor",
        "unpackArray",
        "distBranches",
        "etaReduce",
        "inlineLet",
        "uncurryAbs",
      ],
    }),
  });

  const stageablePasses = [
    "inlineLet",
    "unpackRecord",
    "unpackUpdate",
    "unpackCtor",
    "unpackArray",
    "distBranchesLet",
    "distBranchesLetBinding",
    "distBranchesOp",
    "etaReduce",
    "effectSimplify",
    "condIsTag",
    "condBoolean",
    "condLiftAnd",
    "condRedundantElse",
    "assocOp",
  ];

  // Fill remaining slots with seeded random priority permutations and GRIN randomPipeline-style
  // multi-stage pass schedules (random subset/order for K rounds, then full normalization).
  let idx = 1;
  while (perms.length < count) {
    const isStaged = perms.length % 2 === 0;
    const letOrder = rng.shuffle(DEFAULT_LET_ORDER);
    const condOrder = rng.shuffle(DEFAULT_COND_ORDER);
    const pref = rng.nextInt(2) === 0 ? "let-binding-first" : "let-first";
    if (!isStaged) {
      perms.push({
        kind: "seeded-priority",
        cfg: defaultPassConfig({
          name: `perm-prio-${idx}`,
          enabled: { monomorphize },
          letOrder,
          condOrder,
          distBranchesPreference: pref,
        }),
      });
    } else {
      const stages = [];
      const numStages = 2 + rng.nextInt(3); // 2..4 random stages before full fixpoint
      for (let s = 0; s < numStages; s++) {
        const subset = {};
        for (const pid of stageablePasses) {
          subset[pid] = rng.nextInt(2) === 1;
        }
        stages.push({
          enabled: subset,
          letOrder: rng.shuffle(DEFAULT_LET_ORDER),
          condOrder: rng.shuffle(DEFAULT_COND_ORDER),
        });
      }
      perms.push({
        kind: "grin-staged-random",
        cfg: defaultPassConfig({
          name: `perm-staged-${idx}`,
          enabled: { monomorphize },
          letOrder,
          condOrder,
          distBranchesPreference: pref,
          stagedSchedule: stages,
        }),
      });
    }
    idx++;
  }

  return perms.slice(0, count);
}

async function runSelfTestMutants(coreFnMods, oracle, pbo, monomorphize) {
  console.log("=== Mutant Self-Test (verifying oracle catches intentional semantic bugs) ===");
  const results = [];
  let allCaught = true;
  for (const m of MUTANT_CATALOG) {
    const cfg = defaultPassConfig({
      name: `mutant:${m.id}`,
      enabled: { monomorphize },
      mutant: m.id,
    });
    const res = await runPassConfig(coreFnMods, cfg, pbo);
    if (res.compileError && /ENOSPC|EMFILE|EACCES|ENOENT/.test(res.compileError)) {
      throw new Error(`Infrastructure error while testing mutant ${m.id}:\n${res.compileError}`);
    }
    const diffs = res.compileError || res.runtimeError
      ? [res.compileError || res.runtimeError]
      : diffRuntime(oracle, res.runtime);
    const caught = diffs.length > 0;
    if (!caught) allCaught = false;
    results.push({
      id: m.id,
      pass: m.pass,
      description: m.description,
      caught,
      diffCount: diffs.length,
      sampleDiff: diffs[0] || null,
    });
    console.log(
      `  [${caught ? "CAUGHT" : "MISSED"}] mutant=${padR(m.id, 24)} diffs=${padL(diffs.length, 3)}  ${m.description}`
    );
    if (diffs[0]) {
      console.log(`           sample: ${diffs[0].slice(0, 140)}`);
    }
  }
  console.log("");
  return { allCaught, results };
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  const corpus = compileCorpus();
  const oracle = await runCorpusModule(join(corpus.outPurs, "Corpus.Main", "index.js"));
  const pbo = await loadInstrumentedPbo();

  const report = {
    corpusHash: corpus.hash,
    seed: opts.seed,
    mode: opts.mode,
    monomorphize: opts.monomorphize,
    reachableModules: 0,
    full: null,
    noOpt: null,
    ablation: [],
    confluence: [],
    mutants: null,
    semanticBugs: [],
    convergenceIssues: [],
  };

  try {
    const coreFnMods = loadReachableCoreFnModules(corpus.outMu, "Corpus.Main", pbo.mods);
    report.reachableModules = coreFnMods.length;

    console.log(`PBO Ablation & Confluence Harness`);
    console.log(`Corpus hash: ${corpus.hash} | Reachable modules: ${coreFnMods.length} | Monomorphize: ${opts.monomorphize ? "ON" : "OFF"} | Seed: ${opts.seed}`);
    console.log("");

    if (opts.mutant) {
      const cfg = defaultPassConfig({
        name: `mutant:${opts.mutant}`,
        enabled: { monomorphize: opts.monomorphize },
        mutant: opts.mutant,
      });
      const res = await runPassConfig(coreFnMods, cfg, pbo);
      const diffs = res.compileError || res.runtimeError
        ? [res.compileError || res.runtimeError]
        : diffRuntime(oracle, res.runtime);
      console.log(`Mutant ${opts.mutant}: ${diffs.length > 0 ? "DETECTED" : "UNDETECTED"} (${diffs.length} diffs)`);
      for (const d of diffs.slice(0, 5)) console.log("  " + d);
      process.exit(diffs.length > 0 ? 1 : 0);
    }

    if (opts.selfTestMutants) {
      report.mutants = await runSelfTestMutants(coreFnMods, oracle, pbo, opts.monomorphize);
      if (!report.mutants.allCaught) {
        console.error("ERROR: At least one semantic mutant escaped detection!");
        process.exit(1);
      }
      if (opts.mode === "mutants") return;
    }

    // Baseline FULL configuration (reference optimized output)
    const fullCfg = defaultPassConfig({
      name: "full",
      enabled: { monomorphize: opts.monomorphize },
    });
    const fullRes = await runPassConfig(coreFnMods, fullCfg, pbo);
    const fullDiffs = fullRes.compileError || fullRes.runtimeError
      ? [fullRes.compileError || fullRes.runtimeError]
      : diffRuntime(oracle, fullRes.runtime);

    report.full = {
      ok: fullDiffs.length === 0,
      diffCount: fullDiffs.length,
      focus: fullRes.focusMetrics,
      all: fullRes.allMetrics,
      stats: fullRes.stats,
    };

    if (fullDiffs.length > 0) {
      report.semanticBugs.push({ config: "full", diffs: fullDiffs });
      console.error(`FAIL: full PBO diverged from official purs oracle (${fullDiffs.length} diffs)!`);
      for (const d of fullDiffs.slice(0, 5)) console.error("  " + d);
    } else {
      console.log(
        `BASELINE full:   PASS (0 diffs vs official purs) | focus irNodes=${fullRes.focusMetrics.irNodes} allocs=${fullRes.focusMetrics.allocNodes} closures=${fullRes.focusMetrics.closureNodes} jsBytes=${fullRes.focusMetrics.jsBytes} rounds=${fullRes.stats.roundsTotal} maxR=${fullRes.stats.maxBindingRounds} hash=${fullRes.focusMetrics.irHash}`
      );
    }

    // Baseline NO-OPT configuration
    const noOptRes = await runPassConfig(coreFnMods, noOptPassConfig(), pbo);
    const noOptDiffs = noOptRes.compileError || noOptRes.runtimeError
      ? [noOptRes.compileError || noOptRes.runtimeError]
      : diffRuntime(oracle, noOptRes.runtime);
    const noOptExpectedOnly = !noOptRes.compileError && !noOptRes.runtimeError && isKnownForeignMagicOnlyDiff(oracle, noOptRes.runtime);
    report.noOpt = {
      ok: noOptDiffs.length === 0 || noOptExpectedOnly,
      diffCount: noOptDiffs.length,
      knownForeignMagicOnly: noOptExpectedOnly,
      focus: noOptRes.focusMetrics,
      all: noOptRes.allMetrics,
      stats: noOptRes.stats,
    };
    if (!report.noOpt.ok) {
      report.semanticBugs.push({ config: "no-opt", diffs: noOptDiffs });
    }
    console.log(
      `BASELINE no-opt: ${noOptDiffs.length === 0 ? "PASS" : noOptExpectedOnly ? "PASS (only 2 known purs magic-inliner diffs without foreignSemantics)" : "FAIL"} | focus irNodes=${noOptRes.focusMetrics.irNodes} allocs=${noOptRes.focusMetrics.allocNodes} closures=${noOptRes.focusMetrics.closureNodes} jsBytes=${noOptRes.focusMetrics.jsBytes} hash=${noOptRes.focusMetrics.irHash}`
    );
    console.log("");

    // =========================================================================
    // MODE A: SINGLE-PASS ABLATION MATRIX
    // =========================================================================
    if (opts.mode === "ablation" || opts.mode === "both") {
      console.log("=== Part 1: Single-Pass Ablation Matrix (`-pass` vs `full`) ===");
      console.log(
        `${padR("Pass", 24)} ${padR("Group", 12)} ${padR("Parity", 10)} ${padL("Fires", 7)} ${padL("dIR", 7)} ${padL("dAlloc", 7)} ${padL("dClo", 7)} ${padL("dJS", 8)} ${padL("MaxR", 5)} Impact`
      );
      console.log("-".repeat(106));

      const passesToTest = PASS_CATALOG.filter((p) => {
        if (opts.onlyPasses && !opts.onlyPasses.has(p.id)) return false;
        if (p.id === "monomorphize" && !opts.monomorphize) return false;
        return true;
      });

      for (const pass of passesToTest) {
        const cfg = defaultPassConfig({
          name: `-${pass.id}`,
          enabled: { monomorphize: opts.monomorphize, [pass.id]: false },
        });
        const res = await runPassConfig(coreFnMods, cfg, pbo);
        const diffs = res.compileError || res.runtimeError
          ? [res.compileError || res.runtimeError]
          : diffRuntime(oracle, res.runtime);
        const knownMagic = pass.id === "foreignSemantics" && !res.compileError && !res.runtimeError && isKnownForeignMagicOnlyDiff(oracle, res.runtime);
        const ok = !res.compileError && !res.runtimeError && (diffs.length === 0 || knownMagic);

        if (!ok) {
          report.semanticBugs.push({ config: `-${pass.id}`, diffs: diffs.slice(0, 10), compileError: res.compileError, runtimeError: res.runtimeError });
        }
        if (res.stats.nonConvergedBindings.length > 0 && pass.id !== "multiRoundFixpoint") {
          report.convergenceIssues.push({ config: `-${pass.id}`, bindings: res.stats.nonConvergedBindings });
        }

        const fires = fullRes.stats.fires[pass.id] ?? (pass.group === "pipeline" ? -1 : 0);
        const f = res.focusMetrics;
        const base = fullRes.focusMetrics;
        const dIR = f ? f.irNodes - base.irNodes : null;
        const dAlloc = f ? f.allocNodes - base.allocNodes : null;
        const dClo = f ? f.closureNodes - base.closureNodes : null;
        const dJS = f ? f.jsBytes - base.jsBytes : null;
        const hashSame = f && f.irHash === base.irHash;
        const allSame = res.allMetrics && res.allMetrics.irHash === fullRes.allMetrics.irHash;

        let classification = "active";
        if (res.compileError) classification = "COMPILE-ERR";
        else if (!ok) classification = "SEMANTIC-BUG";
        else if (knownMagic) classification = "HIGH-LEVERAGE (magic-dep)";
        else if (pass.id === "uncurryAbs" && fires === 0 && allSame) classification = "DEAD / STUBBED";
        else if (fires === 0 && allSame) classification = "UNEXERCISED (0 fires)";
        else if (hashSame && allSame) classification = "REDUNDANT (0 IR delta)";
        else if (hashSame && !allSame) classification = "stdlib-only";
        else if (Math.abs(dJS) >= 1000 || Math.abs(dIR) >= 100) classification = "HIGH-LEVERAGE";

        const row = {
          pass: pass.id,
          group: pass.group,
          ok,
          knownForeignMagicOnly: knownMagic,
          compileError: res.compileError ? res.compileError.split("\n")[0] : null,
          diffCount: diffs.length,
          firesInFull: fires,
          focus: f,
          all: res.allMetrics,
          deltaFocus: f ? { irNodes: dIR, allocNodes: dAlloc, closureNodes: dClo, jsBytes: dJS } : null,
          deltaAll: res.allMetrics
            ? {
                irNodes: res.allMetrics.irNodes - fullRes.allMetrics.irNodes,
                allocNodes: res.allMetrics.allocNodes - fullRes.allMetrics.allocNodes,
                closureNodes: res.allMetrics.closureNodes - fullRes.allMetrics.closureNodes,
                jsBytes: res.allMetrics.jsBytes - fullRes.allMetrics.jsBytes,
              }
            : null,
          maxBindingRounds: res.stats.maxBindingRounds,
          roundsTotal: res.stats.roundsTotal,
          classification,
        };
        report.ablation.push(row);

        const parityLabel = res.compileError ? "ERR" : diffs.length === 0 ? "PASS" : knownMagic ? "PASS*" : `FAIL(${diffs.length})`;
        const firesStr = fires < 0 ? "macro" : String(fires);
        console.log(
          `${padR(pass.id, 24)} ${padR(pass.group, 12)} ${padR(parityLabel, 10)} ${padL(firesStr, 7)} ${padL(f ? fmtDelta(f.irNodes, base.irNodes) : "n/a", 7)} ${padL(f ? fmtDelta(f.allocNodes, base.allocNodes) : "n/a", 7)} ${padL(f ? fmtDelta(f.closureNodes, base.closureNodes) : "n/a", 7)} ${padL(f ? fmtDelta(f.jsBytes, base.jsBytes) : "n/a", 8)} ${padL(res.stats.maxBindingRounds, 5)} ${classification}`
        );
        if (res.compileError) {
          console.log(`    compileError: ${res.compileError.split("\n")[0]}`);
        }
      }
      console.log("");
    }

    // =========================================================================
    // MODE B: SEEDED PASS-ORDER CONFLUENCE TEST
    // =========================================================================
    if (opts.mode === "confluence" || opts.mode === "both") {
      console.log(`=== Part 2: Seeded Pass-Order Confluence (${opts.permutations} schedules, seed=${opts.seed}) ===`);
      console.log(
        `${padR("Schedule", 26)} ${padR("Kind", 22)} ${padR("Parity", 8)} ${padL("dIR", 7)} ${padL("dAlloc", 7)} ${padL("dClo", 7)} ${padL("dJS", 8)} ${padL("MaxR", 5)} ${padR("Hash", 16)} Confluence`
      );
      console.log("-".repeat(122));

      const perms = buildSeededPermutations(opts.seed, opts.permutations, opts.monomorphize);
      const base = fullRes.focusMetrics;

      for (const perm of perms) {
        const res = await runPassConfig(coreFnMods, perm.cfg, pbo);
        const diffs = res.compileError || res.runtimeError
          ? [res.compileError || res.runtimeError]
          : diffRuntime(oracle, res.runtime);
        const ok = diffs.length === 0;
        if (!ok) {
          report.semanticBugs.push({ config: perm.cfg.name, diffs });
        }
        if (res.stats.nonConvergedBindings.length > 0) {
          report.convergenceIssues.push({ config: perm.cfg.name, bindings: res.stats.nonConvergedBindings });
        }

        const f = res.focusMetrics;
        const dIR = f ? f.irNodes - base.irNodes : null;
        const dAlloc = f ? f.allocNodes - base.allocNodes : null;
        const dClo = f ? f.closureNodes - base.closureNodes : null;
        const dJS = f ? f.jsBytes - base.jsBytes : null;
        const exactConfluent = Boolean(f && f.irHash === base.irHash);
        const allConfluent = Boolean(res.allMetrics && res.allMetrics.irHash === fullRes.allMetrics.irHash);
        const status = res.compileError
          ? "COMPILE-ERR"
          : !ok
            ? "SEMANTIC-BUG"
            : exactConfluent && allConfluent
              ? "EXACT-CONFLUENT"
              : exactConfluent
                ? "focus-confluent (stdlib differs)"
                : Math.abs(dIR) <= 20 && Math.abs(dJS) <= 250
                  ? "minor-IR-diff"
                  : "ORDERING-OPPORTUNITY";

        report.confluence.push({
          name: perm.cfg.name,
          kind: perm.kind,
          ok,
          compileError: res.compileError ? res.compileError.split("\n")[0] : null,
          diffCount: diffs.length,
          letOrder: perm.cfg.letOrder,
          condOrder: perm.cfg.condOrder,
          distBranchesPreference: perm.cfg.distBranchesPreference,
          stages: perm.cfg.stagedSchedule ? perm.cfg.stagedSchedule.length : 0,
          focus: f,
          all: res.allMetrics,
          deltaFocus: f ? { irNodes: dIR, allocNodes: dAlloc, closureNodes: dClo, jsBytes: dJS } : null,
          deltaAll: res.allMetrics
            ? {
                irNodes: res.allMetrics.irNodes - fullRes.allMetrics.irNodes,
                allocNodes: res.allMetrics.allocNodes - fullRes.allMetrics.allocNodes,
                closureNodes: res.allMetrics.closureNodes - fullRes.allMetrics.closureNodes,
                jsBytes: res.allMetrics.jsBytes - fullRes.allMetrics.jsBytes,
              }
            : null,
          roundsTotal: res.stats.roundsTotal,
          maxBindingRounds: res.stats.maxBindingRounds,
          maxBindingName: res.stats.maxBindingName,
          nonConverged: res.stats.nonConvergedBindings.length,
          exactConfluent,
          allConfluent,
          status,
        });

        console.log(
          `${padR(perm.cfg.name, 26)} ${padR(perm.kind, 22)} ${padR(res.compileError ? "ERR" : ok ? "PASS" : "FAIL", 8)} ${padL(f ? fmtDelta(f.irNodes, base.irNodes) : "n/a", 7)} ${padL(f ? fmtDelta(f.allocNodes, base.allocNodes) : "n/a", 7)} ${padL(f ? fmtDelta(f.closureNodes, base.closureNodes) : "n/a", 7)} ${padL(f ? fmtDelta(f.jsBytes, base.jsBytes) : "n/a", 8)} ${padL(res.stats.maxBindingRounds, 5)} ${padR(f ? f.irHash : "error", 16)} ${status}`
        );
        if (res.compileError) {
          console.log(`    compileError: ${res.compileError.split("\n")[0]}`);
        }
      }
      console.log("");
    }

    if (opts.jsonPath) {
      writeFileSync(opts.jsonPath, JSON.stringify(report, null, 2));
      console.log(`JSON report written to ${opts.jsonPath}`);
    }

    const deadPasses = report.ablation.filter((r) => r.classification === "DEAD / STUBBED").map((r) => r.pass);
    const unexercisedPasses = report.ablation.filter((r) => r.classification === "UNEXERCISED (0 fires)").map((r) => r.pass);
    const redundantPasses = report.ablation.filter((r) => r.classification === "REDUNDANT (0 IR delta)").map((r) => r.pass);
    const highLeverage = report.ablation.filter((r) => r.classification === "HIGH-LEVERAGE").map((r) => r.pass);
    const nonConfluent = report.confluence.filter((r) => !r.exactConfluent);

    console.log("=== Summary ===");
    console.log(`Semantic bugs detected:    ${report.semanticBugs.length}`);
    console.log(`Convergence issues:        ${report.convergenceIssues.length}`);
    if (report.ablation.length > 0) {
      console.log(`Dead / stubbed passes:     ${deadPasses.length ? deadPasses.join(", ") : "none"}`);
      console.log(`Unexercised (0 fires):     ${unexercisedPasses.length ? unexercisedPasses.join(", ") : "none"}`);
      console.log(`Redundant (0 IR delta):    ${redundantPasses.length ? redundantPasses.join(", ") : "none"}`);
      console.log(`High-leverage passes:      ${highLeverage.length ? highLeverage.join(", ") : "none"}`);
    }
    if (report.confluence.length > 0) {
      console.log(`Exact focus confluence:    ${report.confluence.length - nonConfluent.length}/${report.confluence.length} schedules`);
    }

    if (report.semanticBugs.length > 0 || report.convergenceIssues.length > 0) {
      process.exitCode = 1;
    }
  } finally {
    pbo.cleanup();
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch((err) => {
    console.error(err);
    process.exit(1);
  });
}
