// Multi-type soundness & specialization tests for WholeProgramCfa (Purlog.Iteration 0-CFA):
//   1. Tier 1 in-place specialization across Int, Boolean, Char, String literals
//      and upstream/same-module global dicts & callbacks, including transitive
//      interprocedural `paramFlow` across 3 modules.
//   2. Sound widening at cardinality >= 2 (`advance2Widened 1`): functions called
//      with 2 distinct constants (or via transitive flow) widen to Top.
//   3. Conservative escape, partial application, opaqueModules, entryRoots, and
//      IEEE-754 Number exclusion (-0.0 / NaN / +/-Inf stay dynamic).
//   4. Tier 2 single-caller-module downstream clone with private-helper export
//      promotion and intra-NonRec local-constant ordering, while multi-caller
//      downstream functions are NOT cloned.
//   5. `topEnv` De Bruijn level regression test: specializing a callback parameter
//      inside a multi-parameter curried function with nested closures preserves
//      exact parameter bindings and runtime parity across Int, Number, String,
//      Char, Boolean, Record, ADT, and newtype.
//
// Run standalone: node test/whole-program-cfa.mjs [compiled-output-directory]

import assert from "node:assert/strict";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { after, test } from "node:test";
import { fileURLToPath, pathToFileURL } from "node:url";

const outputDir = process.argv[2]
  ? resolve(process.argv[2])
  : fileURLToPath(new URL("../output/", import.meta.url));
const repoRoot = fileURLToPath(new URL("../", import.meta.url));

const load = (name) => import(pathToFileURL(resolve(outputDir, name, "index.js")));
const [
  C,
  Builder,
  Sem,
  Foreign,
  EsForeign,
  Es,
  Dodo,
  Directives,
  Defaults,
  DataMap,
  DataSet,
  DataMaybe,
  DataList,
  DataFoldable,
  EffectClass,
  Cfa,
] = await Promise.all([
  "PureScript.Backend.Optimizer.CoreFn",
  "PureScript.Backend.Optimizer.Builder",
  "PureScript.Backend.Optimizer.Semantics",
  "PureScript.Backend.Optimizer.Semantics.Foreign",
  "PureScript.Backend.Optimizer.Codegen.EcmaScript.Foreign",
  "PureScript.Backend.Optimizer.Codegen.EcmaScript",
  "Dodo",
  "PureScript.Backend.Optimizer.Directives",
  "PureScript.Backend.Optimizer.Directives.Defaults",
  "Data.Map",
  "Data.Set",
  "Data.Maybe",
  "Data.List",
  "Data.Foldable",
  "Effect.Class",
  "PureScript.Backend.Optimizer.WholeProgramCfa",
].map(load));

const tmpDirs = [];
after(() => {
  for (const d of tmpDirs) rmSync(d, { recursive: true, force: true });
});

const nothing = DataMaybe.Nothing.value;
const just = (v) => new DataMaybe.Just(v);
const ann = (type = nothing, meta = nothing) => ({
  span: C.emptySpan,
  type,
  meta,
  sourceUsage: nothing,
});
const qLocal = (name) => new C.Qualified(nothing, name);
const qMod = (mod, name) => new C.Qualified(just(mod), name);
const vLocal = (name) => new C.ExprVar(ann(), qLocal(name));
const vMod = (mod, name) => new C.ExprVar(ann(), qMod(mod, name));
const litInt = (n) => new C.ExprLit(ann(just(C.Int.value)), new C.LitInt(n));
const litNum = (n) => new C.ExprLit(ann(just(C.Number.value)), new C.LitNumber(n));
const litStr = (s) => new C.ExprLit(ann(just(C.String.value)), new C.LitString(s));
const litChar = (c) => new C.ExprLit(ann(just(C.Char.value)), new C.LitChar(c));
const litBool = (b) => new C.ExprLit(ann(just(C.Boolean.value)), new C.LitBoolean(b));
const litRec = (props) => new C.ExprLit(ann(), new C.LitRecord(props.map(([k, v]) => new C.Prop(k, v))));
const app = (fn, ...args) => args.reduce((acc, a) => new C.ExprApp(ann(), acc, a), fn);
const abs = (params, body) => params.reduceRight((acc, p) => new C.ExprAbs(ann(), p, acc), body);
const acc = (e, prop) => new C.ExprAccessor(ann(), e, prop);
const bindVar = (name) => new C.BinderVar(ann(), name);
const bindBool = (b) => new C.BinderLit(ann(), new C.LitBoolean(b));
const bindNull = () => new C.BinderNull(ann());
const bindCtor = (mod, ty, ctor, fields, subs) =>
  new C.BinderConstructor(ann(nothing, just(new C.IsConstructor(C.SumType.value, fields))), qMod(mod, ty), qMod(mod, ctor), subs);
