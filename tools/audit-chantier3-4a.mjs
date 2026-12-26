#!/usr/bin/env node
// Read-only quantitative audits for todo2.md Chantiers 3 & 4A:
//
//   Chantier 3: Dead ADT constructors, dead Branch OpIsTag checks, never-projected
//               ADT fields, and never-projected Record literal fields remaining
//               AFTER full PBO optimization across real corpora:
//                 1. Multi-type ablation corpus (173 modules, mu tcorefn)
//                 2. purwgsl + embedded Mu self-host compiler (469 modules)
//                 3. gopurs + embedded Mu/PBO compiler (751 modules, optional)
//
//   Chantier 4A: CaseHoisting (GRIN) vs PBO RewriteDistBranchesLet /
//                RewriteDistBranchesLetBinding:
//                 - 6 isolated micro-probes covering tail case-of-case,
//                   middle case-of-case with large continuation, large consumer
//                   (>128 nodes) with disjoint tags, nested Let/Branch arms,
//                   intervening independent Let, and EffectBind context.
//                 - Quantitative scan of residual unhoisted `Let (Branch) ... OpIsTag`
//                   sites remaining AFTER PBO across all audited corpora.

import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  compileCorpus,
  defaultPassConfig,
  loadInstrumentedPbo,
  loadReachableCoreFnModules,
} from "./pbo-pass-harness.mjs";

// Exact PBO BackendAnalysis.size calculation matching src/PureScript/Backend/Optimizer/Analysis.purs:
//   - Typed / TypeApp: 0 (transparent wrappers)
//   - Branch: 0 (Analysis.purs combines arms without `bump`)
//   - App: +2 (Analysis.purs calls `bump (analyzeDefault expr)`)
//   - All other BackendSyntax nodes: +1 + sum(children)
export function pboAnalysisSize(node, Syn, CoreFn) {
  if (!node || typeof node !== "object") return 0;
  if (node instanceof Syn.Typed) return pboAnalysisSize(node.value1, Syn, CoreFn);
  if (node instanceof Syn.TypeApp) return pboAnalysisSize(node.value0, Syn, CoreFn);
  if (
    node instanceof Syn.Var ||
    node instanceof Syn.Local ||
    node instanceof Syn.CtorDef ||
    node instanceof Syn.PrimUndefined ||
    node instanceof Syn.Fail
  ) {
    return 1;
  }
  if (node instanceof Syn.Lit) {
    const lit = node.value0;
    if (lit instanceof CoreFn.LitArray) {
      let s = 1;
      for (const el of lit.value0) s += pboAnalysisSize(el, Syn, CoreFn);
      return s;
    }
    if (lit instanceof CoreFn.LitRecord) {
      let s = 1;
      for (const p of lit.value0) s += pboAnalysisSize(p.value1, Syn, CoreFn);
      return s;
    }
    return 1;
  }
  if (node instanceof Syn.App) {
    let s = 2 + pboAnalysisSize(node.value0, Syn, CoreFn);
    for (const a of node.value1) s += pboAnalysisSize(a, Syn, CoreFn);
    return s;
  }
  if (node instanceof Syn.UncurriedApp || node instanceof Syn.UncurriedEffectApp) {
    let s = 1 + pboAnalysisSize(node.value0, Syn, CoreFn);
    for (const a of node.value1) s += pboAnalysisSize(a, Syn, CoreFn);
    return s;
  }
  if (node instanceof Syn.Abs || node instanceof Syn.UncurriedAbs || node instanceof Syn.UncurriedEffectAbs) {
    return 1 + pboAnalysisSize(node.value1, Syn, CoreFn);
  }
  if (node instanceof Syn.EffectPure || node instanceof Syn.EffectDefer) {
    return 1 + pboAnalysisSize(node.value0, Syn, CoreFn);
  }
  if (node instanceof Syn.Let || node instanceof Syn.EffectBind) {
    return 1 + pboAnalysisSize(node.value2, Syn, CoreFn) + pboAnalysisSize(node.value3, Syn, CoreFn);
  }
  if (node instanceof Syn.LetRec) {
    let s = 1 + pboAnalysisSize(node.value2, Syn, CoreFn);
    for (const b of node.value1) s += pboAnalysisSize(b.value1, Syn, CoreFn);
    return s;
  }
  if (node instanceof Syn.Branch) {
    let s = pboAnalysisSize(node.value1, Syn, CoreFn);
    for (const pair of node.value0) {
      s += pboAnalysisSize(pair.value0, Syn, CoreFn) + pboAnalysisSize(pair.value1, Syn, CoreFn);
    }
    return s;
  }
  if (node instanceof Syn.CtorSaturated) {
    let s = 1;
    for (const f of node.value4) s += pboAnalysisSize(f.value1, Syn, CoreFn);
    return s;
  }
  if (node instanceof Syn.Update) {
    let s = 1 + pboAnalysisSize(node.value0, Syn, CoreFn);
    for (const p of node.value1) s += pboAnalysisSize(p.value1, Syn, CoreFn);
    return s;
  }
  if (node instanceof Syn.Accessor) {
    return 1 + pboAnalysisSize(node.value0, Syn, CoreFn);
  }
  if (node instanceof Syn.PrimOp) {
    const op = node.value0;
    if (op instanceof Syn.Op1) return 1 + pboAnalysisSize(op.value1, Syn, CoreFn);
    if (op instanceof Syn.Op2) return 1 + pboAnalysisSize(op.value1, Syn, CoreFn) + pboAnalysisSize(op.value2, Syn, CoreFn);
    return 1;
  }
  if (node instanceof Syn.PrimEffect) {
    const eff = node.value0;
    let s = 1;
    if (eff.value0 !== undefined) s += pboAnalysisSize(eff.value0, Syn, CoreFn);
    if (eff.value1 !== undefined) s += pboAnalysisSize(eff.value1, Syn, CoreFn);
    return s;
  }
  return 0;
}

