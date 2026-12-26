module Corpus.Primitives where

import Prelude

import Control.Monad.ST as ST
import Control.Monad.ST.Ref as STRef
import Corpus.Types (Box(..), Color(..), Expr(..), ManualNum(..), Meter(..), Score(..), Step(..), Tag(..), Triple(..), WrappedScore(..), applyTwice, chooseBranch, digest, magicBool, magicInt, magicNum, magicStr, makeActiveToken, makeSubOp, makeUnaryOp, mapBox, pickColor, pipe3, readActiveTokenId, stepToMaybe, unboxSum)
import Data.Array as Array
import Data.Foldable (foldl)
import Data.Int as Int
import Data.Int.Bits ((.&.), (.|.), complement, shl, shr, xor, zshr)
import Data.Maybe (Maybe(..), fromMaybe)
import Data.Monoid.Additive (Additive(..))
import Data.Monoid.Dual (Dual(..))
import Data.Newtype (unwrap, wrap)
import Data.String.CodeUnits as SCU
import Data.Tuple (Tuple(..))
import Partial.Unsafe (unsafePartial)
import Record as Record
import Record.Builder as Builder
import Safe.Coerce (coerce)
import Type.Proxy (Proxy(..))

type DynInput =
  { seed :: Int
  , n :: Int
  , zero :: Number
  , negZero :: Number
  , nan :: Number
  , inf :: Number
  , flag :: Boolean
  , text :: String
  }

evalExpr :: Expr -> Number
evalExpr = case _ of
  LitIntE n -> toNum n
  LitNumE x -> x
  AddE a b -> evalExpr a + evalExpr b
  MulE a b -> evalExpr a * evalExpr b
  NegE a -> negate (evalExpr a)
  IfPosE c t f -> if evalExpr c > 0.0 then evalExpr t else evalExpr f
  where
  toNum 0 = 0.0
  toNum 1 = 1.0
  toNum 2 = 2.0
  toNum 3 = 3.0
  toNum k = if k < 0 then negate (toNum (negate k)) else 1.0 + toNum (k - 1)

testInts :: DynInput -> String
testInts inp =
  let
    a = inp.seed
    b = inp.n
    overflow = 2147483647 + (if inp.flag then 1 else 2)
    divMod1 = show (div (negate (a + 17)) 5) <> ":" <> show (mod (negate (a + 17)) 5)
    divMod2 = show (div (a + 17) 5) <> ":" <> show (mod (a + 17) 5)
    bits = ((a .&. 255) .|. (b `shl` 2)) `xor` (complement a `shr` 3) `xor` (negate a `zshr` 4)
    assoc = ((a + 1) + (b + 2)) + ((a + 3) + (b + 4))
    mulAssoc = ((a * 3) * 5) * (b + 2)
    negVal = negate a + negate (negate b)
    -- Int32 bottom (-2147483648), negate 0 sign check, div/mod edge cases
    intMinDyn = if inp.flag then (-2147483648) else (negate 2147483647 - 1)
    negMin = show (negate (-2147483648)) <> ":" <> show (negate intMinDyn)
    dynZeroInt = if inp.flag then 0 else a - a
    negZeroIntDig = digest (Int.toNumber (negate dynZeroInt))
    divModEdge = show (div intMinDyn (-1)) <> ":" <> show (mod intMinDyn (-1)) <> ":" <> show (div a 0) <> ":" <> show (mod a 0)
    -- Large Int mul non-associativity under JS (x * y) | 0 (products > 2^53)
    bigF = if inp.flag then 100000007 else 100000007 + 0
    mulLarge = show ((3 * bigF) * bigF) <> "/" <> show (3 * (bigF * bigF))
    -- Int subtraction non-associativity (catches M1 int-sub-assoc)
    subNonAssoc = show ((a - b) - (a + 3)) <> "/" <> show (a - (b - (a + 3))) <> "/" <> show (100 - (a - (b - 7)))
    -- Cross-module literal constants (exercises shouldInlineExternLiteral on tcorefn)
    extConst = show (a + magicInt) <> ":" <> magicStr <> ":" <> show magicBool
  in
    "int[" <> show overflow <> "," <> divMod1 <> "," <> divMod2 <> "," <> show bits <> "," <> show assoc <> "," <> show mulAssoc <> "," <> show negVal
      <> "|edge=" <> negMin <> "," <> negZeroIntDig <> "," <> divModEdge
      <> "|mulL=" <> mulLarge <> "|sub=" <> subNonAssoc <> "|ext=" <> extConst <> "]"

