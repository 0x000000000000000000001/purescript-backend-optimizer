// Regression tests for:
// 1. Data.String.CodeUnits.length constant folding (ASCII, BMP, astral UTF-16).
// 2. Analysis.untypedSyntaxOf peeling Typed/TypeApp around Local usages.
// 3. Semantics.floatLetWith recursive floating through nested SemTyped/SemLet.
// 4. Semantics.RewriteDistBranchesLetBinding sinking branch distribution into
//    an immediate let-binding consumer without duplicating a large continuation.
// 5. Monomorphize multi-layer ConstrainedType stripping and Let-wrapped static dicts.
// Run: node test/branch-let-binding-and-dict-passes.mjs [compiled-output-directory]
import assert from "node:assert/strict";
import { resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const output = process.argv[2]
  ? resolve(process.argv[2])
  : fileURLToPath(new URL("../output/", import.meta.url));
const load = (name) => import(pathToFileURL(resolve(output, name, "index.js")));
const [C, Convert, Sem, Foreign, Analysis, Mono, Maybe, Map, Set, Syntax, Foldable, Ord, TupleMod] =
  await Promise.all([
    "PureScript.Backend.Optimizer.CoreFn",
    "PureScript.Backend.Optimizer.Convert",
    "PureScript.Backend.Optimizer.Semantics",
    "PureScript.Backend.Optimizer.Semantics.Foreign",
    "PureScript.Backend.Optimizer.Analysis",
    "PureScript.Backend.Optimizer.Monomorphize",
    "Data.Maybe",
    "Data.Map",
    "Data.Set",
    "PureScript.Backend.Optimizer.Syntax",
    "Data.Foldable",
    "Data.Ord",
    "Data.Tuple",
  ].map(load));

const nothing = Maybe.Nothing.value;
const just = (value) => new Maybe.Just(value);
const ann = (type = nothing) => ({
  span: C.emptySpan,
  type,
  meta: nothing,
  sourceUsage: nothing,
});
const qual = (mod, name) => new C.Qualified(just(mod), name);
const local = (name, type = nothing) => new C.ExprVar(ann(type), new C.Qualified(nothing, name));
const gvar = (mod, name, type = nothing) => new C.ExprVar(ann(type), qual(mod, name));

const baseOptions = {
  instantiateNeutral: Sem.instantiateNeutralType,
  analyzeCustom: () => () => nothing,
  currentModule: "Fixture",
  currentLevel: 0,
  toLevel: Map.empty,
  implementations: Map.empty,
  moduleImplementations: Map.empty,
  optimizationSteps: [],
  directives: Map.empty,
  dataTypes: Map.empty,
  foreignSemantics: Foreign.coreForeignSemantics,
  rewriteLimit: 500,
  traceIdents: Set.empty,
};

const convertModule = (decls, extraOpts = {}) => {
  const mod = {
    name: "Fixture",
    path: "Fixture.purs",
    span: C.emptySpan,
    imports: [],
    exports: decls.flatMap((d) =>
      d instanceof C.NonRec ? [d.value0.value1] : d.value0.map((b) => b.value1),
    ),
    reExports: [],
    dataDecls: [],
    classDecls: [],
    foreign: Map.empty,
    comments: [],
    decls,
  };
  return Convert.toBackendModule(mod)({ ...baseOptions, ...extraOpts });
};

const findBinding = (modRes, name) => {
  const found = modRes.value1.bindings
    .flatMap((group) => group.bindings)
    .find((pair) => pair.value0 === name);
  assert.ok(found, `Expected binding ${name}`);
  return found.value1;
};

const countVarRefs = (expr, target) => {
  let count = 0;
  const visit = (node) => {
    if (!node) return;
    if (node instanceof Syntax.Var && node.value0.value1 === target) count++;
    Foldable.foldl(Syntax.foldableBackendSyntax)((_) => (child) => {
      visit(child);
      return undefined;
    })(undefined)(node);
  };
  visit(expr);
  return count;
};

const countBranches = (expr) => {
  let count = 0;
  const visit = (node) => {
    if (!node) return;
    if (node instanceof Syntax.Branch) count++;
    Foldable.foldl(Syntax.foldableBackendSyntax)((_) => (child) => {
      visit(child);
      return undefined;
    })(undefined)(node);
  };
  visit(expr);
  return count;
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

// 1. Data.String.CodeUnits.length constant folding
test("Data.String.CodeUnits.length folds empty, ASCII, BMP, and astral UTF-16 literals", () => {
  const scuLen = gvar("Data.String.CodeUnits", "length");
  const cases = [
    ["", 0],
    ["hello", 5],
    ["café€", 5],
    ["😀", 2],
    ["a😀b", 4],
  ];
  for (const [s, expectedLen] of cases) {
    const expr = new C.ExprApp(
      ann(just(C.Int.value)),
      scuLen,
      new C.ExprLit(ann(just(C.String.value)), new C.LitString(s)),
    );
    const res = convertModule([new C.NonRec(new C.Binding(ann(just(C.Int.value)), "r", expr))]);
    let node = findBinding(res, "r");
    while (node instanceof Syntax.Typed) node = node.value1;
    assert.ok(
      node instanceof Syntax.Lit && node.value0 instanceof C.LitInt,
      `Expected LitInt for ${JSON.stringify(s)}, got ${node.constructor.name}`,
    );
    assert.equal(node.value0.value0, expectedLen, `UTF-16 code-unit length mismatch for ${JSON.stringify(s)}`);
  }
});

// 2. Analysis.untypedSyntaxOf peels Typed and TypeApp around Local
test("Analysis records call, update, access, and case usages through Typed and TypeApp wrappers", () => {
  const analyzeSyn = Analysis.analyze(Sem.hasAnalysisBackendExpr)(Sem.hasSyntaxBackendExpr)(() => () => nothing);
  const mkNode = (syn) => new Sem.ExprSyntax(analyzeSyn(syn), syn);
  const loc = (lvl) => mkNode(new Syntax.Local(just("v"), lvl));
  const wrapTyped = (e) => mkNode(new Syntax.Typed(C.Int.value, mkNode(new Syntax.TypeApp(e, C.String.value))));

  const callNode = mkNode(new Syntax.App(wrapTyped(loc(0)), [mkNode(new Syntax.Lit(new C.LitInt(1)))]));
  const callUsage = Map.lookup(Ord.ordInt)(0)(callNode.value0.usages);
  assert.ok(callUsage instanceof Maybe.Just && callUsage.value0.call >= 1, "Typed+TypeApp Local must record call usage");

  const updNode = mkNode(new Syntax.Update(wrapTyped(loc(1)), [new C.Prop("x", mkNode(new Syntax.Lit(new C.LitInt(2))))]));
  const updUsage = Map.lookup(Ord.ordInt)(1)(updNode.value0.usages);
  assert.ok(updUsage instanceof Maybe.Just && updUsage.value0.update >= 1, "Typed+TypeApp Local must record update usage");

  const accNode = mkNode(new Syntax.Accessor(wrapTyped(loc(2)), new Syntax.GetProp("x")));
  const accUsage = Map.lookup(Ord.ordInt)(2)(accNode.value0.usages);
  assert.ok(accUsage instanceof Maybe.Just && accUsage.value0.access >= 1, "Typed+TypeApp Local must record access usage");

  const tagNode = mkNode(new Syntax.PrimOp(new Syntax.Op1(new Syntax.OpIsTag(qual("M", "Just")), wrapTyped(loc(3)))));
  const tagUsage = Map.lookup(Ord.ordInt)(3)(tagNode.value0.usages);
  assert.ok(tagUsage instanceof Maybe.Just && tagUsage.value0.case >= 1, "Typed+TypeApp Local must record case usage");
});

// 3. floatLetWith recursive floating through nested SemTyped + SemLet
test("floatLetWith floats nested lets through multiple SemTyped wrappers and preserves annotations", () => {
  const call = (name) =>
    new Sem.NeutApp(new Sem.NeutVar(qual("Fixture", name)), [new Sem.NeutLit(new C.LitInt(0))]);
  const inner = new Sem.SemTyped(
    C.Int.value,
    new Sem.SemTyped(
      C.Int.value,
      new Sem.SemLet(just("a"), 0, call("fa"), (a) =>
        new Sem.SemLet(just("b"), 0, call("fb"), (b) =>
          new Sem.NeutApp(new Sem.NeutVar(qual("Fixture", "combine")), [a, b]),
        ),
      ),
    ),
  );
  const result = Sem.makeLet(just("c"))(inner)((c) =>
    new Sem.NeutApp(new Sem.NeutVar(qual("Fixture", "use")), [c, c]),
  );
  assert.ok(result instanceof Sem.SemLet && result.value0.value0 === "a", "outermost let must be a");
  const afterA = result.value3(result.value2);
  assert.ok(afterA instanceof Sem.SemLet && afterA.value0.value0 === "b", "second let must be b");
  const afterB = afterA.value3(afterA.value2);
  assert.ok(afterB instanceof Sem.SemLet && afterB.value0.value0 === "c", "third let must be c");
  assert.ok(
    afterB.value2 instanceof Sem.SemTyped && !(afterB.value2.value1 instanceof Sem.SemLet),
    "outer SemTyped annotation must remain on c's binding with no nested SemLet",
  );
});

// 4. RewriteDistBranchesLetBinding distributes into immediate consumer without duplicating large continuation
test("RewriteDistBranchesLetBinding fuses case-of-case in immediate let consumer without duplicating large rest", () => {
  const recOf = (t, v) =>
    new C.ExprLit(ann(), new C.LitRecord([new C.Prop("tag", t), new C.Prop("val", v)]));
  const mBranch = new C.ExprCase(ann(), [local("flag")], [
    new C.CaseAlternative(
      [new C.BinderLit(ann(), new C.LitBoolean(true))],
      new C.Unconditional(recOf(new C.ExprLit(ann(), new C.LitBoolean(true)), local("x"))),
    ),
    new C.CaseAlternative(
      [new C.BinderNull(ann())],
      new C.Unconditional(recOf(new C.ExprLit(ann(), new C.LitBoolean(false)), new C.ExprLit(ann(), new C.LitInt(0)))),
    ),
  ]);
  const yBranch = new C.ExprCase(ann(), [new C.ExprAccessor(ann(), local("m"), "tag")], [
    new C.CaseAlternative(
      [new C.BinderLit(ann(), new C.LitBoolean(true))],
      new C.Unconditional(new C.ExprAccessor(ann(), local("m"), "val")),
    ),
    new C.CaseAlternative(
      [new C.BinderNull(ann())],
      new C.Unconditional(new C.ExprLit(ann(), new C.LitInt(99))),
    ),
  ]);
  // Construct a large continuation (> 128 AST nodes) calling `bigWork` referencing `y` twice (preventing inlining of `y`), and never `m`.
  let bigRest = new C.ExprApp(ann(), new C.ExprApp(ann(), gvar("Fixture", "bigWork"), local("y")), local("y"));
  for (let i = 0; i < 40; i++) {
    bigRest = new C.ExprApp(
      ann(),
      new C.ExprApp(ann(), gvar("Fixture", "bigWork"), bigRest),
      new C.ExprLit(ann(), new C.LitInt(i)),
    );
  }
  const fnExpr = new C.ExprAbs(
    ann(),
    "flag",
    new C.ExprAbs(
      ann(),
      "x",
      new C.ExprLet(
        ann(),
        [new C.NonRec(new C.Binding(ann(), "m", mBranch))],
        new C.ExprLet(ann(), [new C.NonRec(new C.Binding(ann(), "y", yBranch))], bigRest),
      ),
    ),
  );
  const res = convertModule([new C.NonRec(new C.Binding(ann(), "fused", fnExpr))]);
  const fused = findBinding(res, "fused");
  assert.equal(countVarRefs(fused, "bigWork"), 41, "large continuation must NOT be duplicated");
  assert.equal(countBranches(fused), 1, "intermediate branch m must fuse into y's single branch");
});

// 5. RewriteDistBranchesLetBinding fails closed when m IS referenced in the large continuation
test("RewriteDistBranchesLetBinding fails closed when bound branch variable is still live in large rest", () => {
  const recOf = (t, v) =>
    new C.ExprLit(ann(), new C.LitRecord([new C.Prop("tag", t), new C.Prop("val", v)]));
  const mBranch = new C.ExprCase(ann(), [local("flag")], [
    new C.CaseAlternative(
      [new C.BinderLit(ann(), new C.LitBoolean(true))],
      new C.Unconditional(recOf(new C.ExprLit(ann(), new C.LitBoolean(true)), local("x"))),
    ),
    new C.CaseAlternative(
      [new C.BinderNull(ann())],
      new C.Unconditional(recOf(new C.ExprLit(ann(), new C.LitBoolean(false)), new C.ExprLit(ann(), new C.LitInt(0)))),
    ),
  ]);
  const yBranch = new C.ExprCase(ann(), [new C.ExprAccessor(ann(), local("m"), "tag")], [
    new C.CaseAlternative(
      [new C.BinderLit(ann(), new C.LitBoolean(true))],
      new C.Unconditional(new C.ExprAccessor(ann(), local("m"), "val")),
    ),
    new C.CaseAlternative(
      [new C.BinderNull(ann())],
      new C.Unconditional(new C.ExprLit(ann(), new C.LitInt(99))),
    ),
  ]);
  // Large rest uses BOTH `y` AND `m.val`, so `m` is NOT dead in `rest`.
  let bigRest = new C.ExprApp(
    ann(),
    new C.ExprApp(ann(), gvar("Fixture", "bigWork"), local("y")),
    new C.ExprAccessor(ann(), local("m"), "val"),
  );
  for (let i = 0; i < 40; i++) {
    bigRest = new C.ExprApp(
      ann(),
      new C.ExprApp(ann(), gvar("Fixture", "bigWork"), bigRest),
      new C.ExprLit(ann(), new C.LitInt(i)),
    );
  }
  const fnExpr = new C.ExprAbs(
    ann(),
    "flag",
    new C.ExprAbs(
      ann(),
      "x",
      new C.ExprLet(
        ann(),
        [new C.NonRec(new C.Binding(ann(), "m", mBranch))],
        new C.ExprLet(ann(), [new C.NonRec(new C.Binding(ann(), "y", yBranch))], bigRest),
      ),
    ),
  );
  const res = convertModule([new C.NonRec(new C.Binding(ann(), "kept", fnExpr))]);
  const kept = findBinding(res, "kept");
  assert.equal(countVarRefs(kept, "bigWork"), 41, "large continuation must stay unduplicated when m is live in rest");
  assert.equal(countBranches(kept), 2, "must fail closed and keep both branches when m is live in large rest");
});

// 6. Monomorphize strips multiple nested ConstrainedType layers and pushes static dicts through ExprLet
test("Monomorphize applyStaticArgs pushes static dicts through intermediate ExprLet and substitutes all binders", () => {
  const c1 = [new TupleMod.Tuple(["M", "C1"], [new C.TypeVar("m")])];
  const c2 = [new TupleMod.Tuple(["M", "C2"], [new C.TypeVar("m")])];
  const c3 = [new TupleMod.Tuple(["M", "C3"], [new C.TypeVar("m")])];
  const fullTy = new C.ConstrainedType(
    c1,
    new C.ConstrainedType(c2, new C.ConstrainedType(c3, new C.Func([C.Int.value], C.Int.value))),
  );
  // \d1 -> let tmp = 1 in \d2 -> \d3 -> \x -> d1 d2 d3 x
  const callBody = new C.ExprApp(
    ann(),
    new C.ExprApp(ann(), new C.ExprApp(ann(), local("d1"), local("d2")), local("d3")),
    local("x"),
  );
  const body = new C.ExprAbs(
    ann(just(fullTy)),
    "d1",
    new C.ExprLet(
      ann(),
      [new C.NonRec(new C.Binding(ann(), "tmp", new C.ExprLit(ann(), new C.LitInt(1))))],
      new C.ExprAbs(ann(), "d2", new C.ExprAbs(ann(), "d3", new C.ExprAbs(ann(), "x", callBody))),
    ),
  );
  const dRef = (k) => gvar("M", `dict${k}`);
  const specialized = Mono.applyStaticArgs([dRef(1), dRef(2), dRef(3)])([])(body);
  // All 3 static dictionary lambdas must be substituted; the remaining outer binder must be `x`.
  const unwrapLets = (e) => (e instanceof C.ExprLet ? unwrapLets(e.value2) : e);
  const rem = unwrapLets(specialized);
  assert.ok(
    rem instanceof C.ExprAbs && rem.value1 === "x",
    `Expected remaining binder x, got ${rem.constructor.name} ${rem.value1}`,
  );
  // Verify d1, d2, d3 were replaced by M.dict1, M.dict2, M.dict3 inside rem's body (((d1 d2) d3) x).
  const app123 = rem.value2.value1;
  const app12 = app123.value1;
  assert.equal(app12.value1.value1.value1, "dict1");
  assert.equal(app12.value2.value1.value1, "dict2");
  assert.equal(app123.value2.value1.value1, "dict3");
});

// 7. IEEE-754 floating-point non-associativity: ((x + 1e16) + 1.0) must NOT fold 1e16 + 1.0
test("IEEE-754 Number addition and multiplication are never reassociated", () => {
  const numAdd = gvar("Data.Semiring", "numAdd");
  const numLit = (v) => new C.ExprLit(ann(just(C.Number.value)), new C.LitNumber(v));
  const addExpr = new C.ExprAbs(
    ann(),
    "x",
    new C.ExprApp(
      ann(just(C.Number.value)),
      new C.ExprApp(
        ann(),
        numAdd,
        new C.ExprApp(
          ann(just(C.Number.value)),
          new C.ExprApp(ann(), numAdd, local("x", just(C.Number.value))),
          numLit(1e16),
        ),
      ),
      numLit(1.0),
    ),
  );
  const res = convertModule([new C.NonRec(new C.Binding(ann(), "keepOrder", addExpr))]);
  const keepOrder = findBinding(res, "keepOrder");
  // Unwrap Abs/Typed; outer op must still be PrimOp (Op2 (OpNumberNum OpAdd) (PrimOp ...) 1.0), NOT x + 1e16.
  let body = keepOrder;
  while (body instanceof Syntax.Typed || body instanceof Syntax.Abs) body = body.value1;
  assert.ok(body instanceof Syntax.PrimOp, `Expected outer PrimOp, got ${body.constructor.name}`);
  let outerRhs = body.value0.value2;
  while (outerRhs instanceof Syntax.Typed) outerRhs = outerRhs.value1;
  assert.ok(
    outerRhs instanceof Syntax.Lit && outerRhs.value0 instanceof C.LitNumber && outerRhs.value0.value0 === 1.0,
    "outer RHS must remain 1.0 rather than folding into 1e16",
  );
});

// 8. evalRef on EvalLocal + classAccessorField never duplicates an opaque method call across Tuple/Record fields
test("evalRef never duplicates a Let-bound class-accessor call across Tuple or Record projections", () => {
  // Build an external class accessor `Trav.traverse = \dict -> dict.traverse` (size 3)
  // and a large opaque ExternDict `Big.inst = { traverse: \app f x -> <large body> }`.
  const bigInstMod = {
    name: "Big",
    path: "Big.purs",
    span: C.emptySpan,
    imports: [],
    exports: ["inst"],
    reExports: [],
    dataDecls: [],
    classDecls: [],
    foreign: Map.empty,
    comments: [],
    decls: [
      new C.NonRec(
        new C.Binding(
          ann(),
          "inst",
          new C.ExprLit(
            ann(),
            new C.LitRecord([
              new C.Prop(
                "traverse",
                new C.ExprAbs(
                  ann(),
                  "d",
                  new C.ExprAbs(
                    ann(),
                    "f",
                    new C.ExprAbs(
                      ann(),
                      "x",
                      (() => {
                        let e = new C.ExprApp(ann(), local("f"), local("x"));
                        for (let i = 0; i < 40; i++) {
                          e = new C.ExprApp(ann(), new C.ExprApp(ann(), gvar("Big", "combine"), e), local("d"));
                        }
                        return e;
                      })(),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    ],
  };
  const travMod = {
    name: "Trav",
    path: "Trav.purs",
    span: C.emptySpan,
    imports: [],
    exports: ["traverse"],
    reExports: [],
    dataDecls: [],
    classDecls: [],
    foreign: Map.empty,
    comments: [],
    decls: [
      new C.NonRec(
        new C.Binding(
          ann(),
          "traverse",
          new C.ExprAbs(ann(), "dict", new C.ExprAccessor(ann(), local("dict"), "traverse")),
        ),
      ),
    ],
  };
  const tupleMod = {
    name: "Data.Tuple",
    path: "Data/Tuple.purs",
    span: C.emptySpan,
    imports: [],
    exports: ["Tuple"],
    reExports: [],
    dataDecls: [
      {
        name: "Tuple",
        typeVars: ["a", "b"],
        constructors: [
          {
            name: "Tuple",
            fields: [
              new TupleMod.Tuple("value0", new C.TypeVar("a")),
              new TupleMod.Tuple("value1", new C.TypeVar("b")),
            ],
          },
        ],
      },
    ],
    classDecls: [],
    foreign: Map.empty,
    comments: [],
    decls: [
      new C.NonRec(
        new C.Binding(
          ann(),
          "Tuple",
          new C.ExprConstructor(ann(), C.ProductType.value, "Tuple", "Tuple", ["value0", "value1"]),
        ),
      ),
    ],
  };

  const ordQual = C.ordQualified(Ord.ordString);
  let impls = Map.empty;
  let dataTypes = Map.empty;
  for (const m of [tupleMod, bigInstMod, travMod]) {
    const res = Convert.toBackendModule(m)({
      ...baseOptions,
      currentModule: m.name,
      implementations: impls,
      dataTypes,
    });
    impls = Map.union(ordQual)(impls)(res.value1.implementations);
    dataTypes = Map.union(C.ordQualified(Ord.ordString))(dataTypes)(res.value1.dataTypes);
  }

  // Case A: `let t = Trav.traverse Big.inst d f x s in Tuple t.0 t.1`
  const travCall = new C.ExprApp(
    ann(),
    new C.ExprApp(
      ann(),
      new C.ExprApp(
        ann(),
        new C.ExprApp(ann(), new C.ExprApp(ann(), gvar("Trav", "traverse"), gvar("Big", "inst")), local("d")),
        local("f"),
      ),
      local("x"),
    ),
    local("s"),
  );
  const tupleBinderAnn = {
    span: C.emptySpan,
    type: nothing,
    meta: just(new C.IsConstructor(C.ProductType.value, ["value0", "value1"])),
    sourceUsage: nothing,
  };
  const unpackTuple = new C.ExprCase(ann(), [local("t")], [
    new C.CaseAlternative(
      [
        new C.BinderConstructor(tupleBinderAnn, qual("Data.Tuple", "Tuple"), qual("Data.Tuple", "Tuple"), [
          new C.BinderVar(ann(), "a"),
          new C.BinderVar(ann(), "b"),
        ]),
      ],
      new C.Unconditional(
        new C.ExprApp(ann(), new C.ExprApp(ann(), gvar("Data.Tuple", "Tuple"), local("a")), local("b")),
      ),
    ),
  ]);
  const tupleFn = new C.ExprAbs(
    ann(),
    "d",
    new C.ExprAbs(
      ann(),
      "f",
      new C.ExprAbs(
        ann(),
        "x",
        new C.ExprAbs(
          ann(),
          "s",
          new C.ExprLet(ann(), [new C.NonRec(new C.Binding(ann(), "t", travCall))], unpackTuple),
        ),
      ),
    ),
  );
  // Case B: `let r = Trav.traverse Big.inst d f x s in Tuple r.k1 r.k2`
  const recProj = new C.ExprApp(
    ann(),
    new C.ExprApp(ann(), gvar("Data.Tuple", "Tuple"), new C.ExprAccessor(ann(), local("r"), "k1")),
    new C.ExprAccessor(ann(), local("r"), "k2"),
  );
  const recFn = new C.ExprAbs(
    ann(),
    "d",
    new C.ExprAbs(
      ann(),
      "f",
      new C.ExprAbs(
        ann(),
        "x",
        new C.ExprAbs(
          ann(),
          "s",
          new C.ExprLet(ann(), [new C.NonRec(new C.Binding(ann(), "r", travCall))], recProj),
        ),
      ),
    ),
  );

  const res = convertModule(
    [
      new C.NonRec(new C.Binding(ann(), "tupleUnpack", tupleFn)),
      new C.NonRec(new C.Binding(ann(), "recUnpack", recFn)),
    ],
    { implementations: impls, dataTypes },
  );
  const tupleOut = findBinding(res, "tupleUnpack");
  const recOut = findBinding(res, "recUnpack");
  assert.equal(
    countVarRefs(tupleOut, "inst"),
    1,
    "Big.inst must be referenced ONCE (never duplicated across Tuple.value0 and Tuple.value1)",
  );
  assert.equal(
    countVarRefs(recOut, "inst"),
    1,
    "Big.inst must be referenced ONCE (never duplicated across Record.k1 and Record.k2)",
  );
});

// 9. isDictProjectionSpine does not duplicate an expensive Let-bound call inside a dictionary member
test("isDictProjectionSpine refuses to inline a dict member whose Let performs an arbitrary call", () => {
  const dictMod = {
    name: "ExpDict",
    path: "ExpDict.purs",
    span: C.emptySpan,
    imports: [],
    exports: ["inst"],
    reExports: [],
    dataDecls: [],
    classDecls: [],
    foreign: Map.empty,
    comments: [],
    decls: [
      new C.NonRec(
        new C.Binding(
          ann(),
          "inst",
          new C.ExprLit(
            ann(),
            new C.LitRecord([
              new C.Prop(
                "build",
                new C.ExprAbs(
                  ann(),
                  "x",
                  new C.ExprLet(
                    ann(),
                    [
                      new C.NonRec(
                        new C.Binding(
                          ann(),
                          "work",
                          (() => {
                            let e = new C.ExprApp(ann(), gvar("ExpDict", "heavy"), local("x"));
                            for (let i = 0; i < 20; i++) {
                              e = new C.ExprApp(ann(), new C.ExprApp(ann(), gvar("ExpDict", "mix"), e), local("x"));
                            }
                            return e;
                          })(),
                        ),
                      ),
                    ],
                    new C.ExprLit(
                      ann(),
                      new C.LitRecord([new C.Prop("a", local("work")), new C.Prop("b", local("work"))]),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    ],
  };
  const built = Convert.toBackendModule(dictMod)({
    ...baseOptions,
    currentModule: "ExpDict",
  });
  const impls = built.value1.implementations;
  const useExpr = new C.ExprAbs(
    ann(),
    "x",
    new C.ExprLet(
      ann(),
      [
        new C.NonRec(
          new C.Binding(
            ann(),
            "r",
            new C.ExprApp(ann(), new C.ExprAccessor(ann(), gvar("ExpDict", "inst"), "build"), local("x")),
          ),
        ),
      ],
      new C.ExprApp(
        ann(),
        new C.ExprApp(ann(), gvar("Fixture", "pair"), new C.ExprAccessor(ann(), local("r"), "a")),
        new C.ExprAccessor(ann(), local("r"), "b"),
      ),
    ),
  );
  const res = convertModule([new C.NonRec(new C.Binding(ann(), "useDict", useExpr))], { implementations: impls });
  const out = findBinding(res, "useDict");
  assert.equal(countVarRefs(out, "heavy"), 0, "ExpDict.inst.build must NOT be inlined twice into .a and .b");
  assert.equal(countVarRefs(out, "inst"), 1, "ExpDict.inst.build must remain a single shared call");
});

// 10. Monomorphize respects lexical shadowing of static local bindings across case, abs, and let
test("Monomorphize preserves shadowed locals inside case binders, lambdas, and dynamic lets", () => {
  const staticProxy = gvar("Type.Proxy", "Proxy");
  const dynCall = new C.ExprApp(ann(), gvar("Fixture", "mkRec"), new C.ExprLit(ann(), new C.LitInt(1)));
  // let x = Type.Proxy.Proxy in
  //   (case mkRec 1 of { x } -> x, (\x -> x) 2, let x = mkRec 1 in x)
  const expr = new C.ExprLet(
    ann(),
    [new C.NonRec(new C.Binding(ann(), "x", staticProxy))],
    new C.ExprLit(
      ann(),
      new C.LitArray([
        new C.ExprCase(
          ann(),
          [dynCall],
          [
            new C.CaseAlternative(
              [new C.BinderLit(ann(), new C.LitRecord([new C.Prop("x", new C.BinderVar(ann(), "x"))]))],
              new C.Unconditional(local("x")),
            ),
          ],
        ),
        new C.ExprApp(ann(), new C.ExprAbs(ann(), "x", local("x")), new C.ExprLit(ann(), new C.LitInt(2))),
        new C.ExprLet(ann(), [new C.NonRec(new C.Binding(ann(), "x", dynCall))], local("x")),
      ]),
    ),
  );
  const shadowMod = {
    name: "Fixture",
    path: "Fixture.purs",
    span: C.emptySpan,
    imports: [],
    exports: ["shadowCheck"],
    reExports: [],
    dataDecls: [],
    classDecls: [],
    foreign: Map.empty,
    comments: [],
    decls: [new C.NonRec(new C.Binding(ann(), "shadowCheck", expr))],
  };
  const monoMod = Mono.monomorphize(Map.empty)(Map.empty)(shadowMod);
  const out = monoMod.decls[0].value0.value2;
  // None of the three shadowed `x` references may be replaced with Type.Proxy.Proxy.
  const elems = out.value2.value1.value0;
  const caseBody = elems[0].value2[0].value1.value0;
  const absBody = elems[1].value1.value2;
  const innerLetBody = elems[2].value2;
  for (const [label, node] of [
    ["case record binder", caseBody],
    ["lambda binder", absBody],
    ["dynamic let binder", innerLetBody],
  ]) {
    assert.ok(
      node instanceof C.ExprVar && node.value1.value0 instanceof Maybe.Nothing && node.value1.value1 === "x",
      `${label} must keep local x instead of substituting outer Type.Proxy.Proxy`,
    );
  }
});

console.log(`PBO regression tests: ${passed} passed, ${failed} failed (${output})`);
if (failed) process.exitCode = 1;
