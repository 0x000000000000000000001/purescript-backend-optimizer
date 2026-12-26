// Fast, deterministic PBO pass ablation & seeded pass-order confluence test (Chantier 5).
// Run standalone: node test/pass-confluence.mjs [compiled-output-directory]
// Configure seed: PBO_CONFLUENCE_SEED=12345 node test/pass-confluence.mjs
//
// Runs directly against compiled PBO + backend-es in memory (no external compiler
// subprocesses), staying well under 10s in CI while verifying:
//   1. Multi-type semantic preservation across full, no-opt, and single-pass ablations
//      (Int, Number IEEE-754 NaN/-0.0/Inf/non-assoc, String UTF-16, Boolean, Record,
//      ADT case-of-case, newtype, Effect ordering, escaping closures, LetRec).
//   2. Seeded pass-order confluence (reverse let/cond priorities, unpack-before-inline,
//      distBranches preference flip, and GRIN randomPipeline-style staged schedules)
//      with bounded convergence checks (no rewrite cycles).
//   3. Built-in mutant self-test proving semantic bugs are caught deterministically.

import assert from "node:assert/strict";
import { resolve } from "node:path";
import { after, test } from "node:test";
import { fileURLToPath, pathToFileURL } from "node:url";
import { isKnownForeignMagicOnlyDiff } from "../tools/ablation-confluence.mjs";
import { pboAnalysisSize } from "../tools/audit-chantier3-4a.mjs";
import {
  DEFAULT_COND_ORDER,
  DEFAULT_LET_ORDER,
  MUTANT_CATALOG,
  defaultPassConfig,
  loadInstrumentedPbo,
  makeRng,
  measureIrMetrics,
  noOptPassConfig,
} from "../tools/pbo-pass-harness.mjs";

const outputDir = process.argv[2]
  ? resolve(process.argv[2])
  : fileURLToPath(new URL("../output/", import.meta.url));
const SEED = Number.parseInt(process.env.PBO_CONFLUENCE_SEED || "20260401", 10);

const pbo = await loadInstrumentedPbo(outputDir);
after(() => pbo.cleanup());

const {
  CoreFn: C,
  Convert,
  Semantics: Sem,
  Syntax: Syn,
  Foreign,
  EsForeign,
  Es,
  Dodo,
  DataMap,
  DataSet,
  DataMaybe,
  DataTuple,
  DataOrd,
  DataFoldable,
} = pbo.mods;

const nothing = DataMaybe.Nothing.value;
const just = (v) => new DataMaybe.Just(v);
const ann = (type = nothing, meta = nothing) => ({ span: C.emptySpan, type, meta, sourceUsage: nothing });
const qLocal = (name) => new C.Qualified(nothing, name);
const qMod = (mod, name) => new C.Qualified(just(mod), name);
const vLocal = (name, ty = nothing) => new C.ExprVar(ann(ty), qLocal(name));
const vMod = (mod, name, ty = nothing, meta = nothing) => new C.ExprVar(ann(ty, meta), qMod(mod, name));
const litInt = (n) => new C.ExprLit(ann(just(C.Int.value)), new C.LitInt(n));
const litNum = (n) => new C.ExprLit(ann(just(C.Number.value)), new C.LitNumber(n));
const litStr = (s) => new C.ExprLit(ann(just(C.String.value)), new C.LitString(s));
const litBool = (b) => new C.ExprLit(ann(just(C.Boolean.value)), new C.LitBoolean(b));
const litArr = (xs) => new C.ExprLit(ann(), new C.LitArray(xs));
const litRec = (props) => new C.ExprLit(ann(), new C.LitRecord(props.map(([k, v]) => new C.Prop(k, v))));
const app = (fn, ...args) => args.reduce((acc, a) => new C.ExprApp(ann(), acc, a), fn);
const abs = (params, body) => params.reduceRight((acc, p) => new C.ExprAbs(ann(), p, acc), body);
const letNonRec = (name, rhs, body) =>
  new C.ExprLet(ann(), [new C.NonRec(new C.Binding(ann(), name, rhs))], body);
const acc = (expr, prop) => new C.ExprAccessor(ann(), expr, prop);
const upd = (expr, props) => new C.ExprUpdate(ann(), expr, props.map(([k, v]) => new C.Prop(k, v)));
const bindVar = (name) => new C.BinderVar(ann(), name);
const bindNull = () => new C.BinderNull(ann());
const bindBool = (b) => new C.BinderLit(ann(), new C.LitBoolean(b));
const bindCtor = (ty, ctor, ct, fields, subs) =>
  new C.BinderConstructor(ann(nothing, just(new C.IsConstructor(ct, fields))), qMod("ConfluenceFixture", ty), qMod("ConfluenceFixture", ctor), subs);
const bindOrdering = (ctor) =>
  new C.BinderConstructor(ann(nothing, just(new C.IsConstructor(C.SumType.value, []))), qMod("Data.Ordering", "Ordering"), qMod("Data.Ordering", ctor), []);
const caseOf = (scrut, alts) =>
  new C.ExprCase(ann(), [scrut], alts.map(([b, e]) => new C.CaseAlternative([b], new C.Unconditional(e))));

// Shorthands for core foreign ops that exercise Semantics.Foreign lowering & folding.
const intAdd = (a, b) => app(vMod("Data.Semiring", "intAdd"), a, b);
const intMul = (a, b) => app(vMod("Data.Semiring", "intMul"), a, b);
const intSub = (a, b) => app(vMod("Data.Ring", "intSub"), a, b);
const intDiv = (a, b) => app(vMod("Data.EuclideanRing", "intDiv"), a, b);
const intMod = (a, b) => app(vMod("Data.EuclideanRing", "intMod"), a, b);
const numAdd = (a, b) => app(vMod("Data.Semiring", "numAdd"), a, b);
const numMul = (a, b) => app(vMod("Data.Semiring", "numMul"), a, b);
const numSub = (a, b) => app(vMod("Data.Ring", "numSub"), a, b);
const numDiv = (a, b) => app(vMod("Data.EuclideanRing", "numDiv"), a, b);
const numNeg = (a) => app(vMod("Data.Ring", "negate"), vMod("Data.Ring", "ringNumber"), a);
const intNeg = (a) => app(vMod("Data.Ring", "negate"), vMod("Data.Ring", "ringInt"), a);
const numLt = (a, b) => app(vMod("Data.Ord", "lessThan"), vMod("Data.Ord", "ordNumber"), a, b);
const numLte = (a, b) => app(vMod("Data.Ord", "lessThanOrEq"), vMod("Data.Ord", "ordNumber"), a, b);
const numGt = (a, b) => app(vMod("Data.Ord", "greaterThan"), vMod("Data.Ord", "ordNumber"), a, b);
const numGte = (a, b) => app(vMod("Data.Ord", "greaterThanOrEq"), vMod("Data.Ord", "ordNumber"), a, b);
const numCompareDict = (a, b) => app(acc(vMod("Data.Ord", "ordNumber"), "compare"), a, b);
const numCompareImpl = (a, b) =>
  app(
    vMod("Data.Ord", "ordNumberImpl"),
    vMod("Data.Ordering", "LT"),
    vMod("Data.Ordering", "EQ"),
    vMod("Data.Ordering", "GT"),
    a,
    b,
  );
const intCompareImpl = (a, b) =>
  app(
    vMod("Data.Ord", "ordIntImpl"),
    vMod("Data.Ordering", "LT"),
    vMod("Data.Ordering", "EQ"),
    vMod("Data.Ordering", "GT"),
    a,
    b,
  );
const arrUnsafeIndex = (arr, idx) =>
  app(vMod("Data.Function.Uncurried", "runFn2"), vMod("Data.Array", "unsafeIndexImpl"), arr, idx);
const strCat = (a, b) => app(vMod("Data.Semigroup", "concatString"), a, b);
const strLen = (a) => app(vMod("Data.String.CodeUnits", "length"), a);
const boolNot = (a) => app(vMod("Data.HeytingAlgebra", "boolNot"), a);
const boolAnd = (a, b) => app(vMod("Data.HeytingAlgebra", "boolConj"), a, b);
const boolOr = (a, b) => app(vMod("Data.HeytingAlgebra", "boolDisj"), a, b);
const eqInt = (a, b) => app(vMod("Data.Eq", "eqIntImpl"), a, b);
const eqNum = (a, b) => app(vMod("Data.Eq", "eqNumberImpl"), a, b);
const effPure = (a) => app(vMod("Effect", "pureE"), a);
const effBind = (ma, k) => app(vMod("Effect", "bindE"), ma, k);
const effLog = (tag, val) => app(vMod("Host", "recordEffect"), litStr(tag), val);