testNumbersIEEE754 :: DynInput -> String
testNumbersIEEE754 inp =
  let
    z = inp.zero
    nz = inp.negZero
    nan = inp.nan
    inf = inp.inf
    ninf = negate inf
    negZ = negate z
    negNZ = negate nz
    -- Signed zero preservation probes (including static negate 0.0 and 0.0 - z which MUST be +0.0)
    sNegZ = digest negZ
    sNegZLit = digest (negate 0.0)
    sNegNZ = digest negNZ
    sZeroSubZ = digest (0.0 - z)
    sZeroSubNZ = digest (0.0 - nz)
    sNegZeroSubZ = digest (nz - z)
    sSumPN = digest (z + nz)
    sSumNN = digest (nz + nz)
    sMulNZ = digest (nz * 5.0)
    sEqZero = show (z == nz)
    -- NaN probes (including negated inequalities: not (NaN < 0.0) == true, etc.)
    sNanOrd = show (nan == nan) <> "/" <> show (nan /= nan)
      <> "/" <> show (nan < 0.0) <> "/" <> show (nan <= 0.0) <> "/" <> show (nan > 0.0) <> "/" <> show (nan >= 0.0)
      <> "/" <> show (not (nan < 0.0)) <> "/" <> show (not (nan <= 0.0)) <> "/" <> show (not (nan > 0.0)) <> "/" <> show (not (nan >= 0.0))
      <> "/" <> show (compare nan 0.0)
    -- Direct `compare` GT pattern matches and manual newtype Ord delegation on NaN
    -- (must match official `purs` JS in ALL modes without magic-inliner waivers).
    cmpGtNan0 = case compare nan 0.0 of
      GT -> true
      _ -> false
    cmpNotGtNan0 = case compare nan 0.0 of
      GT -> false
      _ -> true
    cmpGt0Nan = case compare 0.0 nan of
      GT -> true
      _ -> false
    cmpGtNanNan = case compare nan nan of
      GT -> true
      _ -> false
    cmpGtZNz = case compare z nz of
      GT -> true
      _ -> false
    cmpGtNonTriv = case compare (nan + 0.0) (z + 0.0) of
      GT -> true
      _ -> false
    cmpGtInt = case compare inp.seed inp.n of
      GT -> true
      _ -> false
    cmpGtStr = case compare inp.text "m" of
      GT -> true
      _ -> false
    cmpGtBool = case compare inp.flag false of
      GT -> true
      _ -> false
    sNanCmp =
      show cmpGtNan0
        <> "/" <> show cmpNotGtNan0
        <> "/" <> show cmpGt0Nan
        <> "/" <> show cmpGtNanNan
        <> "/" <> show cmpGtZNz
        <> "/" <> show cmpGtNonTriv
        <> "/" <> show (ManualNum nan < ManualNum 0.0)
        <> "/" <> show (ManualNum nan <= ManualNum 0.0)
        <> "/" <> show (ManualNum nan > ManualNum 0.0)
        <> "/" <> show (ManualNum nan >= ManualNum 0.0)
        <> "/" <> show (ManualNum 1.0 <= ManualNum 2.0)
        <> "/" <> show (ManualNum 2.0 > ManualNum 1.0)
        <> "/" <> show (ManualNum z <= ManualNum nz)
        <> "/" <> show cmpGtInt
        <> "/" <> show cmpGtStr
        <> "/" <> show cmpGtBool
    sNanProp = digest (nan + 1.0) <> "/" <> digest (inf + ninf)
    sInfOrd = show (inf > 1.0e308) <> "/" <> show (ninf < -1.0e308)
    -- Strict IEEE-754 non-associativity probes: (1e16 + (-1e16)) + 1.0 == 1.0 vs 1e16 + ((-1e16) + 1.0) == 0.0
    big = if inp.flag then 1.0e16 else 1.0e16 + 0.0
    nonAssoc1L = (big + negate big) + 1.0
    nonAssoc1R = big + (negate big + 1.0)
    nonAssoc2L = (0.1 + 0.2) + 0.3
    nonAssoc2R = 0.1 + (0.2 + 0.3)
    nonAssocDiff = show (nonAssoc1L == nonAssoc1R) <> ":" <> show (nonAssoc2L == nonAssoc2R)
    -- Fold left-to-right order sensitivity on Numbers + cross-module Number literal
    xs = [ big, 1.0, negate big, 0.25, nz ]
    foldL = foldl (+) 0.0 xs + magicNum
  in
    "num[negZ=" <> sNegZ <> ",negZLit=" <> sNegZLit <> "," <> sNegNZ <> "," <> sZeroSubZ <> "," <> sZeroSubNZ <> "," <> sNegZeroSubZ <> "," <> sSumPN <> "," <> sSumNN <> "," <> sMulNZ <> "," <> sEqZero
      <> "|nanOrd=" <> sNanOrd <> "|nanCmp=" <> sNanCmp <> "|" <> sNanProp <> "|" <> sInfOrd
      <> "|" <> digest nonAssoc1L <> "/" <> digest nonAssoc1R <> "/" <> digest nonAssoc2L <> "/" <> digest nonAssoc2R <> "/" <> nonAssocDiff
      <> "|" <> digest foldL <> "]"

