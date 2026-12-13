-- | Directives par Défaut (Defaults.purs)
-- | Contient la liste des annotations magiques de compilation appliquées par défaut aux fonctions de la bibliothèque standard (ex: forcer l'inlining de la fonction id ou de certains opérateurs arithmétiques critiques) avant même d'analyser le code utilisateur.

module PureScript.Backend.Optimizer.Directives.Defaults where

defaultDirectives :: String
defaultDirectives =
  """
  -- Prelude

  Control.Applicative.liftA1 arity=1
  Control.Applicative.when arity=1
  Control.Applicative.unless arity=1
  Control.Applicative.applicativeFn.pure arity=1
  Control.Applicative.applicativeArray.pure arity=1

  Control.Apply.applyFirst arity=1
  Control.Apply.applySecond arity=1
  Control.Apply.lift2 arity=1
  Control.Apply.lift3 arity=1
  Control.Apply.lift4 arity=1
  Control.Apply.lift5 arity=1
  Control.Apply.applyFn.apply arity=2

  Control.Bind.bindFlipped arity=1
  Control.Bind.join arity=1
  Control.Bind.composeKleisli arity=1
  Control.Bind.composeKleisliFlipped arity=1
  Control.Bind.ifM arity=1
  Control.Bind.bindFn arity=2
  Control.Bind.discard arity=1

  Control.Category.categoryFn.identity always

  Data.Ring.negate always
  Data.Ring.sub always
  Data.Ring.ringInt always
  Data.Ring.ringNumber always
  Test.Polymorphism.intMonoidish always
  Test.Polymorphism.polyLoop always
  Test.Polymorphism.polyLoop1 always
  Data.Semiring.add always
  Data.Semiring.mul always
  Data.Semiring.zero always
  Data.Semiring.one always
  Data.Semiring.semiringInt always
  Data.Semiring.semiringNumber always
  Data.Ord.compare always
  Data.Ord.lessThan always
  Data.Ord.greaterThan always
  Data.Ord.lessThanOrEq always
  Data.Ord.greaterThanOrEq always
  Data.Ord.ordInt always
  Data.Eq.eq always
  Data.Eq.notEq always
  Data.Eq.eqInt always

  Test.RBTree.lessThan always
  Test.RBTree.greaterThan always
  Test.RBTree.max always

  Test.LazyEvaluation.force always
  Test.LazyEvaluation.defer always

  Control.Monad.ap arity=1
  Control.Monad.lift1 arity=1
  Control.Monad.whenM arity=1
  Control.Monad.unlessM arity=1

  Control.Semigroupoid.semigroupoidFn.compose arity=2

  Data.Array.ST.freeze arity=1
  Data.Array.ST.length arity=1
  Data.Array.ST.pop arity=1
  Data.Array.ST.poke arity=3
  Data.Array.ST.peek arity=2
  Data.Array.ST.pushAll arity=2
  Data.Array.ST.push arity=2
  Data.Array.ST.thaw arity=1
  Data.Array.ST.toAssocArray arity=1
  Data.Array.ST.shift arity=1
  Data.Array.ST.unsafeFreeze arity=1
  Data.Array.ST.unsafeThaw arity=1
  Data.Array.ST.unshift arity=2
  Data.Array.ST.unshiftAll arity=2

  Data.Boolean.otherwise always

  Data.Bounded.boundedRecordCons arity=5
  Data.Bounded.boundedRecord arity=2

  Data.Bounded.Generic.genericBottom arity=1
  Data.Bounded.Generic.genericBottom' arity=1
  Data.Bounded.Generic.genericBottomNoArguments.genericBottom' always
  Data.Bounded.Generic.genericBottomArgument.genericBottom' arity=1
  Data.Bounded.Generic.genericBottomSum.genericBottom' arity=1
  Data.Bounded.Generic.genericBottomProduct.genericBottom' arity=2
  Data.Bounded.Generic.genericBottomConstructor.genericBottom' arity=1
  Data.Bounded.Generic.genericTop arity=1
  Data.Bounded.Generic.genericTop' arity=1
  Data.Bounded.Generic.genericTopNoArguments.genericTop' always
  Data.Bounded.Generic.genericTopArgument.genericTop' arity=1
  Data.Bounded.Generic.genericTopSum.genericTop' arity=1
  Data.Bounded.Generic.genericTopProduct.genericTop' arity=2
  Data.Bounded.Generic.genericTopConstructor.genericTop' arity=1

  Data.DivisionRing.leftDiv arity=1
  Data.DivisionRing.rightDiv arity=1
  Data.DivisionRing.divisionringNumber.recip arity=1

  Data.Eq.notEq arity=1
  Data.Eq.eqArray never
  Data.Eq.eqRec arity=2
  Data.Eq.eqRowCons arity=4
  Data.Eq.notEq1 arity=1

  Data.Eq.Generic.genericEq never
  Data.Eq.Generic.genericEqSum never
  Data.Eq.Generic.genericEqConstructor never
  Data.Eq.Generic.genericEqProduct never
  Data.Eq.Generic.genericEqArgument never
  Data.Eq.Generic.genericEqNoArguments never

  Data.Ord.Generic.genericCompare never
  Data.Ord.Generic.genericOrdSum never
  Data.Ord.Generic.genericOrdConstructor never
  Data.Ord.Generic.genericOrdProduct never
  Data.Ord.Generic.genericOrdArgument never
  Data.Ord.Generic.genericOrdNoArguments never

  Data.Show.Generic.genericShow never
  Data.Show.Generic.genericShowSum never
  Data.Show.Generic.genericShowConstructor never
  Data.Show.Generic.genericShowArgsProduct never
  Data.Show.Generic.genericShowArgsArgument never
  Data.Show.Generic.genericShowArgsNoArguments never

  -- Monad transformers & newtype monads (acyclic method/function directives only;
  -- omit apply*T/monad*T InlineRef to avoid the ap/Monad/Bind superclass cycle)
  Data.Identity.functorIdentity.map always
  Data.Identity.applicativeIdentity.pure always
  Data.Identity.bindIdentity.bind always
  Data.Monoid.Endo.semigroupEndo (..).append arity=2
  Data.Monoid.Endo.monoidEndo (..).mempty always
  Effect.Class.liftEffect arity=1
  Effect.Class.monadEffectEffect.liftEffect always
  Effect.functorEffect.map arity=2
  Effect.applicativeEffect.pure arity=1
  Effect.bindEffect.bind arity=2
  Control.Applicative.pure arity=1
  Control.Bind.bind arity=1
  Control.Monad.State.Class.state arity=1
  Control.Monad.State.Class.get arity=1
  Control.Monad.State.Class.gets arity=1
  Control.Monad.State.Class.put arity=1
  Control.Monad.State.Class.modify arity=1
  Control.Monad.State.Class.modify_ arity=1
  Control.Monad.Reader.Class.ask arity=1
  Control.Monad.Reader.Class.asks arity=1
  Control.Monad.Reader.Class.local arity=1
  Control.Monad.Writer.Class.tell arity=1
  Control.Monad.Error.Class.throwError arity=1
  Control.Monad.Error.Class.catchError arity=1
  Control.Monad.State.Trans.runStateT arity=1
  Control.Monad.State.Trans.evalStateT arity=2
  Control.Monad.State.Trans.execStateT arity=2
  Control.Monad.State.Trans.functorStateT (..).map arity=2
  Control.Monad.State.Trans.applyStateT (..)."Functor0" always
  Control.Monad.State.Trans.applyStateT (..).apply arity=2
  Control.Monad.State.Trans.applicativeStateT arity=1
  Control.Monad.State.Trans.applicativeStateT (..).pure arity=1
  Control.Monad.State.Trans.bindStateT arity=1
  Control.Monad.State.Trans.bindStateT (..).bind arity=2
  Control.Monad.State.Trans.monadStateT arity=1
  Control.Monad.State.Trans.monadStateStateT (..).state arity=1
  Control.Monad.State.Trans.monadEffectState (..).liftEffect arity=1
  Control.Monad.State.Trans.monadThrowStateT arity=1
  Control.Monad.State.Trans.monadThrowStateT (..).throwError arity=1
  Control.Monad.State.Trans.monadErrorStateT arity=1
  Control.Monad.State.Trans.monadErrorStateT (..).catchError arity=2
  Control.Monad.State.Trans.monadAskStateT (..).ask always
  Control.Monad.State.Trans.monadReaderStateT (..).local arity=2
  Control.Monad.Reader.Trans.runReaderT arity=1
  Control.Monad.Reader.Trans.functorReaderT (..).map arity=2
  Control.Monad.Reader.Trans.applyReaderT (..)."Functor0" always
  Control.Monad.Reader.Trans.applyReaderT (..).apply arity=2
  Control.Monad.Reader.Trans.applicativeReaderT arity=1
  Control.Monad.Reader.Trans.applicativeReaderT (..).pure arity=1
  Control.Monad.Reader.Trans.bindReaderT arity=1
  Control.Monad.Reader.Trans.bindReaderT (..).bind arity=2
  Control.Monad.Reader.Trans.monadReaderT arity=1
  Control.Monad.Reader.Trans.monadAskReaderT (..).ask always
  Control.Monad.Reader.Trans.monadReaderReaderT (..).local arity=2
  Control.Monad.Reader.Trans.monadStateReaderT (..).state arity=1
  Control.Monad.Reader.Trans.monadEffectReader (..).liftEffect arity=1
  Control.Monad.Except.Trans.runExceptT arity=1
  Control.Monad.Except.Trans.functorExceptT (..).map arity=2
  Control.Monad.Except.Trans.applyExceptT (..)."Functor0" always
  Control.Monad.Except.Trans.applyExceptT (..).apply arity=2
  Control.Monad.Except.Trans.applicativeExceptT arity=1
  Control.Monad.Except.Trans.applicativeExceptT (..).pure arity=1
  Control.Monad.Except.Trans.bindExceptT arity=1
  Control.Monad.Except.Trans.bindExceptT (..).bind arity=2
  Control.Monad.Except.Trans.monadExceptT arity=1
  Control.Monad.Except.Trans.monadThrowExceptT arity=1
  Control.Monad.Except.Trans.monadThrowExceptT (..).throwError arity=1
  Control.Monad.Except.Trans.monadErrorExceptT arity=1
  Control.Monad.Except.Trans.monadErrorExceptT (..).catchError arity=2
  Control.Monad.Except.Trans.monadStateExceptT (..).state arity=1
  Control.Monad.Writer.Trans.runWriterT arity=1
  Control.Monad.Writer.Trans.execWriterT arity=2
  Control.Monad.Writer.Trans.functorWriterT (..).map arity=2
  Control.Monad.Writer.Trans.applyWriterT (..)."Functor0" always
  Control.Monad.Writer.Trans.applyWriterT (..).apply arity=2
  Control.Monad.Writer.Trans.applicativeWriterT arity=1
  Control.Monad.Writer.Trans.applicativeWriterT (..).pure arity=1
  Control.Monad.Writer.Trans.bindWriterT arity=1
  Control.Monad.Writer.Trans.bindWriterT (..).bind arity=2
  Control.Monad.Writer.Trans.monadWriterT arity=1
  Control.Monad.Writer.Trans.monadTellWriterT (..).tell arity=1

  Data.EuclideanRing.gcd arity=4
  Data.EuclideanRing.lcm arity=4

  Data.Generic.Rep.showSum.show arity=2
  Data.Generic.Rep.showProduct.show arity=2
  Data.Generic.Rep.showConstructor.show arity=2
  Data.Generic.Rep.showArgument.show arity=1
  Data.Generic.Rep.repOf arity=1

  Data.Function.flip arity=1
  Data.Function.const arity=1
  Data.Function.apply arity=2
  Data.Function.applyFlipped arity=2
  Data.Function.on arity=2

  Data.Functor.mapFlipped arity=1
  Data.Functor.void arity=1
  Data.Functor.voidRight arity=1
  Data.Functor.voidLeft arity=1
  Data.Functor.flap arity=1

  Data.HeytingAlgebra.heytingAlgebraBoolean.implies arity=2
  Data.HeytingAlgebra.heytingAlgebraFunction arity=1
  Data.HeytingAlgebra.heytingAlgebraRecord arity=2
  Data.HeytingAlgebra.heytingAlgebraRecordCons arity=4

  Data.HeytingAlgebra.Generic.genericHeytingAlgebraArgument arity=1
  Data.HeytingAlgebra.Generic.genericHeytingAlgebraProduct arity=2
  Data.HeytingAlgebra.Generic.genericHeytingAlgebraConstructor arity=1
  Data.HeytingAlgebra.Generic.genericFF arity=1
  Data.HeytingAlgebra.Generic.genericTT arity=1
  Data.HeytingAlgebra.Generic.genericImplies arity=1
  Data.HeytingAlgebra.Generic.genericConj arity=1
  Data.HeytingAlgebra.Generic.genericDisj arity=1
  Data.HeytingAlgebra.Generic.genericNot arity=1

  Data.Monoid.guard arity=2
  Data.Monoid.monoidRecordCons arity=4

  Data.Ord.comparing arity=2
  Data.Ord.ordRecordCons arity=4

  Data.Semigroup.semigroupFn.append arity=2
  Data.Semigroup.semigroupRecordCons arity=4

  Data.Show.showArray arity=1
  Data.Show.showRecord never
  Data.Show.showRecordFieldsCons never
  Data.Show.showRecordFieldsConsNil never
  Data.Show.showRecordFieldsNil never
  Data.Foldable.foldM never
  Control.Monad.Rec.Class.monadRecEither.tailRecM never
  Control.Monad.Rec.Class.monadRecMaybe.tailRecM never
  Control.Monad.Rec.Class.monadRecIdentity.tailRecM never
  Effect.Exception.try never
  Data.List.filter never
  Data.List.reverse never
  Data.List.zipWith never
  Data.List.Types.listMap never
  Data.List.Types.foldableList.foldl never
  Foreign.Object.filter never
  Foreign.Object.filterWithKey never

  Control.Monad.ST.Internal.modify arity=2
  Effect.applyEffect.apply arity=2
  Record.get arity=3
  Record.set arity=4
  Record.modify arity=4
  Record.insert arity=4
  Record.delete arity=3
  Record.Builder.build arity=1
  Record.Builder.rename arity=8
  """