function buildFixtureModule() {
  const dataDecls = [
    {
      name: "Step",
      typeVars: [],
      constructors: [
        { name: "Done", fields: [C.Int.value] },
        { name: "Loop", fields: [C.Int.value] },
        { name: "Fail", fields: [C.String.value] },
      ],
    },
    {
      name: "Box",
      typeVars: [],
      constructors: [{ name: "Box", fields: [C.Int.value, C.Number.value] }],
    },
  ];

  const ctorBinds = [
    new C.NonRec(new C.Binding(ann(), "Done", new C.ExprConstructor(ann(), "Step", "Done", ["value0"]))),
    new C.NonRec(new C.Binding(ann(), "Loop", new C.ExprConstructor(ann(), "Step", "Loop", ["value0"]))),
    new C.NonRec(new C.Binding(ann(), "Fail", new C.ExprConstructor(ann(), "Step", "Fail", ["value0"]))),
    new C.NonRec(new C.Binding(ann(), "Box", new C.ExprConstructor(ann(), "Box", "Box", ["value0", "value1"]))),
    new C.NonRec(new C.Binding(ann(nothing, just(C.IsNewtype.value)), "Wrap", abs(["x"], vLocal("x")))),
  ];

  // 1. Int arithmetic: overflow, Int32 bottom/zero negate, Euclidean div/mod, large mul non-assoc, sub non-assoc
  const testInt = abs(["a", "b", "minI", "zeroI", "bigI"], litRec([
    ["wrap", intAdd(litInt(2147483647), vLocal("a"))],
    ["divNeg", intDiv(intNeg(intAdd(vLocal("a"), litInt(17))), litInt(5))],
    ["modNeg", intMod(intNeg(intAdd(vLocal("a"), litInt(17))), litInt(5))],
    ["assoc", intAdd(intAdd(vLocal("a"), litInt(1)), intAdd(vLocal("b"), litInt(2)))],
    ["doubleNeg", intAdd(intNeg(vLocal("a")), intNeg(intNeg(vLocal("b"))))],
    ["mulAssoc", intMul(intMul(vLocal("a"), litInt(3)), intAdd(vLocal("b"), litInt(2)))],
    ["negMinStatic", intNeg(litInt(-2147483648))],
    ["negMinDyn", intNeg(vLocal("minI"))],
    ["negZeroDyn", intNeg(vLocal("zeroI"))],
    ["divMin", intDiv(vLocal("minI"), litInt(-1))],
    ["modMin", intMod(vLocal("minI"), litInt(-1))],
    ["divZero", intDiv(vLocal("a"), litInt(0))],
    ["modZero", intMod(vLocal("a"), litInt(0))],
    ["mulLargeL", intMul(intMul(litInt(3), vLocal("bigI")), vLocal("bigI"))],
    ["mulLargeR", intMul(litInt(3), intMul(vLocal("bigI"), vLocal("bigI")))],
    ["subNonAssocL", intSub(intSub(vLocal("a"), vLocal("b")), litInt(3))],
    ["subNonAssocR", intSub(vLocal("a"), intSub(vLocal("b"), litInt(3)))],
  ]));

  // 2. Number IEEE-754: NaN & negated NaN orderings, -0.0 & 0.0 - z preservation, non-associativity
  const testNumber = abs(["z", "nz", "nan", "big"], litRec([
    ["negZeroStatic", numNeg(litNum(0.0))],
    ["negZeroDyn", numNeg(vLocal("z"))],
    ["negNegZero", numNeg(vLocal("nz"))],
    ["zeroSubZ", numSub(litNum(0.0), vLocal("z"))],
    ["zeroSubNZ", numSub(litNum(0.0), vLocal("nz"))],
    ["negZeroSubZ", numSub(vLocal("nz"), vLocal("z"))],
    ["sumNegZeros", numAdd(vLocal("nz"), vLocal("nz"))],
    ["nanEqSelf", eqNum(vLocal("nan"), vLocal("nan"))],
    ["nanLt", numLt(vLocal("nan"), litNum(0.0))],
    ["nanLte", numLte(vLocal("nan"), litNum(0.0))],
    ["nanGt", numGt(vLocal("nan"), litNum(0.0))],
    ["nanGte", numGte(vLocal("nan"), litNum(0.0))],
    ["notNanLt", boolNot(numLt(vLocal("nan"), litNum(0.0)))],
    ["notNanLte", boolNot(numLte(vLocal("nan"), litNum(0.0)))],
    ["notNanGt", boolNot(numGt(vLocal("nan"), litNum(0.0)))],
    ["notNanGte", boolNot(numGte(vLocal("nan"), litNum(0.0)))],
    ["nanAdd", numAdd(vLocal("nan"), litNum(1.0))],
    ["nonAssocL", numAdd(numAdd(vLocal("big"), numNeg(vLocal("big"))), litNum(1.0))],
    ["nonAssocR", numAdd(vLocal("big"), numAdd(numNeg(vLocal("big")), litNum(1.0)))],
    ["decL", numAdd(numAdd(litNum(0.1), litNum(0.2)), litNum(0.3))],
    ["decR", numAdd(litNum(0.1), numAdd(litNum(0.2), litNum(0.3)))],
    ["divZero", numDiv(litNum(1.0), vLocal("nz"))],
    ["cmpDictNanIsGt", caseOf(numCompareDict(vLocal("nan"), litNum(0.0)), [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]])],
    ["cmpDictNanNotGt", caseOf(numCompareDict(vLocal("nan"), litNum(0.0)), [[bindOrdering("GT"), litBool(false)], [bindNull(), litBool(true)]])],
    ["cmpImplNanIsGt", caseOf(numCompareImpl(vLocal("nan"), litNum(0.0)), [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]])],
    ["cmpImplNanNotGt", caseOf(numCompareImpl(vLocal("nan"), litNum(0.0)), [[bindOrdering("GT"), litBool(false)], [bindNull(), litBool(true)]])],
    ["cmpImplNanZeroIsGt", caseOf(numCompareImpl(litNum(0.0), vLocal("nan")), [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]])],
    ["cmpImplNanSelfIsGt", caseOf(numCompareImpl(vLocal("nan"), vLocal("nan")), [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]])],
    ["cmpImplZeroNegZeroGt", caseOf(numCompareImpl(vLocal("z"), vLocal("nz")), [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]])],
    ["cmpImplNonTrivGt", caseOf(numCompareImpl(numAdd(vLocal("nan"), litNum(0.0)), numAdd(vLocal("z"), litNum(0.0))), [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]])],
    ["cmpImplStaticNanGt", caseOf(numCompareImpl(numDiv(litNum(0.0), litNum(0.0)), litNum(0.0)), [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]])],
    ["cmpImplIntGt", caseOf(intCompareImpl(litInt(5), litInt(2)), [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]])],
  ]));

  // 3. String UTF-16 & associative concat
  const testString = abs(["s"], litRec([
    ["lenAscii", strLen(litStr("hello"))],
    ["lenAstral", strLen(litStr("🚀𐐀"))],
    ["lenDyn", strLen(vLocal("s"))],
    ["cat", strCat(strCat(litStr("a-"), litStr("é-")), strCat(litStr("🚀:"), vLocal("s")))],
  ]));

  // 4. Boolean branches exercising simplifyCondBoolean, simplifyCondLiftAnd, simplifyCondRedundantElse
  const testBool = abs(["p", "q"], litRec([
    ["doubleNot", boolNot(boolNot(vLocal("p")))],
    ["condFlip", caseOf(vLocal("p"), [[bindBool(true), litBool(false)], [bindNull(), litBool(true)]])],
    ["condIdent", caseOf(vLocal("p"), [[bindBool(true), litBool(true)], [bindNull(), litBool(false)]])],
    ["liftAnd", caseOf(vLocal("p"), [
      [bindBool(true), caseOf(vLocal("q"), [[bindBool(true), litInt(1)], [bindNull(), litInt(9)]])],
      [bindNull(), litInt(9)],
    ])],
    ["redundantElse", caseOf(vLocal("p"), [
      [bindBool(true), litInt(10)],
      [bindNull(), caseOf(boolNot(vLocal("p")), [[bindBool(true), litInt(20)], [bindNull(), litInt(30)]])],
    ])],
    ["andOr", boolOr(boolAnd(vLocal("p"), vLocal("q")), boolNot(vLocal("p")))],
  ]));

  // 5. Record unpacking + record update unpacking + escaping record
  const testRecord = abs(["x", "y"],
    letNonRec(
      "r0",
      litRec([["a", vLocal("x")], ["b", vLocal("y")], ["c", litStr("tag")]]),
      letNonRec(
        "r1",
        upd(vLocal("r0"), [["a", intAdd(acc(vLocal("r0"), "a"), litInt(10))]]),
        litRec([
          ["unpacked", intAdd(acc(vLocal("r1"), "a"), acc(vLocal("r1"), "b"))],
          ["label", acc(vLocal("r1"), "c")],
          ["escaped", litArr([litRec([["k", vLocal("x")]]), litRec([["k", vLocal("y")]])])],
        ])
      )
    )
  );

  // 6. ADT unpacking + tail & mid-let case-of-case + newtype erasure + unpackArray + multi-scrutinee condIsTag
  const testAdt = abs(["flag", "x", "st1", "st2"],
    letNonRec(
      "box",
      app(vMod("ConfluenceFixture", "Box"), vLocal("x"), litNum(2.5)),
      letNonRec(
        "st",
        caseOf(vLocal("flag"), [
          [bindBool(true), app(vMod("ConfluenceFixture", "Done"), intAdd(vLocal("x"), litInt(5)))],
          [bindNull(), app(vMod("ConfluenceFixture", "Loop"), intMul(vLocal("x"), litInt(2)))],
        ]),
        letNonRec(
          "mid",
          caseOf(vLocal("st"), [
            [bindCtor("Step", "Done", C.SumType.value, ["value0"], [bindVar("v")]), intAdd(vLocal("v"), litInt(100))],
            [bindCtor("Step", "Loop", C.SumType.value, ["value0"], [bindVar("v")]), intSub(vLocal("v"), litInt(3))],
            [bindCtor("Step", "Fail", C.SumType.value, ["value0"], [bindVar("m")]), strLen(vLocal("m"))],
          ]),
          letNonRec(
            "unboxed",
            caseOf(vLocal("box"), [[bindCtor("Box", "Box", C.ProductType.value, ["value0", "value1"], [bindVar("bi"), bindVar("bn")]), intAdd(vLocal("bi"), litInt(1))]]),
            letNonRec(
              "localArr",
              litArr([intAdd(vLocal("x"), litInt(11)), intMul(vLocal("x"), litInt(5)), intSub(vLocal("x"), litInt(3))]),
              litRec([
                ["mid", vLocal("mid")],
                ["unboxed", vLocal("unboxed")],
                ["nt", app(vMod("ConfluenceFixture", "Wrap", nothing, just(C.IsNewtype.value)), vLocal("mid"))],
                ["unpackArr", intAdd(
                  intAdd(
                    intMul(arrUnsafeIndex(vLocal("localArr"), litInt(0)), litInt(100)),
                    intMul(arrUnsafeIndex(vLocal("localArr"), litInt(1)), litInt(10))
                  ),
                  arrUnsafeIndex(vLocal("localArr"), litInt(2))
                )],
                ["sameScrutTag", caseOf(vLocal("st1"), [
                  [bindCtor("Step", "Done", C.SumType.value, ["value0"], [bindNull()]), litBool(false)],
                  [bindCtor("Step", "Loop", C.SumType.value, ["value0"], [bindNull()]), litBool(true)],
                  [bindNull(), litBool(false)],
                ])],
                ["multiScrutTag", caseOf(vLocal("st1"), [
                  [bindCtor("Step", "Done", C.SumType.value, ["value0"], [bindNull()]), litBool(false)],
                  [bindNull(), caseOf(vLocal("st2"), [
                    [bindCtor("Step", "Loop", C.SumType.value, ["value0"], [bindNull()]), litBool(true)],
                    [bindNull(), litBool(false)],
                  ])],
                ])],
              ])
            )
          )
        )
      )
    )
  );

  // 7. Effect ordering (EffectBind / EffectPure / EffectDefer laws + effectful LetRec loop)
  const testEffect = abs(["n"],
    new C.ExprLet(
      ann(),
      [
        new C.Rec([
          new C.Binding(ann(), "loop", abs(["i"],
            caseOf(eqInt(vLocal("i"), litInt(0)), [
              [bindBool(true), effPure(litInt(0))],
              [bindNull(), effBind(effLog("step", vLocal("i")), abs(["v"],
                effBind(app(vLocal("loop"), intSub(vLocal("i"), litInt(1))), abs(["rest"],
                  effPure(intAdd(vLocal("v"), vLocal("rest")))
                ))
              ))],
            ])
          )),
        ]),
      ],
      effBind(
        effBind(effPure(intAdd(vLocal("n"), litInt(1))), abs(["x"], effLog("init", vLocal("x")))),
        abs(["a"],
          effBind(app(vLocal("loop"), litInt(2)), abs(["b"],
            effBind(effLog("final", intAdd(vLocal("a"), vLocal("b"))), abs(["c"],
              effPure(vLocal("c"))
            ))
          ))
        )
      )
    )
  );

  // 8. Escaping closures & mutual recursion (LetRec)
  const testClosuresAndRec = abs(["k", "n"],
    new C.ExprLet(
      ann(),
      [
        new C.Rec([
          new C.Binding(ann(), "even", abs(["m"],
            caseOf(eqInt(vLocal("m"), litInt(0)), [
              [bindBool(true), litBool(true)],
              [bindNull(), app(vLocal("odd"), intSub(vLocal("m"), litInt(1)))],
            ])
          )),
          new C.Binding(ann(), "odd", abs(["m"],
            caseOf(eqInt(vLocal("m"), litInt(0)), [
              [bindBool(true), litBool(false)],
              [bindNull(), app(vLocal("even"), intSub(vLocal("m"), litInt(1)))],
            ])
          )),
        ]),
      ],
      letNonRec(
        "fns",
        litArr([
          abs(["x"], intAdd(vLocal("x"), vLocal("k"))),
          abs(["x"], intSub(intMul(vLocal("x"), litInt(2)), vLocal("k"))),
        ]),
        letNonRec(
          "etaFns",
          litArr([
            letNonRec("f", app(vMod("Host", "makeSubOp"), vLocal("k")), abs(["x", "y"], app(vLocal("f"), vLocal("y"), vLocal("x")))),
            letNonRec("g", app(vMod("Host", "makeSubOp"), intAdd(vLocal("k"), litInt(1))), abs(["x", "y"], app(vLocal("g"), vLocal("x"), vLocal("y")))),
          ]),
          litRec([
            ["even", app(vLocal("even"), vLocal("n"))],
            ["odd", app(vLocal("odd"), vLocal("n"))],
            ["fns", vLocal("fns")],
            ["etaFns", vLocal("etaFns")],
          ])
        )
      )
    )
  );

  return {
    name: "ConfluenceFixture",
    path: "ConfluenceFixture.purs",
    span: C.emptySpan,
    imports: [],
    exports: ["testInt", "testNumber", "testString", "testBool", "testRecord", "testAdt", "testEffect", "testClosuresAndRec"],
    reExports: DataMap.empty,
    dataDecls,
    classDecls: [],
    foreign: DataMap.empty,
    comments: [],
    decls: [
      ...ctorBinds,
      new C.NonRec(new C.Binding(ann(), "testInt", testInt)),
      new C.NonRec(new C.Binding(ann(), "testNumber", testNumber)),
      new C.NonRec(new C.Binding(ann(), "testString", testString)),
      new C.NonRec(new C.Binding(ann(), "testBool", testBool)),
      new C.NonRec(new C.Binding(ann(), "testRecord", testRecord)),
      new C.NonRec(new C.Binding(ann(), "testAdt", testAdt)),
      new C.NonRec(new C.Binding(ann(), "testEffect", testEffect)),
      new C.NonRec(new C.Binding(ann(), "testClosuresAndRec", testClosuresAndRec)),
    ],
  };
}