testStrings :: DynInput -> String
testStrings inp =
  let
    ascii = "hello"
    bmp = "café-αβγ"
    astral = "🚀𐐀"
    dyn = inp.text
    lens = show (SCU.length ascii) <> ":" <> show (SCU.length bmp) <> ":" <> show (SCU.length astral) <> ":" <> show (SCU.length dyn)
    cat = ((ascii <> "-") <> (bmp <> "-")) <> (astral <> ":" <> dyn)
    matched = case dyn of
      "alpha" -> 1
      "beta" -> 2
      "gamma" -> 3
      _ -> SCU.length (SCU.take 4 dyn) + SCU.length (SCU.drop 2 dyn)
  in
    "str[" <> lens <> "," <> show (SCU.length cat) <> "," <> show matched <> "," <> SCU.take 6 cat <> "]"

testBooleansAndShortCircuit :: DynInput -> String
testBooleansAndShortCircuit inp =
  let
    -- Verify short-circuiting with STRef side-effect counters.
    scResult = ST.run do
      ticks <- STRef.new 0
      let
        bump :: Boolean -> Boolean
        bump ret =
          -- Pure wrapper for branch decision; actual effect below
          ret
      let
        stepAnd a b = do
          if a then do
            _ <- STRef.modify (_ + 1) ticks
            pure b
          else pure false
        stepOr a b = do
          if a then pure true
          else do
            _ <- STRef.modify (_ + 1) ticks
            pure b
      r1 <- stepAnd false true
      r2 <- stepAnd inp.flag (not (not inp.flag))
      r3 <- stepOr true false
      r4 <- stepOr (not inp.flag) inp.flag
      c <- STRef.read ticks
      pure (show r1 <> "," <> show r2 <> "," <> show r3 <> "," <> show r4 <> ",ticks=" <> show c <> "," <> show (bump true))
    -- Nested boolean branches exercising simplifyCondBoolean / simplifyCondLiftAnd / simplifyCondRedundantElse
    p = inp.seed > 0
    q = inp.n > 2
    r = inp.flag
    b1 = if not (not p) then (if q then true else false) else false
    b2 = if p then true else q
    b3 = if p then 10 else if not p then 20 else 30
    b4 = if p then (if q then 1 else 9) else 9
    b5 = if r && p then (if q || not r then 7 else 8) else 9
    -- Explicit wildcard `case c of true -> false; _ -> true` exercising simplifyCondBoolean (catches flip-cond-bool)
    b6 = case p of
      true -> false
      _ -> true
    b7 = case r of
      true -> false
      _ -> true
  in
    "bool[" <> scResult <> "|" <> show b1 <> "," <> show b2 <> "," <> show b3 <> "," <> show b4 <> "," <> show b5 <> "," <> show b6 <> "," <> show b7 <> "]"

