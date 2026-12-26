// Regression tests for PBO linear-continuation inline weight and large ST/Effect
// DFA flattening (Cliff 1):
//   1. Non-recursive external combinator (size >= 24) taking a linear single-use
//      continuation lambda > maxHeuristicInlineWeight (1200) inlines cleanly
//      without poisoning inlineWeight.
//   2. Multi-state ST DFAs exceeding optimizeChunk's 2000/4000-node thresholds
//      (both shrinking <= 4000 and remaining > 4000) flatten all Control.Bind.bind
//      / bindST calls into EffectBind with 0 residual bind calls across Int,
//      Number (NaN, -0.0, +/-Inf, non-associative float ops), String, Boolean,
//      Record, ADT, newtype, STRef aliasing, and escaping closures.
//   3. Multi-use lambda combinator (size >= 24, u.total == 2) still respects
//      maxHeuristicInlineWeight and refuses to duplicate a >1200-node lambda.
//   4. Chained record/dictionary expansions still respect maxHeuristicInlineWeight.
//
// Run standalone: node test/st-dfa-inline-cliff.mjs [compiled-output-directory]

import assert from "node:assert/strict";
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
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
  DataTuple,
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
  "Data.Tuple",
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
const letNonRec = (name, rhs, body) =>
  new C.ExprLet(ann(), [new C.NonRec(new C.Binding(ann(), name, rhs))], body);
const acc = (expr, prop) => new C.ExprAccessor(ann(), expr, prop);
const bindBool = (b) => new C.BinderLit(ann(), new C.LitBoolean(b));
const bindNull = () => new C.BinderNull(ann());
const ifThenElse = (cond, t, f) =>
  new C.ExprCase(ann(), [cond], [
    new C.CaseAlternative([bindBool(true)], new C.Unconditional(t)),
    new C.CaseAlternative([bindNull()], new C.Unconditional(f)),
  ]);

// Minimal PureScript Prelude / ST CoreFn modules matching real stdlib structure
const eqInt = (a, b) => app(vMod("Data.Eq", "eqIntImpl"), a, b);
const intAdd = (a, b) => app(vMod("Data.Semiring", "intAdd"), a, b);
const intMul = (a, b) => app(vMod("Data.Semiring", "intMul"), a, b);
const intMod = (a, b) => app(vMod("Data.EuclideanRing", "intMod"), a, b);
const intLt = (a, b) => app(vMod("Data.Ord", "lessThan"), vMod("Data.Ord", "ordInt"), a, b);
const numAdd = (a, b) => app(vMod("Data.Semiring", "numAdd"), a, b);
const numSub = (a, b) => app(vMod("Data.Ring", "numSub"), a, b);
const numNeg = (a) => app(vMod("Data.Ring", "negate"), vMod("Data.Ring", "ringNumber"), a);
const boolNot = (a) => app(vMod("Data.HeytingAlgebra", "boolNot"), a);
const strCat = (a, b) => app(vMod("Data.Semigroup", "concatString"), a, b);

const stBind = (eff, param, body) =>
  app(vMod("Control.Bind", "bind"), vMod("Control.Monad.ST.Internal", "bindST"), eff, abs([param], body));
const stDiscard = (eff, body) =>
  app(
    vMod("Control.Bind", "discard"),
    vMod("Control.Bind", "discardUnit"),
    vMod("Control.Monad.ST.Internal", "bindST"),
    eff,
    abs(["_"], body),
  );
const stPure = (v) => app(vMod("Control.Monad.ST.Internal", "pure_"), v);
const stNew = (v) => app(vMod("Control.Monad.ST.Internal", "new"), v);
const stRead = (r) => app(vMod("Control.Monad.ST.Internal", "read"), r);
const stWrite = (v, r) => app(vMod("Control.Monad.ST.Internal", "write"), v, r);
const stWhile = (cond, body) => app(vMod("Control.Monad.ST.Internal", "while"), cond, body);
const stRun = (eff) => app(vMod("Control.Monad.ST.Internal", "run"), eff);
const arrLen = (xs) => app(vMod("Data.Array", "length"), xs);
const arrIdx = (xs, i) => app(vMod("Data.Array", "unsafeIndexImpl"), xs, i);

