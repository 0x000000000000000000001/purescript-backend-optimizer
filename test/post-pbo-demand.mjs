// End-to-end tests for shared `PureScript.Backend.Optimizer.PostPboDemand`:
// verifies real PBO cross-module inlining -> post-PBO dead binding & export
// pruning, constructor/foreign/wholeOnReachMods/modHelperRefs preservation,
// mutual recursion, and incremental wake-up soundness (`isCachedPostPboSound`
// / `findWokenCachedModules`).
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import test from 'node:test';

const output = process.argv[2] ? resolve(process.argv[2])
  : fileURLToPath(new URL('../output/', import.meta.url));
const load = name => import(pathToFileURL(resolve(output, name, 'index.js')));

const [C, Convert, PPD, Demand, Sem, Syn, Maybe, Map, Set, Ord, Tuple, Unfoldable, Foreign] = await Promise.all([
  'PureScript.Backend.Optimizer.CoreFn',
  'PureScript.Backend.Optimizer.Convert',
  'PureScript.Backend.Optimizer.PostPboDemand',
  'Purlog.Demand',
  'PureScript.Backend.Optimizer.Semantics',
  'PureScript.Backend.Optimizer.Syntax',
  'Data.Maybe',
  'Data.Map',
  'Data.Set',
  'Data.Ord',
  'Data.Tuple',
  'Data.Unfoldable',
  'PureScript.Backend.Optimizer.Semantics.Foreign',
].map(load));

const ann = type => ({ type: new Maybe.Just(type), meta: Maybe.Nothing.value });
const intTy = C.Int.value;
const strTy = C.String.value;
const funcTy = (args, result) => new C.Func(args, result);
const litInt = n => new C.ExprLit(ann(intTy), new C.LitInt(n));
const litStr = s => new C.ExprLit(ann(strTy), new C.LitString(s));
const qvar = (mod, name, ty = intTy) => new C.ExprVar(
  ann(ty),
  new C.Qualified(mod === null ? Maybe.Nothing.value : new Maybe.Just(mod), name),
);
const abs = (param, body, ty) => new C.ExprAbs(ann(ty), param, body);
const app = (f, x, ty = intTy) => new C.ExprApp(ann(ty), f, x);
const nonRec = (name, expr, ty = intTy) => new C.NonRec(new C.Binding(ann(ty), name, expr));

function mkModule({ name, exports = [], decls = [], foreign = [], dataDecls = [], imports = [] }) {
  const foreignMap = foreign.reduce(
    (m, [k, ty]) => Map.insert(Ord.ordString)(k)(new Maybe.Just(ty))(m),
    Map.empty,
  );
  return {
    name,
    path: `${name}.purs`,
    imports: imports.map(im => new C.Import(ann(intTy), im)),
    exports,
    reExports: Map.empty,
    decls,
    foreign: foreignMap,
    comments: [],
    dataDecls,
    classDecls: [],
  };
}

function optimizeModules(coreMods) {
  let impls = Map.empty;
  let dirs = Map.empty;
  const out = [];
  for (const mod of coreMods) {
    const res = Convert.toBackendModule(mod)({
      analyzeCustom: () => () => Maybe.Nothing.value,
      instantiateNeutral: () => () => Maybe.Nothing.value,
      currentLevel: 0,
      currentModule: mod.name,
      dataTypes: Map.empty,
      toLevel: Map.empty,
      implementations: impls,
      moduleImplementations: Map.empty,
      optimizationSteps: [],
      directives: dirs,
      foreignSemantics: Foreign.coreForeignSemantics,
      rewriteLimit: 10000,
      traceIdents: Set.empty,
    });
    const backendMod = res.value1;
    impls = Map.union(C.ordQualified(C.ordIdent))(backendMod.implementations)(impls);
    dirs = Map.union(Sem.ordEvalRef)(backendMod.directives)(dirs);
    out.push({ coreFnMod: mod, backendMod });
  }
  return out;
}

const bindingNames = (backendMod) =>
  backendMod.bindings.flatMap(g => g.bindings.map(p => p.value0));

const exportNames = (backendMod) =>
  Set.toUnfoldable(Unfoldable.unfoldableArray)(backendMod.exports);

const importNames = (backendMod) =>
  Set.toUnfoldable(Unfoldable.unfoldableArray)(backendMod.imports);