const orderingMod = {
  name: "Data.Ordering",
  path: "Data.Ordering.purs",
  span: C.emptySpan,
  imports: [],
  exports: ["LT", "EQ", "GT"],
  reExports: DataMap.empty,
  dataDecls: [
    {
      name: "Ordering",
      typeVars: [],
      constructors: [
        { name: "LT", fields: [] },
        { name: "EQ", fields: [] },
        { name: "GT", fields: [] },
      ],
    },
  ],
  classDecls: [],
  foreign: DataMap.empty,
  comments: [],
  decls: [
    new C.NonRec(new C.Binding(ann(), "LT", new C.ExprConstructor(ann(), "Ordering", "LT", []))),
    new C.NonRec(new C.Binding(ann(), "EQ", new C.ExprConstructor(ann(), "Ordering", "EQ", []))),
    new C.NonRec(new C.Binding(ann(), "GT", new C.ExprConstructor(ann(), "Ordering", "GT", []))),
  ],
};

const fixtureMod = buildFixtureModule();
const ordQual = C.ordQualified(C.ordIdent);
const fullForeign = DataMap.union(ordQual)(Foreign.coreForeignSemantics)(EsForeign.esForeignSemantics);

Sem.__pboSetConfig(defaultPassConfig({ name: "ordering-init", enabled: { monomorphize: false } }));
const orderingBackend = Convert.toBackendModuleWithLookupsAndProfile(Sem.Release.value)(Convert.lookupPurmetaImplementation)(Sem.lookupDirective)(orderingMod)({
  instantiateNeutral: Sem.instantiateNeutralType,
  analyzeCustom: () => () => nothing,
  currentModule: "Data.Ordering",
  currentLevel: 0,
  toLevel: DataMap.empty,
  implementations: DataMap.empty,
  moduleImplementations: DataMap.empty,
  optimizationSteps: [],
  directives: DataMap.empty,
  dataTypes: DataMap.empty,
  foreignSemantics: DataMap.empty,
  rewriteLimit: 10,
  traceIdents: DataSet.empty,
}).value1;
const orderingImpls = orderingBackend.implementations;