function makeModule(name, decls, foreignNames = [], dataDecls = []) {
  let fMap = DataMap.empty;
  for (const fn of foreignNames) {
    fMap = DataMap.insert(C.ordIdent)(fn)(fn)(fMap);
  }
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

function baseStdlibModules() {
  const mkForeign = (name, fns, extraDecls = []) => makeModule(name, extraDecls, fns);
  const controlBind = makeModule("Control.Bind", [
    new C.NonRec(new C.Binding(ann(), "bind", abs(["dict"], acc(vLocal("dict"), "bind")))),
    new C.NonRec(new C.Binding(ann(), "discard", abs(["dict"], acc(vLocal("dict"), "discard")))),
    new C.NonRec(
      new C.Binding(
        ann(),
        "discardUnit",
        litRec([["discard", abs(["dictBind"], app(vMod("Control.Bind", "bind"), vLocal("dictBind")))]]),
      ),
    ),
  ]);
  const stInternal = makeModule(
    "Control.Monad.ST.Internal",
    [
      new C.NonRec(
        new C.Binding(ann(), "bindST", litRec([["bind", vMod("Control.Monad.ST.Internal", "bind_")]])),
      ),
    ],
    ["bind_", "pure_", "new", "read", "write", "while", "run"],
  );
  const dataOrd = makeModule(
    "Data.Ord",
    [
      new C.NonRec(new C.Binding(ann(), "ordInt", litRec([["compare", vMod("Data.Ord", "ordIntImpl")]]))),
      new C.NonRec(
        new C.Binding(
          ann(),
          "lessThan",
          abs(["dict", "a", "b"], app(vMod("Data.Ord", "ltImpl"), vLocal("a"), vLocal("b"))),
        ),
      ),
    ],
    ["ordIntImpl", "ltImpl"],
  );
  const dataRing = makeModule(
    "Data.Ring",
    [
      new C.NonRec(new C.Binding(ann(), "ringNumber", litRec([["sub", vMod("Data.Ring", "numSub")]]))),
      new C.NonRec(
        new C.Binding(ann(), "negate", abs(["dict", "x"], numSub(litNum(0.0), vLocal("x")))),
      ),
    ],
    ["numSub"],
  );
  return [
    mkForeign("Data.Eq", ["eqIntImpl"]),
    mkForeign("Data.Semiring", ["intAdd", "intMul", "numAdd"]),
    mkForeign("Data.EuclideanRing", ["intMod"]),
    mkForeign("Data.HeytingAlgebra", ["boolNot"]),
    mkForeign("Data.Semigroup", ["concatString"]),
    mkForeign("Data.Array", ["length", "unsafeIndexImpl"]),
    dataOrd,
    dataRing,
    controlBind,
    stInternal,
  ];
}

const FOREIGN_JS = {
  "Data.Eq": "export const eqIntImpl = a => b => a === b;\n",
  "Data.Semiring": "export const intAdd = a => b => (a + b) | 0;\nexport const intMul = a => b => (a * b) | 0;\nexport const numAdd = a => b => a + b;\n",
  "Data.EuclideanRing": "export const intMod = a => b => { if (b === 0) return 0; const yy = Math.abs(b); return ((a % yy) + yy) % yy; };\n",
  "Data.HeytingAlgebra": "export const boolNot = a => !a;\n",
  "Data.Semigroup": "export const concatString = a => b => a + b;\n",
  "Data.Array": "export const length = xs => xs.length;\nexport const unsafeIndexImpl = xs => i => xs[i];\n",
  "Data.Ord": "export const ordIntImpl = lt => eq => gt => a => b => a < b ? lt : (a === b ? eq : gt);\nexport const ltImpl = a => b => a < b;\n",
  "Data.Ring": "export const numSub = a => b => a - b;\n",
  "Control.Monad.ST.Internal":
    "export const bind_ = a => f => () => f(a())();\n" +
    "export const pure_ = a => () => a;\n" +
    "export const new_ = a => () => ({ value: a });\n" +
    "export { new_ as new };\n" +
    "export const read = r => () => r.value;\n" +
    "export const write = a => r => () => (r.value = a);\n" +
    "export const while_ = f => a => () => { while (f()) { a(); } };\n" +
    "export { while_ as while };\n" +
    "export const run = f => f();\n",
};

function compileAndEmit(modules, { optimizeEnabled = true } = {}) {
  const dir = mkdtempSync(join(tmpdir(), "pbo-cliff1-test-"));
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
  const emittedJs = new Map();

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
      rewriteLimit: optimizeEnabled ? 200 : 1,
      onPrepareModule: () => (m) => () => m,
      onSkipModule: () => () => () => nothing,
      onCodegenModule: (build) => (coreFnMod) => (backendMod) => () => () => {
        allImpls = DataMap.union(ordQual)(build.implementations)(allImpls);
        backendMods.set(coreFnMod.name, backendMod);
        const doc = Es.codegenModule({ intTags: false })(allImpls)(backendMod);
        const js = Dodo.print(Dodo.plainText)(Dodo.twoSpaces)(doc);
        emittedJs.set(coreFnMod.name, js);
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

  return { outEs, backendMods, emittedJs };
}

function countVarMatches(expr, pred) {
  let count = 0;
  function walk(node) {
    if (!node || typeof node !== "object") return;
    if (node instanceof Syn.Var && pred(node.value0)) count++;
    for (const v of Object.values(node)) {
      if (Array.isArray(v)) v.forEach(walk);
      else if (v && typeof v === "object") walk(v);
    }
  }
  walk(expr);
  return count;
}

function countBranches(expr) {
  let count = 0;
  function walk(node) {
    if (!node || typeof node !== "object") return;
    if (node instanceof Syn.Branch) count++;
    for (const v of Object.values(node)) {
      if (Array.isArray(v)) v.forEach(walk);
      else if (v && typeof v === "object") walk(v);
    }
  }
  walk(expr);
  return count;
}

function findBinding(bm, name) {
  for (const grp of bm.bindings) {
    for (const b of grp.bindings) {
      if (b.value0 === name) return b.value1;
    }
  }
  throw new Error(`Binding ${name} not found in ${bm.name}`);
}

function buildDfaExpr(numStates) {
  // Multi-type 4-arm-per-state ST DFA over Int, Number, String, Boolean, Record, ADT, newtype, STRef aliasing, escaping closure
  const mkCtor = (ctor, val) => app(vMod("FixtureDfa", ctor), val);

  const buildArm = (s, c) =>
    stDiscard(
      stWrite(intAdd(intAdd(vLocal("acc"), vLocal("b")), intAdd(litInt(s * 7 + c), vLocal("k"))), vLocal("intRef")),
      stDiscard(
        stWrite(numSub(numAdd(vLocal("num"), litNum(0.5)), litNum(0.25)), vLocal("numRef")),
        stDiscard(
          stWrite(litStr(`s${s}c${c}`), vLocal("strRef")),
          stDiscard(
            stWrite(c === 0 ? boolNot(vLocal("fl")) : vLocal("fl"), vLocal("flagRef")),
            stDiscard(
              stWrite(
                c === 0
                  ? mkCtor("MInt", intAdd(vLocal("b"), litInt(s)))
                  : c === 1
                    ? mkCtor("MNum", numAdd(vLocal("num"), litNum(0.25)))
                    : c === 2
                      ? mkCtor("MStr", litStr(`m${s}`))
                      : mkCtor("MBool", vLocal("fl")),
                vLocal("modeRef"),
              ),
              stDiscard(
                stWrite(litInt((s + c + 1) % numStates), vLocal("stRef")),
                stDiscard(stWrite(intAdd(vLocal("p"), litInt(1)), vLocal("pRef")), stPure(litInt(0))),
              ),
            ),
          ),
        ),
      ),
    );

  const buildState = (s) => {
    let cur = buildArm(s, 3);
    for (let c = 2; c >= 0; c--) {
      cur = ifThenElse(eqInt(vLocal("cls"), litInt(c)), buildArm(s, c), cur);
    }
    return cur;
  };

  let dispatch = buildState(numStates - 1);
  for (let s = numStates - 2; s >= 0; s--) {
    dispatch = ifThenElse(eqInt(vLocal("st"), litInt(s)), buildState(s), dispatch);
  }

  const loopBody = stBind(
    stRead(vLocal("pRef")),
    "p",
    stBind(
      stRead(vLocal("stRef")),
      "st",
      stBind(
        stRead(vLocal("intAlias")),
        "acc",
        stBind(
          stRead(vLocal("numRef")),
          "num",
          stBind(
            stRead(vLocal("flagRef")),
            "fl",
            letNonRec(
              "b",
              arrIdx(vLocal("xs"), vLocal("p")),
              letNonRec("cls", intMod(vLocal("b"), litInt(4)), dispatch),
            ),
          ),
        ),
      ),
    ),
  );

  const cond = stBind(stRead(vLocal("pRef")), "p", stPure(intLt(vLocal("p"), vLocal("len"))));

  const finalize = stBind(
    stRead(vLocal("intRef")),
    "sumInt",
    stBind(
      stRead(vLocal("numRef")),
      "sumNum",
      stBind(
        stRead(vLocal("strRef")),
        "label",
        stBind(
          stRead(vLocal("flagRef")),
          "flag",
          stBind(
            stRead(vLocal("modeRef")),
            "mode",
            letNonRec(
              "escFn",
              abs(["delta"], intAdd(vLocal("sumInt"), vLocal("delta"))),
              stPure(
                litRec([
                  ["sumInt", app(vLocal("escFn"), litInt(3))],
                  ["tag", app(vMod("FixtureDfa", "Tag"), vLocal("sumInt"))],
                  ["sumNum", vLocal("sumNum")],
                  ["nonAssoc", numAdd(numAdd(litNum(1.0e16), numAdd(litNum(-1.0e16), litNum(1.0))), vLocal("sumNum"))],
                  ["negZero", numNeg(litNum(0.0))],
                  ["label", vLocal("label")],
                  ["flag", vLocal("flag")],
                  ["mode", vLocal("mode")],
                ]),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  return abs(
    ["xs", "k", "seedNum"],
    stRun(
      stBind(
        stNew(litInt(0)),
        "pRef",
        stBind(
          stNew(litInt(0)),
          "stRef",
          stBind(
            stNew(litInt(0)),
            "intRef",
            stBind(
              stPure(vLocal("intRef")),
              "intAlias",
              stBind(
                stNew(vLocal("seedNum")),
                "numRef",
                stBind(
                  stNew(litStr("init")),
                  "strRef",
                  stBind(
                    stNew(litBool(false)),
                    "flagRef",
                    stBind(
                      stNew(mkCtor("MInt", litInt(0))),
                      "modeRef",
                      letNonRec("len", arrLen(vLocal("xs")), stDiscard(stWhile(cond, loopBody), finalize)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

test("multi-state ST DFAs (8-state and 14-state, >4000 nodes) flatten completely with 0 bindST calls and exact runtime parity", async () => {
  const modeDataDecl = {
    name: "Mode",
    typeVars: [],
    constructors: [
      { name: "MInt", fields: [C.Int.value] },
      { name: "MNum", fields: [C.Number.value] },
      { name: "MStr", fields: [C.String.value] },
      { name: "MBool", fields: [C.Boolean.value] },
    ],
  };
  const dfaMod = makeModule(
    "FixtureDfa",
    [
      new C.NonRec(new C.Binding(ann(), "MInt", new C.ExprConstructor(ann(), "Mode", "MInt", ["value0"]))),
      new C.NonRec(new C.Binding(ann(), "MNum", new C.ExprConstructor(ann(), "Mode", "MNum", ["value0"]))),
      new C.NonRec(new C.Binding(ann(), "MStr", new C.ExprConstructor(ann(), "Mode", "MStr", ["value0"]))),
      new C.NonRec(new C.Binding(ann(), "MBool", new C.ExprConstructor(ann(), "Mode", "MBool", ["value0"]))),
      new C.NonRec(new C.Binding(ann(nothing, just(C.IsNewtype.value)), "Tag", abs(["x"], vLocal("x")))),
      new C.NonRec(new C.Binding(ann(), "dfa8", buildDfaExpr(8))),
      new C.NonRec(new C.Binding(ann(), "dfa14", buildDfaExpr(14))),
    ],
    [],
    [modeDataDecl],
  );

  const mods = [...baseStdlibModules(), dfaMod];
  const opt = compileAndEmit(mods, { optimizeEnabled: true });
  const noOpt = compileAndEmit(mods, { optimizeEnabled: false });

  const bm = opt.backendMods.get("FixtureDfa");
  const isBindVar = (q) =>
    (q.value0 instanceof DataMaybe.Just &&
      q.value0.value0 === "Control.Bind" &&
      (q.value1 === "bind" || q.value1 === "discard")) ||
    (q.value0 instanceof DataMaybe.Just &&
      q.value0.value0 === "Control.Monad.ST.Internal" &&
      (q.value1 === "bind_" || q.value1 === "bindST"));

  for (const fnName of ["dfa8", "dfa14"]) {
    const expr = findBinding(bm, fnName);
    assert.equal(countVarMatches(expr, isBindVar), 0, `${fnName} must have 0 residual bind/bindST calls in IR`);
  }
  const js = opt.emittedJs.get("FixtureDfa");
  assert.equal((js.match(/bindST|bind_|Control\$dBind/g) || []).length, 0, "FixtureDfa JS must have 0 bindST calls");

  const optMod = await import(pathToFileURL(join(opt.outEs, "FixtureDfa", "index.js")).href);
  const rawMod = await import(pathToFileURL(join(noOpt.outEs, "FixtureDfa", "index.js")).href);
  const xs = [0, 1, 2, 3, 4, 5, 6, 7, 10, 11, 12, 13, 255, 128, 65, 97];
  for (const seed of [0.0, -0.0, Number.NaN, Number.POSITIVE_INFINITY]) {
    for (const fnName of ["dfa8", "dfa14"]) {
      const a = optMod[fnName](xs)(7)(seed);
      const b = rawMod[fnName](xs)(7)(seed);
      assert.strictEqual(a.sumInt, b.sumInt, `${fnName} sumInt parity (seed=${seed})`);
      assert.strictEqual(Object.is(a.sumNum, b.sumNum) || (Number.isNaN(a.sumNum) && Number.isNaN(b.sumNum)), true, `${fnName} sumNum parity (seed=${seed})`);
      assert.strictEqual(Object.is(a.nonAssoc, b.nonAssoc) || (Number.isNaN(a.nonAssoc) && Number.isNaN(b.nonAssoc)), true, `${fnName} nonAssoc parity (seed=${seed})`);
      assert.strictEqual(Object.is(a.negZero, -0.0), true, `${fnName} negZero must stay -0.0`);
      assert.strictEqual(a.label, b.label, `${fnName} label parity`);
      assert.strictEqual(a.flag, b.flag, `${fnName} flag parity`);
      assert.deepStrictEqual(a.mode, b.mode, `${fnName} mode ADT parity`);
    }
  }
});

test("linear single-use continuation combinator (>1200-node lambda) inlines, while multi-use lambda combinator does not duplicate", async () => {
  // Combinator module with:
  //   - runWhileState (size ~45 >= 24, uses `step` linearly: u.total == 1)
  //   - dupLambda (size ~35 >= 24, uses `f` twice: u.total == 2)
  const runWhileState = abs(
    ["limit", "init", "step"],
    stBind(
      stNew(litInt(0)),
      "iRef",
      stBind(
        stNew(vLocal("init")),
        "sRef",
        letNonRec(
          "cond",
          stBind(stRead(vLocal("iRef")), "i", stPure(intLt(vLocal("i"), vLocal("limit")))),
          stDiscard(
            stWhile(
              vLocal("cond"),
              stDiscard(
                app(vLocal("step"), vLocal("iRef"), vLocal("sRef")),
                stBind(stRead(vLocal("iRef")), "curI", stWrite(intAdd(vLocal("curI"), litInt(1)), vLocal("iRef"))),
              ),
            ),
            stRead(vLocal("sRef")),
          ),
        ),
      ),
    ),
  );

  // Build dupLambda with size ~35 (>= 24, < 128) using `f` twice so withinBudget must guard against duplicating a >1200-node lambda.
  const dupLambda = abs(
    ["f", "x"],
    letNonRec(
      "a",
      app(vLocal("f"), vLocal("x")),
      letNonRec(
        "b",
        app(vLocal("f"), intAdd(vLocal("x"), litInt(1))),
        letNonRec(
          "c",
          intAdd(vLocal("a"), vLocal("b")),
          intAdd(
            intAdd(intAdd(vLocal("c"), litInt(1)), intAdd(vLocal("a"), litInt(2))),
            intAdd(intAdd(vLocal("b"), litInt(3)), intAdd(vLocal("x"), litInt(4))),
          ),
        ),
      ),
    ),
  );

  const combMod = makeModule("CombLib", [
    new C.NonRec(new C.Binding(ann(), "runWhileState", runWhileState)),
    new C.NonRec(new C.Binding(ann(), "dupLambda", dupLambda)),
  ]);

  // Build a >1200-node shrunk ST continuation body (28 multi-type arms)
  const buildCombBody = (nArms) => {
    const mkArm = (i) =>
      stDiscard(
        stWrite(
          litRec([
            ["a", intAdd(intAdd(acc(vLocal("cur"), "a"), vLocal("idx")), litInt(i))],
            ["b", intAdd(acc(vLocal("cur"), "b"), litInt(i + 1))],
            ["c", numAdd(acc(vLocal("cur"), "c"), litNum(0.5))],
            ["d", numSub(acc(vLocal("cur"), "d"), litNum(0.25))],
            ["s", strCat(litStr(`a${i}:`), acc(vLocal("cur"), "s"))],
            ["f", boolNot(acc(vLocal("cur"), "f"))],
          ]),
          vLocal("sRef"),
        ),
        stPure(litInt(0)),
      );
    let cur = mkArm(nArms - 1);
    for (let i = nArms - 2; i >= 0; i--) {
      cur = ifThenElse(eqInt(intMod(vLocal("idx"), litInt(nArms)), litInt(i)), mkArm(i), cur);
    }
    return abs(
      ["iRef", "sRef"],
      stBind(stRead(vLocal("iRef")), "idx", stBind(stRead(vLocal("sRef")), "cur", cur)),
    );
  };

  // Build a >1200-node pure lambda for multi-use control (90 arms)
  const buildBigPureLam = (nArms) => {
    let cur = intAdd(intMul(vLocal("x"), litInt(3)), litInt(nArms));
    for (let i = nArms - 2; i >= 0; i--) {
      cur = ifThenElse(
        eqInt(intMod(vLocal("x"), litInt(nArms)), litInt(i)),
        intAdd(intAdd(intMul(vLocal("x"), litInt(3)), litInt(i * 11)), intMul(intAdd(vLocal("x"), litInt(i + 1)), litInt(2))),
        cur,
      );
    }
    return abs(["x"], cur);
  };

  const callerMod = makeModule("CombCaller", [
    new C.NonRec(
      new C.Binding(
        ann(),
        "runLinear",
        abs(
          ["limit"],
          stRun(
            app(
              vMod("CombLib", "runWhileState"),
              vLocal("limit"),
              litRec([["a", litInt(0)], ["b", litInt(0)], ["c", litNum(0.0)], ["d", litNum(0.0)], ["s", litStr("")], ["f", litBool(false)]]),
              buildCombBody(28),
            ),
          ),
        ),
      ),
    ),
    new C.NonRec(
      new C.Binding(
        ann(),
        "runMultiUse",
        abs(["n"], app(vMod("CombLib", "dupLambda"), buildBigPureLam(90), vLocal("n"))),
      ),
    ),
  ]);

  const mods = [...baseStdlibModules(), combMod, callerMod];
  const opt = compileAndEmit(mods, { optimizeEnabled: true });
  const noOpt = compileAndEmit(mods, { optimizeEnabled: false });

  const bm = opt.backendMods.get("CombCaller");
  const linearExpr = findBinding(bm, "runLinear");
  const multiExpr = findBinding(bm, "runMultiUse");

  assert.equal(
    countVarMatches(linearExpr, (q) => q.value0 instanceof DataMaybe.Just && q.value0.value0 === "CombLib" && q.value1 === "runWhileState"),
    0,
    "linear single-use continuation combinator must inline even past 1200 AST nodes",
  );
  assert.equal(
    countVarMatches(
      linearExpr,
      (q) => q.value0 instanceof DataMaybe.Just && (q.value0.value0 === "Control.Bind" || q.value1 === "bind_"),
    ),
    0,
    "runLinear must have 0 residual bind/bind_ calls",
  );
  assert.ok(
    countBranches(multiExpr) <= 95,
    `multi-use >1200-node lambda must NOT be duplicated (got ${countBranches(multiExpr)} branches)`,
  );

  const optMod = await import(pathToFileURL(join(opt.outEs, "CombCaller", "index.js")).href);
  const rawMod = await import(pathToFileURL(join(noOpt.outEs, "CombCaller", "index.js")).href);
  assert.deepStrictEqual(optMod.runLinear(10), rawMod.runLinear(10), "runLinear runtime parity");
  assert.strictEqual(optMod.runMultiUse(17), rawMod.runMultiUse(17), "runMultiUse runtime parity");
});

test("chained record/dictionary expansions still cap at maxHeuristicInlineWeight = 1200", async () => {
  // Build a non-recursive record-combining dictionary step (size ~45, < 256, returnsRecord)
  // using an opaque dynamic op so it cannot constant-fold, chained 55 times so
  // cumulative record inlineWeight exceeds maxHeuristicInlineWeight (1200).
  const hostMod = makeModule("DictHost", [], ["mix"]);
  FOREIGN_JS["DictHost"] = "export const mix = a => b => ((a * 31) ^ b) | 0;\n";
  const mix = (a, b) => app(vMod("DictHost", "mix"), a, b);

  const stepDict = abs(
    ["prev", "k"],
    litRec([
      [
        "eval",
        abs(
          ["x"],
          mix(
            mix(
              app(acc(vLocal("prev"), "eval"), mix(vLocal("x"), vLocal("k"))),
              mix(acc(vLocal("prev"), "tag"), intAdd(vLocal("x"), vLocal("k"))),
            ),
            mix(acc(vLocal("prev"), "extra"), intMul(vLocal("x"), vLocal("k"))),
          ),
        ),
      ],
      ["tag", mix(acc(vLocal("prev"), "tag"), vLocal("k"))],
      ["extra", mix(vLocal("k"), litInt(7))],
    ]),
  );
  const dictLib = makeModule("DictChainLib", [
    new C.NonRec(new C.Binding(ann(), "stepDict", stepDict)),
  ]);

  let chain = litRec([["eval", abs(["x"], vLocal("x"))], ["tag", litInt(1)], ["extra", litInt(2)]]);
  for (let i = 1; i <= 55; i++) {
    chain = app(vMod("DictChainLib", "stepDict"), chain, litInt(i));
  }
  const caller = makeModule("DictChainCaller", [
    new C.NonRec(new C.Binding(ann(), "runChain", abs(["x"], app(acc(chain, "eval"), vLocal("x"))))),
  ]);

  const mods = [...baseStdlibModules(), hostMod, dictLib, caller];
  const opt = compileAndEmit(mods, { optimizeEnabled: true });
  const noOpt = compileAndEmit(mods, { optimizeEnabled: false });

  const bm = opt.backendMods.get("DictChainCaller");
  const expr = findBinding(bm, "runChain");
  const residualSteps = countVarMatches(
    expr,
    (q) => q.value0 instanceof DataMaybe.Just && q.value0.value0 === "DictChainLib" && q.value1 === "stepDict",
  );
  assert.ok(residualSteps > 0, `55-step record dictionary chain must hit maxHeuristicInlineWeight cap (got ${residualSteps} residual stepDict calls)`);

  const optMod = await import(pathToFileURL(join(opt.outEs, "DictChainCaller", "index.js")).href);
  const rawMod = await import(pathToFileURL(join(noOpt.outEs, "DictChainCaller", "index.js")).href);
  assert.strictEqual(optMod.runChain(5), rawMod.runChain(5), "runChain runtime parity");
});
