// Multi-type regression & soundness tests for PBO algebraic, trivial-projection,
// alpha-equivalent branch distribution, and post-inlining identity-constructor passes:
//   1. Reflexive pure Ord/Eq & bitwise/int/bool folding on Int, String, Char, Boolean,
//      and Record fields (including pure total Data.String.CodeUnits.length).
//   2. IEEE-754 Number preservation: NaN == NaN, NaN /= NaN, NaN <= NaN, Inf - Inf,
//      -0.0 / +0.0 are NEVER reflexively folded.
//   3. Effect / unknown-call preservation: unknown fn calls in `f x == f x` are
//      NEVER folded away.
//   4. Alpha-equivalent simplifyCondLiftAnd + single-level k==2 wildcard-fallback
//      branch distribution + EsTernary Fail fallback (0 IIFEs in ES).
//   5. Trivial local field projection + disjoint 1-to-1 branch distribution:
//      Lexer-style `alt` chain (both inline and via an inlined combinator) eliminates
//      intermediate Fail allocations and redundant `length str == length str` guards.
//   6. Post-inlining type-safe identity constructor elimination (Convert.purs):
//      - Same-type `Either String Int`, `Either String Record`, `Either Wrap Int`,
//        and top-level `altCombinator` reuse the local directly in final Release IR.
//      - Different-type `Either String Int -> Either String Boolean` preserves the
//        reconstructed `Left` so monomorphized / unboxed typed AOT backends stay sound.
//      - Inlined `altCombinator` keeps its ExternImpl intact so callers still fuse!
//   7. Multi-type runtime parity across Int, Number (NaN/-0.0/+-Inf), String,
//      Boolean, Record, ADT, and newtype.
//
// Run standalone: node test/algebraic-and-branch-fusion.mjs [compiled-output-directory]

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
  DataTuple,
  EffectClass,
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
const litStr = (s) => new C.ExprLit(ann(just(C.String.value)), new C.LitString(s));
const litBool = (b) => new C.ExprLit(ann(just(C.Boolean.value)), new C.LitBoolean(b));
const litRec = (props) => new C.ExprLit(ann(), new C.LitRecord(props.map(([k, v]) => new C.Prop(k, v))));
const app = (fn, ...args) => args.reduce((acc, a) => new C.ExprApp(ann(), acc, a), fn);
const abs = (params, body, ty = nothing) => params.reduceRight((acc, p, idx) => new C.ExprAbs(ann(idx === 0 ? ty : nothing), p, acc), body);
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