const PURWGSL_OUTPUT = "/Users/0x1/Documents/htdocs/purwgsl/output";
const GOPURS_OUTPUT = "/Users/0x1/Documents/htdocs/gopurs/gopurs/output";

function parseArgs(argv) {
  const opts = { jsonPath: null, includeGopurs: false, probesOnly: false };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === "--json" && argv[i + 1]) opts.jsonPath = resolve(argv[++i]);
    else if (argv[i] === "--include-gopurs") opts.includeGopurs = true;
    else if (argv[i] === "--probes-only") opts.probesOnly = true;
  }
  return opts;
}

// Stream PBO optimization per module into a callback so peak memory stays small
// even across 750+ module compiler workspaces.
function optimizeModulesStreaming(coreFnModules, pbo, onModule) {
  const { mods } = pbo;
  const {
    Semantics,
    Builder,
    CoreFn,
    Sort,
    Directives,
    Defaults,
    Foreign,
    EsForeign,
    DataMap,
    DataSet,
    DataMaybe,
    DataFoldable,
    EffectClass,
  } = mods;

  const sorted = Sort.sortModules(DataFoldable.foldableArray)(coreFnModules);
  const { directives } = Directives.parseDirectiveFile(Defaults.defaultDirectives);
  const ordQual = CoreFn.ordQualified(CoreFn.ordIdent);
  const foreignSemantics = DataMap.union(ordQual)(Foreign.coreForeignSemantics)(EsForeign.esForeignSemantics);

  Semantics.__pboSetConfig(defaultPassConfig({ name: "audit-full", enabled: { monomorphize: false } }));

  const cwdTmp = mkdtempSync(join(tmpdir(), "pbo-audit-cwd-"));
  const prevCwd = process.cwd();
  process.chdir(cwdTmp);
  try {
    Builder.buildModulesWithObservationAndProfile(EffectClass.monadEffectEffect)(Semantics.Release.value)(DataMaybe.Nothing.value)(
      () => () => () => () => {}
    )({
      directives,
      analyzeCustom: () => () => DataMaybe.Nothing.value,
      foreignSemantics,
      traceIdents: DataSet.empty,
      rewriteLimit: 200,
      onPrepareModule: () => (mod) => () => mod,
      onSkipModule: () => () => () => DataMaybe.Nothing.value,
      onCodegenModule: () => () => (backendMod) => () => () => {
        onModule(backendMod);
      },
    })(sorted)();
  } finally {
    process.chdir(prevCwd);
    rmSync(cwdTmp, { recursive: true, force: true });
  }
}

function loadCoreFnDir(dir, mods, filterFn = null) {
  const { JsonText } = mods;
  const loaded = [];
  let decodeErrors = 0;
  for (const entry of readdirSync(dir).sort()) {
    if (filterFn && !filterFn(entry)) continue;
    const f = join(dir, entry, "corefn.json");
    if (!existsSync(f)) continue;
    const parsed = JsonText.parseModule(readFileSync(f, "utf8"));
    if (parsed.constructor.name !== "Right") {
      decodeErrors++;
      continue;
    }
    loaded.push(parsed.value0);
  }
  return { loaded, decodeErrors };
}

function qualKey(q) {
  const mod = q.value0 && q.value0.value0 ? q.value0.value0 : "";
  return `${mod}.${q.value1}`;
}

