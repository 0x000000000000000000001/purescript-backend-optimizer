// Preserve caller annotations when a callback crosses an inlined external.
// Run: node test/callback-types.mjs [compiled-output-directory]
import assert from "node:assert/strict";
import { resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const output = process.argv[2]
  ? resolve(process.argv[2])
  : fileURLToPath(new URL("../output/", import.meta.url));
const load = name => import(pathToFileURL(resolve(output, name, "index.js")));
const [C, Convert, Sem, Maybe, Map, Set, Syntax] = await Promise.all([
  "PureScript.Backend.Optimizer.CoreFn", "PureScript.Backend.Optimizer.Convert",
  "PureScript.Backend.Optimizer.Semantics", "Data.Maybe", "Data.Map", "Data.Set",
  "PureScript.Backend.Optimizer.Syntax",
].map(load));

const nothing = Maybe.Nothing.value;
const just = value => new Maybe.Just(value);
const int = C.Int.value;
const func = (args, ret) => new C.Func(args, ret);
const ann = type => ({ span: C.emptySpan, type: type ? just(type) : nothing,
  meta: nothing, sourceUsage: nothing });
const ref = (name, type, owner = "CallbackProvider") => new C.ExprVar(ann(type),
  new C.Qualified(owner ? just(owner) : nothing, name));
const lambda = (name, type, body) => new C.ExprAbs(ann(type), name, body);
const app = (type, fn, argument) => new C.ExprApp(ann(type), fn, argument);
const binding = (name, type, expr) => new C.NonRec(new C.Binding(ann(type), name, expr));
const moduleOf = (name, decls, exports) => ({
  name, path: `${name}.purs`, span: C.emptySpan, imports: [], exports,
  reExports: [], dataDecls: [], classDecls: [], foreign: Map.empty, comments: [], decls,
});

const variable = new C.TypeVar("a");
const callbackType = func([variable], int);
const providerType = new C.ForAll(["a"], func([callbackType], int));
const name = new C.Qualified(just("CallbackProvider"), "forward");
const options = {
  instantiateNeutral: Sem.instantiateNeutralType, analyzeCustom: () => () => nothing,
  currentModule: "CallbackProvider", currentLevel: 0, toLevel: Map.empty,
  implementations: Map.empty, moduleImplementations: Map.empty, optimizationSteps: [],
  directives: Map.singleton(new Sem.EvalExtern(name))(
    Map.singleton(Sem.InlineRef.value)(new Sem.InlineArity(1))),
  dataTypes: Map.empty, foreignSemantics: Map.empty, rewriteLimit: 100, traceIdents: Set.empty,
};
// Callee annotations are optional: substituting its local reference must not
// depend on that reference repeating the type already supplied by the caller.
const forward = lambda("callback", providerType,
  app(int, ref("consume", func([callbackType], int)), ref("callback", undefined, null)));
const provider = Convert.toBackendModule(moduleOf("CallbackProvider",
  [binding("forward", providerType, forward)], ["forward"]))(options).value1;

const strip = expr => expr instanceof Syntax.Typed ? strip(expr.value1) : expr;
let checks = 0;
for (const type of [int, C.String.value]) {
  for (const annotated of [true, false]) {
    const signature = func([type], int);
    const callback = lambda("input", annotated ? signature : undefined,
      new C.ExprLit(ann(int), new C.LitInt(7)));
    const instantiated = new C.ExprTypeApp(ann(func([signature], int)), ref("forward", providerType), type);
    const caller = moduleOf("CallbackCaller", [binding("result", int, app(int, instantiated, callback))], ["result"]);
    const compiled = Convert.toBackendModule(caller)({ ...options, currentModule: "CallbackCaller",
      implementations: provider.implementations }).value1;
    const result = strip(compiled.bindings.flatMap(group => group.bindings)
      .find(pair => pair.value0 === "result").value1);
    assert.ok(result instanceof Syntax.App, "forward reduces to the opaque consumer call");
    assert.equal(strip(result.value0).value0.value1, "consume");
    assert.equal(result.value1.length, 1);
    const argument = result.value1[0];
    if (annotated) {
      assert.ok(argument instanceof Syntax.Typed, "the caller's callback annotation survives inlining");
      assert.deepStrictEqual(argument.value0, signature, "the original concrete callback type is retained");
    } else {
      assert.ok(!(argument instanceof Syntax.Typed), "an absent callback annotation is not invented");
    }
    assert.ok(strip(argument) instanceof Syntax.Abs, "the callback body remains a lambda");
    checks++;
  }
}

// Record and array literals also carry caller annotations across inlined externals
// (e.g. foldl seeds `{ q, vis }` or `[]`) so backends keep concrete unboxed types,
// while scalar literals remain unwrapped for constant folding.
const recType = new C.Record(new C.Row([
  new (await load("Data.Tuple")).Tuple("a", int),
  new (await load("Data.Tuple")).Tuple("b", C.String.value),
], nothing));
const arrType = new C.Array(int);
const litCases = [
  { label: "record", type: recType, make: t => new C.ExprLit(ann(t), new C.LitRecord([
      new C.Prop("a", new C.ExprLit(ann(int), new C.LitInt(1))),
      new C.Prop("b", new C.ExprLit(ann(C.String.value), new C.LitString("ok"))),
    ])), expectTyped: true },
  { label: "array", type: arrType, make: t => new C.ExprLit(ann(t), new C.LitArray([
      new C.ExprLit(ann(int), new C.LitInt(1)),
    ])), expectTyped: true },
  { label: "scalar-int", type: int, make: t => new C.ExprLit(ann(t), new C.LitInt(42)), expectTyped: false },
];
const polyIdType = new C.ForAll(["a"], func([variable], int));
const forwardVal = lambda("x", polyIdType,
  app(int, ref("consumeVal", func([variable], int)), ref("x", undefined, null)));
const valProvider = Convert.toBackendModule(moduleOf("ValProvider",
  [binding("forwardVal", polyIdType, forwardVal)], ["forwardVal"]))({
    ...options,
    currentModule: "ValProvider",
    directives: Map.singleton(new Sem.EvalExtern(new C.Qualified(just("ValProvider"), "forwardVal")))(
      Map.singleton(Sem.InlineRef.value)(new Sem.InlineArity(1))),
  }).value1;

for (const { label, type, make, expectTyped } of litCases) {
  for (const annotated of [true, false]) {
    const litExpr = make(annotated ? type : undefined);
    const inst = new C.ExprTypeApp(ann(func([type], int)), ref("forwardVal", polyIdType, "ValProvider"), type);
    const caller = moduleOf("ValCaller", [binding("result", int, app(int, inst, litExpr))], ["result"]);
    const compiled = Convert.toBackendModule(caller)({
      ...options,
      currentModule: "ValCaller",
      implementations: valProvider.implementations,
      directives: valProvider.directives,
    }).value1;
    const result = strip(compiled.bindings.flatMap(group => group.bindings)
      .find(pair => pair.value0 === "result").value1);
    assert.ok(result instanceof Syntax.App, `${label}: forwardVal reduces to consumeVal`);
    const argument = result.value1[0];
    if (annotated && expectTyped) {
      assert.ok(argument instanceof Syntax.Typed, `${label}: annotated literal survives inlining`);
      assert.deepStrictEqual(argument.value0, type, `${label}: concrete literal type is retained`);
    } else {
      assert.ok(!(argument instanceof Syntax.Typed), `${label}: unannotated or scalar literal is not wrapped`);
    }
    checks++;
  }
}

console.log(`Callback type regression tests: ${checks} passed (${output})`);