// Runtime stubs matching official PureScript semantics for the un-lowered foreign functions.
function makeHostStubs(effectLog) {
  return {
    $runtime: {
      fail() { throw new Error("Failed pattern match"); },
      intDiv(x, y) { return y > 0 ? Math.floor(x / y) : y < 0 ? -Math.floor(x / -y) : 0; },
      intMod(x, y) { if (y === 0) return 0; const yy = Math.abs(y); return ((x % yy) + yy) % yy; },
    },
    Data$dSemiring: {
      intAdd: (a) => (b) => (a + b) | 0,
      intMul: (a) => (b) => (a * b) | 0,
      numAdd: (a) => (b) => a + b,
      numMul: (a) => (b) => a * b,
    },
    Data$dRing: {
      intSub: (a) => (b) => (a - b) | 0,
      numSub: (a) => (b) => a - b,
      ringInt: { tag: "ringInt" },
      ringNumber: { tag: "ringNumber" },
      negate: (dict) => (x) => (dict.tag === "ringInt" ? (-x) | 0 : -x),
    },
    Data$dOrdering: {
      LT: "LT",
      EQ: "EQ",
      GT: "GT",
    },
    Data$dOrd: {
      ordNumber: {
        tag: "ordNumber",
        compare: (a) => (b) => (a < b ? "LT" : a === b ? "EQ" : "GT"),
      },
      ordNumberImpl: (lt) => (eq) => (gt) => (a) => (b) => (a < b ? lt : a === b ? eq : gt),
      ordIntImpl: (lt) => (eq) => (gt) => (a) => (b) => (a < b ? lt : a === b ? eq : gt),
      lessThan: () => (a) => (b) => a < b,
      lessThanOrEq: () => (a) => (b) => a <= b,
      greaterThan: () => (a) => (b) => a > b,
      greaterThanOrEq: () => (a) => (b) => a >= b,
    },
    Data$dArray: {
      unsafeIndexImpl: (arr, idx) => arr[idx],
    },
    Data$dFunction$dUncurried: {
      runFn2: (fn) => (a) => (b) => fn(a, b),
    },
    Data$dEuclideanRing: {
      intDiv: (x) => (y) => (y > 0 ? Math.floor(x / y) : y < 0 ? -Math.floor(x / -y) : 0),
      intMod: (x) => (y) => { if (y === 0) return 0; const yy = Math.abs(y); return ((x % yy) + yy) % yy; },
      numDiv: (x) => (y) => x / y,
    },
    Data$dSemigroup: {
      concatString: (a) => (b) => a + b,
    },
    Data$dString$dCodeUnits: {
      length: (s) => s.length,
    },
    Data$dHeytingAlgebra: {
      boolNot: (a) => !a,
      boolConj: (a) => (b) => a && b,
      boolDisj: (a) => (b) => a || b,
    },
    Data$dEq: {
      eqIntImpl: (a) => (b) => a === b,
      eqNumberImpl: (a) => (b) => a === b,
    },
    Effect: {
      pureE: (a) => () => a,
      bindE: (ma) => (k) => () => k(ma())(),
    },
    Host: {
      recordEffect: (tag) => (val) => () => {
        effectLog.push(`${tag}:${val}`);
        return val + 10;
      },
      makeSubOp: (k) => (x) => (y) => ((x * 7 - y * 3) + k) | 0,
    },
  };
}

function canonicalNumber(x) {
  if (Number.isNaN(x)) return "NaN";
  if (Object.is(x, -0)) return "-0.0";
  if (x === Infinity) return "+Inf";
  if (x === -Infinity) return "-Inf";
  return String(x);
}

function compileAndEval(passCfg) {
  Sem.__pboSetConfig(passCfg);
  const foreignSemantics = passCfg.enabled.foreignSemantics ? fullForeign : DataMap.empty;
  const profile = passCfg.enabled.releaseProfile ? Sem.Release.value : Sem.Dev.value;
  const options = {
    instantiateNeutral: Sem.instantiateNeutralType,
    analyzeCustom: () => () => nothing,
    currentModule: "ConfluenceFixture",
    currentLevel: 0,
    toLevel: DataMap.empty,
    implementations: orderingImpls,
    moduleImplementations: DataMap.empty,
    optimizationSteps: [],
    directives: DataMap.empty,
    dataTypes: DataMap.empty,
    foreignSemantics,
    rewriteLimit: passCfg.rewriteLimit,
    traceIdents: DataSet.empty,
  };
  const tuple = Convert.toBackendModuleWithLookupsAndProfile(profile)(Convert.lookupPurmetaImplementation)(Sem.lookupDirective)(fixtureMod)(options);
  const backendMod = tuple.value1;
  const stats = Sem.__pboGetStats();
  const irMetrics = measureIrMetrics([backendMod], Syn, C);

  const allImpls = DataMap.union(ordQual)(backendMod.implementations)(orderingImpls);
  const doc = Es.codegenModule({ intTags: false })(allImpls)(backendMod);
  let jsCode = Dodo.print(Dodo.plainText)(Dodo.twoSpaces)(doc);
  // Strip ESM imports/exports and evaluate directly against our host stubs.
  jsCode = jsCode
    .replace(/^import\s+.*?;$/gm, "")
    .replace(/^export\s+\{([^}]+)\};?$/m, "return {$1};");

  const effectLog = [];
  const stubs = makeHostStubs(effectLog);
  const paramNames = Object.keys(stubs);
  const paramVals = paramNames.map((k) => stubs[k]);
  const modExports = new Function(...paramNames, jsCode)(...paramVals);

  const intPosRaw = modExports.testInt(7)(5)(-2147483648)(0)(100000007);
  const intNegRaw = modExports.testInt(-4)(3)(-2147483648)(0)(100000007);
  const numA = modExports.testNumber(0.0)(-0.0)(Number.NaN)(1.0e16);
  const effA = modExports.testEffect(5)();
  const cloA = modExports.testClosuresAndRec(7)(6);
  const cloB = modExports.testClosuresAndRec(-3)(5);

  const stepDone = { tag: "Done", _1: 1 };
  const stepLoop = { tag: "Loop", _1: 2 };
  const stepFail = { tag: "Fail", _1: "err" };

  const normalizeIntRec = (rec) => Object.fromEntries(
    Object.entries(rec).map(([k, v]) => [k, typeof v === "number" ? canonicalNumber(v) : v])
  );

  const output = {
    intPos: normalizeIntRec(intPosRaw),
    intNeg: normalizeIntRec(intNegRaw),
    num: Object.fromEntries(
      Object.entries(numA).map(([k, v]) => [k, typeof v === "number" ? canonicalNumber(v) : v])
    ),
    strAscii: modExports.testString("hello"),
    strUnicode: modExports.testString("café🚀"),
    boolTT: modExports.testBool(true)(true),
    boolTF: modExports.testBool(true)(false),
    boolFT: modExports.testBool(false)(true),
    boolFF: modExports.testBool(false)(false),
    rec: modExports.testRecord(11)(22),
    adtT: modExports.testAdt(true)(9)(stepDone)(stepLoop),
    adtF: modExports.testAdt(false)(9)(stepLoop)(stepFail),
    adtFailLoop: modExports.testAdt(false)(9)(stepFail)(stepLoop),
    effRes: effA,
    effLog: effectLog.slice(),
    cloA: {
      even: cloA.even,
      odd: cloA.odd,
      calls: cloA.fns.map((f, i) => f(10 + i)),
      etaCalls: cloA.etaFns.map((f) => f(10)(3)),
    },
    cloB: {
      even: cloB.even,
      odd: cloB.odd,
      calls: cloB.fns.map((f, i) => f(10 + i)),
      etaCalls: cloB.etaFns.map((f) => f(10)(3)),
    },
  };

  return { output, stats, irMetrics, backendMod, jsBytes: Buffer.byteLength(jsCode, "utf8") };
}