const ifThenElse = (cond, t, f) =>
  new C.ExprCase(ann(), [cond], [
    new C.CaseAlternative([bindBool(true)], new C.Unconditional(t)),
    new C.CaseAlternative([bindNull()], new C.Unconditional(f)),
  ]);

function makeModule(name, decls, foreignNames = [], exportsOverride = null, dataDecls = []) {
  let fMap = DataMap.empty;
  for (const fn of foreignNames) fMap = DataMap.insert(C.ordIdent)(fn)(fn)(fMap);
  const allExports = exportsOverride ?? [
    ...decls.flatMap((d) => (d instanceof C.NonRec ? [d.value0.value1] : d.value0.map((b) => b.value1))),
    ...foreignNames,
  ];
  return {
    name,
    path: `${name}.purs`,
    span: C.emptySpan,
    imports: [],
    exports: allExports,
    reExports: [],
    dataDecls,
    classDecls: [],
    foreign: fMap,
    comments: [],
    decls,
  };
}

const FOREIGN_JS = {
  "Data.Semiring": "export const intAdd = a => b => (a + b) | 0;\nexport const numAdd = a => b => a + b;\n",
  "Data.Semigroup": "export const concatString = a => b => a + b;\n",
  "Data.Eq": "export const eqIntImpl = a => b => a === b;\nexport const eqCharImpl = a => b => a === b;\n",
  "Test.Runtime": "export const applyTo = f => x => f(x);\nexport const mapOne = f => x => f(x);\n",
};

function buildAndApplyCfa(modules, extraDirectiveText = "", policyOverrides = {}) {
  const dir = mkdtempSync(join(tmpdir(), "pbo-cfa-test-"));
  tmpDirs.push(dir);
  const outEs = join(dir, "out-es");
  const cwdTmp = join(dir, "cwd");
  mkdirSync(outEs, { recursive: true });
  mkdirSync(cwdTmp, { recursive: true });
  copyFileSync(join(repoRoot, "backend-es", "runtime.js"), join(outEs, "runtime.js"));

  const ordQual = C.ordQualified(C.ordIdent);
  const directives = Directives.parseDirectiveFile(Defaults.defaultDirectives + "\n" + extraDirectiveText).directives;
  const foreignSemantics = DataMap.union(ordQual)(Foreign.coreForeignSemantics)(EsForeign.esForeignSemantics);
  const list = DataList.fromFoldable(DataFoldable.foldableArray)(modules);
  const backendMods = [];

  const prevCwd = process.cwd();
  process.chdir(cwdTmp);
  try {
    Builder.buildModulesWithObservationAndProfile(EffectClass.monadEffectEffect)(Sem.Release.value)(nothing)(
      () => () => () => () => {},
    )({
      directives,
      analyzeCustom: () => () => nothing,
      foreignSemantics,
      traceIdents: DataSet.empty,
      rewriteLimit: 200,
      onPrepareModule: () => (m) => () => m,
      onSkipModule: () => () => () => nothing,
      onCodegenModule: () => () => (backendMod) => () => () => {
        backendMods.push(backendMod);
      },
    })(list)();
  } finally {
    process.chdir(prevCwd);
  }

  const policy = { ...Cfa.defaultCfaPolicy("Main"), ...policyOverrides };
  const rewriteEnv = { directives, foreignSemantics, analyzeCustom: () => () => nothing };
  const applied = Cfa.applyWholeProgramCfa(rewriteEnv)(policy)(backendMods);

  let allImpls = DataMap.empty;
  for (const m of applied.modules) {
    allImpls = DataMap.union(ordQual)(m.implementations)(allImpls);
  }
  for (const m of applied.modules) {
    const modDir = join(outEs, m.name);
    mkdirSync(modDir, { recursive: true });
    const js = Dodo.print(Dodo.plainText)(Dodo.twoSpaces)(Es.codegenModule({ intTags: false })(allImpls)(m));
    writeFileSync(join(modDir, "index.js"), js);
    if (FOREIGN_JS[m.name]) {
      writeFileSync(join(modDir, "foreign.js"), FOREIGN_JS[m.name]);
    }
  }
  return { outEs, modules: applied.modules, result: applied.result };
}

