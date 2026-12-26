// Regression tests for PBO branch-distribution duplication guard (Cliff 2):
//   1. Single-level fusion (multi-arm Maybe producer into tiny consumer arm)
//      stays 100% fused with 0 intermediate constructor allocations.
//   2. Disjoint 1-to-1 ADT case-of-case fusion (Step/Maybe/Either with at most
//      1 leaf per constructor tag) stays 100% fused up to size 128 (0 duplication).
//   3. Chained Maybe and Either binds (lengths 2, 4, 6) with multi-arm producers
//      stay strictly O(N) linear in IR size and branch count instead of blowing
//      up exponentially O(k^n), across Int, Number (NaN, -0.0, non-associative
//      float arithmetic), String, Boolean, Record, ADT, and newtype.
//
// Run standalone: node test/branch-dist-duplication-guard.mjs [compiled-output-directory]

import assert from "node:assert/strict";
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { after, test } from "node:test";
import { fileURLToPath, pathToFileURL } from "node:url";
import { measureIrMetrics } from "../tools/pbo-pass-harness.mjs";

const outputDir = process.argv[2]
  ? resolve(process.argv[2])
  : fileURLToPath(new URL("../output/", import.meta.url));
const repoRoot = fileURLToPath(new URL("../", import.meta.url));