const fullResult = compileAndEval(defaultPassConfig({ name: "full", enabled: { monomorphize: false } }));
const noOptResult = compileAndEval(noOptPassConfig());

test("full optimization matches no-opt baseline across all multi-type scenarios", () => {
  assert.deepStrictEqual(fullResult.output, noOptResult.output);
  // Sanity-check key Int32, IEEE-754, and Euclidean invariants directly.
  assert.equal(fullResult.output.intPos.wrap, "-2147483642");
  assert.equal(fullResult.output.intPos.modNeg, "1");
  assert.equal(fullResult.output.intPos.negMinStatic, "-2147483648");
  assert.equal(fullResult.output.intPos.negMinDyn, "-2147483648");
  assert.equal(fullResult.output.intPos.negZeroDyn, "0");
  assert.equal(fullResult.output.intPos.divMin, "2147483648");
  assert.equal(fullResult.output.intPos.modMin, "0");
  assert.equal(fullResult.output.intPos.divZero, "0");
  assert.equal(fullResult.output.intPos.modZero, "0");
  assert.equal(fullResult.output.intPos.mulLargeL, "1234823828");
  assert.equal(fullResult.output.intPos.mulLargeR, "1234823824");
  assert.equal(fullResult.output.intPos.subNonAssocL, "-1");
  assert.equal(fullResult.output.intPos.subNonAssocR, "5");
  assert.equal(fullResult.output.num.negZeroStatic, "-0.0");
  assert.equal(fullResult.output.num.negZeroDyn, "-0.0");
  assert.equal(fullResult.output.num.negNegZero, "0");
  assert.equal(fullResult.output.num.zeroSubZ, "0");
  assert.equal(fullResult.output.num.zeroSubNZ, "0");
  assert.equal(fullResult.output.num.negZeroSubZ, "-0.0");
  assert.equal(fullResult.output.num.nanLt, false);
  assert.equal(fullResult.output.num.nanLte, false);
  assert.equal(fullResult.output.num.nanGt, false);
  assert.equal(fullResult.output.num.nanGte, false);
  assert.equal(fullResult.output.num.notNanLt, true);
  assert.equal(fullResult.output.num.notNanLte, true);
  assert.equal(fullResult.output.num.notNanGt, true);
  assert.equal(fullResult.output.num.notNanGte, true);
  assert.equal(fullResult.output.num.nonAssocL, "1");
  assert.equal(fullResult.output.num.nonAssocR, "0");
  assert.equal(fullResult.output.num.decL, "0.6000000000000001");
  assert.equal(fullResult.output.num.decR, "0.6");
  assert.equal(fullResult.output.num.nanEqSelf, false);
  assert.equal(fullResult.output.num.divZero, "-Inf");
  assert.equal(fullResult.output.num.cmpDictNanIsGt, true);
  assert.equal(fullResult.output.num.cmpDictNanNotGt, false);
  assert.equal(fullResult.output.num.cmpImplNanIsGt, true);
  assert.equal(fullResult.output.num.cmpImplNanNotGt, false);
  assert.equal(fullResult.output.num.cmpImplNanZeroIsGt, true);
  assert.equal(fullResult.output.num.cmpImplNanSelfIsGt, true);
  assert.equal(fullResult.output.num.cmpImplZeroNegZeroGt, false);
  assert.equal(fullResult.output.num.cmpImplNonTrivGt, true);
  assert.equal(fullResult.output.num.cmpImplStaticNanGt, true);
  assert.equal(fullResult.output.num.cmpImplIntGt, true);
  assert.equal(fullResult.output.adtT.sameScrutTag, false);
  assert.equal(fullResult.output.adtT.multiScrutTag, false);
  assert.equal(fullResult.output.adtFailLoop.multiScrutTag, true);
  assert.equal(fullResult.output.adtT.unpackArr, 2456);
  assert.deepStrictEqual(fullResult.output.cloA.etaCalls, [-2, 69]);
  assert.deepStrictEqual(fullResult.output.effLog, ["init:6", "step:2", "step:1", "final:39"]);
  assert.equal(fullResult.output.effRes, 49);
  assert.ok((fullResult.stats.fires.unpackArray || 0) >= 1, "unpackArray must fire on localArr");
  assert.ok((fullResult.stats.fires.etaReduce || 0) >= 1, "etaReduce must fire on valid eta lambda");
  assert.ok((fullResult.stats.fires.condIsTag || 0) >= 1, "condIsTag must fire on sameScrutTag");
  assert.equal(fullResult.stats.nonConvergedBindings.length, 0);
  assert.ok(fullResult.stats.maxBindingRounds <= 40, `Expected bounded convergence, got ${fullResult.stats.maxBindingRounds}`);
});

test("single-pass ablation preserves exact semantics for every fine-grained PBO pass", () => {
  const passes = [
    "foreignSemantics",
    "multiRoundFixpoint",
    "inlineLet",
    "uncurryAbs",
    "unpackRecord",
    "unpackUpdate",
    "unpackCtor",
    "unpackArray",
    "distBranchesLet",
    "distBranchesLetBinding",
    "etaReduce",
    "distBranchesOp",
    "effectSimplify",
    "appAbsMerge",
    "deadLetQuote",
    "condIsTag",
    "condBoolean",
    "condLiftAnd",
    "condRedundantElse",
    "assocOp",
  ];
  for (const pass of passes) {
    const res = compileAndEval(defaultPassConfig({ name: `-${pass}`, enabled: { monomorphize: false, [pass]: false } }));
    assert.deepStrictEqual(res.output, fullResult.output, `Ablating pass ${pass} changed runtime semantics`);
    if (pass !== "multiRoundFixpoint") {
      assert.equal(res.stats.nonConvergedBindings.length, 0, `Ablating pass ${pass} failed to converge`);
    }
  }
  // Confirm shouldUncurryAbs remains a dead stub (0 fires).
  assert.equal(fullResult.stats.fires.uncurryAbs || 0, 0);
});