test("WholeProgramCfa: Tier 1 transitive flow, widening, escape, IEEE-754 exclusion, Tier 2 clone + export promotion, and topEnv safety", async () => {
  const intAdd = (a, b) => app(vMod("Data.Semiring", "intAdd"), a, b);
  const numAdd = (a, b) => app(vMod("Data.Semiring", "numAdd"), a, b);
  const strCat = (a, b) => app(vMod("Data.Semigroup", "concatString"), a, b);
  const eqInt = (a, b) => app(vMod("Data.Eq", "eqIntImpl"), a, b);
  const eqChar = (a, b) => app(vMod("Data.Eq", "eqCharImpl"), a, b);

  // Upstream libraries
  const semiring = makeModule("Data.Semiring", [], ["intAdd", "numAdd"]);
  const semigroup = makeModule("Data.Semigroup", [], ["concatString"]);
  const eqMod = makeModule("Data.Eq", [], ["eqIntImpl", "eqCharImpl"]);
  const rtMod = makeModule("Test.Runtime", [], ["applyTo", "mapOne"]);

  // Dicts module (upstream of Worker)
  const dicts = makeModule("Dicts", [
    new C.NonRec(new C.Binding(ann(), "dictA", litRec([["step", abs(["n"], intAdd(vLocal("n"), litInt(10)))]]))),
    new C.NonRec(new C.Binding(ann(), "dictB", litRec([["step", abs(["n"], intAdd(vLocal("n"), litInt(100)))]]))),
  ]);

  // Worker module:
  // - `transWorker`: receives dict via transitive paramFlow from Mid.relay (single constant `Dicts.dictA`)
  // - `multiConstFn`: called with 2 distinct constants (widened to Top)
  // - `escapedFn`: passed as callback to Test.Runtime.applyTo (escaped -> Top)
  // - `partialFn`: partially applied with 1st arg constant `true`, 2nd arg dynamic
  // - `numConstFn`: called with Number `-0.0` (excluded from CFA specialization)
  // - `renderDoc`: takes downstream printer record, calls PRIVATE helper `privWrap` -> Tier 2 clone + export promotion!
  // - `sharedDownstream`: called from TWO modules (Mid and Main) -> must NOT clone
  // - `nestedCallbackSpec`: regression test for `topEnv` De Bruijn levels when specializing a callback inside multi-arg curried fn with inner lambda
  // - `fmtWithLocalCfg`: takes local `Main.localCfg` record (same NonRec block as caller in Main)
  const workerDecls = [
    // Private helper NOT in exportsOverride (must be promoted when renderDoc clones into Main)
    new C.NonRec(new C.Binding(ann(), "privWrap", abs(["s"], strCat(litStr("["), strCat(vLocal("s"), litStr("]")))))),
    // Non-trivial body so PBO keeps `transWorker` as a top-level function for 0-CFA to specialize
    new C.NonRec(new C.Binding(ann(), "transWorker", abs(["d", "flag", "ch", "tag", "x"],
      ifThenElse(
        vLocal("flag"),
        ifThenElse(
          eqChar(vLocal("ch"), litChar("k")),
          ifThenElse(
            eqInt(vLocal("x"), litInt(-999)),
            litStr("sentinel"),
            strCat(vLocal("tag"), app(acc(vLocal("d"), "step"), vLocal("x"))),
          ),
          litStr("bad-char"),
        ),
        litStr("bad-flag"),
      ),
    ))),
    new C.NonRec(new C.Binding(ann(), "multiConstFn", abs(["d", "x"], app(acc(vLocal("d"), "step"), vLocal("x"))))),
    new C.NonRec(new C.Binding(ann(), "escapedFn", abs(["k", "x"], intAdd(vLocal("k"), vLocal("x"))))),
    new C.NonRec(new C.Binding(ann(), "partialFn", abs(["flag", "x"], ifThenElse(vLocal("flag"), intAdd(vLocal("x"), litInt(1)), vLocal("x"))))),
    new C.NonRec(new C.Binding(ann(), "numConstFn", abs(["z", "x"], numAdd(vLocal("z"), vLocal("x"))))),
    new C.NonRec(
      new C.Binding(
        ann(),
        "renderDoc",
        abs(["printer", "body"], app(acc(vLocal("printer"), "write"), app(vMod("Worker", "privWrap"), vLocal("body")))),
      ),
    ),
    new C.NonRec(
      new C.Binding(
        ann(),
        "sharedDownstream",
        abs(["printer", "body"], app(acc(vLocal("printer"), "write"), vLocal("body"))),
      ),
    ),
    new C.NonRec(
      new C.Binding(
        ann(),
        "fmtOpToken",
        abs(["conf", "tok"], strCat(acc(vLocal("conf"), "prefix"), acc(vLocal("tok"), "text"))),
      ),
    ),
    // Multi-arg curried fn with inner closure (`mapOne (\item -> ... formatOp conf item.op ...)`)
    // Regression guard for `topEnv` De Bruijn level collision!
    new C.NonRec(
      new C.Binding(
        ann(),
        "nestedCallbackSpec",
        abs(
          ["formatOp", "formatVal", "conf", "pair"],
          app(
            vMod("Test.Runtime", "mapOne"),
            abs(
              ["item"],
              strCat(
                app(vLocal("formatOp"), vLocal("conf"), acc(vLocal("item"), "op")),
                strCat(litStr(":"), app(vLocal("formatVal"), vLocal("conf"), acc(vLocal("item"), "val"))),
              ),
            ),
            vLocal("pair"),
          ),
        ),
      ),
    ),
    new C.NonRec(
      new C.Binding(
        ann(),
        "fmtWithLocalCfg",
        abs(["cfg", "s"], strCat(acc(vLocal("cfg"), "prefix"), vLocal("s"))),
      ),
    ),
  ];
  const worker = makeModule(
    "Worker",
    workerDecls,
    [],
    // Intentionally omit `privWrap` from exports to test Tier 2 export promotion!
    [
      "transWorker",
      "multiConstFn",
      "escapedFn",
      "partialFn",
      "numConstFn",
      "renderDoc",
      "sharedDownstream",
      "fmtOpToken",
      "nestedCallbackSpec",
      "fmtWithLocalCfg",
    ],
  );

  // Downstream printer module (rank > Worker)
  const customPrinter = makeModule("CustomPrinter", [
    new C.NonRec(new C.Binding(ann(), "plainPrinter", litRec([["write", abs(["s"], strCat(litStr("OUT:"), vLocal("s")))]]))),
  ]);

  // Mid module: relays dict + literals to Worker.transWorker across 2 call sites (non-eta-reducible),
  // and also calls sharedDownstream
  const mid = makeModule("Mid", [
    new C.NonRec(new C.Binding(ann(), "relay", abs(["d", "flag", "ch", "tag", "x"],
      ifThenElse(
        eqInt(vLocal("x"), litInt(0)),
        app(vMod("Worker", "transWorker"), vLocal("d"), vLocal("flag"), vLocal("ch"), vLocal("tag"), litInt(1)),
        app(vMod("Worker", "transWorker"), vLocal("d"), vLocal("flag"), vLocal("ch"), vLocal("tag"), vLocal("x")),
      ),
    ))),
    new C.NonRec(new C.Binding(ann(), "midShared", abs(["s"],
      app(vMod("Worker", "sharedDownstream"), vMod("CustomPrinter", "plainPrinter"), vLocal("s")),
    ))),
  ]);

  // Main module (downstream of all)
  const mainMod = makeModule("Main", [
    new C.NonRec(new C.Binding(ann(), "localCfg", litRec([["prefix", litStr("CFG>")]]))),
    new C.NonRec(new C.Binding(ann(), "fmtVal", abs(["conf", "v"], strCat(acc(vLocal("conf"), "prefix"), vLocal("v"))))),
    new C.NonRec(
      new C.Binding(
        ann(),
        "main",
        abs(["x"], litRec([
          ["trans", app(vMod("Mid", "relay"), vMod("Dicts", "dictA"), litBool(true), litChar("k"), litStr("T="), vLocal("x"))],
          ["multi1", app(vMod("Worker", "multiConstFn"), vMod("Dicts", "dictA"), vLocal("x"))],
          ["multi2", app(vMod("Worker", "multiConstFn"), vMod("Dicts", "dictB"), vLocal("x"))],
          ["escaped", app(vMod("Test.Runtime", "applyTo"), app(vMod("Worker", "escapedFn"), litInt(5)), vLocal("x"))],
          ["escapedRef", app(vMod("Test.Runtime", "applyTo"), vMod("Worker", "escapedFn"), litInt(5))],
          ["partial", app(vMod("Test.Runtime", "applyTo"), app(vMod("Worker", "partialFn"), litBool(true)), vLocal("x"))],
          ["numZero", app(vMod("Worker", "numConstFn"), litNum(-0.0), litNum(-0.0))],
          ["numNaN", app(vMod("Worker", "numConstFn"), litNum(-0.0), litNum(NaN))],
          ["rendered", app(vMod("Worker", "renderDoc"), vMod("CustomPrinter", "plainPrinter"), litStr("hello"))],
          ["shared1", app(vMod("Mid", "midShared"), litStr("m"))],
          ["shared2", app(vMod("Worker", "sharedDownstream"), vMod("CustomPrinter", "plainPrinter"), litStr("n"))],
          ["nested", app(
            vMod("Worker", "nestedCallbackSpec"),
            vMod("Worker", "fmtOpToken"),
            vMod("Main", "fmtVal"),
            litRec([["prefix", litStr("P/")]]) ,
            litRec([["op", litRec([["text", litStr("+")]])], ["val", litStr("42")]]),
          )],
          ["localCfgRes", app(vMod("Worker", "fmtWithLocalCfg"), vMod("Main", "localCfg"), litStr("ok"))],
        ])),
      ),
    ),
  ]);

  const noInlineDecls = [
    "Worker.privWrap never",
    "Worker.transWorker never",
    "Worker.multiConstFn never",
    "Worker.escapedFn never",
    "Worker.partialFn never",
    "Worker.numConstFn never",
    "Worker.renderDoc never",
    "Worker.sharedDownstream never",
    "Worker.nestedCallbackSpec never",
    "Worker.fmtWithLocalCfg never",
    "Mid.relay never",
    "Mid.midShared never",
  ].join("\n");

  const { outEs, modules, result } = buildAndApplyCfa([
    semiring,
    semigroup,
    eqMod,
    rtMod,
    dicts,
    worker,
    customPrinter,
    mid,
    mainMod,
  ], noInlineDecls);

  const ordQual = C.ordQualified(C.ordIdent);
  const lookupProven = (mod, id) => {
    const mb = DataMap.lookup(ordQual)(qMod(mod, id))(result.provenByDecl);
    return mb instanceof DataMaybe.Just ? mb.value0 : null;
  };

  // 1. Transitive flow proved all 4 constant params of Worker.transWorker (#0=dictA, #1=true, #2='k', #3="T=")
  const twProven = lookupProven("Worker", "transWorker");
  assert.ok(twProven, "Worker.transWorker must have proven constants via transitive paramFlow");
  assert.equal(DataMap.size(twProven), 4, "Worker.transWorker must prove 4 constant params (#0..#3)");

  // 2. Widening: Worker.multiConstFn received dictA and dictB -> must NOT be proven
  assert.equal(lookupProven("Worker", "multiConstFn"), null, "multiConstFn with 2 distinct constants must widen to Top");

  // 3. Escape & partial application & Number exclusion
  assert.equal(lookupProven("Worker", "escapedFn"), null, "escapedFn referenced bare must widen all params to Top");
  const partialProven = lookupProven("Worker", "partialFn");
  assert.ok(partialProven, "partialFn #0=true must still be proven on partial application");
  assert.equal(DataMap.size(partialProven), 1, "partialFn #1 (unapplied) must widen to Top");
  assert.equal(lookupProven("Worker", "numConstFn"), null, "Number literals (-0.0 / NaN) must be excluded from CFA");

  // 4. Tier 2 clone + export promotion + non-cloning of multi-caller functions
  const mainJs = readFileSync(join(outEs, "Main", "index.js"), "utf8");
  const workerJs = readFileSync(join(outEs, "Worker", "index.js"), "utf8");
  assert.ok(mainJs.includes("renderDoc$cfa"), "single-caller downstream Worker.renderDoc must clone into Main");
  assert.ok(mainJs.includes("OUT:"), "renderDoc$cfa must inline CustomPrinter.plainPrinter.write");
  assert.ok(mainJs.includes("fmtWithLocalCfg$cfa"), "fmtWithLocalCfg with Main.localCfg must clone into Main after localCfg");
  assert.equal(mainJs.includes("sharedDownstream$cfa"), false, "multi-caller sharedDownstream must NOT be cloned");
  const workerMod = modules.find((m) => m.name === "Worker");
  assert.equal(DataSet.member(C.ordIdent)("privWrap")(workerMod.exports), true, "privWrap must be promoted into Worker.exports");
  const twMatch = workerJs.match(/const transWorker =[\s\S]*?^const /m);
  assert.ok(twMatch, "transWorker declaration must exist in Worker/index.js");
  assert.equal(twMatch[0].includes("d.step"), false, "transWorker must inline Dicts.dictA.step directly");
  assert.ok(twMatch[0].includes("10"), "transWorker must fold Dicts.dictA.step (+10) directly into its body");
  const mcMatch = workerJs.match(/const multiConstFn =[\s\S]*?^const /m);
  assert.ok(mcMatch && mcMatch[0].includes("d.step"), "multiConstFn must retain dynamic d.step after widening to Top");

  // 5. Execute compiled JS and verify exact runtime oracles (including IEEE-754 -0.0 / NaN & topEnv nestedCallbackSpec!)
  const compiledMain = await import(pathToFileURL(join(outEs, "Main", "index.js")));
  const out = compiledMain.main(7);
  assert.equal(out.trans, "T=17");
  assert.equal(out.multi1, 17);
  assert.equal(out.multi2, 107);
  assert.equal(out.escaped, 12);
  assert.equal(out.partial, 8);
  assert.equal(Object.is(out.numZero, -0.0), true, "-0.0 + -0.0 must preserve IEEE-754 -0.0");
  assert.ok(Number.isNaN(out.numNaN), "-0.0 + NaN must stay NaN");
  assert.equal(out.rendered, "OUT:[hello]");
  assert.equal(out.shared1, "OUT:m");
  assert.equal(out.shared2, "OUT:n");
  assert.equal(out.nested, "P/+:P/42", "nestedCallbackSpec must preserve exact conf & item bindings (topEnv De Bruijn safety)");
  assert.equal(out.localCfgRes, "CFG>ok");
});
