// Higher-kinded TypeLam beta-reduction, Prim.* normalization, and external
// dictionary / single-use lambda HOF inlining regression tests.
// Run: node test/typelam-and-hof-inlining.mjs [compiled-output-directory]
import assert from "node:assert/strict";
import { resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const output = process.argv[2]
  ? resolve(process.argv[2])
  : fileURLToPath(new URL("../output/", import.meta.url));
const load = (name) => import(pathToFileURL(resolve(output, name, "index.js")));
const [C, TypeSub, Convert, Sem, Maybe, Map, Set, Syntax, Ord, TupleMod] = await Promise.all([
  "PureScript.Backend.Optimizer.CoreFn",
  "PureScript.Backend.Optimizer.TypeSubstitution",
  "PureScript.Backend.Optimizer.Convert",
  "PureScript.Backend.Optimizer.Semantics",
  "Data.Maybe",
  "Data.Map",
  "Data.Set",
  "PureScript.Backend.Optimizer.Syntax",
  "Data.Ord",
  "Data.Tuple",
].map(load));

const nothing = Maybe.Nothing.value;
const just = (value) => new Maybe.Just(value);
const int = C.Int.value;
const str = C.String.value;
const num = C.Number.value;
const bool = C.Boolean.value;
const tvar = (n) => new C.TypeVar(n);
const tlam = (vs, body) => new C.TypeLam(vs, body);
const tapp = (fn, args) => new C.TypeApp(fn, args);
const func = (args, ret) => new C.Func(args, ret);
const adt = (name, path, args) => new C.ADT(name, path, args);
const subOf = (pairs) =>
  pairs.reduce((m, [k, v]) => Map.insert(Ord.ordString)(k)(v)(m), Map.empty);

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

test("TypeLam exact beta-reduction instantiates higher-kinded parameters", () => {
  // (p a b) with p := \x y -> Func [x] y  ==>  Func [Int] String
  const body = tapp(tvar("p"), [int, str]);
  const res = TypeSub.substitute(subOf([["p", tlam(["x", "y"], func([tvar("x")], tvar("y")))]]))(body);
  assert.deepStrictEqual(res, func([int], str));
});

test("TypeLam partial application leaves remaining lambda binders", () => {
  // (p Int) with p := \x y -> Tuple x y  ==>  \y -> Tuple Int y
  const tupleAdt = (a, b) => adt("Data.Tuple.Tuple", ["Data", "Tuple", "Tuple"], [a, b]);
  const body = tapp(tvar("p"), [int]);
  const res = TypeSub.substitute(subOf([["p", tlam(["x", "y"], tupleAdt(tvar("x"), tvar("y")))]]))(body);
  assert.deepStrictEqual(res, tlam(["y"], tupleAdt(int, tvar("y"))));
});

test("TypeLam over-application reduces iteratively across nested TypeLams", () => {
  // (f Int String) with f := \x -> (\y -> Func [x] y)  ==>  Func [Int] String
  const body = tapp(tvar("f"), [int, str]);
  const nested = tlam(["x"], tlam(["y"], func([tvar("x")], tvar("y"))));
  const res = TypeSub.substitute(subOf([["f", nested]]))(body);
  assert.deepStrictEqual(res, func([int], str));
});

test("TypeLam substitution is capture-avoiding under shadowed binders", () => {
  // (\a -> Func [a] freeVar) with freeVar := TypeVar "a"
  const orig = tlam(["a"], func([tvar("a")], tvar("freeVar")));
  const res = TypeSub.substitute(subOf([["freeVar", tvar("a")]]))(orig);
  assert.ok(res instanceof C.TypeLam, "result remains a TypeLam");
  const renamedBinder = res.value0[0];
  assert.notEqual(renamedBinder, "a", "shadowing binder is alpha-renamed to avoid capturing free 'a'");
  assert.deepStrictEqual(res.value1, func([tvar(renamedBinder)], tvar("a")));
});

test("Prim.Function, Prim.Array, and Prim.Record normalize when applied via TypeApp", () => {
  const fnApp = tapp(tvar("p"), [int, num]);
  const fnRes = TypeSub.substitute(subOf([["p", adt("Prim.Function", ["Prim", "Function"], [])]]))(fnApp);
  assert.deepStrictEqual(fnRes, func([int], num));

  const arrApp = tapp(tvar("f"), [bool]);
  const arrRes = TypeSub.substitute(subOf([["f", adt("Prim.Array", ["Prim", "Array"], [])]]))(arrApp);
  assert.deepStrictEqual(arrRes, new C.Array(bool));

  const row = new C.Row([new TupleMod.Tuple("x", int), new TupleMod.Tuple("s", str)], nothing);
  const recApp = tapp(tvar("r"), [row]);
  const recRes = TypeSub.substitute(subOf([["r", adt("Prim.Record", ["Prim", "Record"], [])]]))(recApp);
  assert.deepStrictEqual(recRes, new C.Record(row));
});

// Higher-order single-use lambda inlining (non-recursive vs recursive & multi-use).
const ann = (type = nothing) => ({
  span: C.emptySpan,
  type: type instanceof Maybe.Just ? type : nothing,
  meta: nothing,
  sourceUsage: nothing,
});
const ref = (name, owner = "HofLib") =>
  new C.ExprVar(ann(), new C.Qualified(owner ? just(owner) : nothing, name));
const lambda = (name, body) => new C.ExprAbs(ann(), name, body);
const app = (fn, arg) => new C.ExprApp(ann(), fn, arg);
const litInt = (n) => new C.ExprLit(ann(), new C.LitInt(n));
const binding = (name, expr) => new C.NonRec(new C.Binding(ann(), name, expr));
const moduleOf = (name, decls, exports) => ({
  name,
  path: `${name}.purs`,
  span: C.emptySpan,
  imports: [],
  exports,
  reExports: [],
  dataDecls: [],
  classDecls: [],
  foreign: Map.empty,
  comments: [],
  decls,
});
const strip = (expr) => (expr instanceof Syntax.Typed ? strip(expr.value1) : expr);

const baseOptions = {
  instantiateNeutral: Sem.instantiateNeutralType,
  analyzeCustom: () => () => nothing,
  currentModule: "HofLib",
  currentLevel: 0,
  toLevel: Map.empty,
  implementations: Map.empty,
  moduleImplementations: Map.empty,
  optimizationSteps: [],
  directives: Map.empty,
  dataTypes: Map.empty,
  foreignSemantics: Map.empty,
  rewriteLimit: 100,
  traceIdents: Set.empty,
};

test("non-recursive single-use lambda HOF inlines at call site when saturated", () => {
  // Larger than default size threshold (24), smaller than 128: uses `f` once on a computed value.
  let body = app(ref("f", null), ref("x", null));
  for (let k = 0; k < 10; k++) {
    body = app(app(ref("step", "External"), body), litInt(k));
  }
  const applyOnce = lambda("f", lambda("x", body));
  const lib = Convert.toBackendModule(
    moduleOf("HofLib", [binding("applyOnce", applyOnce)], ["applyOnce"]),
  )(baseOptions).value1;

  const call = app(
    app(ref("applyOnce", "HofLib"), lambda("v", app(ref("tag", "External"), ref("v", null)))),
    litInt(99),
  );
  const caller = Convert.toBackendModule(
    moduleOf("HofCaller", [binding("res", call)], ["res"]),
  )({ ...baseOptions, currentModule: "HofCaller", implementations: lib.implementations }).value1;

  const resExpr = strip(
    caller.bindings.flatMap((g) => g.bindings).find((p) => p.value0 === "res").value1,
  );
  const json = JSON.stringify(resExpr);
  assert.ok(!json.includes("applyOnce"), "applyOnce should inline when its lambda arg is used once");
  assert.ok(json.includes("tag"), "inlined callback body should be beta-reduced in place");
});

test("multi-use lambda HOF does NOT duplicate callback via single-use lambda rule", () => {
  // Uses `f` twice inside a medium-sized body (> 24 nodes): should NOT inline by the single-use lambda rule.
  let body = app(app(ref("combine", "External"), app(ref("f", null), ref("x", null))), app(ref("f", null), ref("x", null)));
  for (let k = 0; k < 14; k++) {
    body = app(app(ref("step", "External"), body), litInt(k));
  }
  const applyTwice = lambda("f", lambda("x", body));
  const lib = Convert.toBackendModule(
    moduleOf("HofLib", [binding("applyTwice", applyTwice)], ["applyTwice"]),
  )(baseOptions).value1;

  const call = app(
    app(ref("applyTwice", "HofLib"), lambda("v", app(ref("tag", "External"), ref("v", null)))),
    litInt(99),
  );
  const caller = Convert.toBackendModule(
    moduleOf("HofCaller", [binding("res", call)], ["res"]),
  )({ ...baseOptions, currentModule: "HofCaller", implementations: lib.implementations }).value1;

  const resExpr = strip(
    caller.bindings.flatMap((g) => g.bindings).find((p) => p.value0 === "res").value1,
  );
  const json = JSON.stringify(resExpr);
  assert.ok(json.includes("applyTwice"), "multi-use medium HOF must not duplicate via single-use lambda rule");
});

test("instantiateNeutralTypes substitutes simultaneously without variable capture (e.g. maybe @b @(Array b))", () => {
  // forall a b. b -> (a -> b) -> Maybe a -> b, instantiated with [@b, @(Array b)]
  const maybeA = adt("Data.Maybe.Maybe", ["Data", "Maybe", "Maybe"], [tvar("a")]);
  const sig = new C.ForAll(["a", "b"], func([tvar("b"), func([tvar("a")], tvar("b")), maybeA], tvar("b")));
  const body = new Sem.NeutralExpr(
    new Syntax.Typed(
      sig,
      new Sem.NeutralExpr(
        new Syntax.Typed(maybeA, new Sem.NeutralExpr(new Syntax.Local(just("m"), 0))),
      ),
    ),
  );
  const inst = Sem.instantiateNeutralTypes([tvar("b"), new C.Array(tvar("b"))])(body);
  assert.ok(inst instanceof Maybe.Just, "batch instantiation succeeds");
  const outer = inst.value0;
  assert.ok(outer instanceof Syntax.Typed);
  assert.deepStrictEqual(
    outer.value0,
    func([new C.Array(tvar("b")), func([tvar("b")], new C.Array(tvar("b"))), adt("Data.Maybe.Maybe", ["Data", "Maybe", "Maybe"], [tvar("b")])], new C.Array(tvar("b"))),
  );
  assert.deepStrictEqual(
    outer.value1.value0,
    adt("Data.Maybe.Maybe", ["Data", "Maybe", "Maybe"], [tvar("b")]),
    "inner body annotation must stay Maybe b, not be captured into Maybe (Array b)",
  );
});

test("instantiateNeutralType alpha-renames colliding remaining binders consistently in signature and body", () => {
  // forall a b. (a -> b) with single TypeApp @b must rename remaining `b` in both signature and body
  const sig = new C.ForAll(["a", "b"], func([tvar("a")], tvar("b")));
  const body = new Sem.NeutralExpr(
    new Syntax.Typed(
      sig,
      new Sem.NeutralExpr(
        new Syntax.Typed(tvar("b"), new Sem.NeutralExpr(new Syntax.Local(just("x"), 0))),
      ),
    ),
  );
  const step1 = Sem.instantiateNeutralType(tvar("b"))(body);
  assert.ok(step1 instanceof Maybe.Just);
  const remVars = step1.value0.value0.value0;
  assert.equal(remVars.length, 1);
  assert.notEqual(remVars[0], "b", "remaining binder is alpha-renamed to avoid capturing arg 'b'");
  assert.deepStrictEqual(step1.value0.value1.value0, tvar(remVars[0]), "body type var stays synchronized with renamed binder");
  const step2 = Sem.instantiateNeutralType(int)(step1.value0);
  assert.ok(step2 instanceof Maybe.Just);
  assert.deepStrictEqual(step2.value0.value0, func([tvar("b")], int));
  assert.deepStrictEqual(step2.value0.value1.value0, int, "second step instantiates body annotation cleanly to Int");
});

test("class accessor forwards method TypeApps into ExternDict member without variable capture", () => {
  // Models `Control.Semigroupoid.compose @Function @a @(Maybe b) @(Array b) semigroupoidFn g f`
  // inside a caller `forall a b. (a -> Maybe b) -> a -> Array b`.
  // `semigroupoidFn.compose` quantifies `["b", "c", "d"]` where input `x` has `Typed (TypeVar "b") x`.
  // Forwarding `[a, Maybe b, Array b]` must instantiate `"b"` to `"a"` so `x` stays `TypeVar "a"`,
  // never leaking raw `"b"` to be captured by the caller's output `TypeVar "b"`.
  const primFn = adt("Prim.Function", ["Prim", "Function"], []);
  const maybeOf = (t) => adt("Data.Maybe.Maybe", ["Data", "Maybe", "Maybe"], [t]);
  const arrOf = (t) => new C.Array(t);
  const composeTy = new C.ForAll(
    ["p", "b", "c", "d"],
    new C.ConstrainedType(
      [new TupleMod.Tuple(["Control", "Semigroupoid", "Semigroupoid"], [tvar("p")])],
      func([tapp(tvar("p"), [tvar("c"), tvar("d")]), tapp(tvar("p"), [tvar("b"), tvar("c")])], tapp(tvar("p"), [tvar("b"), tvar("d")])),
    ),
  );
  const memberTy = new C.ForAll(
    ["b", "c", "d"],
    func([func([tvar("c")], tvar("d")), func([tvar("b")], tvar("c")), tvar("b")], tvar("d")),
  );
  const composeAccessor = new C.ExprAbs(
    ann(just(composeTy)),
    "dict",
    new C.ExprAccessor(ann(), ref("dict", null), "compose"),
  );
  const dictBody = new C.ExprLit(
    ann(),
    new C.LitRecord([
      new C.Prop(
        "compose",
        new C.ExprAbs(
          ann(just(memberTy)),
          "f",
          new C.ExprAbs(
            ann(),
            "g",
            new C.ExprAbs(
              ann(),
              "x",
              app(ref("f", null), app(ref("g", null), new C.ExprVar(ann(just(tvar("b"))), new C.Qualified(nothing, "x")))),
            ),
          ),
        ),
      ),
    ]),
  );
  const dictMod = Convert.toBackendModule(
    moduleOf("SemiLib", [binding("compose", composeAccessor), binding("semigroupoidFn", dictBody)], ["compose", "semigroupoidFn"]),
  )({ ...baseOptions, currentModule: "SemiLib" }).value1;

  const tAppExpr = (e, ty) => new C.ExprTypeApp(ann(), e, ty);
  const composeRef = tAppExpr(
    tAppExpr(
      tAppExpr(
        tAppExpr(ref("compose", "SemiLib"), primFn),
        tvar("a"),
      ),
      maybeOf(tvar("b")),
    ),
    arrOf(tvar("b")),
  );
  const callerTy = new C.ForAll(
    ["a", "b"],
    func([func([maybeOf(tvar("b"))], arrOf(tvar("b"))), func([tvar("a")], maybeOf(tvar("b"))), tvar("a")], arrOf(tvar("b"))),
  );
  const callerFn = new C.ExprAbs(
    ann(just(callerTy)),
    "toArr",
    new C.ExprAbs(
      ann(),
      "f",
      app(app(app(composeRef, ref("semigroupoidFn", "SemiLib")), ref("toArr", null)), ref("f", null)),
    ),
  );
  const callerMod = Convert.toBackendModule(
    moduleOf("CallerLib", [binding("pipeline", callerFn)], ["pipeline"]),
  )({ ...baseOptions, currentModule: "CallerLib", implementations: dictMod.implementations }).value1;

  const pipelineExpr = callerMod.bindings.flatMap((g) => g.bindings).find((p) => p.value0 === "pipeline").value1;
  // Walk all Typed nodes wrapping Local("x") (the composed input) and verify its type is `TypeVar "a"`, NOT `TypeVar "b"`.
  const xTypes = [];
  const visit = (node) => {
    if (!node || typeof node !== "object") return;
    if (node instanceof Syntax.Typed && node.value1 instanceof Syntax.Local) {
      if (node.value1.value0 instanceof Maybe.Just && node.value1.value0.value0 === "x") {
        xTypes.push(node.value0);
      }
    }
    for (const v of Object.values(node)) {
      if (Array.isArray(v)) v.forEach(visit);
      else visit(v);
    }
  };
  visit(pipelineExpr);
  assert.ok(xTypes.length > 0, "inlined compose body retains typed input x");
  for (const ty of xTypes) {
    assert.deepStrictEqual(ty, tvar("a"), "input x must be instantiated to caller's TypeVar 'a', never captured as 'b'");
  }
});

test("polymorphic ExternDict instantiates both dict ForAll (e.g. Functor (Either e)) and rank-2 record-field method ForAll without capture", () => {
  // Models `instance functorEither :: Functor (Either e)` where:
  //   - outer decl type is `forall e. Functor (Either e)`
  //   - ObjectLiteral type is `Record (Row [("map", forall a b. (a -> b) -> Either e a -> Either e b)])`
  //   - property value "map" carries unquantified `Func [Func [a] b, Either e a] (Either e b)` (matching Mu CoreFn!)
  // Called inside `caller :: forall a b. (Record -> Array b) -> Either a Record -> Either a (Array b)`
  // where caller's error type is ALSO named `a` (worst-case collision with `map`'s `a`!).
  const eitherOf = (l, r) => adt("Data.Either.Either", ["Data", "Either", "Either"], [l, r]);
  const either1 = (l) => adt("Data.Either.Either", ["Data", "Either", "Either"], [l]);
  const functorOf = (f) => adt("Data.Functor.Functor", ["Data", "Functor", "Functor"], [f]);
  const bufRec = new C.Record(new C.Row([new TupleMod.Tuple("len", int)], nothing));
  const arrOf = (t) => new C.Array(t);

  const mapAccessorTy = new C.ForAll(
    ["f", "a", "b"],
    new C.ConstrainedType(
      [new TupleMod.Tuple(["Data", "Functor", "Functor"], [tvar("f")])],
      func([func([tvar("a")], tvar("b")), tapp(tvar("f"), [tvar("a")])], tapp(tvar("f"), [tvar("b")])),
    ),
  );
  const mapAccessor = new C.ExprAbs(
    ann(just(mapAccessorTy)),
    "dict",
    new C.ExprAccessor(ann(), ref("dict", null), "map"),
  );

  const dictDeclTy = new C.ForAll(["e"], functorOf(either1(tvar("e"))));
  const methodBodyTy = func([func([tvar("a")], tvar("b")), eitherOf(tvar("e"), tvar("a"))], eitherOf(tvar("e"), tvar("b")));
  const methodFieldTy = new C.ForAll(["a", "b"], methodBodyTy);
  const dictRecordTy = new C.Record(new C.Row([new TupleMod.Tuple("map", methodFieldTy)], nothing));
  const mapImpl = new C.ExprAbs(
    ann(just(methodBodyTy)),
    "f",
    new C.ExprAbs(
      ann(),
      "ea",
      app(
        app(ref("tagPair", "External"), new C.ExprVar(ann(just(tvar("e"))), new C.Qualified(nothing, "ea"))),
        app(ref("f", null), new C.ExprVar(ann(just(tvar("a"))), new C.Qualified(nothing, "ea"))),
      ),
    ),
  );
  // Wrap ObjectLiteral in outer binding type `forall e. Functor (Either e)` via ExprLit + binding ann.
  const dictLit = new C.ExprLit(ann(just(dictRecordTy)), new C.LitRecord([new C.Prop("map", mapImpl)]));
  const functorMod = Convert.toBackendModule(
    moduleOf(
      "FuncLib",
      [
        binding("map", mapAccessor),
        new C.NonRec(new C.Binding(ann(just(dictDeclTy)), "functorEither", dictLit)),
      ],
      ["map", "functorEither"],
    ),
  )({ ...baseOptions, currentModule: "FuncLib" }).value1;

  const tAppExpr = (e, ty) => new C.ExprTypeApp(ann(), e, ty);
  const mapRef = tAppExpr(
    tAppExpr(
      tAppExpr(ref("map", "FuncLib"), either1(tvar("a"))),
      bufRec,
    ),
    arrOf(tvar("b")),
  );
  const callerTy = new C.ForAll(
    ["a", "b"],
    func([func([bufRec], arrOf(tvar("b"))), eitherOf(tvar("a"), bufRec)], eitherOf(tvar("a"), arrOf(tvar("b")))),
  );
  const callerFn = new C.ExprAbs(
    ann(just(callerTy)),
    "finish",
    new C.ExprAbs(
      ann(),
      "val",
      app(app(app(mapRef, ref("functorEither", "FuncLib")), ref("finish", null)), ref("val", null)),
    ),
  );
  const callerMod = Convert.toBackendModule(
    moduleOf("FuncCaller", [binding("run", callerFn)], ["run"]),
  )({ ...baseOptions, currentModule: "FuncCaller", implementations: functorMod.implementations }).value1;

  const runExpr = callerMod.bindings.flatMap((g) => g.bindings).find((p) => p.value0 === "run").value1;
  // Inspect the arguments to External.tagPair and `finish`:
  // - first arg (was typed `e`) must now be `TypeVar "a"` (caller's error type)
  // - arg to `finish` (was typed `a`) must now be `bufRec`, NOT captured as `TypeVar "a"`!
  const finishArgTypes = [];
  const tagArgTypes = [];
  const visit = (node) => {
    if (!node || typeof node !== "object") return;
    if (node instanceof Syntax.App && node.value0 instanceof Syntax.Local && node.value0.value0 instanceof Maybe.Just && node.value0.value0.value0 === "finish") {
      const arg0 = node.value1[0];
      if (arg0 instanceof Syntax.Typed) finishArgTypes.push(arg0.value0);
    }
    if (node instanceof Syntax.App && node.value0 instanceof Syntax.Var && node.value0.value0.value1 === "tagPair") {
      const arg0 = node.value1[0];
      if (arg0 instanceof Syntax.Typed) tagArgTypes.push(arg0.value0);
    }
    for (const v of Object.values(node)) {
      if (Array.isArray(v)) v.forEach(visit);
      else visit(v);
    }
  };
  visit(runExpr);
  assert.ok(tagArgTypes.length > 0, "dict type var 'e' annotation survived");
  assert.deepStrictEqual(tagArgTypes[0], tvar("a"), "dict var 'e' is instantiated to caller's error type 'a'");
  assert.ok(finishArgTypes.length > 0, "method type var 'a' annotation survived");
  assert.deepStrictEqual(finishArgTypes[0], bufRec, "method var 'a' is instantiated to Record { len :: Int }, never captured as caller's 'a'");
});

test("evalTypeApp floats through Let bindings onto lambdas so beta-reduction is never blocked", () => {
  const polyFnTy = new C.ForAll(["a"], func([tvar("a")], tvar("a")));
  const letBoundLam = new C.ExprLet(
    ann(),
    [binding("helper", app(ref("mkHelper", "External"), litInt(1)))],
    new C.ExprAbs(ann(just(polyFnTy)), "x", app(app(ref("use", "External"), ref("helper", null)), ref("x", null))),
  );
  const called = app(new C.ExprTypeApp(ann(), letBoundLam, int), litInt(42));
  const mod = Convert.toBackendModule(
    moduleOf("LetTypeApp", [binding("out", called)], ["out"]),
  )({ ...baseOptions, currentModule: "LetTypeApp" }).value1;

  const outExpr = strip(mod.bindings.flatMap((g) => g.bindings).find((p) => p.value0 === "out").value1);
  // Beta-reduction must substitute 42 for x rather than emitting an unreduced App(Abs ...).
  let foundAbs = false;
  const walk = (n) => {
    if (!n || typeof n !== "object") return;
    if (n instanceof Syntax.Abs) foundAbs = true;
    for (const v of Object.values(n)) {
      if (Array.isArray(v)) v.forEach(walk);
      else walk(v);
    }
  };
  walk(outExpr);
  assert.equal(foundAbs, false, "TypeApp over Let-bound lambda must still beta-reduce cleanly");
});

test("evalApp does not leak bound ForAll type variables into result annotations on value application", () => {
  // Models `mdict.pure empty` inside `forall a b m. ...` where `mdict.pure` has rank-2 type
  // `forall a. a -> m a` (same variable name `a` as enclosing function!).
  // Applying `mdict.pure` to `empty :: Object b` must NOT attach `Typed (m a)` (which would
  // later be captured by outer `a := String`!).
  const objOf = (t) => adt("Foreign.Object.Object", ["Foreign", "Object", "Object"], [t]);
  const pureFieldTy = new C.ForAll(["a"], func([tvar("a")], tapp(tvar("m"), [tvar("a")])));
  const outerTy = new C.ForAll(
    ["a", "b", "m"],
    func([tvar("m"), objOf(tvar("b"))], tapp(tvar("m"), [objOf(tvar("b"))])),
  );
  const pureProj = new C.ExprAccessor(ann(just(pureFieldTy)), ref("mdict", null), "pure");
  const body = new C.ExprApp(
    ann(just(tapp(tvar("m"), [objOf(tvar("b"))]))),
    pureProj,
    new C.ExprVar(ann(just(objOf(tvar("b")))), new C.Qualified(nothing, "emptyObj")),
  );
  const fn = new C.ExprAbs(ann(just(outerTy)), "mdict", new C.ExprAbs(ann(), "emptyObj", body));
  const mod = Convert.toBackendModule(
    moduleOf("NoLeakForAll", [binding("f", fn)], ["f"]),
  )({ ...baseOptions, currentModule: "NoLeakForAll" }).value1;

  const fExpr = mod.bindings.flatMap((g) => g.bindings).find((p) => p.value0 === "f").value1;
  // Walk all Typed annotations inside `f` (excluding the outer ForAll and the closed ForAll on mdict.pure):
  // none may mention `TypeApp (TypeVar "m") [TypeVar "a"]`!
  let leaked = false;
  const walk = (n) => {
    if (!n || typeof n !== "object") return;
    if (n instanceof Syntax.Typed) {
      const ty = n.value0;
      if (ty instanceof C.TypeApp && ty.value0 instanceof C.TypeVar && ty.value0.value0 === "m") {
        if (ty.value1.length === 1 && ty.value1[0] instanceof C.TypeVar && ty.value1[0].value0 === "a") {
          leaked = true;
        }
      }
    }
    for (const v of Object.values(n)) {
      if (Array.isArray(v)) v.forEach(walk);
      else walk(v);
    }
  };
  walk(fExpr);
  assert.equal(leaked, false, "value application of ForAll-typed field must never leak unbound 'm a'");
});

test("ExternDict value-call instantiation unifies curried (a -> b) against flattened multi-arg Func without losing trailing parameters", () => {
  // Models `functorEither.map (\m x -> insert m x) acc` where the first arg has flattened type
  // `Func [Object Rec, Rec] (Object Rec)` (2 params). Unifying `(a -> b)` against it must bind
  // `b := Func [Rec] (Object Rec)`, NOT `Object Rec`!
  const eitherOf = (l, r) => adt("Data.Either.Either", ["Data", "Either", "Either"], [l, r]);
  const either1 = (l) => adt("Data.Either.Either", ["Data", "Either", "Either"], [l]);
  const functorOf = (f) => adt("Data.Functor.Functor", ["Data", "Functor", "Functor"], [f]);
  const objOf = (t) => adt("Foreign.Object.Object", ["Foreign", "Object", "Object"], [t]);
  const wsRec = new C.Record(new C.Row([new TupleMod.Tuple("path", str)], nothing));

  const dictDeclTy = new C.ForAll(["e"], functorOf(either1(tvar("e"))));
  const methodBodyTy = func([func([tvar("a")], tvar("b")), eitherOf(tvar("e"), tvar("a"))], eitherOf(tvar("e"), tvar("b")));
  const methodFieldTy = new C.ForAll(["a", "b"], methodBodyTy);
  const dictRecordTy = new C.Record(new C.Row([new TupleMod.Tuple("map", methodFieldTy)], nothing));
  const mapImpl = new C.ExprAbs(
    ann(just(methodBodyTy)),
    "f",
    new C.ExprAbs(
      ann(),
      "ea",
      new C.ExprApp(ann(just(tvar("b"))), ref("f", null), new C.ExprVar(ann(just(tvar("a"))), new C.Qualified(nothing, "ea"))),
    ),
  );
  const dictLit = new C.ExprLit(ann(just(dictRecordTy)), new C.LitRecord([new C.Prop("map", mapImpl)]));
  const dictMod = Convert.toBackendModule(
    moduleOf("DictFlatFunc", [new C.NonRec(new C.Binding(ann(just(dictDeclTy)), "functorEither", dictLit))], ["functorEither"]),
  )({ ...baseOptions, currentModule: "DictFlatFunc" }).value1;

  // Call `functorEither.map` directly with NO TypeApps, passing a 2-arg flattened Func callback.
  const flattenedCbTy = func([objOf(wsRec), wsRec], objOf(wsRec));
  const cb = new C.ExprAbs(
    ann(just(flattenedCbTy)),
    "m",
    new C.ExprAbs(ann(just(func([wsRec], objOf(wsRec)))), "x", app(app(ref("poke", "External"), ref("m", null)), ref("x", null))),
  );
  const accVar = new C.ExprVar(ann(just(eitherOf(str, objOf(wsRec)))), new C.Qualified(nothing, "acc"));
  const callExpr = new C.ExprAbs(
    ann(just(func([eitherOf(str, objOf(wsRec))], func([wsRec], objOf(wsRec))))),
    "acc",
    app(app(new C.ExprAccessor(ann(), ref("functorEither", "DictFlatFunc"), "map"), cb), accVar),
  );
  const callerMod = Convert.toBackendModule(
    moduleOf("CallFlatFunc", [binding("step", callExpr)], ["step"]),
  )({ ...baseOptions, currentModule: "CallFlatFunc", implementations: dictMod.implementations }).value1;

  const stepExpr = callerMod.bindings.flatMap((g) => g.bindings).find((p) => p.value0 === "step").value1;
  // None of the inner Typed nodes wrapping the returned lambda `\x -> poke acc x` may have type `Object wsRec` or `wsRec`!
  let badRecordOrObjOnAbs = false;
  const walk = (n) => {
    if (!n || typeof n !== "object") return;
    if (n instanceof Syntax.Typed && n.value1 instanceof Syntax.Abs) {
      if (!(n.value0 instanceof C.Func)) badRecordOrObjOnAbs = true;
    }
    for (const v of Object.values(n)) {
      if (Array.isArray(v)) v.forEach(walk);
      else walk(v);
    }
  };
  walk(stepExpr);
  assert.equal(badRecordOrObjOnAbs, false, "flattened multi-arg Func must unify to trailing Func type, not return type");
});

test("SemForAll prevents nested record-field ForAll type variable capture when instantiated or value-applied", () => {
  // Models `bindExceptT monadIdentity` (an ExternExpr returning a LitRecord whose `.bind`
  // field has `ForAll ["a", "b"]` and mentions `TypeVar "a"` inside its lambda body).
  // When projected inside a polymorphic caller `readTagged :: forall a. ...` and later
  // instantiated with `a = Int` or `a = MyTheme`, the inner `.bind`'s `"a"` must NEVER
  // leak unbound and be captured by the caller's `"a"`.
  const exceptOf = (e, a) => adt("Control.Monad.Except.Trans.ExceptT", ["Control", "Monad", "Except", "Trans", "ExceptT"], [e, a]);
  const bindOf = (m) => adt("Control.Bind.Bind", ["Control", "Bind", "Bind"], [m]);
  const monadOf = (m) => adt("Control.Monad.Monad", ["Control", "Monad", "Monad"], [m]);
  const idTy = adt("Data.Identity.Identity", ["Data", "Identity", "Identity"], []);
  const myThemeTy = adt("Fixture.MyTheme", ["Fixture", "MyTheme"], []);

  // Callee: `bindExceptT :: forall e m. Monad m => Bind (ExceptT e m)`
  const bindMethodTy = new C.ForAll(
    ["a", "b"],
    func([exceptOf(tvar("e"), tvar("a")), func([tvar("a")], exceptOf(tvar("e"), tvar("b")))], exceptOf(tvar("e"), tvar("b"))),
  );
  const bindBody = new C.ExprAbs(
    ann(just(func([exceptOf(tvar("e"), tvar("a")), func([tvar("a")], exceptOf(tvar("e"), tvar("b")))], exceptOf(tvar("e"), tvar("b"))))),
    "ma",
    new C.ExprAbs(
      ann(),
      "k",
      // Bind `val = ma` annotated with inner `TypeVar "a"` and pass to `k`
      new C.ExprLet(
        ann(),
        [new C.NonRec(new C.Binding(ann(just(tvar("a"))), "val", new C.ExprVar(ann(just(tvar("a"))), new C.Qualified(nothing, "ma"))))],
        app(new C.ExprVar(ann(), new C.Qualified(nothing, "k")), new C.ExprVar(ann(just(tvar("a"))), new C.Qualified(nothing, "val"))),
      ),
    ),
  );
  const dictRecTy = new C.Record(new C.Row([new TupleMod.Tuple("bind", bindMethodTy)], nothing));
  const bindExceptTDeclTy = new C.ForAll(["e", "m"], new C.ConstrainedType([new TupleMod.Tuple(["Control", "Monad", "Monad"], [tvar("m")])], bindOf(exceptOf(tvar("e"), tvar("m")))));
  const bindExceptTBody = new C.ExprAbs(
    ann(just(func([monadOf(tvar("m"))], dictRecTy))),
    "monadDict",
    new C.ExprLit(ann(just(dictRecTy)), new C.LitRecord([new C.Prop("bind", bindBody)])),
  );
  const calleeMod = Convert.toBackendModule(
    moduleOf("ExceptDict", [new C.NonRec(new C.Binding(ann(just(bindExceptTDeclTy)), "bindExceptT", bindExceptTBody))], ["bindExceptT"]),
  )({ ...baseOptions, currentModule: "ExceptDict" }).value1;

  // Caller 1: polymorphic `readTagged :: forall a. a -> String` calling `(bindExceptT monadId).bind (readStr x) (\s -> s)` WITHOUT TypeApp on `.bind`.
  const readTaggedTy = new C.ForAll(["a"], func([tvar("a")], str));
  const bindDictCall = app(ref("bindExceptT", "ExceptDict"), new C.ExprVar(ann(just(monadOf(idTy))), new C.Qualified(just("Data.Identity"), "monadIdentity")));
  const readStrCall = app(new C.ExprVar(ann(just(func([C.Any.value], str))), new C.Qualified(just("Foreign"), "readStringImpl")), new C.ExprVar(ann(just(tvar("a"))), new C.Qualified(nothing, "x")));
  const readTaggedBody = new C.ExprAbs(
    ann(just(func([tvar("a")], str))),
    "x",
    app(
      app(new C.ExprAccessor(ann(), bindDictCall, "bind"), readStrCall),
      new C.ExprAbs(ann(just(func([str], str))), "s", new C.ExprVar(ann(just(str)), new C.Qualified(nothing, "s"))),
    ),
  );
  const midMod = Convert.toBackendModule(
    moduleOf("TaggedReader", [new C.NonRec(new C.Binding(ann(just(readTaggedTy)), "readTagged", readTaggedBody))], ["readTagged"]),
  )({ ...baseOptions, currentModule: "TaggedReader", implementations: calleeMod.implementations }).value1;

  // Caller 2: instantiates `readTagged @MyTheme` and `readTagged @Int`.
  const callTheme = app(new C.ExprTypeApp(ann(), ref("readTagged", "TaggedReader"), myThemeTy), new C.ExprVar(ann(just(myThemeTy)), new C.Qualified(just("Fixture"), "themeVal")));
  const callInt = app(new C.ExprTypeApp(ann(), ref("readTagged", "TaggedReader"), int), new C.ExprLit(ann(just(int)), new C.LitInt(7)));
  const useMod = Convert.toBackendModule(
    moduleOf("UseTagged", [binding("useTheme", callTheme), binding("useInt", callInt)], ["useTheme", "useInt"]),
  )({
    ...baseOptions,
    currentModule: "UseTagged",
    implementations: Map.union(C.ordQualified(Ord.ordString))(calleeMod.implementations)(midMod.implementations),
  }).value1;

  const hasCapturedReadStr = (expr, forbiddenTyName) => {
    let bad = false;
    const containsReadStr = (n) => {
      if (!n || typeof n !== "object") return false;
      if (n instanceof Syntax.Var && n.value0.value1 === "readStringImpl") return true;
      return Object.values(n).some((v) => (Array.isArray(v) ? v.some(containsReadStr) : containsReadStr(v)));
    };
    const walk = (n) => {
      if (!n || typeof n !== "object") return;
      if (n instanceof Syntax.Typed && containsReadStr(n.value1)) {
        if ((forbiddenTyName === "Int" && n.value0 === int) || (n.value0 instanceof C.ADT && n.value0.value0 === forbiddenTyName)) {
          bad = true;
        }
      }
      for (const v of Object.values(n)) {
        if (Array.isArray(v)) v.forEach(walk);
        else walk(v);
      }
    };
    walk(expr);
    return bad;
  };
  const useThemeExpr = useMod.bindings.flatMap((g) => g.bindings).find((p) => p.value0 === "useTheme").value1;
  const useIntExpr = useMod.bindings.flatMap((g) => g.bindings).find((p) => p.value0 === "useInt").value1;
  assert.equal(hasCapturedReadStr(useThemeExpr, "Fixture.MyTheme"), false, "readStringImpl must never be typed as MyTheme");
  assert.equal(hasCapturedReadStr(useIntExpr, "Int"), false, "readStringImpl must never be typed as Int");
});

test("shouldInlineLet preserves unused calls to non-inlined wrappers that transitively call unsafePerformEffect", () => {
  // Wrapper `bump :: String -> Unit` is marked InlineNever and calls `Effect.Unsafe.unsafePerformEffect`.
  // Pure `pureHelper :: String -> Unit` is marked InlineNever and does NOT call `unsafePerformEffect`.
  const bumpBody = new C.ExprAbs(
    ann(just(func([str], C.Unit.value))),
    "k",
    app(ref("unsafePerformEffect", "Effect.Unsafe"), app(ref("modifyRef", "Effect.Ref"), new C.ExprVar(ann(just(str)), new C.Qualified(nothing, "k")))),
  );
  const pureBody = new C.ExprAbs(
    ann(just(func([str], C.Unit.value))),
    "k",
    app(ref("noopPure", "External"), new C.ExprVar(ann(just(str)), new C.Qualified(nothing, "k"))),
  );
  const helperMod = Convert.toBackendModule(
    moduleOf("UnsafeHelpers", [binding("bump", bumpBody), binding("pureHelper", pureBody)], ["bump", "pureHelper"]),
  )({ ...baseOptions, currentModule: "UnsafeHelpers" }).value1;

  // Caller discards both results: `let _ = bump "x" in let _ = pureHelper "y" in 42`
  const callerBody = new C.ExprLet(
    ann(),
    [
      new C.NonRec(new C.Binding(ann(just(C.Unit.value)), "u1", app(ref("bump", "UnsafeHelpers"), new C.ExprLit(ann(just(str)), new C.LitString("x"))))),
      new C.NonRec(new C.Binding(ann(just(C.Unit.value)), "u2", app(ref("pureHelper", "UnsafeHelpers"), new C.ExprLit(ann(just(str)), new C.LitString("y"))))),
    ],
    new C.ExprLit(ann(just(int)), new C.LitInt(42)),
  );
  const noInlineDirs = Map.insert(Sem.ordEvalRef)(
    new Sem.EvalExtern(new C.Qualified(just("UnsafeHelpers"), "bump")),
  )(Map.singleton(Sem.InlineRef.value)(Sem.InlineNever.value))(
    Map.singleton(new Sem.EvalExtern(new C.Qualified(just("UnsafeHelpers"), "pureHelper")))(
      Map.singleton(Sem.InlineRef.value)(Sem.InlineNever.value),
    ),
  );
  const callerMod = Convert.toBackendModule(
    moduleOf("UseHelpers", [binding("run", callerBody)], ["run"]),
  )({ ...baseOptions, currentModule: "UseHelpers", implementations: helperMod.implementations, directives: noInlineDirs }).value1;

  const runExpr = callerMod.bindings.flatMap((g) => g.bindings).find((p) => p.value0 === "run").value1;
  const mentions = (expr, ident) => {
    let found = false;
    const walk = (n) => {
      if (!n || typeof n !== "object") return;
      if (n instanceof Syntax.Var && n.value0.value1 === ident) found = true;
      for (const v of Object.values(n)) {
        if (Array.isArray(v)) v.forEach(walk);
        else walk(v);
      }
    };
    walk(expr);
    return found;
  };
  assert.equal(mentions(runExpr, "bump"), true, "unused call to wrapper reaching unsafePerformEffect must be preserved");
  assert.equal(mentions(runExpr, "pureHelper"), false, "unused call to pure wrapper should still be dead-code eliminated");
});

console.log(`TypeLam & HOF inlining regression tests: ${passed} passed, ${failed} failed (${output})`);
if (failed) process.exitCode = 1;