test('PBO cross-module inlining lets PostPboDemand prune inlined helpers and narrow exports while keeping ctors/foreigns/live cycles', () => {
  const fnIntInt = funcTy([intTy], intTy);
  // Lib module:
  // - `tinyInline`: tiny helper inlined by PBO into Main -> dead post-PBO!
  // - `onlyForTiny`: only called by `tinyInline` -> dead post-PBO!
  // - `keptForeign`: foreign import called by `Main` -> kept!
  // - `keptCtor`: constructor binding -> always kept!
  // - `liveRecA` / `liveRecB`: mutually recursive live cycle (not inlined) -> kept!
  // - `deadHelper`: never called -> dead!
  const deadDepMod = mkModule({
    name: 'DeadDep',
    exports: ['unusedVal'],
    decls: [nonRec('unusedVal', litStr('unused-dep'), strTy)],
  });

  const libMod = mkModule({
    name: 'Lib',
    imports: ['DeadDep'],
    exports: ['tinyInline', 'onlyForTiny', 'keptForeign', 'keptCtor', 'liveRecA', 'deadHelper'],
    foreign: [['keptForeign', fnIntInt]],
    decls: [
      nonRec('onlyForTiny', abs('x', qvar(null, 'x'), fnIntInt), fnIntInt),
      nonRec('tinyInline', abs('x', app(qvar('Lib', 'onlyForTiny', fnIntInt), qvar(null, 'x')), fnIntInt), fnIntInt),
      nonRec('keptCtor', new C.ExprConstructor(ann(intTy), 'Box', 'Box', []), intTy),
      new C.Rec([
        new C.Binding(ann(fnIntInt), 'liveRecA', abs('x', app(qvar('Lib', 'liveRecB', fnIntInt), app(qvar('Lib', 'keptForeign', fnIntInt), qvar(null, 'x'))), fnIntInt)),
        new C.Binding(ann(fnIntInt), 'liveRecB', abs('x', app(qvar('Lib', 'liveRecA', fnIntInt), qvar(null, 'x')), fnIntInt)),
      ]),
      nonRec('deadHelper', qvar('DeadDep', 'unusedVal', strTy), strTy),
    ],
  });

  const mainMod = mkModule({
    name: 'Main',
    imports: ['Lib'],
    exports: ['main'],
    decls: [
      nonRec(
        'main',
        app(
          qvar('Lib', 'liveRecA', fnIntInt),
          app(qvar('Lib', 'tinyInline', fnIntInt), litInt(42)),
        ),
        intTy,
      ),
    ],
  });

  const optimized = optimizeModules([deadDepMod, libMod, mainMod]);
  const [_optDeadDep, optLib, optMain] = optimized;

  // Before post-PBO pruning, PBO kept Lib.tinyInline and Lib.onlyForTiny in Lib's BackendModule.
  const preLibNames = bindingNames(optLib.backendMod);
  assert.ok(preLibNames.includes('tinyInline'), 'pre-prune BackendModule should still contain tinyInline');

  // Extract post-PBO declRefs from BackendModules:
  // - PBO inlined Lib.tinyInline completely away.
  // - PBO unrolled Lib.liveRecA once into Main.main, exposing a direct cross-module
  //   reference to originally-private Lib.liveRecB!
  const mainRefs = PPD.extractBackendDeclRefs(optMain.backendMod);
  const mainEntryRefs = Map.lookup(Ord.ordString)('main')(mainRefs);
  assert.ok(mainEntryRefs instanceof Maybe.Just);
  assert.ok(!mainEntryRefs.value0.some(r => r.mod === 'Lib' && r.ident === 'tinyInline'),
    'PBO should have inlined Lib.tinyInline out of Main.main');
  assert.ok(mainEntryRefs.value0.some(r => r.mod === 'Lib' && (r.ident === 'liveRecA' || r.ident === 'liveRecB')),
    'Main.main must still reference the live mutual recursion cycle in Lib');

  const facts = optimized.map(({ coreFnMod, backendMod }) => ({
    name: coreFnMod.name,
    exports: coreFnMod.exports,
    foreignNames: coreFnMod.name === 'Lib' ? ['keptForeign'] : [],
    declRefs: PPD.extractBackendDeclRefs(backendMod),
  }));

  const policy = Demand.defaultPolicy('Main');
  const demand = PPD.solvePostPboDemand(policy)(facts);
  assert.equal(demand.enabled, true);

  const prunedLib = PPD.pruneBackendModule(demand)(optLib.coreFnMod)(optLib.backendMod);
  const postLibNames = bindingNames(prunedLib.backendMod);
  const postLibExports = prunedLib.coreFnMod.exports;

  assert.ok(!postLibNames.includes('tinyInline'), 'inlined tinyInline must be pruned post-PBO');
  assert.ok(!postLibNames.includes('onlyForTiny'), 'onlyForTiny must be pruned post-PBO');
  assert.ok(!postLibNames.includes('deadHelper'), 'deadHelper must be pruned post-PBO');
  assert.ok(postLibNames.includes('keptCtor'), 'constructor binding must be preserved');
  assert.ok(postLibNames.includes('liveRecA') && postLibNames.includes('liveRecB'), 'live mutual recursion cycle must be preserved');

  assert.ok(!postLibExports.includes('tinyInline'), 'inlined tinyInline must be dropped from exports');
  // Because PBO unrolled Lib.liveRecA into Main.main, liveRecB became directly called
  // across module boundaries and must be promoted into exports!
  assert.ok(postLibExports.includes('liveRecB'), 'cross-module exposed liveRecB must be promoted into exports');
  assert.ok(postLibExports.includes('keptForeign'), 'foreign import must remain exported');
  assert.ok(postLibExports.includes('keptCtor'), 'constructor must remain exported');
  assert.deepEqual(exportNames(prunedLib.backendMod).sort(), [...postLibExports].sort());
  assert.ok(!importNames(prunedLib.backendMod).includes('DeadDep'),
    'imports used only by pruned dead bindings must be dropped from backendMod.imports');
});