testRecordsAndBuilder :: DynInput -> String
testRecordsAndBuilder inp =
  let
    -- Unpacked local record (only projected & updated, never escapes)
    localRec =
      { id: inp.seed
      , weight: inp.negZero + 2.5
      , label: inp.text
      , active: inp.flag
      , tag: if inp.flag then Just (Rgb inp.seed 2 3) else Nothing
      , meta: { level: inp.n, bonus: 0.75 }
      }
    updated = localRec { id = localRec.id + 10, meta = localRec.meta { level = localRec.meta.level + 1 } }
    projected = show updated.id <> ":" <> digest updated.weight <> ":" <> updated.label <> ":" <> show updated.active <> ":" <> digest updated.tag <> ":" <> show updated.meta.level <> ":" <> digest updated.meta.bonus

    -- Record.get / Record.set / Record.modify + Record.Builder pipeline
    built = Builder.build
      ( Builder.insert (Proxy :: Proxy "k") (inp.seed * 2)
          <<< Builder.insert (Proxy :: Proxy "name") (inp.text <> "!")
          <<< Builder.insert (Proxy :: Proxy "ratio") (if inp.flag then 1.25 else -0.5)
          <<< Builder.insert (Proxy :: Proxy "temp") 999
      )
      {}
    transformed = Builder.build
      ( Builder.modify (Proxy :: Proxy "k") (_ + 5)
          <<< Builder.rename (Proxy :: Proxy "name") (Proxy :: Proxy "title")
          <<< Builder.delete (Proxy :: Proxy "temp")
      )
      built
    recOps =
      let
        r1 = Record.set (Proxy :: Proxy "k") (Record.get (Proxy :: Proxy "k") transformed + 1) transformed
      in
        show r1.k <> ":" <> r1.title <> ":" <> digest r1.ratio

    -- Escaping record stored in array so it cannot be scalar-unpacked
    escaping = [ { a: inp.seed, b: inp.text }, { a: inp.n, b: "tail" } ]
    escSum = foldl (\acc r -> acc + r.a + SCU.length r.b) 0 escaping
  in
    "rec[" <> projected <> "|" <> recOps <> "|esc=" <> show escSum <> "]"

testAdtAndCaseOfCase :: DynInput -> String
testAdtAndCaseOfCase inp =
  let
    -- Recursive Expr ADT
    expr = AddE (MulE (LitIntE 3) (LitNumE (if inp.flag then 2.5 else -1.5))) (IfPosE (LitIntE inp.seed) (NegE (LitNumE inp.negZero)) (LitIntE 4))
    exprVal = evalExpr expr

    -- Unpacked Box & Tuple across module boundary
    boxVal = unboxSum (mapBox (_ + 1) (_ * 2) (Box inp.seed inp.n))
    tupVal = case Tuple (inp.seed + 1) (Triple inp.n inp.flag inp.text) of
      Tuple x (Triple y fl s) -> x + y + (if fl then 10 else 0) + SCU.length s

    -- Case-of-case in tail position (RewriteDistBranchesLet)
    stepVal =
      let
        st =
          if inp.seed > 5 then Done (inp.seed + 1)
          else if inp.seed == 0 then FailStep "zero"
          else Loop (inp.seed + 2)
      in
        case st of
          Done v -> v * 3
          Loop v -> v * 2
          FailStep msg -> negate (SCU.length msg)

    -- Case-of-case in middle position before a non-trivial continuation (RewriteDistBranchesLetBinding)
    midStep =
      let
        mb = chooseBranch inp.flag inp.seed
        extracted = case mb of
          Just v -> v * 2 + 1
          Nothing -> inp.n * 3
        -- Non-trivial continuation after extracted
        adjusted = if extracted > 10 then extracted - 4 else extracted + 7
        tagged = show adjusted <> "/" <> show (adjusted * 2 + inp.n)
      in
        tagged

    -- Multi-stage Step -> Maybe -> Int
    chained = fromMaybe (-99) (stepToMaybe (if inp.flag then Done (inp.seed + 100) else Loop inp.n))
    tok = readActiveTokenId (makeActiveToken inp.seed inp.text)

    -- Local array literal indexed multiple times via unsafeIndex (exercises unpackArray & catches M3)
    unpackArrVal =
      let
        arr = [ inp.seed + 11, inp.n * 5 + 3, inp.seed - inp.n + 29 ]
      in
        unsafePartial (Array.unsafeIndex arr 0) * 100
          + unsafePartial (Array.unsafeIndex arr 1) * 10
          + unsafePartial (Array.unsafeIndex arr 2)

    -- Same-scrutinee and multi-scrutinee OpIsTag branches (exercises condIsTag & catches M4)
    cRed = pickColor (inp.seed * 4)
    cGreen = pickColor (inp.seed * 4 + 1)
    cDyn = pickColor inp.seed
    sameScrut = case cDyn of
      Red -> false
      Green -> true
      _ -> false
    multiScrut1 = case cRed of
      Red -> false
      _ -> case cGreen of
        Green -> true
        _ -> false
    multiScrut2 = case cDyn of
      Red -> false
      _ -> case cGreen of
        Green -> true
        _ -> false
    tagChecks = show sameScrut <> "/" <> show multiScrut1 <> "/" <> show multiScrut2
  in
    "adt[" <> digest exprVal <> "," <> show boxVal <> "," <> show tupVal <> "," <> show stepVal <> "," <> midStep <> "," <> show chained <> "," <> show tok
      <> "|arr=" <> show unpackArrVal <> "|tag=" <> tagChecks <> "]"

