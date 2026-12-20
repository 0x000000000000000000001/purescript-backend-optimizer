// node test/freeze-pending-rewrite-deps.mjs [compiled-output-directory]
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { test } from "node:test";
import { fileURLToPath, pathToFileURL } from "node:url";

const output = process.argv[2] ? resolve(process.argv[2]) : fileURLToPath(new URL("../output/", import.meta.url));
const [B, C, S, Syn, M, Set, List, F, Maybe, T, E, U, A] = await Promise.all([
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
  "Data.Unfoldable",
  "PureScript.Backend.Optimizer.Analysis",
].map(name => import(pathToFileURL(resolve(output, name, "index.js")))));

const nothing = Maybe.Nothing.value;
const just = value => new Maybe.Just(value);
const q = (owner, ident) => new C.Qualified(just(owner), ident);
const int = C.Int.value;
const fn = new C.Func([int], int);
const ann = type => ({ span: C.emptySpan, type: just(type), meta: nothing, sourceUsage: nothing });

function collectVars(expr, out = new globalThis.Set()) {
  if (!expr || typeof expr !== "object") return out;
  if (expr instanceof Syn.Var && expr.value0?.value0 instanceof Maybe.Just) {
    out.add(`${expr.value0.value0.value0}.${expr.value0.value1}`);
  }
  if (expr instanceof Syn.CtorSaturated && expr.value0?.value0 instanceof Maybe.Just) {
    out.add(`${expr.value0.value0.value0}.${expr.value0.value1}`);
  }
  for (const child of Object.values(expr)) {
    collectVars(child, out);
  }
  return out;
}

function depKeys(analysis) {
  return new globalThis.Set(
    Set.toUnfoldable(U.unfoldableArray)(analysis.deps)
      .filter(qi => qi.value0 instanceof Maybe.Just)
      .map(qi => `${qi.value0.value0}.${qi.value1}`),
  );
}

function makeFixture() {
  const lookup = () => () => nothing;
  const ctx = {
    currentModule: "Probe",
    currentLevel: 0,
    lookupExtern: lookup,
    effect: false,
    analyze: context => (context.effect ? A.analyzeEffectBlock : A.analyze)
      (S.hasAnalysisBackendExpr)(S.hasSyntaxBackendExpr)(lookup),
  };
  const env = {
    currentModule: "Probe",
    locals: M.empty,
    localsSize: 0,
    directives: M.empty,
    lookupDirective: S.lookupDirective,
    instantiateNeutral: S.instantiateNeutralType,
    evalExternRef: lookup,
    evalExternSpine: () => () => () => nothing,
  };
  const build = S.build(ctx);
  const integer = n => build(new Syn.Lit(new C.LitInt(n)));
  const local = (name, level) => build(new Syn.Local(just(name), level));
  const call = (func, arg) => build(new Syn.App(func, [arg]));
  return { ctx, env, build, integer, local, call };
}

test("freeze preserves deps of unfired RewriteInline dead Let bindings", () => {
  const { build, integer, call } = makeFixture();
  const rhs = call(build(new Syn.Var(q("Probe", "helper"))), build(new Syn.Var(q("Foreign", "seed"))));
  // Level 0 is unused in body, so build produces an ExprRewrite (RewriteInline)
  // whose pre-freeze analysis omits rhs's deps.
  const deadLet = build(new Syn.Let(just("unused"), 0, rhs, integer(1)));
  assert.ok(deadLet instanceof S.ExprRewrite, "expected pending RewriteInline");

  const frozen = S.freeze(deadLet);
  const vars = collectVars(frozen.value1);
  const deps = depKeys(frozen.value0);
  for (const v of vars) {
    assert.ok(deps.has(v), `frozen analysis.deps missing materialized var ${v}`);
  }
  assert.ok(deps.has("Probe.helper"));
  assert.ok(deps.has("Foreign.seed"));
});