const load = (name) => import(pathToFileURL(resolve(outputDir, name, "index.js")));
const [
  C,
  Builder,
  Sem,
  Syn,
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
] = await Promise.all([
  "PureScript.Backend.Optimizer.CoreFn",
  "PureScript.Backend.Optimizer.Builder",
  "PureScript.Backend.Optimizer.Semantics",
  "PureScript.Backend.Optimizer.Syntax",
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
const vLocal = (name, ty = nothing) => new C.ExprVar(ann(ty), qLocal(name));
const vMod = (mod, name, ty = nothing, meta = nothing) => new C.ExprVar(ann(ty, meta), qMod(mod, name));
const litInt = (n) => new C.ExprLit(ann(just(C.Int.value)), new C.LitInt(n));
const litNum = (n) => new C.ExprLit(ann(just(C.Number.value)), new C.LitNumber(n));
const litStr = (s) => new C.ExprLit(ann(just(C.String.value)), new C.LitString(s));
const litBool = (b) => new C.ExprLit(ann(just(C.Boolean.value)), new C.LitBoolean(b));
const litRec = (props) => new C.ExprLit(ann(), new C.LitRecord(props.map(([k, v]) => new C.Prop(k, v))));
const app = (fn, ...args) => args.reduce((acc, a) => new C.ExprApp(ann(), acc, a), fn);
const abs = (params, body) => params.reduceRight((acc, p) => new C.ExprAbs(ann(), p, acc), body);
const acc = (expr, prop) => new C.ExprAccessor(ann(), expr, prop);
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

const eqInt = (a, b) => app(vMod("Data.Eq", "eqIntImpl"), a, b);
const intAdd = (a, b) => app(vMod("Data.Semiring", "intAdd"), a, b);
const intSub = (a, b) => app(vMod("Data.Ring", "intSub"), a, b);
const intShl = (a, b) => app(vMod("Data.Int.Bits", "shl"), a, b);
const intOr = (a, b) => app(vMod("Data.Int.Bits", "or"), a, b);
const intGte = (a, b) => app(vMod("Data.Ord", "greaterThanOrEq"), vMod("Data.Ord", "ordInt"), a, b);
const intLte = (a, b) => app(vMod("Data.Ord", "lessThanOrEq"), vMod("Data.Ord", "ordInt"), a, b);
const boolAnd = (a, b) => app(vMod("Data.HeytingAlgebra", "boolConj"), a, b);
const boolOr = (a, b) => app(vMod("Data.HeytingAlgebra", "boolDisj"), a, b);
const numAdd = (a, b) => app(vMod("Data.Semiring", "numAdd"), a, b);
const numSub = (a, b) => app(vMod("Data.Ring", "numSub"), a, b);
const numNeg = (a) => app(vMod("Data.Ring", "negate"), vMod("Data.Ring", "ringNumber"), a);
const strCat = (a, b) => app(vMod("Data.Semigroup", "concatString"), a, b);

const mkJust = (x) => app(vMod("Data.Maybe", "Just"), x);
const mkNothing = () => vMod("Data.Maybe", "Nothing");
const bindMaybe = (m, param, kBody) =>
  app(vMod("Data.Maybe", "bindMaybe"), m, abs([param], kBody));

const mkRight = (x) => app(vMod("Data.Either", "Right"), x);
const mkLeft = (x) => app(vMod("Data.Either", "Left"), x);
const bindEither = (m, param, kBody) =>
  app(vMod("Data.Either", "bindEither"), m, abs([param], kBody));

function makeModule(name, decls, foreignNames = [], dataDecls = []) {
  let fMap = DataMap.empty;
  for (const fn of foreignNames) fMap = DataMap.insert(C.ordIdent)(fn)(fn)(fMap);
  return {
    name,
    path: `${name}.purs`,
    span: C.emptySpan,
    imports: [],
    exports: [
      ...decls.flatMap((d) => (d instanceof C.NonRec ? [d.value0.value1] : d.value0.map((b) => b.value1))),
      ...foreignNames,
    ],
    reExports: [],
    dataDecls,
    classDecls: [],
    foreign: fMap,
    comments: [],
    decls,
  };
}

function baseModules() {
  const mkForeign = (name, fns) => makeModule(name, [], fns);
  const dataOrd = makeModule(
    "Data.Ord",
    [
      new C.NonRec(new C.Binding(ann(), "ordInt", litRec([["compare", vMod("Data.Ord", "ordIntImpl")]]))),
      new C.NonRec(new C.Binding(ann(), "greaterThanOrEq", abs(["dict", "a", "b"], app(vMod("Data.Ord", "gteImpl"), vLocal("a"), vLocal("b"))))),
      new C.NonRec(new C.Binding(ann(), "lessThanOrEq", abs(["dict", "a", "b"], app(vMod("Data.Ord", "lteImpl"), vLocal("a"), vLocal("b"))))),
    ],
    ["ordIntImpl", "gteImpl", "lteImpl"],
  );
  const dataRing = makeModule(
    "Data.Ring",
    [
      new C.NonRec(new C.Binding(ann(), "ringNumber", litRec([["sub", vMod("Data.Ring", "numSub")]]))),
      new C.NonRec(new C.Binding(ann(), "negate", abs(["dict", "x"], numSub(litNum(0.0), vLocal("x"))))),
    ],
    ["intSub", "numSub"],
  );
  const dataMaybe = makeModule(
    "Data.Maybe",
    [
      new C.NonRec(new C.Binding(ann(), "Nothing", new C.ExprConstructor(ann(), "Maybe", "Nothing", []))),
      new C.NonRec(new C.Binding(ann(), "Just", new C.ExprConstructor(ann(), "Maybe", "Just", ["value0"]))),
      new C.NonRec(
        new C.Binding(
          ann(),
          "bindMaybe",
          abs(
            ["m", "k"],
            new C.ExprCase(ann(), [vLocal("m")], [
              new C.CaseAlternative([bindCtor("Data.Maybe", "Maybe", "Just", ["value0"], [bindVar("x")])], new C.Unconditional(app(vLocal("k"), vLocal("x")))),
              new C.CaseAlternative([bindCtor("Data.Maybe", "Maybe", "Nothing", [], [])], new C.Unconditional(mkNothing())),
            ]),
          ),
        ),
      ),
    ],
    [],
    [{ name: "Maybe", typeVars: ["a"], constructors: [{ name: "Nothing", fields: [] }, { name: "Just", fields: [new C.TypeVar("a")] }] }],
  );
  const dataEither = makeModule(
    "Data.Either",
    [
      new C.NonRec(new C.Binding(ann(), "Left", new C.ExprConstructor(ann(), "Either", "Left", ["value0"]))),
      new C.NonRec(new C.Binding(ann(), "Right", new C.ExprConstructor(ann(), "Either", "Right", ["value0"]))),
      new C.NonRec(
        new C.Binding(
          ann(),
          "bindEither",
          abs(
            ["m", "k"],
            new C.ExprCase(ann(), [vLocal("m")], [
              new C.CaseAlternative([bindCtor("Data.Either", "Either", "Right", ["value0"], [bindVar("x")])], new C.Unconditional(app(vLocal("k"), vLocal("x")))),
              new C.CaseAlternative([bindCtor("Data.Either", "Either", "Left", ["value0"], [bindVar("e")])], new C.Unconditional(mkLeft(vLocal("e")))),
            ]),
          ),
        ),
      ),
    ],
    [],
    [
      {
        name: "Either",
        typeVars: ["e", "a"],
        constructors: [
          { name: "Left", fields: [new C.TypeVar("e")] },
          { name: "Right", fields: [new C.TypeVar("a")] },
        ],
      },
    ],
  );
  return [
    mkForeign("Data.Eq", ["eqIntImpl"]),
    mkForeign("Data.Semiring", ["intAdd", "numAdd"]),
    mkForeign("Data.Int.Bits", ["shl", "or"]),
    mkForeign("Data.HeytingAlgebra", ["boolConj", "boolDisj"]),
    mkForeign("Data.Semigroup", ["concatString"]),
    dataOrd,
    dataRing,
    dataMaybe,
    dataEither,
  ];
}

const FOREIGN_JS = {
  "Data.Eq": "export const eqIntImpl = a => b => a === b;\n",
  "Data.Semiring": "export const intAdd = a => b => (a + b) | 0;\nexport const numAdd = a => b => a + b;\n",
  "Data.Int.Bits": "export const shl = a => b => a << b;\nexport const or = a => b => a | b;\n",
  "Data.HeytingAlgebra": "export const boolConj = a => b => a && b;\nexport const boolDisj = a => b => a || b;\n",
  "Data.Semigroup": "export const concatString = a => b => a + b;\n",
  "Data.Ord": "export const ordIntImpl = lt => eq => gt => a => b => a < b ? lt : (a === b ? eq : gt);\nexport const gteImpl = a => b => a >= b;\nexport const lteImpl = a => b => a <= b;\n",
  "Data.Ring": "export const intSub = a => b => (a - b) | 0;\nexport const numSub = a => b => a - b;\n",
};

function compileModules(modules, { optimizeEnabled = true } = {}) {
  const dir = mkdtempSync(join(tmpdir(), "pbo-cliff2-test-"));
  tmpDirs.push(dir);
  const outEs = join(dir, "out-es");
  const cwdTmp = join(dir, "cwd");
  mkdirSync(outEs, { recursive: true });
  mkdirSync(cwdTmp, { recursive: true });
  copyFileSync(join(repoRoot, "backend-es", "runtime.js"), join(outEs, "runtime.js"));

  const ordQual = C.ordQualified(C.ordIdent);
  const directives = optimizeEnabled
    ? Directives.parseDirectiveFile(Defaults.defaultDirectives).directives
    : DataMap.empty;
  const foreignSemantics = optimizeEnabled
    ? DataMap.union(ordQual)(Foreign.coreForeignSemantics)(EsForeign.esForeignSemantics)
    : DataMap.empty;
  const profile = optimizeEnabled ? Sem.Release.value : Sem.Dev.value;

  const list = DataList.fromFoldable(DataFoldable.foldableArray)(modules);
  let allImpls = DataMap.empty;
  const backendMods = new Map();

  const prevCwd = process.cwd();
  process.chdir(cwdTmp);
  try {
    Builder.buildModulesWithObservationAndProfile(EffectClass.monadEffectEffect)(profile)(nothing)(
      () => () => () => () => {},
    )({
      directives,
      analyzeCustom: () => () => nothing,
      foreignSemantics,
      traceIdents: DataSet.empty,
      rewriteLimit: 200,
      onPrepareModule: () => (m) => () => m,
      onSkipModule: () => () => () => nothing,
      onCodegenModule: (build) => (coreFnMod) => (backendMod) => () => () => {
        allImpls = DataMap.union(ordQual)(build.implementations)(allImpls);
        backendMods.set(coreFnMod.name, backendMod);
        const doc = Es.codegenModule({ intTags: false })(allImpls)(backendMod);
        const js = Dodo.print(Dodo.plainText)(Dodo.twoSpaces)(doc);
        const modDir = join(outEs, coreFnMod.name);
        mkdirSync(modDir, { recursive: true });
        writeFileSync(join(modDir, "index.js"), js);
        if (FOREIGN_JS[coreFnMod.name]) {
          writeFileSync(join(modDir, "foreign.js"), FOREIGN_JS[coreFnMod.name]);
        }
      },
    })(list)();
  } finally {
    process.chdir(prevCwd);
  }
  return { outEs, backendMods };
}

function measureExpr(name, expr) {
  const m = measureIrMetrics([{ name: "ChainFixture", bindings: [{ recursive: false, bindings: [{ value0: name, value1: expr }] }] }], Syn, C);
  return { irNodes: m.irNodes, branches: m.branchNodes, ctors: m.ctorNodes };
}

function findBinding(bm, name) {
  for (const grp of bm.bindings) {
    for (const b of grp.bindings) {
      if (b.value0 === name) return b.value1;
    }
  }
  throw new Error(`Binding ${name} not found`);
}

function buildSuiteModule() {
  const hexVal = abs(
    ["c"],
    ifThenElse(
      boolAnd(intGte(vLocal("c"), litInt(48)), intLte(vLocal("c"), litInt(57))),
      mkJust(intSub(vLocal("c"), litInt(48))),
      ifThenElse(
        boolAnd(intGte(vLocal("c"), litInt(65)), intLte(vLocal("c"), litInt(70))),
        mkJust(intSub(vLocal("c"), litInt(55))),
        ifThenElse(
          boolAnd(intGte(vLocal("c"), litInt(97)), intLte(vLocal("c"), litInt(102))),
          mkJust(intSub(vLocal("c"), litInt(87))),
          mkNothing(),
        ),
      ),
    ),
  );

  const hexValEither = abs(
    ["c"],
    ifThenElse(
      boolAnd(intGte(vLocal("c"), litInt(48)), intLte(vLocal("c"), litInt(57))),
      mkRight(intSub(vLocal("c"), litInt(48))),
      ifThenElse(
        boolAnd(intGte(vLocal("c"), litInt(65)), intLte(vLocal("c"), litInt(70))),
        mkRight(intSub(vLocal("c"), litInt(55))),
        ifThenElse(
          boolAnd(intGte(vLocal("c"), litInt(97)), intLte(vLocal("c"), litInt(102))),
          mkRight(intSub(vLocal("c"), litInt(87))),
          mkLeft(litStr("bad-hex")),
        ),
      ),
    ),
  );

  // Single-level fusion: must keep 0 Just/Nothing allocations
  const singleFuse = abs(
    ["c"],
    new C.ExprCase(ann(), [app(vMod("ChainFixture", "hexVal"), vLocal("c"))], [
      new C.CaseAlternative([bindCtor("Data.Maybe", "Maybe", "Just", ["value0"], [bindVar("d")])], new C.Unconditional(intAdd(vLocal("d"), litInt(1)))),
      new C.CaseAlternative([bindCtor("Data.Maybe", "Maybe", "Nothing", [], [])], new C.Unconditional(litInt(-1))),
    ]),
  );

  // Disjoint 1-to-1 ADT case-of-case: 1 Done leaf, 1 Loop leaf, 1 Fail leaf -> 0 duplication!
  const stepProducer = abs(
    ["x"],
    ifThenElse(
      eqInt(vLocal("x"), litInt(0)),
      app(vMod("ChainFixture", "Done"), intAdd(vLocal("x"), litInt(10))),
      ifThenElse(
        eqInt(vLocal("x"), litInt(1)),
        app(vMod("ChainFixture", "Loop"), intAdd(vLocal("x"), litInt(20))),
        app(vMod("ChainFixture", "Fail"), litStr("oops")),
      ),
    ),
  );
  // Larger consumer (> 32 nodes total, still <= 128) that MUST fuse because tags are disjoint (extraDup == 0)
  const disjointStepFuse = abs(
    ["x"],
    new C.ExprCase(ann(), [app(vMod("ChainFixture", "stepProducer"), vLocal("x"))], [
      new C.CaseAlternative(
        [bindCtor("ChainFixture", "Step", "Done", ["value0"], [bindVar("n")])],
        new C.Unconditional(
          ifThenElse(
            intGte(vLocal("n"), litInt(5)),
            intAdd(intAdd(vLocal("n"), litInt(1)), intAdd(vLocal("n"), litInt(2))),
            intAdd(vLocal("n"), litInt(99)),
          ),
        ),
      ),
      new C.CaseAlternative(
        [bindCtor("ChainFixture", "Step", "Loop", ["value0"], [bindVar("n")])],
        new C.Unconditional(
          ifThenElse(
            intLte(vLocal("n"), litInt(50)),
            intAdd(vLocal("n"), litInt(3)),
            intSub(vLocal("n"), litInt(3)),
          ),
        ),
      ),
      new C.CaseAlternative(
        [bindCtor("ChainFixture", "Step", "Fail", ["value0"], [bindVar("_")])],
        new C.Unconditional(litInt(-1)),
      ),
    ]),
  );

  const mkMaybeChain = (len) => {
    const params = Array.from({ length: len }, (_, i) => `c${i}`);
    let accExpr = vLocal("d0");
    for (let i = 1; i < len; i++) {
      accExpr = intOr(intShl(accExpr, litInt(4)), vLocal(`d${i}`));
    }
    let body = mkJust(app(vMod("ChainFixture", "Hex"), accExpr));
    for (let i = len - 1; i >= 0; i--) {
      body = bindMaybe(app(vMod("ChainFixture", "hexVal"), vLocal(`c${i}`)), `d${i}`, body);
    }
    return abs(params, body);
  };

  const mkEitherChain = (len) => {
    const params = Array.from({ length: len }, (_, i) => `c${i}`);
    let accExpr = vLocal("d0");
    for (let i = 1; i < len; i++) {
      accExpr = intOr(intShl(accExpr, litInt(4)), vLocal(`d${i}`));
    }
    let body = mkRight(accExpr);
    for (let i = len - 1; i >= 0; i--) {
      body = bindEither(app(vMod("ChainFixture", "hexValEither"), vLocal(`c${i}`)), `d${i}`, body);
    }
    return abs(params, body);
  };

  // Multi-type producer returning Record + ADT + Number (-0.0 / NaN / non-assoc) + String + Boolean
  const parseField = abs(
    ["c", "z"],
    ifThenElse(
      eqInt(vLocal("c"), litInt(0)),
      mkJust(litRec([["v", litNum(0.5)], ["s", litStr("zero")], ["b", litBool(true)], ["t", app(vMod("ChainFixture", "Done"), litInt(0))]])),
      ifThenElse(
        eqInt(vLocal("c"), litInt(1)),
        mkJust(litRec([["v", numNeg(vLocal("z"))], ["s", litStr("negz")], ["b", litBool(false)], ["t", app(vMod("ChainFixture", "Loop"), litInt(1))]])),
        ifThenElse(
          eqInt(vLocal("c"), litInt(2)),
          mkJust(litRec([["v", litNum(1.25)], ["s", litStr("two")], ["b", litBool(true)], ["t", app(vMod("ChainFixture", "Fail"), litStr("two"))]])),
          mkNothing(),
        ),
      ),
    ),
  );

  const chainMultiType4 = abs(
    ["a", "b", "c", "d", "z"],
    bindMaybe(
      app(vMod("ChainFixture", "parseField"), vLocal("a"), vLocal("z")),
      "r0",
      bindMaybe(
        app(vMod("ChainFixture", "parseField"), vLocal("b"), vLocal("z")),
        "r1",
        bindMaybe(
          app(vMod("ChainFixture", "parseField"), vLocal("c"), vLocal("z")),
          "r2",
          bindMaybe(
            app(vMod("ChainFixture", "parseField"), vLocal("d"), vLocal("z")),
            "r3",
            mkJust(
              litRec([
                ["sum", numAdd(numAdd(numAdd(acc(vLocal("r0"), "v"), acc(vLocal("r1"), "v")), acc(vLocal("r2"), "v")), acc(vLocal("r3"), "v"))],
                ["nonAssoc", numAdd(numAdd(litNum(1.0e16), numAdd(litNum(-1.0e16), litNum(1.0))), acc(vLocal("r1"), "v"))],
                ["text", strCat(acc(vLocal("r0"), "s"), strCat(litStr(":"), strCat(acc(vLocal("r1"), "s"), strCat(litStr(":"), strCat(acc(vLocal("r2"), "s"), strCat(litStr(":"), acc(vLocal("r3"), "s")))))))],
                ["ok", boolOr(boolOr(boolAnd(acc(vLocal("r0"), "b"), acc(vLocal("r1"), "b")), acc(vLocal("r2"), "b")), acc(vLocal("r3"), "b"))],
              ]),
            ),
          ),
        ),
      ),
    ),
  );

  const stepDataDecl = {
    name: "Step",
    typeVars: [],
    constructors: [
      { name: "Done", fields: [C.Int.value] },
      { name: "Loop", fields: [C.Int.value] },
      { name: "Fail", fields: [C.String.value] },
    ],
  };

  return makeModule(
    "ChainFixture",
    [
      new C.NonRec(new C.Binding(ann(), "Done", new C.ExprConstructor(ann(), "Step", "Done", ["value0"]))),
      new C.NonRec(new C.Binding(ann(), "Loop", new C.ExprConstructor(ann(), "Step", "Loop", ["value0"]))),
      new C.NonRec(new C.Binding(ann(), "Fail", new C.ExprConstructor(ann(), "Step", "Fail", ["value0"]))),
      new C.NonRec(new C.Binding(ann(nothing, just(C.IsNewtype.value)), "Hex", abs(["x"], vLocal("x")))),
      new C.NonRec(new C.Binding(ann(), "hexVal", hexVal)),
      new C.NonRec(new C.Binding(ann(), "hexValEither", hexValEither)),
      new C.NonRec(new C.Binding(ann(), "stepProducer", stepProducer)),
      new C.NonRec(new C.Binding(ann(), "singleFuse", singleFuse)),
      new C.NonRec(new C.Binding(ann(), "disjointStepFuse", disjointStepFuse)),
      new C.NonRec(new C.Binding(ann(), "chainMaybe2", mkMaybeChain(2))),
      new C.NonRec(new C.Binding(ann(), "chainMaybe4", mkMaybeChain(4))),
      new C.NonRec(new C.Binding(ann(), "chainMaybe6", mkMaybeChain(6))),
      new C.NonRec(new C.Binding(ann(), "chainEither4", mkEitherChain(4))),
      new C.NonRec(new C.Binding(ann(), "chainEither6", mkEitherChain(6))),
      new C.NonRec(new C.Binding(ann(), "parseField", parseField)),
      new C.NonRec(new C.Binding(ann(), "chainMultiType4", chainMultiType4)),
    ],
    [],
    [stepDataDecl],
  );
}

test("single-level and disjoint ADT case-of-case stay fused while chained Maybe/Either/multi-type binds scale linearly", async () => {
  const mods = [...baseModules(), buildSuiteModule()];
  const opt = compileModules(mods, { optimizeEnabled: true });
  const noOpt = compileModules(mods, { optimizeEnabled: false });

  const bm = opt.backendMods.get("ChainFixture");
  const mSingle = measureExpr("singleFuse", findBinding(bm, "singleFuse"));
  const mDisjoint = measureExpr("disjointStepFuse", findBinding(bm, "disjointStepFuse"));
  const mM2 = measureExpr("chainMaybe2", findBinding(bm, "chainMaybe2"));
  const mM4 = measureExpr("chainMaybe4", findBinding(bm, "chainMaybe4"));
  const mM6 = measureExpr("chainMaybe6", findBinding(bm, "chainMaybe6"));
  const mE4 = measureExpr("chainEither4", findBinding(bm, "chainEither4"));
  const mE6 = measureExpr("chainEither6", findBinding(bm, "chainEither6"));
  const mMT4 = measureExpr("chainMultiType4", findBinding(bm, "chainMultiType4"));

  // 1. Legitimate single-level and disjoint fusion MUST stay fused (0 intermediate ctors)
  assert.equal(mSingle.ctors, 0, `singleFuse must eliminate all Just/Nothing ctors (got ${mSingle.ctors})`);
  assert.equal(mSingle.branches, 1, `singleFuse must fuse into 1 branch (got ${mSingle.branches})`);
  assert.equal(mDisjoint.ctors, 0, `disjointStepFuse must eliminate all Step ctors (got ${mDisjoint.ctors})`);

  // 2. Chained Maybe/Either/multi-type binds MUST stay O(N) linear (not 3^n exponential)
  assert.ok(mM4.irNodes < 300, `chainMaybe4 must stay linear and compact (got ${mM4.irNodes} IR nodes)`);
  assert.ok(mM6.irNodes < 2.0 * mM4.irNodes, `chainMaybe6 (${mM6.irNodes}) must scale linearly vs chainMaybe4 (${mM4.irNodes})`);
  assert.ok(mM4.branches <= 10, `chainMaybe4 must not explode branch count (got ${mM4.branches})`);
  assert.ok(mE4.irNodes < 320, `chainEither4 must stay linear and compact (got ${mE4.irNodes} IR nodes)`);
  assert.ok(mE6.irNodes < 2.0 * mE4.irNodes, `chainEither6 (${mE6.irNodes}) must scale linearly vs chainEither4 (${mE4.irNodes})`);
  assert.ok(mMT4.irNodes < 300, `chainMultiType4 must stay linear (got ${mMT4.irNodes} IR nodes)`);

  // 3. Exact runtime parity against unoptimized JS across Int, Number (NaN, -0.0, non-assoc), String, Boolean, Record, ADT, newtype
  const optMod = await import(pathToFileURL(join(opt.outEs, "ChainFixture", "index.js")).href);
  const rawMod = await import(pathToFileURL(join(noOpt.outEs, "ChainFixture", "index.js")).href);

  for (const c of [48, 57, 65, 70, 97, 102, 32, -1]) {
    assert.strictEqual(optMod.singleFuse(c), rawMod.singleFuse(c), `singleFuse(${c})`);
  }
  for (const x of [0, 1, 2, -5]) {
    assert.strictEqual(optMod.disjointStepFuse(x), rawMod.disjointStepFuse(x), `disjointStepFuse(${x})`);
  }
  assert.deepStrictEqual(optMod.chainMaybe2(48)(65), rawMod.chainMaybe2(48)(65));
  assert.deepStrictEqual(optMod.chainMaybe4(48)(65)(97)(57), rawMod.chainMaybe4(48)(65)(97)(57));
  assert.deepStrictEqual(optMod.chainMaybe4(48)(32)(97)(57), rawMod.chainMaybe4(48)(32)(97)(57));
  assert.deepStrictEqual(optMod.chainMaybe6(48)(65)(97)(57)(70)(102), rawMod.chainMaybe6(48)(65)(97)(57)(70)(102));
  assert.deepStrictEqual(optMod.chainEither4(48)(65)(97)(57), rawMod.chainEither4(48)(65)(97)(57));
  assert.deepStrictEqual(optMod.chainEither4(48)(65)(32)(57), rawMod.chainEither4(48)(65)(32)(57));
  assert.deepStrictEqual(optMod.chainEither6(48)(65)(97)(57)(70)(102), rawMod.chainEither6(48)(65)(97)(57)(70)(102));

  // IEEE-754 edge cases in multi-type chain: -0.0 preservation, NaN propagation, non-associative float sum
  const mtNegZOpt = optMod.chainMultiType4(1)(1)(1)(1)(0.0);
  const mtNegZRaw = rawMod.chainMultiType4(1)(1)(1)(1)(0.0);
  assert.strictEqual(mtNegZOpt.tag, "Just");
  assert.strictEqual(Object.is(mtNegZOpt._1.sum, -0.0), true, "sum of four -0.0 must preserve -0.0");
  assert.strictEqual(Object.is(mtNegZOpt._1.nonAssoc, 0.0), true, "1e16 + (-1e16 + 1.0) + (-0.0) must remain +0.0");
  assert.strictEqual(mtNegZOpt._1.text, mtNegZRaw._1.text);
  assert.strictEqual(mtNegZOpt._1.ok, mtNegZRaw._1.ok);

  const mtNanOpt = optMod.chainMultiType4(0)(1)(2)(0)(Number.NaN);
  assert.strictEqual(mtNanOpt.tag, "Just");
  assert.strictEqual(Number.isNaN(mtNanOpt._1.sum), true, "NaN must propagate through chainMultiType4");
  assert.deepStrictEqual(optMod.chainMultiType4(0)(9)(2)(0)(0.0), rawMod.chainMultiType4(0)(9)(2)(0)(0.0));
});
