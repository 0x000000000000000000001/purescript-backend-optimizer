module Corpus.Main where

import Prelude

import Corpus.EffectsAndAbstractions (testMTL, testOptics, testRowToList, testSTArrayAndAliasing, testStreamsAndExistentialFold, testTryCatch)
import Corpus.Primitives (DynInput, testAdtAndCaseOfCase, testBooleansAndShortCircuit, testEscapingClosuresAndMutualRec, testInts, testNewtypes, testNumbersIEEE754, testRecordsAndBuilder, testStrings)
import Data.Array as Array
import Effect (Effect)
import Effect.Console (log)

runDynamic :: DynInput -> Effect (Array String)
runDynamic inp = do
  tc <- testTryCatch inp
  pure
    [ testInts inp
    , testNumbersIEEE754 inp
    , testStrings inp
    , testBooleansAndShortCircuit inp
    , testRecordsAndBuilder inp
    , testAdtAndCaseOfCase inp
    , testNewtypes inp
    , testEscapingClosuresAndMutualRec inp
    , testSTArrayAndAliasing inp
    , tc
    , testRowToList inp
    , testMTL inp
    , testOptics inp
    , testStreamsAndExistentialFold inp
    ]

staticInputA :: DynInput
staticInputA =
  { seed: 7
  , n: 5
  , zero: 0.0
  , negZero: (-1.0) * 0.0
  , nan: 0.0 / 0.0
  , inf: 1.0 / 0.0
  , flag: true
  , text: "alpha"
  }

staticInputB :: DynInput
staticInputB =
  { seed: -4
  , n: 3
  , zero: 0.0
  , negZero: (-1.0) * 0.0
  , nan: 0.0 / 0.0
  , inf: 1.0 / 0.0
  , flag: false
  , text: "delta-é🚀"
  }

runStatic :: Effect (Array String)
runStatic = do
  a <- runDynamic staticInputA
  b <- runDynamic staticInputB
  pure (a <> b)

main :: Effect Unit
main = do
  out <- runStatic
  log (Array.intercalate "\n" out)
