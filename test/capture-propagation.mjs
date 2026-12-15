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

function optimizeModule(decls, foreign = [], foreignSemantics = M.empty) {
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
    foreignSemantics,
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

test("evalApp does not float leading SemLet out of SemRef arguments across types", () => {
  const decls = [];
  const foreign = [];
  for (const { name, ty } of payloadTypes) {
    const mk = `mkInner${name}`;
    const wrap = `wrapInner${name}`;
    const runner = `runScoped${name}`;
    foreign.push(mk, wrap, runner);
    const argExpr = letBind(
      ty,
      "scoped",
      app(ty, v(new C.Func([C.Int.value], ty), "Test.CapturePropagation", mk), new C.ExprLit(ann(C.Int.value), new C.LitInt(1))),
      app(ty, v(new C.Func([ty], ty), "Test.CapturePropagation", wrap), v(ty, null, "scoped")),
    );
    const body = app(ty, v(new C.Func([ty], ty), "Test.CapturePropagation", runner), argExpr);
    decls.push(new C.NonRec(new C.Binding(ann(ty), `keepScoped${name}`, body)));
  }
  const result = optimizeModule(decls, foreign);
  for (const { name } of payloadTypes) {
    let expr = result.get(`keepScoped${name}`);
    assert.ok(expr, `missing keepScoped${name}`);
    while (expr instanceof Syn.Typed) expr = expr.value1;
    assert.ok(
      expr instanceof Syn.App,
      `keepScoped${name}: outer call to runScoped${name} must remain outermost (leading SemLet must not float above SemRef)`,
    );
    let head = expr.value0;
    while (head instanceof Syn.Typed) head = head.value1;
    assert.ok(head instanceof Syn.Var && head.value0?.value1 === `runScoped${name}`);
  }
});

test("multi-app spine heuristics defer local-rec gating to shouldInlineExternApp", () => {
  const intToInt = new C.Func([C.Int.value], C.Int.value);
  const twoInt = new C.Func([C.Int.value, C.Int.value], C.Int.value);
  // Small self-contained (Map.isEmpty usages, not externs, size < 64) 2-arg helper with a local LetRec.
  const loopBody = new C.ExprAbs(
    ann(intToInt),
    "i",
    app(C.Int.value, v(intToInt, null, "go"), v(C.Int.value, null, "i")),
  );
  const smallRecBody = new C.ExprAbs(
    ann(twoInt),
    "a",
    new C.ExprAbs(
      ann(intToInt),
      "b",
      new C.ExprLet(
        ann(C.Int.value),
        [new C.Rec([new C.Binding(ann(intToInt), "go", loopBody)])],
        app(C.Int.value, v(intToInt, null, "go"), v(C.Int.value, null, "b")),
      ),
    ),
  );
  // Larger non-tiny (externs = true, size >= 16) helper with a local LetRec taking a record dict:
  // shouldInlineExternApp's larger-budget dict rule must still reject it via hasLocalRecFast.
  const recTy = new C.Record(new C.Row([new T.Tuple("f", intToInt)], nothing));
  const bigFnTy = new C.Func([recTy, C.Int.value], C.Int.value);
  const extCall = (x) => app(C.Int.value, v(intToInt, "Test.CapturePropagation", "extWork"), x);
  const bigLoopBody = new C.ExprAbs(
    ann(intToInt),
    "i",
    extCall(extCall(extCall(extCall(extCall(app(C.Int.value, new C.ExprAccessor(ann(intToInt), v(recTy, null, "d"), "f"), app(C.Int.value, v(intToInt, null, "go"), v(C.Int.value, null, "i")))))))),
  );
  const bigRecBody = new C.ExprAbs(
    ann(bigFnTy),
    "d",
    new C.ExprAbs(
      ann(intToInt),
      "x",
      new C.ExprLet(
        ann(C.Int.value),
        [new C.Rec([new C.Binding(ann(intToInt), "go", bigLoopBody)])],
        app(C.Int.value, v(intToInt, null, "go"), v(C.Int.value, null, "x")),
      ),
    ),
  );
  const dictLit = new C.ExprLit(
    ann(recTy),
    new C.LitRecord([new C.Prop("f", new C.ExprAbs(ann(intToInt), "z", v(C.Int.value, null, "z")))]),
  );
  const result = optimizeModule(
    [
      new C.NonRec(new C.Binding(ann(twoInt), "smallRecHelper", smallRecBody)),
      new C.NonRec(new C.Binding(ann(bigFnTy), "bigRecHelper", bigRecBody)),
      new C.NonRec(
        new C.Binding(
          ann(C.Int.value),
          "callSmall",
          app(
            C.Int.value,
            app(intToInt, v(twoInt, "Test.CapturePropagation", "smallRecHelper"), new C.ExprLit(ann(C.Int.value), new C.LitInt(1))),
            new C.ExprLit(ann(C.Int.value), new C.LitInt(2)),
          ),
        ),
      ),
      new C.NonRec(
        new C.Binding(
          ann(C.Int.value),
          "callBig",
          app(
            C.Int.value,
            app(intToInt, v(bigFnTy, "Test.CapturePropagation", "bigRecHelper"), dictLit),
            new C.ExprLit(ann(C.Int.value), new C.LitInt(3)),
          ),
        ),
      ),
    ],
    ["extWork"],
  );
  const smallCounts = countVarCalls(result.get("callSmall"), "smallRecHelper");
  assert.equal(smallCounts.outside + smallCounts.insideAbs, 0, "small self-contained local-rec helper should inline across curried multi-app spine");
  const bigCounts = countVarCalls(result.get("callBig"), "bigRecHelper");
  assert.equal(bigCounts.outside + bigCounts.insideAbs, 1, "larger external local-rec dict helper must not inline");
});

test("shouldInlineLet preserves shared effect/FFI callback identity while keeping pure and call-only inlining", async () => {
  const SemForeign = await import(pathToFileURL(resolve(output, "PureScript.Backend.Optimizer.Semantics.Foreign", "index.js")));
  const countNodes = (node, pred) => {
    if (!node || typeof node !== "object") return 0;
    let total = pred(node) ? 1 : 0;
    for (const value of Object.values(node)) {
      if (Array.isArray(value)) {
        for (const item of value) total += countNodes(item, pred);
      } else if (value && typeof value === "object") {
        total += countNodes(value, pred);
      }
    }
    return total;
  };

  const decls = [];
  const foreign = [];
  for (const { name, ty } of payloadTypes) {
    const fnTy = new C.Func([ty], ty);
    const effFnTy = new C.ADT("Effect.Uncurried.EffectFn1", [], [ty, ty]);
    const effTy = new C.ADT("Effect.Effect", [], [ty]);
    const useVal = `useVal${name}`;
    const regEffFn = `regEffFn${name}`;
    const unregEffFn = `unregEffFn${name}`;
    const regEff = `regEff${name}`;
    const unregEff = `unregEff${name}`;
    const regPure = `regPure${name}`;
    const unregPure = `unregPure${name}`;
    const pair = `pair${name}`;
    foreign.push(useVal, regEffFn, unregEffFn, regEff, unregEff, regPure, unregPure, pair);

    // 1. Multi-use EffectFn1 callback (UncurriedEffectAbs, total = 2, call = 0):
    //    must NOT duplicate closure so registration/unregistration keep identical pointer identity.
    const effCbLam = app(
      effFnTy,
      v(new C.Func([new C.Func([ty], effTy)], effFnTy), "Effect.Uncurried", "mkEffectFn1"),
      new C.ExprAbs(
        ann(new C.Func([ty], effTy)),
        "x",
        app(
          effTy,
          app(new C.Func([ty], effTy), v(new C.Func([ty, ty], effTy), "Test.CapturePropagation", useVal), v(ty, null, "env")),
          v(ty, null, "x"),
        ),
      ),
    );
    const sharedEffFnBody = new C.ExprAbs(
      ann(new C.Func([ty], ty)),
      "env",
      letBind(
        ty,
        "cb",
        effCbLam,
        app(
          ty,
          app(
            new C.Func([ty], ty),
            v(new C.Func([ty, ty], ty), "Test.CapturePropagation", pair),
            app(ty, v(new C.Func([effFnTy], ty), "Test.CapturePropagation", regEffFn), v(effFnTy, null, "cb")),
          ),
          app(ty, v(new C.Func([effFnTy], ty), "Test.CapturePropagation", unregEffFn), v(effFnTy, null, "cb")),
        ),
      ),
    );

    // 2. Multi-use EffectDefer thunk (`do let x = ...; ...`, total = 2, call = 0):
    //    must NOT duplicate thunk across on/off.
    const deferThunk = app(
      effTy,
      app(
        new C.Func([new C.Func([ty], effTy)], effTy),
        v(new C.Func([effTy, new C.Func([ty], effTy)], effTy), "Effect", "bindE"),
        app(
          effTy,
          v(new C.Func([ty], effTy), "Effect", "pureE"),
          app(ty, app(fnTy, v(new C.Func([ty, ty], ty), "Test.CapturePropagation", useVal), v(ty, null, "env")), v(ty, null, "env")),
        ),
      ),
      new C.ExprAbs(
        ann(new C.Func([ty], effTy)),
        "x",
        app(effTy, app(new C.Func([ty], effTy), v(new C.Func([ty, ty], effTy), "Test.CapturePropagation", useVal), v(ty, null, "env")), v(ty, null, "x")),
      ),
    );
    const sharedEffDeferBody = new C.ExprAbs(
      ann(new C.Func([ty], ty)),
      "env",
      letBind(
        ty,
        "thunk",
        deferThunk,
        app(
          ty,
          app(
            new C.Func([ty], ty),
            v(new C.Func([ty, ty], ty), "Test.CapturePropagation", pair),
            app(ty, v(new C.Func([effTy], ty), "Test.CapturePropagation", regEff), v(effTy, null, "thunk")),
          ),
          app(ty, v(new C.Func([effTy], ty), "Test.CapturePropagation", unregEff), v(effTy, null, "thunk")),
        ),
      ),
    );

    // 3. Multi-use call-only EffectFn1 (total = 2, call = 2, size < 16): MUST still inline & beta-reduce.
    const calledEffFnBody = new C.ExprAbs(
      ann(new C.Func([ty], effTy)),
      "env",
      letBind(
        effTy,
        "step",
        effCbLam,
        app(
          effTy,
          app(
            new C.Func([new C.Func([ty], effTy)], effTy),
            v(new C.Func([effTy, new C.Func([ty], effTy)], effTy), "Effect", "bindE"),
            app(effTy, app(new C.Func([ty], effTy), v(new C.Func([effFnTy, ty], effTy), "Effect.Uncurried", "runEffectFn1"), v(effFnTy, null, "step")), v(ty, null, "env")),
          ),
          new C.ExprAbs(
            ann(new C.Func([ty], effTy)),
            "r1",
            app(effTy, app(new C.Func([ty], effTy), v(new C.Func([effFnTy, ty], effTy), "Effect.Uncurried", "runEffectFn1"), v(effFnTy, null, "step")), v(ty, null, "r1")),
          ),
        ),
      ),
    );

    // 4. Multi-use pure Abs (total = 2, call = 0, size < 16): pure functions keep HOF fusion inlining.
    const pureLam = new C.ExprAbs(
      ann(fnTy),
      "x",
      app(
        ty,
        app(fnTy, v(new C.Func([ty, ty], ty), "Test.CapturePropagation", useVal), v(ty, null, "env")),
        v(ty, null, "x"),
      ),
    );
    const pureHofBody = new C.ExprAbs(
      ann(new C.Func([ty], ty)),
      "env",
      letBind(
        ty,
        "f",
        pureLam,
        app(
          ty,
          app(
            new C.Func([ty], ty),
            v(new C.Func([ty, ty], ty), "Test.CapturePropagation", pair),
            app(ty, v(new C.Func([fnTy], ty), "Test.CapturePropagation", regPure), v(fnTy, null, "f")),
          ),
          app(ty, v(new C.Func([fnTy], ty), "Test.CapturePropagation", unregPure), v(fnTy, null, "f")),
        ),
      ),
    );

    decls.push(new C.NonRec(new C.Binding(ann(new C.Func([ty], ty)), `sharedEffFn${name}`, sharedEffFnBody)));
    decls.push(new C.NonRec(new C.Binding(ann(new C.Func([ty], ty)), `sharedEffDefer${name}`, sharedEffDeferBody)));
    decls.push(new C.NonRec(new C.Binding(ann(new C.Func([ty], effTy)), `calledEffFn${name}`, calledEffFnBody)));
    decls.push(new C.NonRec(new C.Binding(ann(new C.Func([ty], ty)), `pureHof${name}`, pureHofBody)));
  }

  const result = optimizeModule(decls, foreign, SemForeign.coreForeignSemantics);
  for (const { name } of payloadTypes) {
    let sharedEffFn = result.get(`sharedEffFn${name}`);
    assert.ok(sharedEffFn, `missing sharedEffFn${name}`);
    while (sharedEffFn instanceof Syn.Typed) sharedEffFn = sharedEffFn.value1;
    assert.ok(sharedEffFn instanceof Syn.Abs);
    assert.equal(
      countNodes(sharedEffFn.value1, (n) => n instanceof Syn.UncurriedEffectAbs),
      1,
      `sharedEffFn${name}: multi-use EffectFn callback must stay shared in a Let (preserving pointer identity)`,
    );

    let sharedEffDefer = result.get(`sharedEffDefer${name}`);
    assert.ok(sharedEffDefer, `missing sharedEffDefer${name}`);
    while (sharedEffDefer instanceof Syn.Typed) sharedEffDefer = sharedEffDefer.value1;
    assert.ok(sharedEffDefer instanceof Syn.Abs);
    assert.equal(
      countNodes(sharedEffDefer.value1, (n) => n instanceof Syn.EffectDefer),
      1,
      `sharedEffDefer${name}: multi-use EffectDefer thunk must stay shared in a Let (preserving pointer identity)`,
    );

    let calledEffFn = result.get(`calledEffFn${name}`);
    assert.ok(calledEffFn, `missing calledEffFn${name}`);
    while (calledEffFn instanceof Syn.Typed) calledEffFn = calledEffFn.value1;
    assert.ok(calledEffFn instanceof Syn.Abs);
    assert.equal(
      countNodes(calledEffFn.value1, (n) => n instanceof Syn.UncurriedEffectAbs),
      0,
      `calledEffFn${name}: call-only EffectFn (call == total) must still inline and beta-reduce`,
    );

    let pureHof = result.get(`pureHof${name}`);
    assert.ok(pureHof, `missing pureHof${name}`);
    while (pureHof instanceof Syn.Typed) pureHof = pureHof.value1;
    assert.ok(pureHof instanceof Syn.Abs);
    assert.equal(
      countNodes(pureHof.value1, (n) => n instanceof Syn.Abs),
      2,
      `pureHof${name}: small pure Abs still inlines into HOF call sites`,
    );
  }
});
