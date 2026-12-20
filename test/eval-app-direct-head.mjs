// Regression test for evalApp direct-head SemLet beta-reduction and
// makeLetWithWeight handling of SemTyped trivial locals/literals/refs.
// Verifies that binary operators (&&, ||, ==) and typed trivial arguments
// collapse without leaving closure allocations even inside >2000-node
// functions hitting optimizeChunk.
import assert from "node:assert/strict";
import { resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import test from "node:test";

const output = process.argv[2]
  ? resolve(process.argv[2])
  : fileURLToPath(new URL("../output/", import.meta.url));
const [C, S, SemForeign, Syn, M, Set, List, F, Maybe, T, E] = await Promise.all([
  "PureScript.Backend.Optimizer.CoreFn",
  "PureScript.Backend.Optimizer.Semantics",
  "PureScript.Backend.Optimizer.Semantics.Foreign",
  "PureScript.Backend.Optimizer.Syntax",
  "Data.Map",
  "Data.Set",
  "Data.List",
  "Data.Foldable",
  "Data.Maybe",
  "Data.Tuple",
  "Effect.Class",
].map((name) => import(pathToFileURL(resolve(output, name, "index.js")))));
const B = await import(pathToFileURL(resolve(output, "PureScript.Backend.Optimizer.Builder", "index.js")));

const nothing = Maybe.Nothing.value;
const just = (v) => new Maybe.Just(v);
const q = (mod, name) => new C.Qualified(just(mod), name);
const ann = (type) => ({ span: C.emptySpan, type: just(type), meta: nothing, sourceUsage: nothing });
const intTy = C.Int.value;
const numTy = C.Number.value;
const strTy = C.String.value;
const boolTy = C.Boolean.value;
const recTy = new C.Record(new C.Row([new T.Tuple("x", intTy)], nothing));
const adtTy = new C.ADT("Tag", ["Test", "Tag"], []);

const localVar = (ty, name) => new C.ExprVar(ann(ty), new C.Qualified(nothing, name));
const qualVar = (ty, mod, name) => new C.ExprVar(ann(ty), q(mod, name));
const app = (ty, f, x) => new C.ExprApp(ann(ty), f, x);
const litStr = (s) => new C.ExprLit(ann(strTy), new C.LitString(s));
const litInt = (n) => new C.ExprLit(ann(intTy), new C.LitInt(n));
const litBool = (b) => new C.ExprLit(ann(boolTy), new C.LitBoolean(b));

function countNodes(expr, pred) {
  let n = 0;
  const seen = new globalThis.Set();
  const stack = [expr];
  while (stack.length > 0) {
    const cur = stack.pop();
    if (!cur || typeof cur !== "object" || seen.has(cur)) continue;
    seen.add(cur);
    if (pred(cur)) n++;
    for (const v of Object.values(cur)) {
      if (v && typeof v === "object") stack.push(v);
    }
  }
  return n;
}

test("makeLet preserves triviality through SemTyped and SemTypeApp across types", () => {
  const idX = just(new C.Ident("x"));
  const body = (v) => new S.NeutApp(new S.NeutVar(q("Fixture", "use")), [v, v]);
  const samples = [
    new S.SemTyped(intTy, new S.NeutLit(new C.LitInt(42))),
    new S.SemTyped(numTy, new S.NeutLit(new C.LitNumber(-0.0))),
    new S.SemTyped(numTy, new S.NeutLit(new C.LitNumber(Number.NaN))),
    new S.SemTyped(strTy, new S.NeutLit(new C.LitString("ok"))),
    new S.SemTyped(boolTy, new S.NeutLit(new C.LitBoolean(true))),
    new S.SemTyped(recTy, new S.NeutLocal(idX, 0)),
    new S.SemTypeApp(adtTy, new S.SemTyped(adtTy, new S.NeutVar(q("Fixture", "tag")))),
  ];
  for (const sem of samples) {
    const res = S.makeLet(idX)(sem)(body);
    assert.ok(!(res instanceof S.SemLet), "typed trivial binding must not create a SemLet");
  }
});

test("evalApp beta-reduces SemLet -> SemLam in one pass without leaking closures in >2000-node functions", () => {
  const fn2Bool = new C.Func([boolTy], new C.Func([boolTy], boolTy));
  const fn2Str = new C.Func([strTy], new C.Func([strTy], boolTy));
  const eqStr = (a, b) =>
    app(boolTy, app(new C.Func([strTy], boolTy), qualVar(fn2Str, "Data.Eq", "eqStringImpl"), a), b);
  const conj = (a, b) =>
    app(boolTy, app(new C.Func([boolTy], boolTy), qualVar(fn2Bool, "Data.HeytingAlgebra", "boolConj"), a), b);
  const disj = (a, b) =>
    app(boolTy, app(new C.Func([boolTy], boolTy), qualVar(fn2Bool, "Data.HeytingAlgebra", "boolDisj"), a), b);

  // Build (s == "a" || s == "b") && (s == "c" || s == "d") inside a >2000-node body.
  const sVar = localVar(strTy, "s");
  const check = conj(disj(eqStr(sVar, litStr("a")), eqStr(sVar, litStr("b"))), disj(eqStr(sVar, litStr("c")), eqStr(sVar, litStr("d"))));

  const tickTy = new C.Func([intTy], boolTy);
  const items = [check];
  for (let i = 0; i < 900; i++) {
    items.push(app(boolTy, qualVar(tickTy, "Foreign", "tick"), litInt(i)));
  }
  const bigFn = new C.ExprAbs(
    ann(new C.Func([strTy], new C.Array(boolTy))),
    "s",
    new C.ExprLit(ann(new C.Array(boolTy)), new C.LitArray(items)),
  );

  const mod = {
    name: "DirectHeadProbe",
    path: "DirectHeadProbe.purs",
    span: C.emptySpan,
    imports: [],
    exports: ["big"],
    reExports: [],
    dataDecls: [],
    classDecls: [],
    foreign: M.empty,
    comments: [],
    decls: [new C.NonRec(new C.Binding(ann(new C.Func([strTy], new C.Array(boolTy))), "big", bigFn))],
  };

  const outputs = [];
  const options = {
    directives: M.empty,
    analyzeCustom: () => () => nothing,
    foreignSemantics: SemForeign.coreForeignSemantics,
    traceIdents: Set.empty,
    rewriteLimit: 10000,
    onPrepareModule: () => (m) => () => m,
    onSkipModule: () => () => () => nothing,
    onCodegenModule: () => () => (backend) => () => () => { outputs.push(backend); },
  };
  const list = List.fromFoldable(F.foldableArray)([mod]);
  const reuse = () => () => () => () => {};
  B.buildModulesWithObservationAndProfile(E.monadEffectEffect)(S.Release.value)(nothing)(reuse)(options)(list)();

  assert.equal(outputs.length, 1);
  const bigBinding = outputs[0].bindings.flatMap((g) => g.bindings).find((b) => b.value0 === "big");
  assert.ok(bigBinding, "missing big binding");
  let body = bigBinding.value1;
  while (body instanceof Syn.Typed) body = body.value1;
  assert.ok(body instanceof Syn.Abs, "expected outer Abs");
  // Inside the body (the array literal), there must be ZERO inner Abs closures from && / || / ==.
  const innerAbs = countNodes(body.value1, (n) => n instanceof Syn.Abs);
  assert.equal(innerAbs, 0, `expected 0 inner Abs closures from && / || / == in >2000-node function, found ${innerAbs}`);
  const boolOps = countNodes(body.value1, (n) => n instanceof Syn.PrimOp);
  assert.ok(boolOps >= 7, `expected direct PrimOp nodes for && / || / ==, found ${boolOps}`);
});
