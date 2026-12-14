// node --test test/capture-propagation.mjs [compiled-output-directory]
import assert from "node:assert/strict";
import { resolve } from "node:path";
import { test } from "node:test";
import { fileURLToPath, pathToFileURL } from "node:url";

const output = process.argv[2] ? resolve(process.argv[2]) : fileURLToPath(new URL("../output/", import.meta.url));
const [A, B, C, S, Syn, M, Set, List, F, Maybe, T, E] = await Promise.all([
  "PureScript.Backend.Optimizer.Analysis",
  "PureScript.Backend.Optimizer.Builder",
  "PureScript.Backend.Optimizer.CoreFn",
  "PureScript.Backend.Optimizer.Semantics",
  "PureScript.Backend.Optimizer.Syntax",
  "Data.Map",
  "Data.Set",
  "Data.List",
  "Data.Foldable",
  "Data.Maybe",
  "Data.Tuple",
  "Effect.Class",
].map(name => import(pathToFileURL(resolve(output, name, "index.js")))));

const nothing = Maybe.Nothing.value;
const just = value => new Maybe.Just(value);
const q = (owner, ident) => new C.Qualified(just(owner), ident);
const ann = type => ({ span: C.emptySpan, type: just(type), meta: nothing, sourceUsage: nothing });
const app = (type, fn, arg) => new C.ExprApp(ann(type), fn, arg);
const v = (type, owner, ident) => new C.ExprVar(ann(type), new C.Qualified(owner ? just(owner) : nothing, ident));
const letBind = (type, ident, rhs, body) =>
  new C.ExprLet(ann(type), [new C.NonRec(new C.Binding(ann(type), ident, rhs))], body);

function optimizeModule(decls, foreign = []) {
  const mod = new C.Module({
    name: "Test.CapturePropagation",
    path: "src/Test/CapturePropagation.purs",
    imports: [],
    exports: decls.map(d => d.value0.value1),
    reExports: M.empty,
    decls,
    foreign,
    foreignTypes: M.empty,
    comments: [],
    dataDecls: [],
    classDecls: [],
  });
  let out = null;
  B.buildModules(E.monadEffectEffect)({
    analyzeCustom: () => () => nothing,
    directives: M.empty,
    foreignSemantics: M.empty,
    traceIdents: Set.empty,
    rewriteLimit: 1000,
    onPrepareModule: () => m => () => m,
    onSkipModule: () => () => () => nothing,
    onCodegenModule: () => () => backendMod => () => () => { out = backendMod; },
  })(new List.Cons(mod, List.Nil.value))();
  const byName = new Map();
  for (const grp of out.bindings) {
    for (const tup of grp.bindings) {
      byName.set(tup.value0, tup.value1);
    }
  }
  return byName;
}

function countVarCalls(expr, targetIdent, insideAbs = false) {
  let counts = { outside: 0, insideAbs: 0 };
  function walk(node, inAbs) {
    if (!node || typeof node !== "object") return;
    if (node instanceof Syn.Var && node.value0?.value1 === targetIdent) {
      if (inAbs) counts.insideAbs++;
      else counts.outside++;
      return;
    }
    const nextInAbs = inAbs || node instanceof Syn.Abs || node instanceof Syn.UncurriedAbs || node instanceof Syn.UncurriedEffectAbs;
    if (Array.isArray(node)) {
      for (const x of node) walk(x, inAbs);
      return;
    }
    for (const [k, val] of Object.entries(node)) {
      if (k.startsWith("value") && val && typeof val === "object") {
        walk(val, nextInAbs);
      }
    }
  }
  walk(expr, insideAbs);
  return counts;
}

