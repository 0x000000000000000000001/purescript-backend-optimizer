#!/usr/bin/env node
// Unified PBO test runner (`npm run test:all`).
//
// Discovers and runs every standalone JS/ESM test in `test/`, the PureScript
// `Test.App` smoke test (in an isolated temp workspace so tracked snapshots are
// never dirtied), and the Rust `purbo` crate unit tests (`cargo test`).
// Non-standalone files in `test/` (external backend native tests, Go bootstrap
// templates, differential reference tools, and unmerged API tests) are
// explicitly classified below so new `.mjs` tests are automatically picked up
// and nothing silently rots.

import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const REPO_ROOT = fileURLToPath(new URL("../", import.meta.url));
const TEST_DIR = join(REPO_ROOT, "test");

// Explicit classification of non-standalone test files under `test/`.
// Every `.mjs` file NOT in this map is automatically executed by `test:all`.
export const CLASSIFIED_NON_STANDALONE = {
  // Unmerged NativeMaps API experiments (functions do not exist in src/NativeMaps.purs).
  "int-suffix.mjs": {
    category: "obsolete-unmerged-api",
    reason: "Calls NativeMaps.foldrIntSuffix, which is not present in src/PureScript/Backend/Optimizer/NativeMaps.purs.",
  },
  "native-int-suffix.mjs": {
    category: "obsolete-unmerged-api",
    reason: "Compiles native-int-suffix.rs against purust crates for unmerged NativeMaps.foldrIntSuffix.",
  },
  "native-int-suffix.rs": {
    category: "obsolete-unmerged-api",
    reason: "Rust harness companion for native-int-suffix.mjs (unmerged NativeMaps.foldrIntSuffix).",
  },
  "native-range.mjs": {
    category: "obsolete-unmerged-api",
    reason: "Compiles native-range.rs against purust crates for unmerged NativeMaps.filterRange.",
  },
  "native-range.rs": {
    category: "obsolete-unmerged-api",
    reason: "Rust harness companion for native-range.mjs (unmerged NativeMaps.filterRange).",
  },

  // Differential ABI comparison tool requiring an explicit frozen baseline file.
  "mangle-chunks.mjs": {
    category: "differential-reference-tool",
    reason: "Requires 3 args: `node test/mangle-chunks.mjs <output> <frozen-reference.js> <new-out-dir>`.",
  },

  // External gopurs native FFI contract drivers (require gopurs checkout + Go toolchain).
  "bounded-memo-native.mjs": {
    category: "external-gopurs-native",
    reason: "Requires external gopurs checkout (Gopurs.FfiBridge + Go runtime) and `go test -race`.",
  },
  "bounded-memo-native_test.go": {
    category: "external-gopurs-native",
    reason: "Go test companion for bounded-memo-native.mjs.",
  },
  "corefn-qualified-native.mjs": {
    category: "external-gopurs-native",
    reason: "Requires external gopurs checkout (Go runtime) and `go test`.",
  },
  "corefn-qualified-native_test.go": {
    category: "external-gopurs-native",
    reason: "Go test companion for corefn-qualified-native.mjs.",
  },
  "evaluate-tracked-go.mjs": {
    category: "external-gopurs-native",
    reason: "Requires 3 args (`<gopurs-root> <Monomorphize.go> <new-out-dir>`) and `go test -race`.",
  },
  "evaluate-tracked-go_test.go": {
    category: "external-gopurs-native",
    reason: "Go test companion for evaluate-tracked-go.mjs.",
  },
  "native-ffi-support.mjs": {
    category: "external-gopurs-native",
    reason: "Requires external gopurs + gopurs-foreign checkout and `go test`.",
  },
  "native-ffi-support_test.go": {
    category: "external-gopurs-native",
    reason: "Go test companion for native-ffi-support.mjs.",
  },

  // Standalone Go bootstrap test templates (copied into generated gopurs output/purescript).
  "foreign-annotations-native_test.go": {
    category: "external-gopurs-bootstrap",
    reason: "Go template copied into a generated gopurs native compiler output/purescript directory.",
  },
  "json-text-native_test.go": {
    category: "external-gopurs-bootstrap",
    reason: "Go template copied into a generated gopurs native compiler output/purescript directory.",
  },
  "parallel-load-native_test.go": {
    category: "external-gopurs-bootstrap",
    reason: "Go template copied into a generated gopurs native compiler output/purescript directory.",
  },
  "type-table-native_test.go": {
    category: "external-gopurs-bootstrap",
    reason: "Go template copied into a generated gopurs native compiler output/purescript directory.",
  },
  "type-table-resolution_test.go": {
    category: "external-gopurs-bootstrap",
    reason: "Go template used with type-table-native_test.go inside generated gopurs output/purescript.",
  },
  "type-table-strings_test.go": {
    category: "external-gopurs-bootstrap",
    reason: "Go template copied into a generated gopurs native compiler output/purescript directory.",
  },

  // External purust native contract driver (requires generated purust Rust crate tree).
  "specialization-reads-native.mjs": {
    category: "external-purust-native",
    reason: "Requires generated purust native Rust compiler directory (`<generated-rust> <new-archive>`).",
  },
  "specialization-reads-native.rs": {
    category: "external-purust-native",
    reason: "Rust test companion for specialization-reads-native.mjs.",
  },

  // PureScript test entry & fixtures (Test.App is executed directly as its own suite step).
  "App.purs": {
    category: "purescript-suite",
    reason: "Executed as the `purs:Test.App` step against compiled output/Test.App/index.js.",
  },
  "snapshots": {
    category: "fixture-dir",
    reason: "Snapshot reference directory for Test.App.",
  },
};

