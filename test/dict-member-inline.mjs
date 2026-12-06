// Run: node test/dict-member-inline.mjs [compiled-output-directory]
import assert from "node:assert/strict";
import { resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import test from "node:test";

const output = process.argv[2]
  ? resolve(process.argv[2])
  : fileURLToPath(new URL("../output/", import.meta.url));
const load = (name) => import(pathToFileURL(resolve(output, name, "index.js")));
const [C, S, Sem, Dir, Defs, Lazy, Maybe] = await Promise.all([
  "PureScript.Backend.Optimizer.CoreFn",
  "PureScript.Backend.Optimizer.Syntax",
  "PureScript.Backend.Optimizer.Semantics",
  "PureScript.Backend.Optimizer.Directives",
  "PureScript.Backend.Optimizer.Directives.Defaults",
  "Data.Lazy",
  "Data.Maybe",
].map(load));

const qual = (mod, name) => new C.Qualified(new Maybe.Just(mod), name);

test("default directives parse cleanly including quoted superclass properties", () => {
  const parsed = Dir.parseDirectiveFile(Defs.defaultDirectives);
  assert.deepStrictEqual(parsed.errors, [], "default directives must parse with zero errors");
});

test("evalRef forwards EvalLocal with trivial extern-app prefix while rejecting non-trivial prefixes", () => {
  const targetQual = qual("Fixture.Trans", "applyBox");
  const argQual = qual("Fixture.Id", "monadId");
  const calls = [];
  const fakeEnv = {
    evalExternSpine: _env => q => spine => {
      calls.push({ q, spine });
      if (q.value1 === "applyBox" && spine.length >= 2) {
        return new Maybe.Just(new Sem.NeutLit(new C.LitInt(42)));
      }
      return Maybe.Nothing.value;
    },
  };

  // Trivial prefix: let d = applyBox monadId in d.apply (forwarded to evalExternSpine)
  const localRef = new Sem.EvalLocal(new Maybe.Just("d"), 1);
  const trivialSem = Lazy.defer(() => new Sem.NeutApp(new Sem.NeutVar(targetQual), [new Sem.NeutVar(argQual)]));
  const resTrivial = Sem.evalAccessor(fakeEnv)(new Sem.SemRef(localRef, [], trivialSem))(new S.GetProp("apply"));
  assert.ok(resTrivial instanceof Sem.NeutLit && resTrivial.value0.value0 === 42, "trivial EvalLocal prefix must forward to evalExternSpine");
  assert.equal(calls.length, 1);

  // Non-trivial prefix: let d = applyBox (expensive 1) in d.apply MUST NOT forward (avoids work duplication)
  calls.length = 0;
  const expensiveArg = new Sem.NeutApp(new Sem.NeutVar(qual("Fixture", "expensive")), [new Sem.NeutLit(new C.LitInt(1))]);
  const nonTrivialSem = Lazy.defer(() => new Sem.NeutApp(new Sem.NeutVar(targetQual), [expensiveArg]));
  const resNonTrivial = Sem.evalAccessor(fakeEnv)(new Sem.SemRef(localRef, [], nonTrivialSem))(new S.GetProp("apply"));
  assert.ok(resNonTrivial instanceof Sem.SemRef, "non-trivial EvalLocal prefix must stay local without forwarding");
  assert.equal(calls.length, 0);
});