test("Analysis.capture is monotonic and never downgrades CaptureClosure to CaptureBranch", () => {
  const a0 = A.analyze(S.hasAnalysisBackendExpr)(S.hasSyntaxBackendExpr)(() => () => nothing)(new Syn.Local(just("x"), 0));
  const aClosure = A.capture(A.CaptureClosure.value)(a0);
  const aBranchAfterClosure = A.capture(A.CaptureBranch.value)(aClosure);
  const u = M.lookup(Syn.ordLevel)(0)(aBranchAfterClosure.usages);
  assert.ok(u instanceof Maybe.Just);
  assert.equal(u.value0.captured, A.CaptureClosure.value);
});

const payloadTypes = [
  { name: "Int", ty: C.Int.value },
  { name: "Number", ty: C.Number.value },
  { name: "String", ty: C.String.value },
  { name: "Boolean", ty: C.Boolean.value },
  { name: "Record", ty: new C.Record(new C.Row([new T.Tuple("v", C.Int.value)], nothing)) },
  { name: "ADT", ty: new C.ADT("Data.Maybe.Maybe", ["Data", "Maybe", "Maybe"], [C.Int.value]) },
];

test("rewriteInline propagates CaptureClosure through let-alias chains across multiple types", () => {
  const decls = [];
  const foreign = [];
  for (const { name, ty } of payloadTypes) {
    const mk = `mk${name}`;
    const use = `use${name}`;
    foreign.push(mk, use);
    const fnTy = new C.Func([C.Int.value], ty);
    const mkCall = app(ty, v(new C.Func([C.Int.value], ty), "Test.CapturePropagation", mk), new C.ExprLit(ann(C.Int.value), new C.LitInt(1)));
    const useCall = app(
      ty,
      app(new C.Func([C.Int.value], ty), v(new C.Func([ty, C.Int.value], ty), "Test.CapturePropagation", use), v(ty, null, "alias")),
      v(C.Int.value, null, "arg"),
    );
    const body = letBind(
      fnTy,
      "computed",
      mkCall,
      letBind(
        fnTy,
        "alias",
        v(ty, null, "computed"),
        new C.ExprAbs(ann(fnTy), "arg", useCall),
      ),
    );
    decls.push(new C.NonRec(new C.Binding(ann(fnTy), `hoisted${name}`, body)));
  }

  const result = optimizeModule(decls, foreign);
  for (const { name } of payloadTypes) {
    const expr = result.get(`hoisted${name}`);
    assert.ok(expr, `missing hoisted${name}`);
    const counts = countVarCalls(expr, `mk${name}`);
    assert.equal(counts.outside, 1, `hoisted${name}: mk${name} must remain hoisted outside lambda`);
    assert.equal(counts.insideAbs, 0, `hoisted${name}: mk${name} must not sink inside lambda`);
  }
});

