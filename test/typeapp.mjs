// After building PBO, run: node test/typeapp.mjs [compiled-output-directory]
// The optional directory permits testing the exact PBO build used by a backend.
import assert from "node:assert/strict";
import { resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const output = process.argv[2]
  ? resolve(process.argv[2])
  : fileURLToPath(new URL("../output/", import.meta.url));
const load = (name) => import(pathToFileURL(resolve(output, name, "index.js")));
const [C, S, Sem, Sub, Maybe, Tuple, Map, Ord, Foldable, Analysis, Set, Memo] = await Promise.all([
  "PureScript.Backend.Optimizer.CoreFn",
  "PureScript.Backend.Optimizer.Syntax",
  "PureScript.Backend.Optimizer.Semantics",
  "PureScript.Backend.Optimizer.TypeSubstitution",
  "Data.Maybe", "Data.Tuple", "Data.Map", "Data.Ord", "Data.Foldable",
  "PureScript.Backend.Optimizer.Analysis",
  "Data.Set",
  "PureScript.Backend.Optimizer.BoundedMemo",
].map(load));

const pair = (left, right) => new Tuple.Tuple(left, right);
const variable = (name) => new C.TypeVar(name);
const func = (args, result) => new C.Func(args, result);
const forall = (vars, body) => new C.ForAll(vars, body);
const typed = (type, expr) => new S.Typed(type, expr);
const local = (name, level) => new S.Local(new Maybe.Just(name), level);
const lambda = (names, body) => new S.Abs(names.map((name, level) =>
  pair(new Maybe.Just(name), level)), body);
const a = variable("a");
const b = variable("b");
const int = C.Int.value;
const string = C.String.value;
const nothing = Maybe.Nothing.value;
const substitution = (entries) => Map.fromFoldable(Ord.ordString)(Foldable.foldableArray)(
  entries.map(([name, type]) => pair(name, type)));
const substitute = (entries, type) => Sub.substitute(substitution(entries))(type);
const cachedInstantiate = Memo.createBoundedMemo(512)((type, expr) => Sem.instantiateNeutralType(type)(expr))();
const instantiate = (type, expr) => {
  const result = cachedInstantiate(type)(expr);
  assert.deepStrictEqual(result, Sem.instantiateNeutralType(type)(expr));
  assert.strictEqual(cachedInstantiate(type)(expr), result, "cached instantiation must reuse its result");
  assert.ok(result instanceof Maybe.Just, "An explicit quantifier must be instantiated");
  return result.value0;
};
const freeze = (value) => {
  if (value && typeof value === "object" && !Object.isFrozen(value)) {
    for (const child of Object.values(value)) freeze(child);
    Object.freeze(value);
  }
  return value;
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

test("independent instantiations leave the shared generic AST unchanged", () => {
  const generic = freeze(typed(forall(["a"], func([a], a)),
    lambda(["value"], typed(a, local("value", 0)))));
  for (const type of [int, string, b, int]) {
    assert.deepStrictEqual(instantiate(type, generic),
      typed(func([type], type), lambda(["value"], typed(type, local("value", 0)))));
  }
  assert.deepStrictEqual(generic, typed(forall(["a"], func([a], a)),
    lambda(["value"], typed(a, local("value", 0)))));
});

test("an inner ForAll shadows the instantiated variable in all its annotations", () => {
  const innerType = forall(["a"], func([a], a));
  const inner = typed(innerType, new S.Abs([pair(new Maybe.Just("innerValue"), 2)],
    typed(a, local("innerValue", 2))));
  const generic = typed(forall(["a"], func([a], a)), lambda(["outerValue"],
    new S.Let(new Maybe.Just("inner"), 1, inner, typed(a, local("outerValue", 0)))));
  assert.deepStrictEqual(instantiate(int, generic), typed(func([int], int),
    lambda(["outerValue"], new S.Let(new Maybe.Just("inner"), 1,
      inner, typed(int, local("outerValue", 0))))));
});

test("successive @b @String arguments cannot capture the caller's free b", () => {
  const generic = typed(forall(["a", "b"], func([a, b], a)),
    lambda(["left", "right"], typed(a, local("left", 0))));
  const first = instantiate(b, generic);
  assert.ok(first.value0 instanceof C.ForAll);
  const [fresh] = first.value0.value0;
  assert.notEqual(fresh, "b", "The remaining binder must be alpha-renamed");
  assert.deepStrictEqual(first, typed(forall([fresh], func([b, variable(fresh)], b)),
    lambda(["left", "right"], typed(b, local("left", 0)))));
  assert.deepStrictEqual(instantiate(string, first), typed(func([b, string], b),
    lambda(["left", "right"], typed(b, local("left", 0)))));
});

test("alpha-renaming also updates annotations bound by the remaining quantifier", () => {
  const generic = typed(forall(["a", "b"], func([a, b], b)),
    lambda(["left", "right"], typed(b, local("right", 1))));
  const first = instantiate(b, generic);
  const [fresh] = first.value0.value0;
  assert.deepStrictEqual(first.value1.value1, typed(variable(fresh), local("right", 1)));
  assert.deepStrictEqual(instantiate(string, first), typed(func([b, string], string),
    lambda(["left", "right"], typed(string, local("right", 1)))));
});

test("fresh binders avoid names occurring only in nested expression annotations", () => {
  const reserved = variable("b_typeapp0");
  const generic = typed(forall(["a", "b"], func([a, b], a)),
    lambda(["left", "right"], new S.Let(new Maybe.Just("unused"), 2,
      typed(reserved, S.PrimUndefined.value), typed(a, local("left", 0)))));
  const first = instantiate(b, generic);
  const [fresh] = first.value0.value0;
  assert.notEqual(fresh, "b");
  assert.notEqual(fresh, "b_typeapp0");
  assert.deepStrictEqual(first.value1.value1.value2,
    typed(reserved, S.PrimUndefined.value));
});

test("nested TypeApp arguments specialize while the reference's own ForAll stays generic", () => {
  const reference = typed(forall(["a"], func([a], a)),
    new S.Var(new C.Qualified(new Maybe.Just("Fixture"), "identity")));
  const generic = typed(forall(["a"], func([a], a)),
    new S.TypeApp(reference, a));
  assert.deepStrictEqual(instantiate(int, generic), typed(func([int], int),
    new S.TypeApp(reference, int)));
});

test("substitution is simultaneous rather than recursively replacing inserted variables", () => {
  assert.deepStrictEqual(substitute([["a", b], ["b", int]], func([a, b], a)),
    func([b, int], b));
});

test("substitution preserves an inner quantifier that shadows its key", () => {
  const type = forall(["a"], func([a], a));
  assert.deepStrictEqual(substitute([["a", int]], type), type);
});

test("an empty substitution shares the original type tree", () => {
  const type = freeze(forall(["a"], new C.Record(new C.Row([
    pair("items", new C.Array(func([a], new C.Array(a)))),
  ], nothing))));
  assert.strictEqual(Sub.substitute(Map.empty)(type), type);
});

test("unrelated substitution keys share an open type tree without copying it", () => {
  const type = freeze(new C.Record(new C.Row([
    pair("zeta", new C.Array(func([b, string], b))),
    pair("alpha", new C.ADT("Data.Maybe.Maybe", ["Data", "Maybe", "Maybe"], [b])),
  ], new Maybe.Just(variable("tail")))));
  assert.strictEqual(substitute([["a", int]], type), type);
});

test("an irrelevant key still preserves capture-avoidance renaming under ForAll", () => {
  const type = freeze(forall(["b"], int));
  assert.deepStrictEqual(substitute([["a", b]], type), forall(["b_typeapp0"], int));
});

test("a shadowed substitution shares untouched expression descendants", () => {
  let body = typed(a, local("value", 0));
  for (let index = 0; index < 128; index++) {
    body = typed(forall([`unused${index}`], int), body);
  }
  freeze(body);
  const inner = freeze(typed(forall(["a"], int), body));
  const generic = freeze(typed(forall(["a"], int), inner));
  const result = instantiate(int, generic);
  assert.deepStrictEqual(result, typed(int, inner));
  assert.strictEqual(result.value1.value1, body,
    "once the substitution is masked, descendants need no traversal or copies");
});

test("capture-free quantifiers do not collect expression names", () => {
  let visits = 0;
  const avoid = () => { visits++; return Set.empty; };
  const body = freeze(func([a, b], a));
  for (const [entries, vars, expectedEntries] of [
    [[], ["b"], []],
    [[["a", int]], ["b"], [["a", int]]],
    [[["a", b]], ["a"], []],
  ]) {
    const result = Sub.underForAllAvoidLazy(avoid)(substitution(entries))(vars)(body);
    assert.deepStrictEqual(result, { vars, body, substitution: substitution(expectedEntries) });
    assert.strictEqual(result.body, body);
  }
  assert.equal(visits, 0);
});

test("capture avoidance collects expression names once and preserves fresh-name selection", () => {
  let visits = 0;
  const reserved = Set.singleton("b_typeapp0");
  const avoid = () => { visits++; return reserved; };
  const subst = substitution([["a", b]]);
  const body = freeze(func([a, b], a));
  const result = Sub.underForAllAvoidLazy(avoid)(subst)(["b"])(body);
  assert.equal(visits, 1);
  assert.deepStrictEqual(result, {
    vars: ["b_typeapp1"], body,
    substitution: substitution([["a", b], ["b", variable("b_typeapp1")]]),
  });
  assert.deepStrictEqual(result, Sub.underForAllAvoid(reserved)(subst)(["b"])(body));
});

test("capture avoidance preserves free variables and renames bound occurrences", () => {
  const result = substitute([["a", b]], forall(["b"], func([a, b], a)));
  assert.ok(result instanceof C.ForAll);
  const [fresh] = result.value0;
  assert.notEqual(fresh, "b");
  assert.deepStrictEqual(result, forall([fresh], func([b, variable(fresh)], b)));
});

test("records retain field order, open row tails, arrays, and ADT arguments", () => {
  const type = new C.Record(new C.Row([
    pair("zeta", a),
    pair("alpha", new C.Array(a)),
    pair("middle", new C.ADT("Data.Maybe.Maybe", ["Data", "Maybe", "Maybe"], [a])),
  ], new Maybe.Just(variable("row"))));
  assert.deepStrictEqual(substitute([["a", int], ["row", variable("remaining")]], type),
    new C.Record(new C.Row([
      pair("zeta", int),
      pair("alpha", new C.Array(int)),
      pair("middle", new C.ADT("Data.Maybe.Maybe", ["Data", "Maybe", "Maybe"], [int])),
    ], new Maybe.Just(variable("remaining")))));
});

test("constraints and higher-kinded type applications substitute structurally", () => {
  const constructor = new C.ADT("Data.Maybe.Maybe", ["Data", "Maybe", "Maybe"], []);
  const type = new C.ConstrainedType([
    pair(["Fixture", "Class"], [a, new C.TypeApp(variable("f"), [a])]),
  ], func([new C.TypeApp(variable("f"), [a])], new C.Array(a)));
  // Applying an ADT head to type arguments normalizes into a saturated ADT node.
  assert.deepStrictEqual(substitute([["a", string], ["f", constructor]], type),
    new C.ConstrainedType([
      pair(["Fixture", "Class"], [string, new C.ADT("Data.Maybe.Maybe", ["Data", "Maybe", "Maybe"], [string])]),
    ], func([new C.ADT("Data.Maybe.Maybe", ["Data", "Maybe", "Maybe"], [string])], new C.Array(string))));
  // Substituting an unreduced higher-kinded variable preserves the TypeApp structurally.
  const g = variable("g");
  assert.deepStrictEqual(substitute([["a", string], ["f", g]], type),
    new C.ConstrainedType([
      pair(["Fixture", "Class"], [string, new C.TypeApp(g, [string])]),
    ], func([new C.TypeApp(g, [string])], new C.Array(string))));
});

test("closed row tails and opaque primitive types are preserved", () => {
  for (const type of [C.Any.value, C.Unit.value, C.Boolean.value, C.Number.value,
    C.Char.value, new C.TypeLevelString("label"), new C.Row([], nothing)]) {
    assert.deepStrictEqual(substitute([["a", int]], type), type);
  }
});

test("expressions without an explicit quantifier cannot guess an instantiation", () => {
  for (const expr of [local("value", 0), typed(a, local("value", 0)),
    typed(func([a], a), local("function", 0)),
    typed(forall([], func([a], a)), local("function", 0))]) {
    assert.ok(Sem.instantiateNeutralType(int)(expr) instanceof Maybe.Nothing);
  }
});

const extern = (body, directive = Sem.InlineAlways.value) => {
  const name = new C.Qualified(new Maybe.Just("Fixture"), "external");
  const env = {
    instantiateNeutral: cachedInstantiate,
    lookupDirective: Sem.lookupDirective,
    currentModule: "Fixture", locals: Map.empty, localsSize: 0, inlineWeight: 0, typeSubst: Map.empty,
    evalExternRef: () => () => nothing,
    evalExternSpine: () => () => () => nothing,
    directives: Map.singleton(new Sem.EvalExtern(name))(
      Map.singleton(Sem.InlineRef.value)(directive)),
  };
  // The explicit directive bypasses size-based heuristics.
  const implementation = pair({ size: 0 }, new Sem.ExternExpr([], body));
  return { name, env, evaluate: (spine) => Sem.evalExternFromImpl(env)(name)(implementation)(spine) };
};

test("a cached instantiation does not bypass a later InlineNever directive", () => {
  // Use a non-identity polymorphic body so the identity fast-path does not bypass instantiateNeutral.
  const body = freeze(typed(forall(["a"], func([a], new C.Array(a))),
    lambda(["value"], new S.Lit(new C.LitArray([typed(a, local("value", 0))])))));
  const { env, name, evaluate } = extern(body);
  let calls = 0;
  env.instantiateNeutral = Memo.createBoundedMemo(2)((type, expr) => {
    calls++; return Sem.instantiateNeutralType(type)(expr);
  })();
  const argument = new Sem.NeutLit(new C.LitInt(1));
  const spine = [new Sem.ExternTypeApp(int), new Sem.ExternApp([argument])];
  evaluate(spine);
  evaluate(spine);
  assert.equal(calls, 1);
  env.directives = Map.singleton(new Sem.EvalExtern(name))(Map.singleton(Sem.InlineRef.value)(Sem.InlineNever.value));
  assert.deepStrictEqual(evaluate(spine), new Maybe.Just(new Sem.NeutApp(new Sem.SemTypeApp(int, new Sem.NeutStop(name)), [argument])));
  assert.equal(calls, 1, "InlineNever must be checked before invoking the instantiator");
  // Identity fast-path also respects InlineNever.
  const idBody = freeze(typed(forall(["a"], func([a], a)), lambda(["value"], typed(a, local("value", 0)))));
  const idExt = extern(idBody, Sem.InlineNever.value);
  assert.deepStrictEqual(idExt.evaluate(spine),
    new Maybe.Just(new Sem.NeutApp(new Sem.SemTypeApp(int, new Sem.NeutStop(idExt.name)), [argument])));
});

test("a same-named replacement implementation cannot reuse the previous body", () => {
  const one = freeze(typed(forall(["a"], int), new S.Lit(new C.LitInt(1))));
  const two = freeze(typed(forall(["a"], int), new S.Lit(new C.LitInt(2))));
  const { env, name } = extern(one);
  const spine = [new Sem.ExternTypeApp(string)];
  for (const body of [one, two, one, two]) {
    const impl = pair({}, new Sem.ExternExpr([], body));
    const actual = Sem.evalExternFromImpl(env)(name)(impl)(spine);
    const expected = Sem.evalExternFromImpl({ ...env, instantiateNeutral: Sem.instantiateNeutralType })(name)(impl)(spine);
    assert.deepStrictEqual(actual, expected);
  }
});

test("an unconsumable external TypeApp cannot be erased by the runtime spine fallback", () => {
  // Non-identity body whose free type variable `a` is not bound by an outer ForAll.
  const body = typed(func([a], new C.Array(a)),
    lambda(["value"], new S.Lit(new C.LitArray([typed(a, local("value", 0))]))));
  const { evaluate } = extern(body);
  const argument = new Sem.NeutLit(new C.LitInt(1));
  assert.ok(evaluate([new Sem.ExternTypeApp(int), new Sem.ExternApp([argument])])
    instanceof Maybe.Nothing);
});

test("a TypeApp after a value argument cannot instantiate the initial function scope", () => {
  const body = typed(func([int], forall(["a"], func([a], a))),
    lambda(["first"], typed(forall(["a"], func([a], a)),
      new S.Abs([pair(new Maybe.Just("second"), 1)], typed(a, local("second", 1))))));
  const { evaluate } = extern(body);
  assert.ok(evaluate([
    new Sem.ExternApp([new Sem.NeutLit(new C.LitInt(1))]),
    new Sem.ExternTypeApp(string),
  ]) instanceof Maybe.Nothing);
});

test("unapplied and partially applied external quantifiers keep the lexical body pending", () => {
  const body = typed(forall(["a", "b"], func([a, b], a)),
    lambda(["left", "right"], typed(a, local("left", 0))));
  const { evaluate } = extern(body);
  assert.ok(evaluate([]) instanceof Maybe.Nothing);
  assert.ok(evaluate([new Sem.ExternTypeApp(int)]) instanceof Maybe.Nothing);
});

test("InlineNever retains type arguments when it returns an opaque external reference", () => {
  const body = typed(forall(["a"], func([a], a)),
    lambda(["value"], typed(a, local("value", 0))));
  const { name, evaluate } = extern(body, Sem.InlineNever.value);
  const argument = new Sem.NeutLit(new C.LitInt(1));
  for (const withValue of [false, true]) {
    const spine = [new Sem.ExternTypeApp(int)];
    if (withValue) spine.push(new Sem.ExternApp([argument]));
    const result = evaluate(spine);
    // Nothing delegates to SemRef, which retains the entire original spine.
    if (result instanceof Maybe.Nothing) continue;
    assert.ok(result instanceof Maybe.Just);
    const reference = new Sem.SemTypeApp(int, new Sem.NeutStop(name));
    assert.deepStrictEqual(result.value0,
      withValue ? new Sem.NeutApp(reference, [argument]) : reference);
  }
});

test("curried and uncurried fallback calls preserve residual type applications", () => {
  const { name, env } = extern(local("unused", 0));
  const head = new Sem.SemTypeApp(int, new Sem.NeutVar(name));
  const args = [new Sem.NeutLit(new C.LitInt(1))];
  for (const [evaluate, Application] of [
    [Sem.evalApp, Sem.NeutApp],
    [Sem.evalUncurriedApp, Sem.NeutUncurriedApp],
    [Sem.evalUncurriedEffectApp, Sem.NeutUncurriedEffectApp],
  ]) {
    assert.deepStrictEqual(evaluate(env)(head)(args), new Application(head, args));
  }
});

test("a partially applied constructor keeps its typed head and remaining function type", () => {
  const { env } = extern(local("unused", 0));
  const tupleType = new C.ADT("Data.Tuple.Tuple", ["Data", "Tuple", "Tuple"], [string, int]);
  const constructor = new Sem.NeutCtorDef(
    new C.Qualified(new Maybe.Just("Data.Tuple"), "Tuple"),
    C.ProductType.value, "Tuple", "Tuple", ["value0", "value1"]);
  const head = new Sem.SemTyped(func([string, int], tupleType), constructor);
  const args = [new Sem.NeutLit(new C.LitString("a"))];

  assert.deepStrictEqual(Sem.evalApp(env)(head)(args),
    new Sem.SemTyped(func([int], tupleType), new Sem.NeutApp(head, args)));
});

for (const fixture of [
  {
    module: "Data.Tuple", name: "Tuple", constructorType: C.ProductType.value,
    argumentTypes: [string, int],
    resultType: new C.ADT("Data.Tuple.Tuple", ["Data", "Tuple", "Tuple"], [string, int]),
    arguments: [new Sem.NeutLit(new C.LitString("a")), new Sem.NeutLit(new C.LitInt(1))],
  },
  {
    module: "Data.List.Types", name: "Cons", constructorType: C.SumType.value,
    argumentTypes: [string, new C.ADT("Data.List.Types.List", ["Data", "List", "Types", "List"], [string])],
    resultType: new C.ADT("Data.List.Types.List", ["Data", "List", "Types", "List"], [string]),
    arguments: [new Sem.NeutLit(new C.LitString("a")),
      new Sem.NeutVar(new C.Qualified(new Maybe.Just("Fixture"), "tail"))],
  },
]) {
  test(`staged ${fixture.name} applications saturate and retain the result type`, () => {
    const { env } = extern(local("unused", 0));
    const name = new C.Qualified(new Maybe.Just(fixture.module), fixture.name);
    const typeName = fixture.name === "Cons" ? "List" : fixture.name;
    const fields = ["value0", "value1"];
    const head = new Sem.SemTyped(func(fixture.argumentTypes, fixture.resultType),
      new Sem.NeutCtorDef(name, fixture.constructorType, typeName, fixture.name, fields));
    const apply = (fn, args) => Sem.evalApp(env)(fn)(args);
    const partial = apply(head, fixture.arguments.slice(0, 1));
    const staged = apply(partial, fixture.arguments.slice(1));
    const expected = new Sem.SemTyped(fixture.resultType,
      new Sem.NeutData(name, fixture.constructorType, typeName, fixture.name,
        fields.map((field, index) => pair(field, fixture.arguments[index]))));
    assert.deepStrictEqual(staged, expected);
    assert.deepStrictEqual(apply(head, fixture.arguments), expected);
  });
}

test("joining staged runtime applications preserves a residual TypeApp head", () => {
  const { name, env } = extern(local("unused", 0));
  const head = new Sem.SemTypeApp(int, new Sem.NeutVar(name));
  const args = [new Sem.NeutLit(new C.LitInt(1)), new Sem.NeutLit(new C.LitInt(2))];
  const partial = Sem.evalApp(env)(head)(args.slice(0, 1));
  assert.deepStrictEqual(Sem.evalApp(env)(partial)(args.slice(1)), new Sem.NeutApp(head, args));
});

test("imported constructors retain their module through quotation and later saturation", () => {
  const module = "Fixture.Consumer";
  const imported = new C.Qualified(new Maybe.Just("Fixture.Tree"), "Leaf");
  const current = new C.Qualified(new Maybe.Just(module), "main");
  const constructor = new Sem.NeutCtorDef(imported, C.SumType.value,
    "Tree", "Leaf", ["value0", "value1"]);
  const lookup = () => () => nothing;
  const ctx = {
    currentModule: module, currentLevel: 0, lookupExtern: lookup, effect: false,
    analyze: () => Analysis.analyze(Sem.hasAnalysisBackendExpr)(Sem.hasSyntaxBackendExpr)(lookup),
  };
  const env = {
    instantiateNeutral: cachedInstantiate,
    lookupDirective: Sem.lookupDirective,
    currentModule: module, locals: Map.empty, localsSize: 0, inlineWeight: 0, typeSubst: Map.empty, directives: Map.empty,
    evalExternRef: () => () => nothing,
    evalExternSpine: () => name => spine => name === imported && spine.length === 0
      ? new Maybe.Just(constructor) : nothing,
  };
  const build = Sem.build(ctx);
  const optimize = expr => Sem.optimize(false)(ctx)(env)(current)(20)(expr).value1;
  const quoted = optimize(build(new S.Var(imported)));
  assert.deepStrictEqual(quoted.value1, new S.Var(imported));

  const saturated = optimize(build(new S.App(quoted, [
    build(new S.Lit(new C.LitString("label"))), build(new S.Lit(new C.LitInt(42))),
  ])));
  assert.ok(saturated.value1 instanceof S.CtorSaturated);
  assert.deepStrictEqual(saturated.value1.value0, imported);

  const localDefinition = new S.CtorDef(C.SumType.value, "Tree", "Leaf", ["value0", "value1"]);
  assert.deepStrictEqual(optimize(build(localDefinition)).value1, localDefinition);
});

test("inlined constructor definitions are evaluated in their defining module", () => {
  const { env, evaluate } = extern(new S.CtorDef(C.SumType.value,
    "Tree", "Leaf", ["value0", "value1"]));
  env.currentModule = "Fixture.Consumer";
  const args = [new Sem.NeutLit(new C.LitString("label")), new Sem.NeutLit(new C.LitInt(42))];
  const result = evaluate([new Sem.ExternApp(args)]);
  assert.ok(result instanceof Maybe.Just);
  assert.ok(result.value0 instanceof Sem.NeutData);
  assert.deepStrictEqual(result.value0.value0,
    new C.Qualified(new Maybe.Just("Fixture"), "Leaf"));
});

console.log(`TypeApp scope regression tests: ${passed} passed, ${failed} failed (${output})`);
if (failed) process.exitCode = 1;