// =============================================================================
// CHANTIER 3: Streaming quantitative dead-fields & dead-constructors audit
// =============================================================================
function createStreamingCollector(mods) {
  const { Syntax: Syn, CoreFn, DataMap, DataSet, DataUnfoldable } = mods;
  const mapEntries = DataMap.toUnfoldable(DataUnfoldable.unfoldableArray);
  const setEntries = DataSet.toUnfoldable(DataUnfoldable.unfoldableArray);

  const ctorCatalog = new Map();
  const constructedCtors = new Set();
  const projectedCtorFields = new Set();
  const opIsTagChecks = [];
  const recordLitFieldsByMod = new Map(); // modName -> Map(field -> count)
  const accessedPropsAll = new Set();
  const updatedPropsAll = new Set();
  let dynamicRecordOpsCount = 0;
  const residualCaseOfCase = [];
  let modulesAudited = 0;

  function containsIsTagOfLevel(node, targetLevel) {
    let found = false;
    function walk(n) {
      if (!n || typeof n !== "object" || found) return;
      if (n instanceof Syn.Typed) { walk(n.value1); return; }
      if (n instanceof Syn.TypeApp) { walk(n.value0); return; }
      if (n instanceof Syn.PrimOp && n.value0 instanceof Syn.Op1 && n.value0.value0 instanceof Syn.OpIsTag) {
        let arg = n.value0.value1;
        while (arg instanceof Syn.Typed || arg instanceof Syn.TypeApp) arg = arg instanceof Syn.Typed ? arg.value1 : arg.value0;
        if (arg instanceof Syn.Local && arg.value1 === targetLevel) {
          found = true;
          return;
        }
      }
      for (const v of Object.values(n)) {
        if (Array.isArray(v)) { for (const el of v) walk(el); }
        else if (v && typeof v === "object") walk(v);
      }
    }
    walk(node);
    return found;
  }

  function countAstNodes(node) {
    return pboAnalysisSize(node, Syn, CoreFn);
  }

  function addModule(bm) {
    modulesAudited++;
    const exportsSet = new Set(setEntries(bm.exports));
    const hasFfi = !DataMap.isEmpty(bm.foreign);
    for (const dtEntry of mapEntries(bm.dataTypes)) {
      const typeName = dtEntry.value0;
      const meta = dtEntry.value1;
      for (const cEntry of mapEntries(meta.constructors)) {
        const ctorName = cEntry.value0;
        const cMeta = cEntry.value1;
        const key = `${bm.name}.${ctorName}`;
        ctorCatalog.set(key, {
          key,
          mod: bm.name,
          typeName,
          ctorName,
          fields: cMeta.fields,
          exported: exportsSet.has(ctorName),
          hasFfiInMod: hasFfi,
        });
      }
    }

    const foreignSet = new Set(mapEntries(bm.foreign).map((e) => e.value0));
    const modRecMap = new Map();
    recordLitFieldsByMod.set(bm.name, modRecMap);

    function visit(node, bindingName) {
      if (!node || typeof node !== "object") return;
      if (node instanceof Syn.Typed) { visit(node.value1, bindingName); return; }
      if (node instanceof Syn.TypeApp) { visit(node.value0, bindingName); return; }

      if (node instanceof Syn.CtorSaturated) {
        constructedCtors.add(qualKey(node.value0));
        for (const f of node.value4) visit(f.value1, bindingName);
        return;
      }
      if (node instanceof Syn.Var) {
        const k = qualKey(node.value0);
        // Any Var reference to a constructor (nullary or unapplied) counts as live construction!
        // Note: resolved after all modules finish by intersecting with ctorCatalog.
        constructedCtors.add(k);
        if (k.startsWith("Record.Unsafe.") || k.startsWith("Unsafe.Coerce.")) {
          dynamicRecordOpsCount++;
        }
        return;
      }
      if (node instanceof Syn.Accessor) {
        const acc = node.value1;
        if (acc instanceof Syn.GetCtorField) {
          const ck = qualKey(acc.value0);
          projectedCtorFields.add(`${ck}#${acc.value5}`);
        } else if (acc instanceof Syn.GetProp) {
          accessedPropsAll.add(acc.value0);
        }
        visit(node.value0, bindingName);
        return;
      }
      if (node instanceof Syn.Update) {
        visit(node.value0, bindingName);
        for (const p of node.value1) {
          updatedPropsAll.add(p.value0);
          visit(p.value1, bindingName);
        }
        return;
      }
      if (node instanceof Syn.Lit) {
        const lit = node.value0;
        if (lit instanceof CoreFn.LitRecord) {
          for (const p of lit.value0) {
            modRecMap.set(p.value0, (modRecMap.get(p.value0) || 0) + 1);
            visit(p.value1, bindingName);
          }
        } else if (lit instanceof CoreFn.LitArray) {
          for (const el of lit.value0) visit(el, bindingName);
        }
        return;
      }
      if (node instanceof Syn.PrimOp) {
        const op = node.value0;
        if (op instanceof Syn.Op1 && op.value0 instanceof Syn.OpIsTag) {
          opIsTagChecks.push({
            mod: bm.name,
            binding: bindingName,
            targetCtor: qualKey(op.value0.value0),
          });
          visit(op.value1, bindingName);
          return;
        }
        if (op instanceof Syn.Op1) visit(op.value1, bindingName);
        else if (op instanceof Syn.Op2) { visit(op.value1, bindingName); visit(op.value2, bindingName); }
        return;
      }
      if (node instanceof Syn.Let) {
        let rhs = node.value2;
        while (rhs instanceof Syn.Typed || rhs instanceof Syn.TypeApp) rhs = rhs instanceof Syn.Typed ? rhs.value1 : rhs.value0;
        if (rhs instanceof Syn.Branch && containsIsTagOfLevel(node.value3, node.value1)) {
          let bodyInner = node.value3;
          while (bodyInner instanceof Syn.Typed || bodyInner instanceof Syn.TypeApp) bodyInner = bodyInner instanceof Syn.Typed ? bodyInner.value1 : bodyInner.value0;
          residualCaseOfCase.push({
            mod: bm.name,
            binding: bindingName,
            branchArms: rhs.value0.length + 1,
            bodyKind: bodyInner.constructor.name,
            bodySize: countAstNodes(node.value3),
          });
        }
        visit(node.value2, bindingName);
        visit(node.value3, bindingName);
        return;
      }
      if (node instanceof Syn.LetRec) {
        for (const b of node.value1) visit(b.value1, bindingName);
        visit(node.value2, bindingName);
        return;
      }
      if (node instanceof Syn.Branch) {
        for (const pair of node.value0) {
          visit(pair.value0, bindingName);
          visit(pair.value1, bindingName);
        }
        visit(node.value1, bindingName);
        return;
      }
      if (node instanceof Syn.App || node instanceof Syn.UncurriedApp || node instanceof Syn.UncurriedEffectApp) {
        visit(node.value0, bindingName);
        for (const a of node.value1) visit(a, bindingName);
        return;
      }
      if (node instanceof Syn.Abs || node instanceof Syn.UncurriedAbs || node instanceof Syn.UncurriedEffectAbs) {
        visit(node.value1, bindingName);
        return;
      }
      if (node instanceof Syn.EffectBind) {
        visit(node.value2, bindingName);
        visit(node.value3, bindingName);
        return;
      }
      if (node instanceof Syn.EffectPure || node instanceof Syn.EffectDefer) {
        visit(node.value0, bindingName);
        return;
      }
      if (node instanceof Syn.PrimEffect) {
        const eff = node.value0;
        if (eff.value0 !== undefined) visit(eff.value0, bindingName);
        if (eff.value1 !== undefined) visit(eff.value1, bindingName);
      }
    }

    for (const grp of bm.bindings) {
      for (const b of grp.bindings) {
        if (foreignSet.has(b.value0)) continue;
        visit(b.value1, b.value0);
      }
    }
  }

  function summarize(label, focusPrefix) {
    const inScope = (mod) => !focusPrefix || mod.startsWith(focusPrefix);
    let totalCtorsAll = 0, deadCtorsAll = 0;
    let totalCtorsPrivate = 0, deadCtorsPrivate = 0;
    let totalAdtFieldsAll = 0, unprojectedAdtFieldsAll = 0;
    let totalAdtFieldsPrivate = 0, unprojectedAdtFieldsPrivate = 0;
    const deadCtorExamples = [];
    const deadFieldExamples = [];

    for (const c of ctorCatalog.values()) {
      if (!inScope(c.mod)) continue;
      const isPrivateNonFfi = !c.exported && !c.hasFfiInMod;
      const isConstructed = constructedCtors.has(c.key);
      totalCtorsAll++;
      if (!isConstructed) {
        deadCtorsAll++;
        if (deadCtorExamples.length < 8) deadCtorExamples.push(c.key);
      }
      if (isPrivateNonFfi) {
        totalCtorsPrivate++;
        if (!isConstructed) deadCtorsPrivate++;
      }
      for (let idx = 0; idx < c.fields.length; idx++) {
        totalAdtFieldsAll++;
        const projected = projectedCtorFields.has(`${c.key}#${idx}`);
        if (!projected) {
          unprojectedAdtFieldsAll++;
          if (deadFieldExamples.length < 10) deadFieldExamples.push(`${c.key}#${idx}`);
        }
        if (isPrivateNonFfi) {
          totalAdtFieldsPrivate++;
          if (!projected) unprojectedAdtFieldsPrivate++;
        }
      }
    }

    const branchChecksScope = opIsTagChecks.filter((c) => inScope(c.mod));
    const deadBranchChecksScope = branchChecksScope.filter((c) => !constructedCtors.has(c.targetCtor));
    const deadBranchChecksAll = opIsTagChecks.filter((c) => !constructedCtors.has(c.targetCtor));

    const combinedRec = new Map();
    for (const [mod, m] of recordLitFieldsByMod.entries()) {
      if (!inScope(mod)) continue;
      for (const [f, cnt] of m.entries()) {
        combinedRec.set(f, (combinedRec.get(f) || 0) + cnt);
      }
    }
    let totalRecFieldOccurrences = 0, unprojectedRecFieldOccurrences = 0;
    let totalRecDistinctLabels = 0, unprojectedRecDistinctLabels = 0;
    const unprojectedRecLabels = [];
    for (const [field, count] of combinedRec.entries()) {
      totalRecDistinctLabels++;
      totalRecFieldOccurrences += count;
      if (!accessedPropsAll.has(field)) {
        unprojectedRecDistinctLabels++;
        unprojectedRecFieldOccurrences += count;
        if (unprojectedRecLabels.length < 10) unprojectedRecLabels.push(`${field}(${count})`);
      }
    }

    const residualFocus = residualCaseOfCase.filter((r) => inScope(r.mod));

    return {
      label,
      modulesAudited,
      focusPrefix: focusPrefix || "*",
      constructors: {
        totalInScope: totalCtorsAll,
        neverConstructedInScope: deadCtorsAll,
        privateNonFfiTotal: totalCtorsPrivate,
        privateNonFfiNeverConstructed: deadCtorsPrivate,
        examples: deadCtorExamples,
      },
      branchChecks: {
        totalAllModules: opIsTagChecks.length,
        deadAllModules: deadBranchChecksAll.length,
        deadAllPct: opIsTagChecks.length ? Number(((100 * deadBranchChecksAll.length) / opIsTagChecks.length).toFixed(2)) : 0,
        totalInScope: branchChecksScope.length,
        deadInScope: deadBranchChecksScope.length,
        deadInScopePct: branchChecksScope.length ? Number(((100 * deadBranchChecksScope.length) / branchChecksScope.length).toFixed(2)) : 0,
        examples: deadBranchChecksScope.slice(0, 8).map((c) => `${c.mod}.${c.binding} -> ${c.targetCtor}`),
      },
      adtFields: {
        totalInScope: totalAdtFieldsAll,
        neverProjectedInScope: unprojectedAdtFieldsAll,
        neverProjectedPct: totalAdtFieldsAll ? Number(((100 * unprojectedAdtFieldsAll) / totalAdtFieldsAll).toFixed(2)) : 0,
        privateNonFfiTotal: totalAdtFieldsPrivate,
        privateNonFfiNeverProjected: unprojectedAdtFieldsPrivate,
        examples: deadFieldExamples,
      },
      recordFields: {
        distinctLabelsInScope: totalRecDistinctLabels,
        neverProjectedDistinctLabels: unprojectedRecDistinctLabels,
        literalOccurrencesInScope: totalRecFieldOccurrences,
        neverProjectedOccurrences: unprojectedRecFieldOccurrences,
        neverProjectedPct: totalRecFieldOccurrences ? Number(((100 * unprojectedRecFieldOccurrences) / totalRecFieldOccurrences).toFixed(2)) : 0,
        dynamicRecordOpsInReachable: dynamicRecordOpsCount,
        examples: unprojectedRecLabels,
      },
      chantier4AResidualCaseOfCase: {
        totalAllModules: residualCaseOfCase.length,
        totalInScope: residualFocus.length,
        bodySizeOver128All: residualCaseOfCase.filter((r) => r.bodySize > 128).length,
        bodySizeOver128InScope: residualFocus.filter((r) => r.bodySize > 128).length,
        examples: residualFocus.slice(0, 10),
      },
    };
  }

  return { addModule, summarize };
}

