// node test/unify-curried-func.mjs [compiled-output-directory]
import assert from "node:assert/strict";
import { resolve } from "node:path";
import { test } from "node:test";
import { fileURLToPath, pathToFileURL } from "node:url";

const output = process.argv[2] ? resolve(process.argv[2]) : fileURLToPath(new URL("../output/", import.meta.url));
const [A, C, M, Mono, Maybe, Sem, Syn, Sub, T, Ord] = await Promise.all([
  "PureScript.Backend.Optimizer.Analysis",
  "PureScript.Backend.Optimizer.CoreFn",
  "Data.Map",
  "PureScript.Backend.Optimizer.Monomorphize",
  "Data.Maybe",
  "PureScript.Backend.Optimizer.Semantics",
  "PureScript.Backend.Optimizer.Syntax",
  "PureScript.Backend.Optimizer.Substitute",
  "Data.Tuple",
  "Data.Ord",
].map(name => import(pathToFileURL(resolve(output, name, "index.js")))));

const nothing = Maybe.Nothing.value;
const just = value => new Maybe.Just(value);
const tuple = (a, b) => new T.Tuple(a, b);
const tv = name => new C.TypeVar(name);
const fn = (args, ret) => new C.Func(args, ret);
const arr = elem => new C.Array(elem);
const rec = props => new C.Record(new C.Row(props.map(([k, v]) => tuple(k, v)), nothing));
const adt = (name, args = []) => new C.ADT(name, name.split("."), args);
const q = (mod, ident) => new C.Qualified(mod ? just(mod) : nothing, ident);
const ann = type => ({ span: C.emptySpan, type: just(type), meta: nothing, sourceUsage: nothing });
const lookup = (map, key) => {
  const res = M.lookup(Ord.ordString)(key)(map);
  return res instanceof Maybe.Just ? res.value0 : undefined;
};

test("unify aligns curried Func parameters from the left when flattened arity grows", () => {
  const envTy = rec([["currentModule", C.String.value], ["localsSize", C.Int.value]]);
  const semTy = adt("Test.BackendSemantics");
  const itemTy = adt("Data.Tuple.Tuple", [C.String.value, C.Int.value]);
  const envToSem = fn([envTy], semTy);

  // Polymorphic body type of `foldr1Array :: (a -> b -> b) -> (a -> b) -> Array a -> b`
  // with distinct scoped type variable names (as emitted by Haskell purs TAST).
  const bodyTy = fn(
    [
      fn([tv("a$scope3"), tv("b$scope3")], tv("b$scope3")),
      fn([tv("a$scope3")], tv("b$scope3")),
      arr(tv("a$scope3")),
    ],
    tv("b$scope3"),
  );

  // Instantiated type after `substituteExprType` flattens `b = Env -> BackendSemantics`
  // into every enclosing `Func`.
  const instTy = fn(
    [
      fn([itemTy, envToSem, envTy], semTy),
      fn([itemTy, envTy], semTy),
      arr(itemTy),
      envTy,
    ],
    semTy,
  );

  const subst = Sub.unify(bodyTy)(instTy)(M.empty);
  assert.deepEqual(lookup(subst, "a$scope3"), itemTy);
  assert.deepEqual(lookup(subst, "b$scope3"), envToSem);
});

test("unify aligns curried Func parameters from the left when LHS has more flattened args", () => {
  const lhs = fn([tv("a"), tv("b"), tv("c")], tv("r"));
  const rhs = fn([C.Int.value, C.String.value], fn([C.Boolean.value], C.Number.value));

  const subst = Sub.unify(lhs)(rhs)(M.empty);
  assert.deepEqual(lookup(subst, "a"), C.Int.value);
  assert.deepEqual(lookup(subst, "b"), C.String.value);
  assert.deepEqual(lookup(subst, "c"), C.Boolean.value);
  assert.deepEqual(lookup(subst, "r"), C.Number.value);
});

test("unify resolves constraint-only type variables across matching ConstrainedTypes", () => {
  const rowTy = new C.Row([tuple("x", C.Int.value)], nothing);
  const rlTy = adt("Type.RowList.Cons", [new C.TypeLevelString("x"), C.Int.value, adt("Type.RowList.Nil")]);
  const lhs = new C.ConstrainedType([tuple(["Type", "RowList", "RowToList"], [tv("r$3"), tv("rl$3")])], fn([new C.Record(tv("r$3"))], C.String.value));
  const rhs = new C.ConstrainedType([tuple(["Type", "RowList", "RowToList"], [rowTy, rlTy])], fn([new C.Record(rowTy)], C.String.value));

  const subst = Sub.unify(lhs)(rhs)(M.empty);
  assert.deepEqual(lookup(subst, "r$3"), rowTy);
  assert.deepEqual(lookup(subst, "rl$3"), rlTy);
});