test(`seeded pass-order confluence preserves semantics and converges (seed=${SEED})`, () => {
  const rng = makeRng(SEED);
  const stageable = [
    "inlineLet", "unpackRecord", "unpackUpdate", "unpackCtor",
    "distBranchesLet", "distBranchesLetBinding", "distBranchesOp",
    "etaReduce", "effectSimplify", "condIsTag", "condBoolean",
    "condLiftAnd", "condRedundantElse", "assocOp",
  ];
  const schedules = [
    defaultPassConfig({ name: "reverse-let", enabled: { monomorphize: false }, letOrder: DEFAULT_LET_ORDER.slice().reverse() }),
    defaultPassConfig({ name: "reverse-cond", enabled: { monomorphize: false }, condOrder: DEFAULT_COND_ORDER.slice().reverse() }),
    defaultPassConfig({ name: "dist-let-first", enabled: { monomorphize: false }, distBranchesPreference: "let-first" }),
    defaultPassConfig({
      name: "unpack-before-inline",
      enabled: { monomorphize: false },
      letOrder: ["unpackRecord", "unpackUpdate", "unpackCtor", "unpackArray", "distBranches", "etaReduce", "inlineLet", "uncurryAbs"],
    }),
  ];
  for (let i = 0; i < 4; i++) {
    const stages = [];
    for (let s = 0; s < 3; s++) {
      const enabled = {};
      for (const p of stageable) enabled[p] = rng.nextInt(2) === 1;
      stages.push({ enabled, letOrder: rng.shuffle(DEFAULT_LET_ORDER), condOrder: rng.shuffle(DEFAULT_COND_ORDER) });
    }
    schedules.push(defaultPassConfig({
      name: `grin-staged-${i + 1}`,
      enabled: { monomorphize: false },
      letOrder: rng.shuffle(DEFAULT_LET_ORDER),
      condOrder: rng.shuffle(DEFAULT_COND_ORDER),
      distBranchesPreference: rng.nextInt(2) === 0 ? "let-binding-first" : "let-first",
      stagedSchedule: stages,
    }));
  }

  for (const sched of schedules) {
    const res = compileAndEval(sched);
    assert.deepStrictEqual(res.output, fullResult.output, `Schedule ${sched.name} changed runtime semantics`);
    assert.equal(res.stats.nonConvergedBindings.length, 0, `Schedule ${sched.name} failed to converge`);
    assert.ok(res.stats.maxBindingRounds <= 40, `Schedule ${sched.name} took too many rounds: ${res.stats.maxBindingRounds}`);
  }
});

test("mutant self-test detects all intentional semantic bugs injected into passes", () => {
  for (const mutant of MUTANT_CATALOG) {
    let caught = false;
    try {
      const res = compileAndEval(defaultPassConfig({
        name: `mutant:${mutant.id}`,
        enabled: { monomorphize: false },
        mutant: mutant.id,
      }));
      try {
        assert.deepStrictEqual(res.output, fullResult.output);
      } catch {
        caught = true;
      }
    } catch {
      // A compile or runtime crash caused by a mutant also counts as detected.
      caught = true;
    }
    assert.ok(
      caught,
      `Mutant ${mutant.id} (${mutant.description}) escaped detection!`
    );
  }
});

test("measureIrMetrics irHash distinguishes all AST operators, accessors, signed zeros, effects, and payloads", () => {
  const hashSingle = (expr) => measureIrMetrics(
    [{ name: "HashProbe", bindings: [{ bindings: [new DataTuple.Tuple("x", expr)] }] }],
    Syn,
    C
  ).irHash;

  const lv0 = new Syn.Local(just("a"), 0);
  const lv1 = new Syn.Local(just("b"), 1);

  // 1. Sub-operators in PrimOp Op2
  const hAdd = hashSingle(new Syn.PrimOp(new Syn.Op2(new Syn.OpIntNum(Syn.OpAdd.value), lv0, lv1)));
  const hSub = hashSingle(new Syn.PrimOp(new Syn.Op2(new Syn.OpIntNum(Syn.OpSubtract.value), lv0, lv1)));
  const hMul = hashSingle(new Syn.PrimOp(new Syn.Op2(new Syn.OpIntNum(Syn.OpMultiply.value), lv0, lv1)));
  assert.equal(new Set([hAdd, hSub, hMul]).size, 3, "OpIntNum sub-operators must not collide");

  // 2. OpIsTag constructor identity
  const hJust = hashSingle(new Syn.PrimOp(new Syn.Op1(new Syn.OpIsTag(qMod("Data.Maybe", "Just")), lv0)));
  const hNothing = hashSingle(new Syn.PrimOp(new Syn.Op1(new Syn.OpIsTag(qMod("Data.Maybe", "Nothing")), lv0)));
  assert.notEqual(hJust, hNothing, "OpIsTag Just vs Nothing must not collide");

  // 3. Accessor payloads (GetProp, GetIndex, GetCtorField)
  const hAlpha = hashSingle(new Syn.Accessor(lv0, new Syn.GetProp("alpha")));
  const hBeta = hashSingle(new Syn.Accessor(lv0, new Syn.GetProp("beta")));
  const hIdx0 = hashSingle(new Syn.Accessor(lv0, new Syn.GetIndex(0)));
  const hIdx1 = hashSingle(new Syn.Accessor(lv0, new Syn.GetIndex(1)));
  const hFld0 = hashSingle(new Syn.Accessor(lv0, new Syn.GetCtorField(qMod("M", "Pair"), C.ProductType.value, "Pair", "Pair", "value0", 0)));
  const hFld1 = hashSingle(new Syn.Accessor(lv0, new Syn.GetCtorField(qMod("M", "Pair"), C.ProductType.value, "Pair", "Pair", "value1", 1)));
  assert.equal(new Set([hAlpha, hBeta, hIdx0, hIdx1, hFld0, hFld1]).size, 6, "Accessor payloads must not collide");

  // 4. Signed zero in LitNumber
  const hPosZero = hashSingle(new Syn.Lit(new C.LitNumber(0.0)));
  const hNegZero = hashSingle(new Syn.Lit(new C.LitNumber(-0.0)));
  assert.notEqual(hPosZero, hNegZero, "LitNumber +0.0 vs -0.0 must not collide");

  // 5. PrimEffect op tags
  const hRefNew = hashSingle(new Syn.PrimEffect(new Syn.EffectRefNew(lv0)));
  const hRefRead = hashSingle(new Syn.PrimEffect(new Syn.EffectRefRead(lv0)));
  const hRefWrite = hashSingle(new Syn.PrimEffect(new Syn.EffectRefWrite(lv0, lv1)));
  assert.equal(new Set([hRefNew, hRefRead, hRefWrite]).size, 3, "PrimEffect ops must not collide");

  // 6. Binding levels (Let / EffectBind / LetRec) and CtorDef / Fail payloads
  const hLet0 = hashSingle(new Syn.Let(just("x"), 0, lv0, lv1));
  const hLet1 = hashSingle(new Syn.Let(just("x"), 1, lv0, lv1));
  assert.notEqual(hLet0, hLet1, "Let levels must not collide");

  const hEb0 = hashSingle(new Syn.EffectBind(just("x"), 0, lv0, lv1));
  const hEb1 = hashSingle(new Syn.EffectBind(just("x"), 1, lv0, lv1));
  assert.notEqual(hEb0, hEb1, "EffectBind levels must not collide");

  const hLr0 = hashSingle(new Syn.LetRec(0, [new DataTuple.Tuple("f", lv0)], lv1));
  const hLr1 = hashSingle(new Syn.LetRec(1, [new DataTuple.Tuple("f", lv0)], lv1));
  assert.notEqual(hLr0, hLr1, "LetRec levels must not collide");

  const hCtorA = hashSingle(new Syn.CtorDef(C.SumType.value, "T", "A", ["value0"]));
  const hCtorB = hashSingle(new Syn.CtorDef(C.SumType.value, "T", "B", ["value0"]));
  assert.notEqual(hCtorA, hCtorB, "CtorDef tags must not collide");

  const hFailA = hashSingle(new Syn.Fail("err-a"));
  const hFailB = hashSingle(new Syn.Fail("err-b"));
  assert.notEqual(hFailA, hFailB, "Fail messages must not collide");
});