testNewtypes :: DynInput -> String
testNewtypes inp =
  let
    m1 = Meter (if inp.flag then 3.5 else inp.negZero)
    m2 = wrap (unwrap m1 + 1.5) :: Meter
    ws = WrappedScore (Score (inp.seed + 7))
    rawInt = coerce ws :: Int
    Tag t = Tag (inp.text <> "_nt")
    Additive addSum = Additive inp.seed <> Additive inp.n <> Additive 10
    Dual dualStr = Dual "A" <> Dual "B" <> Dual "C"
  in
    "nt[" <> digest m2 <> "," <> show rawInt <> "," <> t <> "," <> show addSum <> "," <> dualStr <> "]"

testEscapingClosuresAndMutualRec :: DynInput -> String
testEscapingClosuresAndMutualRec inp =
  let
    k = inp.seed
    -- Escaping closures stored in an array and called dynamically
    fns :: Array (Int -> Int)
    fns =
      [ \x -> x + k
      , \x -> x * 2 - k
      , applyTwice (\x -> x + 3)
      , pipe3 (_ + 1) (_ * 2) (_ - k)
      ]
    applied = Array.mapWithIndex (\i f -> f (inp.n + i)) fns
    closureSum = foldl (+) 0 applied

    -- Mutually recursive local LetRec
    isEven :: Int -> Boolean
    isEven 0 = true
    isEven m = if m < 0 then isEven (negate m) else isOdd (m - 1)

    isOdd :: Int -> Boolean
    isOdd 0 = false
    isOdd m = if m < 0 then isOdd (negate m) else isEven (m - 1)

    -- 3-state mutually recursive automaton
    stateA :: Int -> Int -> Int
    stateA 0 acc = acc
    stateA steps acc = stateB (steps - 1) (acc + 1)

    stateB :: Int -> Int -> Int
    stateB 0 acc = acc * 2
    stateB steps acc = stateC (steps - 1) (acc + 3)

    stateC :: Int -> Int -> Int
    stateC 0 acc = acc + 5
    stateC steps acc = stateA (steps - 1) (acc + 2)

    -- Escaping non-eta-reducible vs valid eta-reducible lambdas on non-inlined factories.
    -- Stored in arrays so lambdas do not beta-reduce before shouldEtaReduce runs
    -- (exercises etaReduce in Corpus.Primitives & catches M2 eta-drop-arg-check).
    etaUnaryFns :: Array (Int -> Int)
    etaUnaryFns =
      [ let f = makeUnaryOp inp.seed in \x -> f (inp.n + 3)
      , let g = makeUnaryOp (inp.seed + 1) in \x -> g x
      ]

    etaFns :: Array (Int -> Int -> Int)
    etaFns =
      [ let f = makeSubOp inp.seed in \x y -> f y x
      , let g = makeSubOp (inp.seed + 1) in \x y -> g x y
      ]

    etaUnaryVals = Array.mapWithIndex (\i fn -> fn (inp.n + 50 + i)) etaUnaryFns
    etaVals = Array.mapWithIndex (\i fn -> fn (inp.n + 10 + i) (inp.seed + 2)) etaFns
    etaCheck = show etaUnaryVals <> "/" <> show etaVals

    mVal = show (isEven (inp.n + 4)) <> ":" <> show (isOdd (inp.n + 4)) <> ":" <> show (stateA (inp.n + 5) inp.seed)
  in
    "clo[" <> show closureSum <> "|" <> mVal <> "|eta=" <> etaCheck <> "]"