test("monomorphize preserves function accumulator type when body uses different scoped vars", () => {
  const envTy = rec([["currentModule", C.String.value]]);
  const semTy = adt("Test.Sem");
  const envToSem = fn([envTy], semTy);

  // Binding signature uses `a$0, b$0`; lambda body uses `a$1, b$1`.
  const bindTy = new C.ForAll(
    ["a$0", "b$0"],
    fn([fn([tv("a$0")], tv("b$0")), tv("a$0")], tv("b$0")),
  );
  const bodyTy = fn([fn([tv("a$1")], tv("b$1")), tv("a$1")], tv("b$1"));

  // `applyOne g x = let acc :: b$1 = g x in acc`
  const accBind = new C.NonRec(
    new C.Binding(
      ann(tv("b$1")),
      "acc",
      new C.ExprApp(ann(tv("b$1")), new C.ExprVar(ann(fn([tv("a$1")], tv("b$1"))), q(null, "g")), new C.ExprVar(ann(tv("a$1")), q(null, "x"))),
    ),
  );
  const applyOneExpr = new C.ExprAbs(
    ann(bodyTy),
    "g",
    new C.ExprAbs(
      ann(fn([tv("a$1")], tv("b$1"))),
      "x",
      new C.ExprLet(ann(tv("b$1")), [accBind], new C.ExprVar(ann(tv("b$1")), q(null, "acc"))),
    ),
  );
  const applyOneBinding = new C.Binding(ann(bindTy), "applyOne", applyOneExpr);

  // Caller applies `applyOne` to 3 arguments: `applyOne g x env` (over-applying the returned function).
  const gVal = new C.ExprVar(ann(fn([C.Int.value, envTy], semTy)), q(null, "mkFn"));
  const xVal = new C.ExprVar(ann(C.Int.value), q(null, "n"));
  const envVal = new C.ExprVar(ann(envTy), q(null, "env"));
  const callHead = new C.ExprTypeApp(
    ann(fn([fn([C.Int.value, envTy], semTy), C.Int.value, envTy], semTy)),
    new C.ExprTypeApp(
      ann(new C.ForAll(["b$0"], fn([fn([C.Int.value], tv("b$0")), C.Int.value], tv("b$0")))),
      new C.ExprVar(ann(bindTy), q("Mod", "applyOne")),
      C.Int.value,
    ),
    envToSem,
  );
  const callerExpr = new C.ExprAbs(
    ann(fn([fn([C.Int.value, envTy], semTy), C.Int.value, envTy], semTy)),
    "mkFn",
    new C.ExprAbs(
      ann(fn([C.Int.value, envTy], semTy)),
      "n",
      new C.ExprAbs(
        ann(fn([envTy], semTy)),
        "env",
        new C.ExprApp(
          ann(semTy),
          new C.ExprApp(
            ann(envToSem),
            new C.ExprApp(ann(fn([C.Int.value, envTy], semTy)), callHead, gVal),
            xVal,
          ),
          envVal,
        ),
      ),
    ),
  );
  const callerBinding = new C.Binding(
    ann(fn([fn([C.Int.value, envTy], semTy), C.Int.value, envTy], semTy)),
    "caller",
    callerExpr,
  );

  const mod = {
    name: "Mod",
    path: "Mod.purs",
    imports: [],
    exports: ["applyOne", "caller"],
    reExports: M.empty,
    foreign: [],
    decls: [new C.NonRec(applyOneBinding), new C.NonRec(callerBinding)],
  };

  const globalAstMap = M.insert(Ord.ordString)("Mod.applyOne")(applyOneBinding)(
    M.insert(Ord.ordString)("Mod.caller")(callerBinding)(M.empty),
  );
  const instMap = Mono.collectInstantiations(globalAstMap)(M.empty)(mod);
  const monoMod = Mono.monomorphize(globalAstMap)(instMap)(mod);

  const specDecl = monoMod.decls.find(d => d instanceof C.NonRec && d.value0.value1.startsWith("applyOne__"));
  assert.ok(specDecl, "expected specialized applyOne__ binding");

  // Locate the `acc` binding inside the specialized body and verify its type is `Env -> Sem`, never `Env`.
  let accType;
  const walk = expr => {
    if (!expr || typeof expr !== "object") return;
    if (expr instanceof C.Binding && expr.value1 === "acc") {
      accType = expr.value0.type instanceof Maybe.Just ? expr.value0.type.value0 : undefined;
    }
    for (const value of Object.values(expr)) walk(value);
  };
  walk(specDecl.value0.value2);
  assert.deepEqual(accType, envToSem, "specialized local `acc` must remain `Env -> Sem`, not `Env`");
});

test("Dev profile resolves cross-module ExternDict member projections via dictionary heuristics", () => {
  const dictQual = q("Data.Semiring", "semiringInt");
  const addQual = q("Data.Semiring", "intAdd");
  const addExpr = new Sem.NeutralExpr(new Syn.Var(addQual));
  const analysis = A.analyze(Sem.hasAnalysisBackendExpr)(Sem.hasSyntaxBackendExpr)(() => () => nothing)(
    new Syn.Var(addQual),
  );
  const impl = tuple(
    analysis,
    new Sem.ExternDict([], nothing, [new C.Prop("add", tuple(analysis, addExpr))]),
  );
  const env = {
    currentModule: "Main",
    locals: M.empty,
    localsSize: 0,
    directives: M.empty,
    lookupDirective: Sem.lookupDirective,
    instantiateNeutral: Sem.instantiateNeutralType,
    evalExternRef: () => () => nothing,
    evalExternSpine: () => () => () => nothing,
  };
  const x = new Sem.NeutLit(new C.LitInt(40));
  const y = new Sem.NeutLit(new C.LitInt(2));

  const projected = Sem.evalExternFromImplWithProfile(Sem.Dev.value)(env)(dictQual)(impl)([
    new Sem.ExternAccessor(new Syn.GetProp("add")),
  ]);
  assert.ok(projected instanceof Maybe.Just, "expected Dev profile to resolve ExternDict accessor");

  const applied = Sem.evalExternFromImplWithProfile(Sem.Dev.value)(env)(dictQual)(impl)([
    new Sem.ExternAccessor(new Syn.GetProp("add")),
    new Sem.ExternApp([x, y]),
  ]);
  assert.ok(applied instanceof Maybe.Just, "expected Dev profile to resolve applied ExternDict member");
});