test("shouldInlineExternLiteral unwraps Typed on tcorefn in both Dev and Release profiles", () => {
  const mkConstMod = () => ({
    name: "ExternConst",
    path: "ExternConst.purs",
    span: C.emptySpan,
    imports: [],
    exports: ["magicInt", "magicStr"],
    reExports: DataMap.empty,
    dataDecls: [],
    classDecls: [],
    foreign: DataMap.empty,
    comments: [],
    decls: [
      new C.NonRec(new C.Binding(ann(just(C.Int.value)), "magicInt", litInt(42))),
      new C.NonRec(new C.Binding(ann(just(C.String.value)), "magicStr", litStr("hello"))),
    ],
  });
  const mkCallerMod = () => ({
    name: "ExternCaller",
    path: "ExternCaller.purs",
    span: C.emptySpan,
    imports: [],
    exports: ["useConsts"],
    reExports: DataMap.empty,
    dataDecls: [],
    classDecls: [],
    foreign: DataMap.empty,
    comments: [],
    decls: [
      new C.NonRec(new C.Binding(ann(), "useConsts", litRec([
        ["i", vMod("ExternConst", "magicInt", just(C.Int.value))],
        ["s", vMod("ExternConst", "magicStr", just(C.String.value))],
      ]))),
    ],
  });

  const baseOpts = (modName, impls) => ({
    instantiateNeutral: Sem.instantiateNeutralType,
    analyzeCustom: () => () => nothing,
    currentModule: modName,
    currentLevel: 0,
    toLevel: DataMap.empty,
    implementations: impls,
    moduleImplementations: DataMap.empty,
    optimizationSteps: [],
    directives: DataMap.empty,
    dataTypes: DataMap.empty,
    foreignSemantics: DataMap.empty,
    rewriteLimit: 50,
    traceIdents: DataSet.empty,
  });

  for (const [label, profile] of [["Dev", Sem.Dev.value], ["Release", Sem.Release.value]]) {
    Sem.__pboSetConfig(defaultPassConfig({ name: `extern-lit-${label}`, enabled: { monomorphize: false } }));
    const constMod = Convert.toBackendModuleWithLookupsAndProfile(profile)(Convert.lookupPurmetaImplementation)(Sem.lookupDirective)(mkConstMod())(baseOpts("ExternConst", DataMap.empty)).value1;
    // Confirm the exported literal is actually wrapped in Typed (matching mu tcorefn).
    const magicIntBinding = constMod.bindings.flatMap((g) => g.bindings).find((b) => b.value0 === "magicInt");
    assert.ok(magicIntBinding.value1 instanceof Syn.Typed, `${label}: magicInt should carry Typed wrapper`);

    Sem.__pboSetConfig(defaultPassConfig({ name: `extern-lit-caller-${label}`, enabled: { monomorphize: false } }));
    const callerMod = Convert.toBackendModuleWithLookupsAndProfile(profile)(Convert.lookupPurmetaImplementation)(Sem.lookupDirective)(mkCallerMod())(baseOpts("ExternCaller", constMod.implementations)).value1;
    const stats = Sem.__pboGetStats();
    assert.equal(stats.fires.externInlineLiteral || 0, 2, `${label}: shouldInlineExternLiteral must fire for both Typed literals`);

    const useBinding = callerMod.bindings.flatMap((g) => g.bindings).find((b) => b.value0 === "useConsts");
    let rec = useBinding.value1;
    while (rec instanceof Syn.Typed) rec = rec.value1;
    assert.ok(rec instanceof Syn.Lit && rec.value0 instanceof C.LitRecord);
    const props = Object.fromEntries(rec.value0.value0.map((p) => {
      let v = p.value1;
      while (v instanceof Syn.Typed) v = v.value1;
      return [p.value0, v];
    }));
    assert.ok(props.i instanceof Syn.Lit && props.i.value0 instanceof C.LitInt && props.i.value0.value0 === 42, `${label}: magicInt must inline to LitInt 42`);
    assert.ok(props.s instanceof Syn.Lit && props.s.value0 instanceof C.LitString && props.s.value0.value0 === "hello", `${label}: magicStr must inline to LitString "hello"`);
  }
});

test("pboAnalysisSize matches exact PBO BackendAnalysis.size across all bindings in ConfluenceFixture", async () => {
  const Analysis = await import(pathToFileURL(resolve(outputDir, "PureScript.Backend.Optimizer.Analysis", "index.js")).href);
  const analyzeNeutral = (node) => {
    const foldSyn = (syn) => {
      const a = Analysis.analyze(Sem.hasAnalysisBackendExpr)(Sem.hasSyntaxBackendExpr)(() => () => nothing)(syn);
      return new Sem.ExprSyntax(a, syn);
    };
    const walk = (n) => {
      if (n instanceof Syn.Typed) return foldSyn(new Syn.Typed(n.value0, walk(n.value1)));
      if (n instanceof Syn.TypeApp) return foldSyn(new Syn.TypeApp(walk(n.value0), n.value1));
      if (n instanceof Syn.Var || n instanceof Syn.Local || n instanceof Syn.CtorDef || n instanceof Syn.PrimUndefined || n instanceof Syn.Fail) return foldSyn(n);
      if (n instanceof Syn.Lit) {
        const l = n.value0;
        if (l instanceof C.LitArray) return foldSyn(new Syn.Lit(new C.LitArray(l.value0.map(walk))));
        if (l instanceof C.LitRecord) return foldSyn(new Syn.Lit(new C.LitRecord(l.value0.map((p) => new C.Prop(p.value0, walk(p.value1))))));
        return foldSyn(n);
      }
      if (n instanceof Syn.App) return foldSyn(new Syn.App(walk(n.value0), n.value1.map(walk)));
      if (n instanceof Syn.UncurriedApp) return foldSyn(new Syn.UncurriedApp(walk(n.value0), n.value1.map(walk)));
      if (n instanceof Syn.UncurriedEffectApp) return foldSyn(new Syn.UncurriedEffectApp(walk(n.value0), n.value1.map(walk)));
      if (n instanceof Syn.Abs) return foldSyn(new Syn.Abs(n.value0, walk(n.value1)));
      if (n instanceof Syn.UncurriedAbs) return foldSyn(new Syn.UncurriedAbs(n.value0, walk(n.value1)));
      if (n instanceof Syn.UncurriedEffectAbs) return foldSyn(new Syn.UncurriedEffectAbs(n.value0, walk(n.value1)));
      if (n instanceof Syn.EffectPure) return foldSyn(new Syn.EffectPure(walk(n.value0)));
      if (n instanceof Syn.EffectDefer) return foldSyn(new Syn.EffectDefer(walk(n.value0)));
      if (n instanceof Syn.Let) return foldSyn(new Syn.Let(n.value0, n.value1, walk(n.value2), walk(n.value3)));
      if (n instanceof Syn.EffectBind) return foldSyn(new Syn.EffectBind(n.value0, n.value1, walk(n.value2), walk(n.value3)));
      if (n instanceof Syn.LetRec) return foldSyn(new Syn.LetRec(n.value0, n.value1.map((t) => new DataTuple.Tuple(t.value0, walk(t.value1))), walk(n.value2)));
      if (n instanceof Syn.Branch) return foldSyn(new Syn.Branch(n.value0.map((p) => new Syn.Pair(walk(p.value0), walk(p.value1))), walk(n.value1)));
      if (n instanceof Syn.CtorSaturated) return foldSyn(new Syn.CtorSaturated(n.value0, n.value1, n.value2, n.value3, n.value4.map((t) => new DataTuple.Tuple(t.value0, walk(t.value1)))));
      if (n instanceof Syn.Update) return foldSyn(new Syn.Update(walk(n.value0), n.value1.map((p) => new C.Prop(p.value0, walk(p.value1)))));
      if (n instanceof Syn.Accessor) return foldSyn(new Syn.Accessor(walk(n.value0), n.value1));
      if (n instanceof Syn.PrimOp) {
        const op = n.value0;
        if (op instanceof Syn.Op1) return foldSyn(new Syn.PrimOp(new Syn.Op1(op.value0, walk(op.value1))));
        if (op instanceof Syn.Op2) return foldSyn(new Syn.PrimOp(new Syn.Op2(op.value0, walk(op.value1), walk(op.value2))));
      }
      if (n instanceof Syn.PrimEffect) {
        const eff = n.value0;
        if (eff instanceof Syn.EffectRefNew) return foldSyn(new Syn.PrimEffect(new Syn.EffectRefNew(walk(eff.value0))));
        if (eff instanceof Syn.EffectRefRead) return foldSyn(new Syn.PrimEffect(new Syn.EffectRefRead(walk(eff.value0))));
        if (eff instanceof Syn.EffectRefWrite) return foldSyn(new Syn.PrimEffect(new Syn.EffectRefWrite(walk(eff.value0), walk(eff.value1))));
      }
      throw new Error(`Unhandled syntax node: ${n.constructor.name}`);
    };
    return walk(node).value0.size;
  };

  for (const grp of fullResult.backendMod.bindings) {
    for (const b of grp.bindings) {
      const expected = analyzeNeutral(b.value1);
      const actual = pboAnalysisSize(b.value1, Syn, C);
      assert.equal(actual, expected, `pboAnalysisSize mismatch on binding ${b.value0}`);
    }
  }
});