test("Branch wrapping a closure preserves CaptureClosure and does not sink outer deref/expensive bindings", () => {
  const recTy = new C.Record(new C.Row([new T.Tuple("field", C.Int.value)], nothing));
  const fnTy = new C.Func([C.Int.value], C.Int.value);
  const outerTy = new C.Func([C.Boolean.value, recTy], fnTy);
  const derefField = new C.ExprAccessor(ann(C.Int.value), v(recTy, null, "rec"), "field");
  const closureBody = app(
    C.Int.value,
    app(new C.Func([C.Int.value], C.Int.value), v(new C.Func([C.Int.value, C.Int.value], C.Int.value), "Test.CapturePropagation", "useVal"), v(C.Int.value, null, "x")),
    v(C.Int.value, null, "arg"),
  );
  const fallbackClosure = new C.ExprAbs(ann(fnTy), "arg", v(C.Int.value, null, "arg"));
  const branchExpr = new C.ExprCase(
    ann(fnTy),
    [v(C.Boolean.value, null, "cond")],
    [
      new C.CaseAlternative([new C.BinderLit(ann(C.Boolean.value), new C.LitBoolean(true))], new C.Unconditional(new C.ExprAbs(ann(fnTy), "arg", closureBody))),
      new C.CaseAlternative([new C.BinderNull(ann(C.Boolean.value))], new C.Unconditional(fallbackClosure)),
    ],
  );
  const decl = new C.NonRec(new C.Binding(
    ann(outerTy),
    "branchClosure",
    new C.ExprAbs(ann(outerTy), "cond", new C.ExprAbs(ann(new C.Func([recTy], fnTy)), "rec", letBind(fnTy, "x", derefField, branchExpr))),
  ));

  const result = optimizeModule([decl], ["useVal"]);
  const expr = result.get("branchClosure");
  assert.ok(expr);
  let inner = expr;
  while (inner instanceof Syn.Typed) inner = inner.value1;
  assert.ok(inner instanceof Syn.Abs);
  let body = inner.value1;
  while (body instanceof Syn.Typed) body = body.value1;
  if (body instanceof Syn.Abs) body = body.value1;
  // Count Accessor nodes outside vs inside inner closure (Abs `arg`).
  let accOutside = 0, accInsideAbs = 0;
  function walkAcc(node, inAbs) {
    if (!node || typeof node !== "object") return;
    if (node instanceof Syn.Accessor) {
      if (inAbs) accInsideAbs++;
      else accOutside++;
    }
    const nextInAbs = inAbs || node instanceof Syn.Abs || node instanceof Syn.UncurriedAbs;
    if (Array.isArray(node)) { for (const x of node) walkAcc(x, inAbs); return; }
    for (const [k, val] of Object.entries(node)) {
      if (k.startsWith("value") && val && typeof val === "object") walkAcc(val, nextInAbs);
    }
  }
  walkAcc(body, false);
  assert.equal(accOutside, 1, "record field deref must remain hoisted outside inner closure");
  assert.equal(accInsideAbs, 0, "record field deref must not sink inside inner closure");
});

test("Branch application distribution does not duplicate outer Let argument into both arms", () => {
  const fnTy = new C.Func([C.Int.value], C.Int.value);
  const outerTy = new C.Func([C.Boolean.value], C.Int.value);
  const mkCall = app(C.Int.value, v(new C.Func([C.Int.value], C.Int.value), "Test.CapturePropagation", "mkArg"), new C.ExprLit(ann(C.Int.value), new C.LitInt(9)));
  const branchFn = new C.ExprCase(
    ann(fnTy),
    [v(C.Boolean.value, null, "cond")],
    [
      new C.CaseAlternative([new C.BinderLit(ann(C.Boolean.value), new C.LitBoolean(true))], new C.Unconditional(v(fnTy, "Test.CapturePropagation", "f1"))),
      new C.CaseAlternative([new C.BinderNull(ann(C.Boolean.value))], new C.Unconditional(v(fnTy, "Test.CapturePropagation", "f2"))),
    ],
  );
  const body = letBind(C.Int.value, "x", mkCall, app(C.Int.value, branchFn, v(C.Int.value, null, "x")));
  const decl = new C.NonRec(new C.Binding(ann(outerTy), "branchDistArg", new C.ExprAbs(ann(outerTy), "cond", body)));

  const result = optimizeModule([decl], ["mkArg", "f1", "f2"]);
  const expr = result.get("branchDistArg");
  assert.ok(expr);
  let inner = expr;
  while (inner instanceof Syn.Typed) inner = inner.value1;
  assert.ok(inner instanceof Syn.Abs);
  const counts = countVarCalls(inner.value1, "mkArg");
  assert.equal(counts.outside + counts.insideAbs, 1, "mkArg must be evaluated once, not duplicated into both branch arms");
});