function parseArgs(argv) {
  const opts = {
    output: join(REPO_ROOT, "output"),
    filter: null,
    list: false,
    json: false,
    runApp: true,
    runRust: true,
    verbose: false,
  };
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--output" && argv[i + 1]) {
      opts.output = resolve(argv[++i]);
    } else if (arg === "--filter" && argv[i + 1]) {
      opts.filter = argv[++i];
    } else if (arg === "--list") {
      opts.list = true;
    } else if (arg === "--json") {
      opts.json = true;
    } else if (arg === "--no-app") {
      opts.runApp = false;
    } else if (arg === "--no-rust") {
      opts.runRust = false;
    } else if (arg === "--verbose" || arg === "-v") {
      opts.verbose = true;
    } else if (arg === "--help" || arg === "-h") {
      console.log([
        "Usage: node tools/run-all-tests.mjs [options]",
        "",
        "Options:",
        "  --output <dir>   Compiled PBO output/ directory (default: ./output)",
        "  --filter <str>   Run only tests whose name contains <str>",
        "  --list           Print complete test inventory and classifications without running",
        "  --json           Emit machine-readable JSON report",
        "  --no-app         Skip PureScript Test.App smoke test",
        "  --no-rust        Skip Rust `cargo test` for purbo crate",
        "  --verbose, -v    Print stdout/stderr of passing tests too",
      ].join("\n"));
      process.exit(0);
    } else {
      console.error(`Unknown argument: ${arg}`);
      process.exit(2);
    }
  }
  return opts;
}

function discoverTests() {
  const entries = readdirSync(TEST_DIR).sort();
  const mjsTests = [];
  const classified = [];
  const unclassified = [];

  for (const name of entries) {
    if (name in CLASSIFIED_NON_STANDALONE) {
      classified.push({ name, ...CLASSIFIED_NON_STANDALONE[name] });
    } else if (name.endsWith(".mjs")) {
      mjsTests.push(name);
    } else {
      unclassified.push(name);
    }
  }
  return { entries, mjsTests, classified, unclassified };
}

function makeThrottledEnv() {
  return {
    ...process.env,
    CARGO_BUILD_JOBS: process.env.CARGO_BUILD_JOBS || "2",
    GOMAXPROCS: process.env.GOMAXPROCS || "2",
    RAYON_NUM_THREADS: process.env.RAYON_NUM_THREADS || "2",
    NODE_NO_WARNINGS: "1",
  };
}