test("isKnownForeignMagicOnlyDiff rejects IEEE-754 corruption alongside magic-inliner diffs", () => {
  const baseLine = "num[negZ=N:-0.0,negZLit=N:-0.0,N:0.0,N:0.0,N:0.0,N:-0.0,N:0.0,N:-0.0,N:-0.0,true|nanOrd=false/true/false/false/false/false/true/true/true/true/GT|N:NaN/N:NaN|true/true|N:1.0/N:0.0/N:0.6000000000000001/N:0.6/false:false|N:1.75]";
  const validFallbackLine = "num[negZ=N:0.0,negZLit=N:0.0,N:0.0,N:0.0,N:0.0,N:-0.0,N:0.0,N:-0.0,N:-0.0,true|nanOrd=false/true/false/false/true/true/true/true/false/false/GT|N:NaN/N:NaN|true/true|N:1.0/N:0.0/N:0.6000000000000001/N:0.6/false:false|N:1.75]";
  const mkRuntime = (line, extra = "int[ok]") => ({
    staticOut: [extra, line],
    dynamicOut: {
      "pos-true-ascii": [extra, line],
      "neg-false-unicode": [extra, line],
      "zero-true-beta": [extra, line],
      "large-false-astral": [extra, line],
    },
  });

  const expected = mkRuntime(baseLine);
  assert.equal(isKnownForeignMagicOnlyDiff(expected, mkRuntime(validFallbackLine)), true);

  // Mutant num-assoc corrupts nonAssoc1R (N:0.0 -> N:1.0) alongside the magic fallback: MUST NOT be waived!
  const corruptedNonAssoc = validFallbackLine.replace("N:1.0/N:0.0/", "N:1.0/N:1.0/");
  assert.equal(isKnownForeignMagicOnlyDiff(expected, mkRuntime(corruptedNonAssoc)), false);

  // Corrupting 0.0 - z (3rd field after negZLit) alongside magic fallback: MUST NOT be waived!
  const corruptedZeroSub = validFallbackLine.replace("negZLit=N:0.0,N:0.0,N:0.0,", "negZLit=N:0.0,N:0.0,N:-0.0,");
  assert.equal(isKnownForeignMagicOnlyDiff(expected, mkRuntime(corruptedZeroSub)), false);

  // Corrupting not (NaN < 0.0) alongside magic fallback: MUST NOT be waived!
  const corruptedNotNanLt = validFallbackLine.replace("true/true/true/true/false/false/GT", "true/true/false/true/false/false/GT");
  assert.equal(isKnownForeignMagicOnlyDiff(expected, mkRuntime(corruptedNotNanLt)), false);

  // Corrupting another test alongside magic fallback: MUST NOT be waived!
  assert.equal(isKnownForeignMagicOnlyDiff(expected, mkRuntime(validFallbackLine, "int[BAD]")), false);
});

test("primOrdOperator and primOrdImplOperator preserve NaN GT semantics while total orders keep OpGt and non-trivial operands are not duplicated", () => {
  const mkOrdProbeMod = () => ({
    name: "OrdGtProbe",
    path: "OrdGtProbe.purs",
    span: C.emptySpan,
    imports: [],
    exports: ["cmpGtNum", "cmpNotGtNum", "cmpGtNumNonTriv", "cmpGtInt", "cmpGtStr", "cmpGtBool", "cmpGtChar"],
    reExports: DataMap.empty,
    dataDecls: [],
    classDecls: [],
    foreign: DataMap.empty,
    comments: [],
    decls: [
      new C.NonRec(new C.Binding(ann(), "cmpGtNum", abs(["a", "b"],
        caseOf(numCompareImpl(vLocal("a"), vLocal("b")), [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]]),
      ))),
      new C.NonRec(new C.Binding(ann(), "cmpNotGtNum", abs(["a", "b"],
        caseOf(numCompareDict(vLocal("a"), vLocal("b")), [[bindOrdering("GT"), litBool(false)], [bindNull(), litBool(true)]]),
      ))),
      new C.NonRec(new C.Binding(ann(), "cmpGtNumNonTriv", abs(["a", "b"],
        caseOf(
          numCompareImpl(app(vMod("Host", "opaqueNum"), vLocal("a")), app(vMod("Host", "opaqueNum"), vLocal("b"))),
          [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]],
        ),
      ))),
      new C.NonRec(new C.Binding(ann(), "cmpGtInt", abs(["a", "b"],
        caseOf(intCompareImpl(vLocal("a"), vLocal("b")), [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]]),
      ))),
      new C.NonRec(new C.Binding(ann(), "cmpGtStr", abs(["a", "b"],
        caseOf(
          app(vMod("Data.Ord", "ordStringImpl"), vMod("Data.Ordering", "LT"), vMod("Data.Ordering", "EQ"), vMod("Data.Ordering", "GT"), vLocal("a"), vLocal("b")),
          [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]],
        ),
      ))),
      new C.NonRec(new C.Binding(ann(), "cmpGtBool", abs(["a", "b"],
        caseOf(
          app(vMod("Data.Ord", "ordBooleanImpl"), vMod("Data.Ordering", "LT"), vMod("Data.Ordering", "EQ"), vMod("Data.Ordering", "GT"), vLocal("a"), vLocal("b")),
          [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]],
        ),
      ))),
      new C.NonRec(new C.Binding(ann(), "cmpGtChar", abs(["a", "b"],
        caseOf(
          app(vMod("Data.Ord", "ordCharImpl"), vMod("Data.Ordering", "LT"), vMod("Data.Ordering", "EQ"), vMod("Data.Ordering", "GT"), vLocal("a"), vLocal("b")),
          [[bindOrdering("GT"), litBool(true)], [bindNull(), litBool(false)]],
        ),
      ))),
    ],
  });

  Sem.__pboSetConfig(defaultPassConfig({ name: "ord-gt-probe", enabled: { monomorphize: false } }));
  const bm = Convert.toBackendModuleWithLookupsAndProfile(Sem.Release.value)(Convert.lookupPurmetaImplementation)(Sem.lookupDirective)(mkOrdProbeMod())({
    instantiateNeutral: Sem.instantiateNeutralType,
    analyzeCustom: () => () => nothing,
    currentModule: "OrdGtProbe",
    currentLevel: 0,
    toLevel: DataMap.empty,
    implementations: orderingImpls,
    moduleImplementations: DataMap.empty,
    optimizationSteps: [],
    directives: DataMap.empty,
    dataTypes: DataMap.empty,
    foreignSemantics: fullForeign,
    rewriteLimit: 100,
    traceIdents: DataSet.empty,
  }).value1;

  const doc = Es.codegenModule({ intTags: false })(DataMap.union(ordQual)(bm.implementations)(orderingImpls))(bm);
  const js = Dodo.print(Dodo.plainText)(Dodo.twoSpaces)(doc);

  assert.ok(js.includes("const cmpGtInt = a => b => a > b;"), `cmpGtInt must keep direct >:\n${js}`);
  assert.ok(js.includes("const cmpGtStr = a => b => a > b;"), `cmpGtStr must keep direct >:\n${js}`);
  assert.ok(js.includes("const cmpGtBool = a => b => a > b;"), `cmpGtBool must keep direct >:\n${js}`);
  assert.ok(js.includes("const cmpGtChar = a => b => a > b;"), `cmpGtChar must keep direct >:\n${js}`);
  assert.ok(js.includes("const cmpGtNum = a => b => !(a < b) && a !== b;"), `cmpGtNum must emit !(a < b) && a !== b:\n${js}`);
  assert.ok(js.includes("const cmpNotGtNum = a => b => !(!(a < b) && a !== b);"), `cmpNotGtNum must negate !(a < b) && a !== b:\n${js}`);

  const nonTrivLine = js.slice(js.indexOf("const cmpGtNumNonTriv"), js.indexOf("const cmpGtInt"));
  assert.equal((nonTrivLine.match(/opaqueNum\(/g) || []).length, 2, `cmpGtNumNonTriv must evaluate each operand once:\n${nonTrivLine}`);
});