test('extractBackendDeclRefs captures OpIsTag constructor tag references', () => {
  const tagExpr = new Syn.PrimOp(
    new Syn.Op1(
      new Syn.OpIsTag(new C.Qualified(new Maybe.Just('Data.Maybe'), 'Just')),
      new Syn.Lit(new C.LitInt(0)),
    ),
  );
  const fakeBackendMod = {
    name: 'TagUser',
    bindings: [{ recursive: false, bindings: [new Tuple.Tuple('isJustLike', tagExpr)] }],
  };
  const refs = PPD.extractBackendDeclRefs(fakeBackendMod);
  const entry = Map.lookup(Ord.ordString)('isJustLike')(refs);
  assert.ok(entry instanceof Maybe.Just);
  assert.deepEqual(entry.value0, [{ mod: 'Data.Maybe', ident: 'Just' }]);
});

test('incremental wake-up soundness (`isCachedPostPboSound` and `findWokenCachedModules`)', () => {
  const mkFacts = (mainRefs) => [
    {
      name: 'Lib',
      exports: ['a', 'b'],
      foreignNames: [],
      declRefs: Map.insert(Ord.ordString)('a')([])(Map.insert(Ord.ordString)('b')([])(Map.empty)),
    },
    {
      name: 'Main',
      exports: ['main'],
      foreignNames: [],
      declRefs: Map.insert(Ord.ordString)('main')(mainRefs)(Map.empty),
    },
  ];

  const policy = Demand.defaultPolicy('Main');
  const demand1 = PPD.solvePostPboDemand(policy)(mkFacts([{ mod: 'Lib', ident: 'a' }]));
  const cachedLib1 = PPD.cachedPostPboStateFor(demand1)('Lib');

  // 1. Same demand -> sound (no wake-up).
  assert.equal(PPD.isCachedPostPboSound(demand1)('Lib')(cachedLib1), true);

  // 2. Shrinking demand (Main no longer calls Lib.a) -> still sound (no recompile needed!).
  const demandShrink = PPD.solvePostPboDemand(policy)(mkFacts([]));
  assert.equal(PPD.isCachedPostPboSound(demandShrink)('Lib')(cachedLib1), true);

  // 3. Growing demand (Main now also calls Lib.b) -> NOT sound -> Lib MUST wake up!
  const demandGrow = PPD.solvePostPboDemand(policy)(mkFacts([{ mod: 'Lib', ident: 'a' }, { mod: 'Lib', ident: 'b' }]));
  assert.equal(PPD.isCachedPostPboSound(demandGrow)('Lib')(cachedLib1), false);
  const cachedMap = Map.insert(Ord.ordString)('Lib')(cachedLib1)(Map.empty);
  assert.deepEqual(PPD.findWokenCachedModules(demandGrow)(cachedMap), ['Lib']);

  // 4. Module becoming `wholeOnReachMods` -> wakes up; cached `postPboWhole: true` always sound!
  const wholePolicy = { ...policy, wholeOnReachMods: Set.singleton('Lib') };
  const demandWhole = PPD.solvePostPboDemand(wholePolicy)(mkFacts([{ mod: 'Lib', ident: 'a' }]));
  assert.equal(PPD.isCachedPostPboSound(demandWhole)('Lib')(cachedLib1), false);
  const cachedWhole = PPD.cachedPostPboStateFor(demandWhole)('Lib');
  assert.equal(PPD.isCachedPostPboSound(demandGrow)('Lib')(cachedWhole), true);
});