function runMjsTest(name, outputDir, env) {
  const scriptPath = join(TEST_DIR, name);
  const scratchCwd = mkdtempSync(join(tmpdir(), "pbo-test-cwd-"));
  const t0 = Date.now();
  try {
    const res = spawnSync(process.execPath, [scriptPath, outputDir], {
      cwd: scratchCwd,
      env,
      encoding: "utf8",
      timeout: 60_000,
      maxBuffer: 16 * 1024 * 1024,
    });
    return {
      name: `test/${name}`,
      kind: "mjs",
      ok: res.status === 0 && !res.error,
      status: res.status,
      durationMs: Date.now() - t0,
      stdout: res.stdout || "",
      stderr: res.stderr || "",
      error: res.error ? res.error.message : null,
    };
  } finally {
    rmSync(scratchCwd, { recursive: true, force: true });
  }
}

function runTestApp(outputDir, env) {
  const scratchCwd = mkdtempSync(join(tmpdir(), "pbo-test-app-"));
  const t0 = Date.now();
  try {
    symlinkSync(outputDir, join(scratchCwd, "output"));
    mkdirSync(join(scratchCwd, "test", "snapshots"), { recursive: true });
    const res = spawnSync(
      process.execPath,
      ["--input-type=module", "-e", 'import { main } from "./output/Test.App/index.js"; main();'],
      {
        cwd: scratchCwd,
        env,
        encoding: "utf8",
        timeout: 30_000,
        maxBuffer: 8 * 1024 * 1024,
      },
    );
    const generatedPath = join(scratchCwd, "test", "snapshots", "snapshot-Data.Maybe.txt");
    const trackedPath = join(REPO_ROOT, "test", "snapshots", "snapshot-Data.Maybe.txt");
    let snapshotErr = "";
    let snapshotOk = false;
    if (!existsSync(generatedPath)) {
      snapshotErr = "\nMissing generated snapshot-Data.Maybe.txt";
    } else {
      const generated = readFileSync(generatedPath, "utf8");
      const tracked = existsSync(trackedPath) ? readFileSync(trackedPath, "utf8") : "";
      if (generated.trim().length === 0) {
        snapshotErr = "\nGenerated snapshot-Data.Maybe.txt is empty";
      } else if (
        !generated.includes("== Data.Maybe =") ||
        !generated.includes("Data.Maybe.maybe Step 1 (Original)") ||
        !generated.includes("Step 3 (Final)")
      ) {
        snapshotErr = "\nGenerated snapshot-Data.Maybe.txt missing expected Data.Maybe trace sections";
      } else if (tracked && generated !== tracked) {
        snapshotErr = `\nGenerated snapshot-Data.Maybe.txt (${generated.length} bytes) differs from tracked ${trackedPath} (${tracked.length} bytes)`;
      } else {
        snapshotOk = true;
      }
    }
    const ok = res.status === 0 && !res.error && snapshotOk;
    return {
      name: "purs:Test.App",
      kind: "purescript",
      ok,
      status: res.status,
      durationMs: Date.now() - t0,
      stdout: res.stdout || "",
      stderr: (res.stderr || "") + snapshotErr,
      error: res.error ? res.error.message : null,
    };
  } finally {
    rmSync(scratchCwd, { recursive: true, force: true });
  }
}

function runCargoTest(env) {
  const t0 = Date.now();
  const res = spawnSync("cargo", ["test", "--quiet"], {
    cwd: REPO_ROOT,
    env,
    encoding: "utf8",
    timeout: 120_000,
    maxBuffer: 16 * 1024 * 1024,
  });
  return {
    name: "rust:cargo-test",
    kind: "rust",
    ok: res.status === 0 && !res.error,
    status: res.status,
    durationMs: Date.now() - t0,
    stdout: res.stdout || "",
    stderr: res.stderr || "",
    error: res.error ? res.error.message : null,
  };
}

