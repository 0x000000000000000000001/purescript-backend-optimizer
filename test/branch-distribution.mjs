// Branch distribution must never duplicate non-trivial branch expressions when
// substituting a let-bound Branch into a body that accesses multiple fields.
// Run: node test/branch-distribution.mjs [compiled-output-directory]
import assert from "node:assert/strict";
import { resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const output = process.argv[2]
  ? resolve(process.argv[2])
  : fileURLToPath(new URL("../output/", import.meta.url));
const load = (name) => import(pathToFileURL(resolve(output, name, "index.js")));
const [C, Convert, Sem, Maybe, Map, Set, Syntax, Foldable] = await Promise.all([
  "PureScript.Backend.Optimizer.CoreFn",
  "PureScript.Backend.Optimizer.Convert",
  "PureScript.Backend.Optimizer.Semantics",
  "Data.Maybe", "Data.Map", "Data.Set",
  "PureScript.Backend.Optimizer.Syntax",
  "Data.Foldable",
].map(load));

const nothing = Maybe.Nothing.value;
const just = (value) => new Maybe.Just(value);
const ann = (type = nothing) => ({
  span: C.emptySpan, type, meta: nothing, sourceUsage: nothing,
});
const local = (name) => new C.ExprVar(ann(), new C.Qualified(nothing, name));
const helperRef = () => new C.ExprVar(ann(), new C.Qualified(just("Fixture"), "recurse"));
const trivialRecord = (type = nothing) => new C.ExprLit(ann(type), new C.LitRecord([
  new C.Prop("count", new C.ExprLit(ann(), new C.LitInt(0))),
  new C.Prop("valid", new C.ExprLit(ann(), new C.LitBoolean(true))),
]));

const makeBranchLet = (typed) => {
  const recTy = typed
    ? just(new C.Record(new C.Row([
        { value0: "count", value1: C.Int.value },
        { value0: "valid", value1: C.Boolean.value },
      ], nothing)))
    : nothing;
  const branch = new C.ExprCase(ann(recTy), [local("cond")], [
    new C.CaseAlternative([new C.BinderLit(ann(), new C.LitBoolean(true))], new C.Unconditional(trivialRecord(recTy))),
    new C.CaseAlternative([new C.BinderNull(ann())], new C.Unconditional(new C.ExprApp(ann(recTy), helperRef(), local("x")))),
  ]);
  const body = new C.ExprLit(ann(recTy), new C.LitRecord([
    new C.Prop("count", new C.ExprAccessor(ann(), local("r"), "count")),
    new C.Prop("valid", new C.ExprAccessor(ann(), local("r"), "valid")),
  ]));
  return new C.ExprAbs(ann(), "cond", new C.ExprAbs(ann(), "x",
    new C.ExprLet(ann(recTy), [new C.NonRec(new C.Binding(ann(recTy), "r", branch))], body)));
};

const options = {
  instantiateNeutral: Sem.instantiateNeutralType, analyzeCustom: () => () => nothing,
  currentModule: "Fixture", currentLevel: 0, toLevel: Map.empty, implementations: Map.empty,
  moduleImplementations: Map.empty, optimizationSteps: [], directives: Map.empty, dataTypes: Map.empty,
  foreignSemantics: Map.empty, rewriteLimit: 100, traceIdents: Set.empty,
};

const convert = (expr) => {
  const mod = {
    name: "Fixture", path: "Fixture.purs", span: C.emptySpan, imports: [],
    exports: ["result"], reExports: [], dataDecls: [], classDecls: [],
    foreign: Map.empty, comments: [],
    decls: [new C.NonRec(new C.Binding(ann(), "result", expr))],
  };
  const result = Convert.toBackendModule(mod)(options);
  const found = result.value1.bindings.flatMap((group) => group.bindings)
    .find((pair) => pair.value0 === "result");
  assert.ok(found, "Expected the result binding");
  return found.value1;
};

const countHelperCalls = (expr) => {
  let count = 0;
  const visit = (node) => {
    if (!node) return;
    if (node instanceof Syntax.Var && node.value0.value1 === "recurse") count++;
    Foldable.foldl(Syntax.foldableBackendSyntax)(_ => child => { visit(child); return undefined; })(undefined)(node);
  };
  visit(expr);
  return count;
};

const hasLet = (expr) => {
  let found = false;
  const visit = (node) => {
    if (!node || found) return;
    if (node instanceof Syntax.Let) { found = true; return; }
    Foldable.foldl(Syntax.foldableBackendSyntax)(_ => child => { visit(child); return undefined; })(undefined)(node);
  };
  visit(expr);
  return found;
};

let passed = 0;
let failed = 0;
const test = (name, run) => {
  try {
    run();
    passed++;
    console.log(`PASS ${name}`);
  } catch (error) {
    failed++;
    console.error(`FAIL ${name}\n${error.stack}`);
  }
};

test("untyped branch distribution binds non-trivial fallback once and folds trivial branch", () => {
  const result = convert(makeBranchLet(false));
  assert.equal(countHelperCalls(result), 1, "recurse call must not be duplicated across record accesses");
  // Unwrap Abs to reach Branch and check the trivial branch has no Let
  let inner = result;
  while (inner instanceof Syntax.Typed || inner instanceof Syntax.Abs) inner = inner.value1;
  assert.ok(inner instanceof Syntax.Branch, `Expected Branch, got ${inner.constructor.name}`);
  assert.equal(hasLet(inner.value0[0].value1), false, "trivial record branch should fold without a Let");
});

test("typed branch distribution binds non-trivial fallback once and folds trivial branch", () => {
  const result = convert(makeBranchLet(true));
  assert.equal(countHelperCalls(result), 1, "recurse call must not be duplicated across record accesses");
  let inner = result;
  while (inner instanceof Syntax.Typed || inner instanceof Syntax.Abs) inner = inner.value1;
  assert.ok(inner instanceof Syntax.Branch, `Expected Branch, got ${inner.constructor.name}`);
  assert.equal(hasLet(inner.value0[0].value1), false, "typed trivial record branch should fold without a Let");
});

console.log(`Branch distribution regression tests: ${passed} passed, ${failed} failed (${output})`);
if (failed) process.exitCode = 1;