test("isCheapPartialApp inlines single-use unsaturated pure stdlib foreign partial apps while keeping expensive args hoisted", async () => {
  const Mono = await import(pathToFileURL(resolve(output, "PureScript.Backend.Optimizer.Monomorphize", "index.js")));
  const stepFnTy = new C.Func([C.Int.value, C.Int.value], C.Int.value);
  const foldlTy = new C.Func([stepFnTy, C.Int.value, new C.Array(C.Int.value)], C.Int.value);
  const partialTy = new C.Func([new C.Array(C.Int.value)], C.Int.value);
  const stepLam = new C.ExprAbs(
    ann(stepFnTy),
    "acc",
    new C.ExprAbs(ann(new C.Func([C.Int.value], C.Int.value)), "x", v(C.Int.value, null, "acc")),
  );
  const cheapPartial = app(
    partialTy,
    app(new C.Func([C.Int.value, new C.Array(C.Int.value)], C.Int.value), v(foldlTy, "Data.Foldable", "foldlArray"), stepLam),
    new C.ExprLit(ann(C.Int.value), new C.LitInt(0)),
  );
  const expensiveInit = app(
    C.Int.value,
    v(new C.Func([C.Int.value], C.Int.value), "Test.CapturePropagation", "mkSeed"),
    new C.ExprLit(ann(C.Int.value), new C.LitInt(1)),
  );
  const expensivePartial = app(
    partialTy,
    app(new C.Func([C.Int.value, new C.Array(C.Int.value)], C.Int.value), v(foldlTy, "Data.Foldable", "foldlArray"), stepLam),
    expensiveInit,
  );
  const useCheap = letBind(
    partialTy,
    "sumArr",
    cheapPartial,
    new C.ExprAbs(
      ann(partialTy),
      "xs",
      app(C.Int.value, v(partialTy, null, "sumArr"), v(new C.Array(C.Int.value), null, "xs")),
    ),
  );
  const useExpensive = letBind(
    partialTy,
    "sumArrExp",
    expensivePartial,
    new C.ExprAbs(
      ann(partialTy),
      "xs",
      app(C.Int.value, v(partialTy, null, "sumArrExp"), v(new C.Array(C.Int.value), null, "xs")),
    ),
  );
  const result = optimizeModule(
    [
      new C.NonRec(new C.Binding(ann(partialTy), "cheapFold", useCheap)),
      new C.NonRec(new C.Binding(ann(partialTy), "expensiveFold", useExpensive)),
    ],
    ["mkSeed"],
  );
  const cheapCounts = countVarCalls(result.get("cheapFold"), "foldlArray");
  assert.equal(cheapCounts.outside, 0, "cheap partial app should sink into single-use lambda");
  assert.equal(cheapCounts.insideAbs, 1, "cheap partial app should appear inside lambda");

  const expSeedCounts = countVarCalls(result.get("expensiveFold"), "mkSeed");
  assert.equal(expSeedCounts.outside, 1, "expensive argument to partial app must stay hoisted outside lambda");
  assert.equal(expSeedCounts.insideAbs, 0, "expensive argument must not sink inside lambda");

  // Also verify isPureConstructorOrNewtype distinguishes constructors/newtypes from user identity.
  const ctorBind = new C.Binding(ann(C.Int.value), "Just", new C.ExprConstructor(ann(C.Int.value), "Maybe", "Just", ["value0"]));
  const ntAnn = { span: C.emptySpan, type: just(C.Int.value), meta: just(C.IsNewtype.value), sourceUsage: nothing };
  const ntBind = new C.Binding(ntAnn, "Wrap", new C.ExprAbs(ntAnn, "x", v(C.Int.value, null, "x")));
  const tcAnn = { span: C.emptySpan, type: just(C.Int.value), meta: just(C.IsTypeClassConstructor.value), sourceUsage: nothing };
  const tcBind = new C.Binding(tcAnn, "Dict", new C.ExprAbs(tcAnn, "x", v(C.Int.value, null, "x")));
  const userIdBind = new C.Binding(ann(C.Int.value), "myId", new C.ExprAbs(ann(C.Int.value), "x", v(C.Int.value, null, "x")));
  assert.equal(Mono.isPureConstructorOrNewtype(ctorBind), true);
  assert.equal(Mono.isPureConstructorOrNewtype(ntBind), true);
  assert.equal(Mono.isPureConstructorOrNewtype(tcBind), true);
  assert.equal(Mono.isPureConstructorOrNewtype(userIdBind), false);
});