// =============================================================================
// CHANTIER 4A: 6 Isolated CaseHoisting vs RewriteDistBranchesLetBinding Probes
// =============================================================================
function runChantier4AProbes(pbo) {
  const { CoreFn: C, Convert, Semantics: Sem, Syntax: Syn, DataMap, DataSet, DataMaybe, DataTuple } = pbo.mods;
  const nothing = DataMaybe.Nothing.value;
  const just = (v) => new DataMaybe.Just(v);
  const ann = (type = nothing) => ({ span: C.emptySpan, type, meta: nothing, sourceUsage: nothing });
  const local = (name) => new C.ExprVar(ann(), new C.Qualified(nothing, name));
  const litInt = (n) => new C.ExprLit(ann(), new C.LitInt(n));
  const litBool = (b) => new C.ExprLit(ann(), new C.LitBoolean(b));
  const ctorApp = (name, args) => {
    let e = new C.ExprVar(ann(), new C.Qualified(just("Probe4A"), name));
    for (const a of args) e = new C.ExprApp(ann(), e, a);
    return e;
  };
  const fnCall = (name, ...args) => {
    let e = new C.ExprVar(ann(), new C.Qualified(just("Extern"), name));
    for (const a of args) e = new C.ExprApp(ann(), e, a);
    return e;
  };
  const binderCtor = (tyName, ctorName, subBinders) =>
    new C.BinderConstructor(
      { span: C.emptySpan, type: nothing, meta: just(new C.IsConstructor(C.SumType.value, ["value0"])), sourceUsage: nothing },
      new C.Qualified(just("Probe4A"), tyName),
      new C.Qualified(just("Probe4A"), ctorName),
      subBinders
    );
  const binderVar = (name) => new C.BinderVar(ann(), name);
  const binderNull = () => new C.BinderNull(ann());
  const letNonRec = (name, rhs, body) =>
    new C.ExprLet(ann(), [new C.NonRec(new C.Binding(ann(), name, rhs))], body);

  // Build an arbitrarily large opaque pure expression of ~N AST nodes referencing `v`.
  function makeLargeExpr(vName, sizeCalls) {
    let acc = local(vName);
    for (let i = 0; i < sizeCalls; i++) {
      acc = fnCall(`step${i}`, acc, litInt(i));
    }
    return acc;
  }

  const dataDecls = [
    {
      name: "Step",
      typeVars: [],
      constructors: [
        { name: "Loop", fields: [C.Int.value] },
        { name: "Done", fields: [C.Int.value] },
        { name: "Fail", fields: [C.Int.value] },
      ],
    },
  ];
  const ctorDecls = [
    new C.NonRec(new C.Binding(ann(), "Loop", new C.ExprConstructor(ann(), "Step", "Loop", ["value0"]))),
    new C.NonRec(new C.Binding(ann(), "Done", new C.ExprConstructor(ann(), "Step", "Done", ["value0"]))),
    new C.NonRec(new C.Binding(ann(), "Fail", new C.ExprConstructor(ann(), "Step", "Fail", ["value0"]))),
  ];

  function countNodeKinds(expr) {
    const counts = { opIsTag: 0, ctorSaturated: 0, branches: 0, lets: 0, externStepCalls: 0 };
    function walk(n) {
      if (!n || typeof n !== "object") return;
      if (n instanceof Syn.Typed) { walk(n.value1); return; }
      if (n instanceof Syn.TypeApp) { walk(n.value0); return; }
      if (n instanceof Syn.PrimOp && n.value0 instanceof Syn.Op1 && n.value0.value0 instanceof Syn.OpIsTag) counts.opIsTag++;
      if (n instanceof Syn.CtorSaturated) counts.ctorSaturated++;
      if (n instanceof Syn.Branch) counts.branches++;
      if (n instanceof Syn.Let) counts.lets++;
      if (n instanceof Syn.Var && n.value0.value0 instanceof DataMaybe.Just && n.value0.value0.value0 === "Extern" && n.value0.value1.startsWith("step")) {
        counts.externStepCalls++;
      }
      for (const v of Object.values(n)) {
        if (Array.isArray(v)) { for (const el of v) walk(el); }
        else if (v && typeof v === "object") walk(v);
      }
    }
    walk(expr);
    return counts;
  }

  function runProbe(name, description, expr) {
    Sem.__pboSetConfig(defaultPassConfig({ name: `probe:${name}`, enabled: { monomorphize: false } }));
    const mod = {
      name: "Probe4A",
      path: "Probe4A.purs",
      span: C.emptySpan,
      imports: [],
      exports: ["probe"],
      reExports: DataMap.empty,
      dataDecls,
      classDecls: [],
      foreign: DataMap.empty,
      comments: [],
      decls: [...ctorDecls, new C.NonRec(new C.Binding(ann(), "probe", expr))],
    };
    const options = {
      instantiateNeutral: Sem.instantiateNeutralType,
      analyzeCustom: () => () => nothing,
      currentModule: "Probe4A",
      currentLevel: 0,
      toLevel: DataMap.empty,
      implementations: DataMap.empty,
      moduleImplementations: DataMap.empty,
      optimizationSteps: [],
      directives: DataMap.empty,
      dataTypes: DataMap.empty,
      foreignSemantics: DataMap.empty,
      rewriteLimit: 100,
      traceIdents: DataSet.empty,
    };
    const res = Convert.toBackendModule(mod)(options);
    const stats = Sem.__pboGetStats();
    const binding = res.value1.bindings.flatMap((g) => g.bindings).find((b) => b.value0 === "probe");
    const counts = countNodeKinds(binding.value1);
    const fused = counts.opIsTag === 0 && counts.ctorSaturated === 0;
    return {
      name,
      description,
      fused,
      counts,
      distBranchesLetFires: stats.fires.distBranchesLet || 0,
      distBranchesLetBindingFires: stats.fires.distBranchesLetBinding || 0,
    };
  }

  const outerBranch = new C.ExprCase(ann(), [local("flag")], [
    new C.CaseAlternative([new C.BinderLit(ann(), new C.LitBoolean(true))], new C.Unconditional(ctorApp("Done", [fnCall("workA", local("x"))]))),
    new C.CaseAlternative([binderNull()], new C.Unconditional(ctorApp("Loop", [fnCall("workB", local("x"))]))),
  ]);

  const innerCaseSmall = (scrutName) =>
    new C.ExprCase(ann(), [local(scrutName)], [
      new C.CaseAlternative([binderCtor("Step", "Done", [binderVar("v")])], new C.Unconditional(fnCall("useDone", local("v")))),
      new C.CaseAlternative([binderCtor("Step", "Loop", [binderVar("v")])], new C.Unconditional(fnCall("useLoop", local("v")))),
      new C.CaseAlternative([binderCtor("Step", "Fail", [binderVar("v")])], new C.Unconditional(fnCall("useFail", local("v")))),
    ]);

  // Large consumer case (>128 AST nodes total across arms, disjoint tags!)
  const innerCaseLargeDisjoint = (scrutName) =>
    new C.ExprCase(ann(), [local(scrutName)], [
      new C.CaseAlternative([binderCtor("Step", "Done", [binderVar("v")])], new C.Unconditional(makeLargeExpr("v", 25))),
      new C.CaseAlternative([binderCtor("Step", "Loop", [binderVar("v")])], new C.Unconditional(makeLargeExpr("v", 25))),
      new C.CaseAlternative([binderCtor("Step", "Fail", [binderVar("v")])], new C.Unconditional(makeLargeExpr("v", 25))),
    ]);

  const wrapLam = (body) => new C.ExprAbs(ann(), "flag", new C.ExprAbs(ann(), "x", body));

  return [
    runProbe(
      "P1-tail-small",
      "Tail case-of-case on disjoint Step ctors (small consumer <= 128)",
      wrapLam(letNonRec("s", outerBranch, innerCaseSmall("s")))
    ),
    runProbe(
      "P2a-middle-large-cont-1use-y",
      "Middle case-of-case: small consumer (<=128), y used ONCE in large continuation (>128) -> inlineLet absorbs y before distBranchesLetBinding",
      wrapLam(letNonRec("s", outerBranch, letNonRec("y", innerCaseSmall("s"), makeLargeExpr("y", 45))))
    ),
    runProbe(
      "P2b-middle-large-cont-2use-y",
      "Middle case-of-case: small consumer (<=128), y used TWICE in large continuation (>128) -> y stays Let, distBranchesLetBinding fires",
      wrapLam(letNonRec("s", outerBranch, letNonRec("y", innerCaseSmall("s"), fnCall("pair", makeLargeExpr("y", 45), local("y")))))
    ),
    runProbe(
      "P3-large-consumer-disjoint",
      "Tail case-of-case where consumer has >128 AST nodes across disjoint arms (GRIN CaseHoisting handles without duplication)",
      wrapLam(letNonRec("s", outerBranch, innerCaseLargeDisjoint("s")))
    ),
    runProbe(
      "P4-intervening-independent-let",
      "Middle case-of-case with an independent `let z = workZ x` between outer Branch and consumer case + large continuation",
      wrapLam(
        letNonRec(
          "s",
          outerBranch,
          letNonRec("z", fnCall("workZ", local("x")), letNonRec("y", innerCaseSmall("s"), fnCall("combine", local("z"), makeLargeExpr("y", 45))))
        )
      )
    ),
    runProbe(
      "P5-nested-let-in-outer-arm",
      "Outer Branch arm wraps constructor in a local `let t = workA x in Done t` before consumer case",
      wrapLam(
        letNonRec(
          "s",
          new C.ExprCase(ann(), [local("flag")], [
            new C.CaseAlternative([new C.BinderLit(ann(), new C.LitBoolean(true))], new C.Unconditional(letNonRec("t", fnCall("workA", local("x")), ctorApp("Done", [local("t")])))),
            new C.CaseAlternative([binderNull()], new C.Unconditional(letNonRec("u", fnCall("workB", local("x")), ctorApp("Loop", [local("u")])))),
          ]),
          innerCaseSmall("s")
        )
      )
    ),
    runProbe(
      "P6-nested-outer-branch",
      "Nested 3-way Branch returning Done/Loop/Fail into middle consumer case + large continuation",
      wrapLam(
        letNonRec(
          "s",
          new C.ExprCase(ann(), [local("flag")], [
            new C.CaseAlternative([new C.BinderLit(ann(), new C.LitBoolean(true))], new C.Unconditional(ctorApp("Done", [local("x")]))),
            new C.CaseAlternative([binderNull()], new C.Unconditional(
              new C.ExprCase(ann(), [fnCall("check", local("x"))], [
                new C.CaseAlternative([new C.BinderLit(ann(), new C.LitBoolean(true))], new C.Unconditional(ctorApp("Loop", [local("x")]))),
                new C.CaseAlternative([binderNull()], new C.Unconditional(ctorApp("Fail", [local("x")]))),
              ])
            )),
          ]),
          letNonRec("y", innerCaseSmall("s"), makeLargeExpr("y", 45))
        )
      )
    ),
  ];
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  const pbo = await loadInstrumentedPbo();

  try {
    const results = { chantier3: [], chantier4AProbes: [] };

    if (!opts.probesOnly) {
      const corpus = compileCorpus();
      // 1. Multi-type ablation corpus (reachable mu tcorefn modules)
      {
        const corpusMods = loadReachableCoreFnModules(corpus.outMu, "Corpus.Main", pbo.mods);
        console.log(`=== Auditing Corpus 1: ablation-corpus (${corpusMods.length} reachable mu tcorefn modules) ===`);
        const col = createStreamingCollector(pbo.mods);
        optimizeModulesStreaming(corpusMods, pbo, col.addModule);
        results.chantier3.push(
          col.summarize("ablation-corpus (Corpus.*)", "Corpus."),
          col.summarize(`ablation-corpus (all ${corpusMods.length} reachable)`, null)
        );
      }

      // 2. purwgsl + embedded Mu self-host compiler (read-only /Users/0x1/Documents/htdocs/purwgsl/output)
      if (existsSync(PURWGSL_OUTPUT)) {
        console.log("=== Auditing Corpus 2: purwgsl + embedded Mu self-host compiler (read-only) ===");
        const { loaded, decodeErrors } = loadCoreFnDir(PURWGSL_OUTPUT, pbo.mods);
        console.log(`  Decoded ${loaded.length} modules (${decodeErrors} decode errors)`);
        const col = createStreamingCollector(pbo.mods);
        optimizeModulesStreaming(loaded, pbo, col.addModule);
        results.chantier3.push(
          col.summarize("mu self-host (Mu.*)", "Mu."),
          col.summarize("purwgsl compiler (Purwgsl.*)", "Purwgsl."),
          col.summarize("purwgsl workspace (all 469 modules)", null)
        );
      }

      // 3. Optional gopurs workspace (751 modules)
      if (opts.includeGopurs && existsSync(GOPURS_OUTPUT)) {
        console.log("=== Auditing Corpus 3: gopurs compiler workspace (read-only) ===");
        const { loaded, decodeErrors } = loadCoreFnDir(GOPURS_OUTPUT, pbo.mods);
        console.log(`  Decoded ${loaded.length} modules (${decodeErrors} decode errors)`);
        const col = createStreamingCollector(pbo.mods);
        optimizeModulesStreaming(loaded, pbo, col.addModule);
        results.chantier3.push(
          col.summarize("gopurs compiler (Gopurs.*)", "Gopurs."),
          col.summarize("gopurs workspace (all 751 modules)", null)
        );
      }
    }

    // 4. Chantier 4A isolated micro-probes
    console.log("=== Running Chantier 4A CaseHoisting vs RewriteDistBranchesLetBinding Probes ===");
    results.chantier4AProbes = runChantier4AProbes(pbo);

    console.log("\n=== Chantier 3 Summary ===");
    for (const r of results.chantier3) {
      console.log(
        `[${r.label}] mods=${r.modulesAudited} | deadCtors=${r.constructors.neverConstructedInScope}/${r.constructors.totalInScope} (privNonFfi=${r.constructors.privateNonFfiNeverConstructed}/${r.constructors.privateNonFfiTotal}) | deadBranches=${r.branchChecks.deadInScope}/${r.branchChecks.totalInScope} (${r.branchChecks.deadInScopePct}%) | unprojAdtFields=${r.adtFields.neverProjectedInScope}/${r.adtFields.totalInScope} (${r.adtFields.neverProjectedPct}%, privNonFfi=${r.adtFields.privateNonFfiNeverProjected}/${r.adtFields.privateNonFfiTotal}) | unprojRecFields=${r.recordFields.neverProjectedOccurrences}/${r.recordFields.literalOccurrencesInScope} (${r.recordFields.neverProjectedPct}%) | residualCaseOfCase=${r.chantier4AResidualCaseOfCase.totalInScope} (body>128: ${r.chantier4AResidualCaseOfCase.bodySizeOver128InScope})`
      );
    }

    console.log("\n=== Chantier 4A Micro-Probes ===");
    for (const p of results.chantier4AProbes) {
      console.log(
        `  [${p.fused ? "FUSED" : "ESCAPED"}] ${p.name.padEnd(32)} opIsTag=${p.counts.opIsTag} ctor=${p.counts.ctorSaturated} br=${p.counts.branches} distLet=${p.distBranchesLetFires} distLetBind=${p.distBranchesLetBindingFires} stepCalls=${p.counts.externStepCalls}`
      );
    }

    if (opts.jsonPath) {
      writeFileSync(opts.jsonPath, JSON.stringify(results, null, 2));
      console.log(`\nAudit JSON written to ${opts.jsonPath}`);
    }
  } finally {
    pbo.cleanup();
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch((err) => {
    console.error(err);
    process.exit(1);
  });
}