test("freeze preserves constructor dep of unfired RewriteUnpackOp UnpackData", () => {
  const { build, local } = makeFixture();
  const ctorQual = q("Data.Box", "Box");
  const ctorVal = build(new Syn.CtorSaturated(
    ctorQual,
    C.ProductType.value,
    "Box",
    "Box",
    [new T.Tuple("value0", build(new Syn.Var(q("Foreign", "payload"))))],
  ));
  const fieldRead = build(new Syn.Accessor(
    local("box", 0),
    new Syn.GetCtorField(ctorQual, C.ProductType.value, "Box", "Box", "value0", 0),
  ));
  const unpacked = build(new Syn.Let(just("box"), 0, ctorVal, fieldRead));
  assert.ok(unpacked instanceof S.ExprRewrite, "expected pending RewriteUnpackOp");

  const frozen = S.freeze(unpacked);
  const vars = collectVars(frozen.value1);
  const deps = depKeys(frozen.value0);
  for (const v of vars) {
    assert.ok(deps.has(v), `frozen analysis.deps missing materialized ctor/var ${v}`);
  }
  assert.ok(deps.has("Data.Box.Box"));
  assert.ok(deps.has("Foreign.payload"));
});

test("optimizeChunk (> 2000 nodes) retains unexported local bindings referenced by unfired RewriteInline", () => {
  const localVar = name => new C.ExprVar(ann(int), new C.Qualified(nothing, name));
  const qualVar = (owner, name, type = fn) => new C.ExprVar(ann(type), q(owner, name));
  const lit = n => new C.ExprLit(ann(int), new C.LitInt(n));
  const app1 = (f, x) => new C.ExprApp(ann(int), f, x);

  // Build an unexported local helper and a >2000-node exported main containing
  // a dead-after-1-pass Let referencing the local helper (identical shape to
  // large Dev-mode test mains hitting optimizeChunk).
  const helper = app1(qualVar("Foreign", "mkHelper"), lit(7));
  const discard = new C.ExprAbs(ann(new C.Func([int], fn)), "a",
    new C.ExprAbs(ann(fn), "b", lit(1)));
  const deadLetBody = app1(app1(discard, localVar("y")), localVar("y"));
  const deadLet = new C.ExprLet(
    ann(int),
    [new C.NonRec(new C.Binding(ann(int), "y", app1(qualVar("Foreign", "tick"), qualVar("Big", "helper", int))))],
    deadLetBody,
  );

  // Pad main past the 4000-node optimizeChunk rewrite-stop threshold with opaque
  // array elements so depth stays small while total analysis size exceeds 4000.
  const elems = [deadLet];
  for (let i = 0; i < 1400; i++) {
    elems.push(app1(qualVar("Foreign", "tick"), lit(i)));
  }
  const bigExpr = new C.ExprLit(ann(C.Array.value), new C.LitArray(elems));

  const mod = {
    name: "Big",
    path: "Big.purs",
    span: C.emptySpan,
    imports: [],
    exports: ["main"],
    reExports: [],
    dataDecls: [],
    classDecls: [],
    foreign: M.empty,
    comments: [],
    decls: [
      new C.NonRec(new C.Binding(C.exprAnn(helper), "helper", helper)),
      new C.NonRec(new C.Binding(C.exprAnn(bigExpr), "main", bigExpr)),
    ],
  };

  for (const profile of [S.Dev.value, S.Release.value]) {
    const cwd = process.cwd();
    const dir = mkdtempSync(join(tmpdir(), "pbo-freeze-deps-"));
    process.chdir(dir);
    try {
      const outputs = [];
      const options = {
        directives: M.empty,
        analyzeCustom: () => () => nothing,
        foreignSemantics: M.empty,
        traceIdents: Set.empty,
        rewriteLimit: 10000,
        onPrepareModule: () => m => () => m,
        onSkipModule: () => () => () => nothing,
        onCodegenModule: () => () => backend => () => () => { outputs.push(backend); },
      };
      const list = List.fromFoldable(F.foldableArray)([mod]);
      const reuse = () => () => () => () => {};
      B.buildModulesWithObservationAndProfile(E.monadEffectEffect)(profile)(nothing)(reuse)(options)(list)();

      assert.equal(outputs.length, 1);
      const backendMod = outputs[0];
      const defined = new globalThis.Set(
        backendMod.bindings.flatMap(g => g.bindings.map(b => `Big.${b.value0}`)),
      );
      const referenced = new globalThis.Set();
      for (const g of backendMod.bindings) {
        for (const b of g.bindings) {
          collectVars(b.value1, referenced);
        }
      }
      assert.ok(referenced.has("Big.helper"), `${profile.constructor.name}: test should exercise unfired RewriteInline referencing Big.helper`);
      for (const ref of referenced) {
        if (ref.startsWith("Big.")) {
          assert.ok(defined.has(ref), `${profile.constructor.name}: missing local binding ${ref}`);
        }
      }
    } finally {
      process.chdir(cwd);
      rmSync(dir, { recursive: true, force: true });
    }
  }
});