const eitherTy = (l, r) => new C.ADT("Either", ["Data.Either", "Either"], [l, r]);
const funcTy = (ps, r) => new C.Func(ps, r);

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
  const dataMaybe = makeModule(
    "Data.Maybe",
    [
      new C.NonRec(new C.Binding(ann(), "Nothing", new C.ExprConstructor(ann(), "Maybe", "Nothing", []))),
      new C.NonRec(new C.Binding(ann(), "Just", new C.ExprConstructor(ann(), "Maybe", "Just", ["value0"]))),
    ],
    [],
    [{ name: "Maybe", typeVars: ["a"], constructors: [{ name: "Nothing", fields: [] }, { name: "Just", fields: [new C.TypeVar("a")] }] }],
  );
  const dataEither = makeModule(
    "Data.Either",
    [
      new C.NonRec(new C.Binding(ann(), "Left", new C.ExprConstructor(ann(), "Either", "Left", ["value0"]))),
      new C.NonRec(new C.Binding(ann(), "Right", new C.ExprConstructor(ann(), "Either", "Right", ["value0"]))),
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
  const dataOrd = makeModule(
    "Data.Ord",
    [
      new C.NonRec(new C.Binding(ann(), "ordInt", litRec([["compare", vMod("Data.Ord", "ordIntImpl")]]))),
      new C.NonRec(new C.Binding(ann(), "ordNumber", litRec([["compare", vMod("Data.Ord", "ordNumberImpl")]]))),
      new C.NonRec(new C.Binding(ann(), "ordString", litRec([["compare", vMod("Data.Ord", "ordStringImpl")]]))),
      new C.NonRec(new C.Binding(ann(), "ordChar", litRec([["compare", vMod("Data.Ord", "ordCharImpl")]]))),
      new C.NonRec(new C.Binding(ann(), "ordBoolean", litRec([["compare", vMod("Data.Ord", "ordBooleanImpl")]]))),
      new C.NonRec(new C.Binding(ann(), "lessThan", abs(["d", "a", "b"], app(vMod("Data.Ord", "ltImpl"), vLocal("a"), vLocal("b"))))),
      new C.NonRec(new C.Binding(ann(), "lessThanOrEq", abs(["d", "a", "b"], app(vMod("Data.Ord", "lteImpl"), vLocal("a"), vLocal("b"))))),
      new C.NonRec(new C.Binding(ann(), "greaterThan", abs(["d", "a", "b"], app(vMod("Data.Ord", "gtImpl"), vLocal("a"), vLocal("b"))))),
      new C.NonRec(new C.Binding(ann(), "greaterThanOrEq", abs(["d", "a", "b"], app(vMod("Data.Ord", "gteImpl"), vLocal("a"), vLocal("b"))))),
    ],
    ["ordIntImpl", "ordNumberImpl", "ordStringImpl", "ordCharImpl", "ordBooleanImpl", "ltImpl", "lteImpl", "gtImpl", "gteImpl"],
  );
  return [
    mkForeign("Data.Eq", ["eqIntImpl", "eqNumberImpl", "eqStringImpl", "eqCharImpl", "eqBooleanImpl"]),
    mkForeign("Data.Semiring", ["intAdd", "numAdd"]),
    mkForeign("Data.Ring", ["intSub", "numSub"]),
    mkForeign("Data.Int.Bits", ["and", "or", "xor"]),
    mkForeign("Data.HeytingAlgebra", ["boolConj", "boolDisj", "boolNot"]),
    mkForeign("Data.Array", ["length", "unsafeIndexImpl"]),
    mkForeign("Data.String.CodeUnits", ["length", "drop"]),
    mkForeign("Test.Side", ["tick", "matchFirst"]),
    dataOrd,
    dataMaybe,
    dataEither,
  ];
}

const FOREIGN_JS = {
  "Data.Eq": [
    "export const eqIntImpl = a => b => a === b;",
    "export const eqNumberImpl = a => b => a === b;",
    "export const eqStringImpl = a => b => a === b;",
    "export const eqCharImpl = a => b => a === b;",
    "export const eqBooleanImpl = a => b => a === b;",
  ].join("\n") + "\n",
  "Data.Semiring": "export const intAdd = a => b => (a + b) | 0;\nexport const numAdd = a => b => a + b;\n",
  "Data.Ring": "export const intSub = a => b => (a - b) | 0;\nexport const numSub = a => b => a - b;\n",
  "Data.Int.Bits": "export const and = a => b => a & b;\nexport const or = a => b => a | b;\nexport const xor = a => b => a ^ b;\n",
  "Data.HeytingAlgebra": "export const boolConj = a => b => a && b;\nexport const boolDisj = a => b => a || b;\nexport const boolNot = a => !a;\n",
  "Data.Array": "export const length = xs => xs.length;\nexport const unsafeIndexImpl = (xs, i) => xs[i];\n",
  "Data.String.CodeUnits": "export const length = s => s.length;\nexport const drop = n => s => s.slice(n);\n",
  "Data.Ord": [
    "export const ordIntImpl = lt => eq => gt => a => b => a < b ? lt : (a === b ? eq : gt);",
    "export const ordNumberImpl = lt => eq => gt => a => b => a < b ? lt : (a === b ? eq : gt);",
    "export const ordStringImpl = lt => eq => gt => a => b => a < b ? lt : (a === b ? eq : gt);",
    "export const ordCharImpl = lt => eq => gt => a => b => a < b ? lt : (a === b ? eq : gt);",
    "export const ordBooleanImpl = lt => eq => gt => a => b => a < b ? lt : (a === b ? eq : gt);",
    "export const ltImpl = a => b => a < b;",
    "export const lteImpl = a => b => a <= b;",
    "export const gtImpl = a => b => a > b;",
    "export const gteImpl = a => b => a >= b;",
  ].join("\n") + "\n",
  "Test.Side": [
    "export let calls = 0;",
    "export const resetCalls = () => { calls = 0; };",
    "export const tick = x => { calls += 1; return (x + calls) | 0; };",
    "export const matchFirst = prefix => s => s.startsWith(prefix) ? { tag: 'Just', _1: prefix } : { tag: 'Nothing' };",
  ].join("\n") + "\n",
};

function compileModules(modules) {
  const dir = mkdtempSync(join(tmpdir(), "pbo-alg-fusion-test-"));
  tmpDirs.push(dir);
  const outEs = join(dir, "out-es");
  const cwdTmp = join(dir, "cwd");
  mkdirSync(outEs, { recursive: true });
  mkdirSync(cwdTmp, { recursive: true });
  copyFileSync(join(repoRoot, "backend-es", "runtime.js"), join(outEs, "runtime.js"));

  const ordQual = C.ordQualified(C.ordIdent);
  const directives = Directives.parseDirectiveFile(Defaults.defaultDirectives).directives;
  const foreignSemantics = DataMap.union(ordQual)(Foreign.coreForeignSemantics)(EsForeign.esForeignSemantics);
  const list = DataList.fromFoldable(DataFoldable.foldableArray)(modules);
  let allImpls = DataMap.empty;
  const backendMods = new Map();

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

function stripNeutral(e) {
  let s = e && e.constructor.name === "NeutralExpr" ? e.value0 : e;
  while (s && (s.constructor.name === "Typed" || s.constructor.name === "TypeApp")) {
    const inner = s.constructor.name === "Typed" ? s.value1 : s.value0;
    s = inner && inner.constructor.name === "NeutralExpr" ? inner.value0 : inner;
  }
  return s;
}

function countCtorInNeutral(e, ctorName) {
  let n = 0;
  function go(x) {
    if (!x || typeof x !== "object") return;
    const s = x.constructor.name === "NeutralExpr" ? x.value0 : x;
    if (s.constructor.name === "CtorSaturated" && s.value0.value1 === ctorName) n++;
    for (const k of Object.keys(s)) {
      const v = s[k];
      if (Array.isArray(v)) v.forEach(go);
      else if (v && typeof v === "object") go(v);
    }
  }
  go(e);
  return n;
}

function findBinding(bm, name) {
  for (const grp of bm.bindings) {
    for (const b of grp.bindings) {
      if (b.value0 === name) return b.value1;
    }
  }
  throw new Error(`Binding ${name} not found`);
}

function buildFixtureModule() {
  const eqInt = (a, b) => app(vMod("Data.Eq", "eqIntImpl"), a, b);
  const eqNum = (a, b) => app(vMod("Data.Eq", "eqNumberImpl"), a, b);
  const eqStr = (a, b) => app(vMod("Data.Eq", "eqStringImpl"), a, b);
  const eqChar = (a, b) => app(vMod("Data.Eq", "eqCharImpl"), a, b);
  const eqBool = (a, b) => app(vMod("Data.Eq", "eqBooleanImpl"), a, b);
  const lteNum = (a, b) => app(vMod("Data.Ord", "lessThanOrEq"), vMod("Data.Ord", "ordNumber"), a, b);
  const intSub = (a, b) => app(vMod("Data.Ring", "intSub"), a, b);
  const numSub = (a, b) => app(vMod("Data.Ring", "numSub"), a, b);
  const intXor = (a, b) => app(vMod("Data.Int.Bits", "xor"), a, b);
  const intAnd = (a, b) => app(vMod("Data.Int.Bits", "and"), a, b);
  const intOr = (a, b) => app(vMod("Data.Int.Bits", "or"), a, b);
  const boolAnd = (a, b) => app(vMod("Data.HeytingAlgebra", "boolConj"), a, b);
  const boolOr = (a, b) => app(vMod("Data.HeytingAlgebra", "boolDisj"), a, b);
  const boolNot = (a) => app(vMod("Data.HeytingAlgebra", "boolNot"), a);
  const strLen = (s) => app(vMod("Data.String.CodeUnits", "length"), s);
  const strDrop = (n, s) => app(vMod("Data.String.CodeUnits", "drop"), n, s);
  const arrLen = (xs) => app(vMod("Data.Array", "length"), xs);
  const intLt = (a, b) => app(vMod("Data.Ord", "lessThan"), vMod("Data.Ord", "ordInt"), a, b);
  const mkLexSucc = (a, s) => app(vMod("AlgFixture", "LexSucc"), a, s);
  const mkLexFail = (e, s) => app(vMod("AlgFixture", "LexFail"), e, s);
  const mkLeft = (e, ty = nothing) => new C.ExprApp(ann(ty), vMod("Data.Either", "Left"), e);
  const mkRight = (a, ty = nothing) => new C.ExprApp(ann(ty), vMod("Data.Either", "Right"), a);

  const matchToken = (prefix, strVar) =>
    new C.ExprCase(ann(), [app(vMod("Test.Side", "matchFirst"), litStr(prefix), strVar)], [
      new C.CaseAlternative(
        [bindCtor("Data.Maybe", "Maybe", "Just", ["value0"], [bindVar("m")])],
        new C.Unconditional(
          ifThenElse(
            intLt(litInt(0), strLen(vLocal("m"))),
            mkLexSucc(vLocal("m"), strDrop(strLen(vLocal("m")), strVar)),
            mkLexFail(abs(["u1"], litStr(prefix)), strVar),
          ),
        ),
      ),
      new C.CaseAlternative(
        [bindNull()],
        new C.Unconditional(mkLexFail(abs(["u2"], litStr(prefix)), strVar)),
      ),
    ]);

  const altLex = (p1, p2, strVar) =>
    new C.ExprCase(ann(), [p1], [
      new C.CaseAlternative(
        [bindCtor("AlgFixture", "LexRes", "LexFail", ["value0", "value1"], [bindVar("err"), bindVar("rem")])],
        new C.Unconditional(
          ifThenElse(
            eqInt(strLen(strVar), strLen(vLocal("rem"))),
            p2,
            mkLexFail(vLocal("err"), vLocal("rem")),
          ),
        ),
      ),
      new C.CaseAlternative(
        [bindCtor("AlgFixture", "LexRes", "LexSucc", ["value0", "value1"], [bindVar("v"), bindVar("rem")])],
        new C.Unconditional(mkLexSucc(vLocal("v"), vLocal("rem"))),
      ),
    ]);

  const eStrInt = eitherTy(C.String.value, C.Int.value);
  const eStrBool = eitherTy(C.String.value, C.Boolean.value);
  const recTy = new C.Record(new C.Row([new DataTuple.Tuple("a", C.Int.value), new DataTuple.Tuple("b", C.String.value)], nothing));
  const eStrRec = eitherTy(C.String.value, recTy);
  const wrapTy = new C.ADT("Wrap", ["AlgFixture", "Wrap"], [C.Int.value]);
  const eWrapInt = eitherTy(wrapTy, C.Int.value);

  const decls = [
    new C.NonRec(new C.Binding(ann(), "LexFail", new C.ExprConstructor(ann(), "LexRes", "LexFail", ["value0", "value1"]))),
    new C.NonRec(new C.Binding(ann(), "LexSucc", new C.ExprConstructor(ann(), "LexRes", "LexSucc", ["value0", "value1"]))),
    // 1. Reflexive pure folding
    new C.NonRec(new C.Binding(ann(), "reflIntEq", abs(["x"], eqInt(vLocal("x"), vLocal("x"))))),
    new C.NonRec(new C.Binding(ann(), "reflIntSub", abs(["x"], intSub(vLocal("x"), vLocal("x"))))),
    new C.NonRec(new C.Binding(ann(), "reflIntXor", abs(["x"], intXor(vLocal("x"), vLocal("x"))))),
    new C.NonRec(new C.Binding(ann(), "reflIntAnd", abs(["x"], intAnd(vLocal("x"), vLocal("x"))))),
    new C.NonRec(new C.Binding(ann(), "reflIntOr", abs(["x"], intOr(vLocal("x"), vLocal("x"))))),
    new C.NonRec(new C.Binding(ann(), "reflStrEq", abs(["s"], eqStr(vLocal("s"), vLocal("s"))))),
    new C.NonRec(new C.Binding(ann(), "reflStrLenEq", abs(["s"], eqInt(strLen(vLocal("s")), strLen(vLocal("s")))))),
    new C.NonRec(new C.Binding(ann(), "reflCharEq", abs(["c"], eqChar(vLocal("c"), vLocal("c"))))),
    new C.NonRec(new C.Binding(ann(), "reflBoolEq", abs(["b"], eqBool(vLocal("b"), vLocal("b"))))),
    new C.NonRec(new C.Binding(ann(), "reflBoolAnd", abs(["b"], boolAnd(vLocal("b"), vLocal("b"))))),
    new C.NonRec(new C.Binding(ann(), "reflBoolOr", abs(["b"], boolOr(vLocal("b"), vLocal("b"))))),
    new C.NonRec(new C.Binding(ann(), "reflRecFieldEq", abs(["r"], eqInt(new C.ExprAccessor(ann(), vLocal("r"), "a"), new C.ExprAccessor(ann(), vLocal("r"), "a"))))),
    // 2. IEEE-754 Number MUST NOT fold
    new C.NonRec(new C.Binding(ann(), "numEqSelf", abs(["x"], eqNum(vLocal("x"), vLocal("x"))))),
    new C.NonRec(new C.Binding(ann(), "numNotEqSelf", abs(["x"], boolNot(eqNum(vLocal("x"), vLocal("x")))))),
    new C.NonRec(new C.Binding(ann(), "numLteSelf", abs(["x"], lteNum(vLocal("x"), vLocal("x"))))),
    new C.NonRec(new C.Binding(ann(), "numSubSelf", abs(["x"], numSub(vLocal("x"), vLocal("x"))))),
    // 3. Impure / unknown call MUST NOT fold
    new C.NonRec(new C.Binding(ann(), "unknownCallEqSelf", abs(["x"], eqInt(app(vMod("Test.Side", "tick"), vLocal("x")), app(vMod("Test.Side", "tick"), vLocal("x")))))),
    // 4 & 5. Lexer-style alt chain (inline AND via inlined combinator with same-type identity branch)
    new C.NonRec(
      new C.Binding(
        ann(),
        "lexTwo",
        abs(["str"], altLex(matchToken("--", vLocal("str")), matchToken("{-", vLocal("str")), vLocal("str"))),
      ),
    ),
    (() => {
      const lexResTy = new C.ADT("LexRes", ["AlgFixture", "LexRes"], [C.String.value, C.String.value]);
      const parserTy = funcTy([C.String.value], lexResTy);
      const combTy = funcTy([parserTy, parserTy, C.String.value], lexResTy);
      return new C.NonRec(
        new C.Binding(
          ann(just(combTy)),
          "altCombinator",
          abs(
            ["p1", "p2", "str"],
            new C.ExprCase(ann(just(lexResTy)), [app(vLocal("p1", just(parserTy)), vLocal("str", just(C.String.value)))], [
              new C.CaseAlternative(
                [bindCtor("AlgFixture", "LexRes", "LexFail", ["value0", "value1"], [bindVar("err"), bindVar("rem")])],
                new C.Unconditional(
                  ifThenElse(
                    eqInt(strLen(vLocal("str", just(C.String.value))), strLen(vLocal("rem", just(C.String.value)))),
                    app(vLocal("p2", just(parserTy)), vLocal("str", just(C.String.value))),
                    mkLexFail(vLocal("err"), vLocal("rem")),
                  ),
                ),
              ),
              new C.CaseAlternative(
                [bindCtor("AlgFixture", "LexRes", "LexSucc", ["value0", "value1"], [bindVar("v"), bindVar("rem")])],
                new C.Unconditional(mkLexSucc(vLocal("v"), vLocal("rem"))),
              ),
            ]),
            just(combTy),
          ),
        ),
      );
    })(),
    new C.NonRec(
      new C.Binding(
        ann(),
        "lexTwoViaCombinator",
        abs(
          ["str"],
          app(
            vMod("AlgFixture", "altCombinator"),
            abs(["s1"], matchToken("--", vLocal("s1"))),
            abs(["s2"], matchToken("{-", vLocal("s2"))),
            vLocal("str"),
          ),
        ),
      ),
    ),
    // 6a. Same-type identity constructor reconstruction (Either String Int -> Either String Int)
    new C.NonRec(
      new C.Binding(
        ann(just(funcTy([eStrInt], eStrInt))),
        "mapRightSameTy",
        abs(
          ["e"],
          new C.ExprCase(ann(just(eStrInt)), [vLocal("e", just(eStrInt))], [
            new C.CaseAlternative(
              [bindCtor("Data.Either", "Either", "Left", ["value0"], [bindVar("msg")])],
              new C.Unconditional(mkLeft(vLocal("msg", just(C.String.value)), just(eStrInt))),
            ),
            new C.CaseAlternative(
              [bindCtor("Data.Either", "Either", "Right", ["value0"], [bindVar("n")])],
              new C.Unconditional(mkRight(app(vMod("Data.Semiring", "intAdd"), vLocal("n", just(C.Int.value)), litInt(1)), just(eStrInt))),
            ),
          ]),
          just(funcTy([eStrInt], eStrInt)),
        ),
      ),
    ),
    // 6b. Different-type identity constructor reconstruction (Either String Int -> Either String Boolean)
    new C.NonRec(
      new C.Binding(
        ann(just(funcTy([eStrInt], eStrBool))),
        "mapRightDiffTy",
        abs(
          ["e"],
          new C.ExprCase(ann(just(eStrBool)), [vLocal("e", just(eStrInt))], [
            new C.CaseAlternative(
              [bindCtor("Data.Either", "Either", "Left", ["value0"], [bindVar("msg")])],
              new C.Unconditional(mkLeft(vLocal("msg", just(C.String.value)), just(eStrBool))),
            ),
            new C.CaseAlternative(
              [bindCtor("Data.Either", "Either", "Right", ["value0"], [bindVar("n")])],
              new C.Unconditional(mkRight(eqInt(vLocal("n", just(C.Int.value)), litInt(0)), just(eStrBool))),
            ),
          ]),
          just(funcTy([eStrInt], eStrBool)),
        ),
      ),
    ),
    // 6c. Record & newtype/ADT identity constructor elimination
    new C.NonRec(
      new C.Binding(
        ann(just(funcTy([eStrRec], eStrRec))),
        "mapRightRecordSameTy",
        abs(
          ["e"],
          new C.ExprCase(ann(just(eStrRec)), [vLocal("e", just(eStrRec))], [
            new C.CaseAlternative(
              [bindCtor("Data.Either", "Either", "Left", ["value0"], [bindVar("msg")])],
              new C.Unconditional(mkLeft(vLocal("msg", just(C.String.value)), just(eStrRec))),
            ),
            new C.CaseAlternative(
              [bindCtor("Data.Either", "Either", "Right", ["value0"], [bindVar("r")])],
              new C.Unconditional(mkRight(vLocal("r", just(recTy)), just(eStrRec))),
            ),
          ]),
          just(funcTy([eStrRec], eStrRec)),
        ),
      ),
    ),
    new C.NonRec(
      new C.Binding(
        ann(just(funcTy([eWrapInt], eWrapInt))),
        "mapRightNewtypeSameTy",
        abs(
          ["e"],
          new C.ExprCase(ann(just(eWrapInt)), [vLocal("e", just(eWrapInt))], [
            new C.CaseAlternative(
              [bindCtor("Data.Either", "Either", "Left", ["value0"], [bindVar("w")])],
              new C.Unconditional(mkLeft(vLocal("w", just(wrapTy)), just(eWrapInt))),
            ),
            new C.CaseAlternative(
              [bindCtor("Data.Either", "Either", "Right", ["value0"], [bindVar("n")])],
              new C.Unconditional(mkRight(vLocal("n", just(C.Int.value)), just(eWrapInt))),
            ),
          ]),
          just(funcTy([eWrapInt], eWrapInt)),
        ),
      ),
    ),
  ];

  return makeModule(
    "AlgFixture",
    decls,
    [],
    [
      {
        name: "LexRes",
        typeVars: ["e", "a"],
        constructors: [
          { name: "LexFail", fields: [new C.TypeVar("e"), C.String.value] },
          { name: "LexSucc", fields: [new C.TypeVar("a"), C.String.value] },
        ],
      },
    ],
  );
}

test("algebraic reflexive folding, IEEE-754/effect safety, Fail-guard branch fusion, and type-safe identity ctors", async () => {
  const { outEs, backendMods } = compileModules([...baseModules(), buildFixtureModule()]);
  const bm = backendMods.get("AlgFixture");
  const mod = await import(pathToFileURL(join(outEs, "AlgFixture", "index.js")));
  const side = await import(pathToFileURL(join(outEs, "Test.Side", "foreign.js")));
  const jsSource = readFileSync(join(outEs, "AlgFixture", "index.js"), "utf8");

  // 1. Reflexive pure folding: IR reduces directly to constants / identities
  for (const nm of ["reflIntEq", "reflStrEq", "reflStrLenEq", "reflCharEq", "reflBoolEq", "reflRecFieldEq"]) {
    const body = stripNeutral(stripNeutral(findBinding(bm, nm)).value1);
    assert.equal(body.constructor.name, "Lit", `${nm} should fold to LitBoolean true`);
    assert.equal(body.value0.value0, true, `${nm} should fold to true`);
  }
  for (const nm of ["reflIntSub", "reflIntXor"]) {
    const body = stripNeutral(stripNeutral(findBinding(bm, nm)).value1);
    assert.equal(body.constructor.name, "Lit", `${nm} should fold to LitInt 0`);
    assert.equal(body.value0.value0, 0, `${nm} should fold to 0`);
  }
  for (const nm of ["reflIntAnd", "reflIntOr", "reflBoolAnd", "reflBoolOr"]) {
    const body = stripNeutral(stripNeutral(findBinding(bm, nm)).value1);
    assert.equal(body.constructor.name, "Local", `${nm} should fold to its argument`);
  }
  assert.equal(mod.reflIntEq(-2147483648), true);
  assert.equal(mod.reflIntSub(-2147483648), 0);
  assert.equal(mod.reflIntXor(-2147483648), 0);
  assert.equal(mod.reflIntAnd(42), 42);
  assert.equal(mod.reflIntOr(42), 42);
  assert.equal(mod.reflStrEq("hello"), true);
  assert.equal(mod.reflStrLenEq("hello"), true);
  assert.equal(mod.reflCharEq("a"), true);
  assert.equal(mod.reflBoolEq(false), true);
  assert.equal(mod.reflBoolAnd(true), true);
  assert.equal(mod.reflBoolOr(false), false);
  assert.equal(mod.reflRecFieldEq({ a: 7, b: "ok" }), true);

  // 2. IEEE-754 Number safety: NaN, -0.0, +/-Infinity NEVER reflexively folded
  assert.equal(mod.numEqSelf(NaN), false, "NaN == NaN must stay false");
  assert.equal(mod.numNotEqSelf(NaN), true, "NaN /= NaN must stay true");
  assert.equal(mod.numLteSelf(NaN), false, "NaN <= NaN must stay false");
  assert.ok(Number.isNaN(mod.numSubSelf(Infinity)), "Inf - Inf must stay NaN");
  assert.ok(Number.isNaN(mod.numSubSelf(-Infinity)), "-Inf - -Inf must stay NaN");
  assert.ok(Number.isNaN(mod.numSubSelf(NaN)), "NaN - NaN must stay NaN");
  assert.equal(mod.numEqSelf(-0.0), true);
  assert.equal(Object.is(mod.numSubSelf(-0.0), 0.0), true);

  // 3. Unknown / impure call MUST NOT be folded
  side.resetCalls();
  assert.equal(mod.unknownCallEqSelf(10), false, "tick(10) === tick(10) must invoke tick twice");
  assert.equal(side.calls, 2, "tick must be called twice");

  // 4 & 5. Lexer-style alt chain: collapses to 1 LexFail, 0 redundant length checks, 0 IIFEs
  for (const fnName of ["lexTwo", "lexTwoViaCombinator"]) {
    const lexIr = findBinding(bm, fnName);
    assert.equal(countCtorInNeutral(lexIr, "LexFail"), 1, `${fnName} must fuse to exactly 1 LexFail leaf`);
    assert.equal(countCtorInNeutral(lexIr, "LexSucc"), 2, `${fnName} keeps both LexSucc leaves`);
    const r1 = mod[fnName]("--abc");
    assert.equal(r1.tag, "LexSucc");
    assert.equal(r1._1, "--");
    assert.equal(r1._2, "abc");
    const r2 = mod[fnName]("{-xyz");
    assert.equal(r2.tag, "LexSucc");
    assert.equal(r2._1, "{-");
    assert.equal(r2._2, "xyz");
    const r3 = mod[fnName]("other");
    assert.equal(r3.tag, "LexFail");
    assert.equal(r3._1(), "{-");
    assert.equal(r3._2, "other");
  }
  assert.equal(jsSource.includes("(() => {"), false, "EsTernary must avoid IIFEs for Fail-guarded conditions");
  // Final top-level altCombinator itself eliminates its identity LexFail/LexSucc reconstructions
  // while keeping ExternImpl untouched for lexTwoViaCombinator above!
  assert.equal(countCtorInNeutral(findBinding(bm, "altCombinator"), "LexFail"), 0, "top-level altCombinator eliminates identity LexFail");
  assert.equal(countCtorInNeutral(findBinding(bm, "altCombinator"), "LexSucc"), 0, "top-level altCombinator eliminates identity LexSucc");

  // 6. Type-safe identity constructor elimination (Int, Boolean, Record, newtype/ADT)
  assert.equal(
    countCtorInNeutral(findBinding(bm, "mapRightSameTy"), "Left"),
    0,
    "same-type Either String Int -> Either String Int must eliminate Left reconstruction",
  );
  assert.equal(
    countCtorInNeutral(findBinding(bm, "mapRightDiffTy"), "Left"),
    1,
    "different-type Either String Int -> Either String Boolean must preserve Left reconstruction",
  );
  assert.equal(
    countCtorInNeutral(findBinding(bm, "mapRightRecordSameTy"), "Left"),
    0,
    "same-type Either String Record must eliminate Left reconstruction",
  );
  assert.equal(
    countCtorInNeutral(findBinding(bm, "mapRightNewtypeSameTy"), "Left"),
    0,
    "same-type Either Wrap Int must eliminate Left reconstruction",
  );

  const sharedLeft = { tag: "Left", _1: "err" };
  assert.strictEqual(mod.mapRightSameTy(sharedLeft), sharedLeft, "mapRightSameTy returns exact original Left reference");
  assert.deepEqual(mod.mapRightSameTy({ tag: "Right", _1: 41 }), { tag: "Right", _1: 42 });
  assert.deepEqual(mod.mapRightDiffTy(sharedLeft), { tag: "Left", _1: "err" });
  assert.notStrictEqual(mod.mapRightDiffTy(sharedLeft), sharedLeft, "mapRightDiffTy allocates fresh Left of target type");
  assert.deepEqual(mod.mapRightDiffTy({ tag: "Right", _1: 0 }), { tag: "Right", _1: true });
  const sharedRecRight = { tag: "Right", _1: { a: 1, b: "x" } };
  assert.strictEqual(mod.mapRightRecordSameTy(sharedLeft), sharedLeft);
  assert.strictEqual(mod.mapRightRecordSameTy(sharedRecRight), sharedRecRight);
  const sharedWrapLeft = { tag: "Left", _1: 99 };
  assert.strictEqual(mod.mapRightNewtypeSameTy(sharedWrapLeft), sharedWrapLeft);
});