function main() {
  const opts = parseArgs(process.argv.slice(2));
  const { mjsTests, classified, unclassified } = discoverTests();

  if (unclassified.length > 0) {
    console.error(`Unclassified files in test/: ${unclassified.join(", ")}`);
    console.error("Add them to CLASSIFIED_NON_STANDALONE in tools/run-all-tests.mjs.");
    process.exit(2);
  }

  if (opts.list) {
    if (opts.json) {
      console.log(JSON.stringify({ mjsTests, classified }, null, 2));
    } else {
      console.log(`Runnable standalone .mjs tests (${mjsTests.length}):`);
      for (const name of mjsTests) console.log(`  [run] test/${name}`);
      console.log(`\nAdditional runnable suites:`);
      console.log(`  [run] purs:Test.App (test/App.purs)`);
      console.log(`  [run] rust:cargo-test (Cargo.toml / purbo)`);
      console.log(`\nClassified non-standalone files in test/ (${classified.length}):`);
      for (const item of classified) {
        console.log(`  [${item.category}] test/${item.name}: ${item.reason}`);
      }
      console.log(`\nLegacy upstream suite (not run by default):`);
      console.log(`  [legacy-backend-es] spago test -p backend-es: upstream JS snapshot suite expects in-memory cross-module implementations instead of .purmeta.`);
    }
    return;
  }

  if (!existsSync(join(opts.output, "PureScript.Backend.Optimizer.Semantics", "index.js"))) {
    console.error(`Compiled PBO output not found at ${opts.output}. Run \`spago build\` first.`);
    process.exit(1);
  }

  const env = makeThrottledEnv();
  const selectedMjs = opts.filter
    ? mjsTests.filter(name => `test/${name}`.includes(opts.filter))
    : mjsTests;

  const results = [];
  const tStart = Date.now();

  for (const name of selectedMjs) {
    const res = runMjsTest(name, opts.output, env);
    results.push(res);
    if (!opts.json) {
      const badge = res.ok ? "PASS" : "FAIL";
      console.log(`${badge} (${String(res.durationMs).padStart(4)}ms) ${res.name}`);
      if (!res.ok || opts.verbose) {
        if (res.stdout.trim()) process.stdout.write(res.stdout.trimEnd() + "\n");
        if (res.stderr.trim()) process.stderr.write(res.stderr.trimEnd() + "\n");
        if (res.error) console.error(res.error);
      }
    }
  }

  if (opts.runApp && (!opts.filter || "purs:Test.App".includes(opts.filter))) {
    const res = runTestApp(opts.output, env);
    results.push(res);
    if (!opts.json) {
      const badge = res.ok ? "PASS" : "FAIL";
      console.log(`${badge} (${String(res.durationMs).padStart(4)}ms) ${res.name}`);
      if (!res.ok || opts.verbose) {
        if (res.stdout.trim()) process.stdout.write(res.stdout.trimEnd() + "\n");
        if (res.stderr.trim()) process.stderr.write(res.stderr.trimEnd() + "\n");
      }
    }
  }

  if (opts.runRust && (!opts.filter || "rust:cargo-test".includes(opts.filter))) {
    const res = runCargoTest(env);
    results.push(res);
    if (!opts.json) {
      const badge = res.ok ? "PASS" : "FAIL";
      console.log(`${badge} (${String(res.durationMs).padStart(4)}ms) ${res.name}`);
      if (!res.ok || opts.verbose) {
        if (res.stdout.trim()) process.stdout.write(res.stdout.trimEnd() + "\n");
        if (res.stderr.trim()) process.stderr.write(res.stderr.trimEnd() + "\n");
      }
    }
  }

  const totalMs = Date.now() - tStart;
  const passed = results.filter(r => r.ok).length;
  const failed = results.length - passed;

  const byCategory = {};
  for (const item of classified) {
    byCategory[item.category] = (byCategory[item.category] || 0) + 1;
  }

  if (opts.json) {
    console.log(JSON.stringify({
      output: opts.output,
      passed,
      failed,
      total: results.length,
      durationMs: totalMs,
      classifiedCounts: byCategory,
      results: results.map(({ name, kind, ok, status, durationMs }) => ({ name, kind, ok, status, durationMs })),
    }, null, 2));
  } else {
    console.log("");
    console.log(`PBO test:all summary: ${passed}/${results.length} passed, ${failed} failed (${totalMs}ms)`);
    console.log(`Classified non-standalone files in test/: ${Object.entries(byCategory).map(([k, v]) => `${k}=${v}`).join(", ")}`);
  }

  if (failed > 0) {
    process.exit(1);
  }
}

main();
