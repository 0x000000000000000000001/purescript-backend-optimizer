module Corpus.Types where

import Prelude

import Data.Either (Either(..))
import Data.Maybe (Maybe(..))
import Data.Newtype (class Newtype)

data Color
  = Red
  | Green
  | Blue
  | Rgb Int Int Int

derive instance Eq Color

data Expr
  = LitIntE Int
  | LitNumE Number
  | AddE Expr Expr
  | MulE Expr Expr
  | NegE Expr
  | IfPosE Expr Expr Expr

data Step a b
  = Loop a
  | Done b
  | FailStep String

data Box a b = Box a b

data Triple a b c = Triple a b c

-- Private-style ADT with an extra constructor and field to exercise
-- constructor/field usage analysis alongside active branches.
data AuditToken
  = ActiveToken Int String
  | LegacyToken Int Number Boolean
  | UnusedToken String

newtype Meter = Meter Number
derive instance Newtype Meter _

-- Manual newtype Ord delegating to `compare @Number` (exercises primOrdOperator/
-- primOrdImplOperator GT lowering on NaN without matching `ordNumber` directly).
newtype ManualNum = ManualNum Number
derive newtype instance Eq ManualNum
instance Ord ManualNum where
  compare (ManualNum a) (ManualNum b) = compare a b

newtype Tag = Tag String
derive instance Newtype Tag _

newtype Score = Score Int
derive instance Newtype Score _

newtype WrappedScore = WrappedScore Score
derive instance Newtype WrappedScore _

class Digest a where
  digest :: a -> String

instance Digest Int where
  digest n = "I:" <> show n

instance Digest Number where
  digest x
    | x /= x = "N:NaN"
    | x == 0.0 && (1.0 / x) < 0.0 = "N:-0.0"
    | x == 0.0 = "N:0.0"
    | otherwise = "N:" <> show x

instance Digest String where
  digest s = "S:" <> s

instance Digest Boolean where
  digest true = "B:true"
  digest false = "B:false"

instance Digest Color where
  digest Red = "C:Red"
  digest Green = "C:Green"
  digest Blue = "C:Blue"
  digest (Rgb r g b) = "C:Rgb(" <> show r <> "," <> show g <> "," <> show b <> ")"

instance Digest a => Digest (Maybe a) where
  digest Nothing = "M:Nothing"
  digest (Just x) = "M:Just(" <> digest x <> ")"

instance (Digest a, Digest b) => Digest (Either a b) where
  digest (Left a) = "E:Left(" <> digest a <> ")"
  digest (Right b) = "E:Right(" <> digest b <> ")"

instance Digest Meter where
  digest (Meter x) = "Meter(" <> digest x <> ")"

instance Digest Score where
  digest (Score n) = "Score(" <> show n <> ")"

applyTwice :: forall a. (a -> a) -> a -> a
applyTwice f x = f (f x)

pipe3 :: forall a b c d. (a -> b) -> (b -> c) -> (c -> d) -> a -> d
pipe3 f g h x = h (g (f x))

mapBox :: forall a b c d. (a -> c) -> (b -> d) -> Box a b -> Box c d
mapBox f g (Box a b) = Box (f a) (g b)

unboxSum :: Box Int Int -> Int
unboxSum (Box a b) = a + b

stepToMaybe :: forall a b. Step a b -> Maybe b
stepToMaybe = case _ of
  Done b -> Just b
  Loop _ -> Nothing
  FailStep _ -> Nothing

chooseBranch :: Boolean -> Int -> Maybe Int
chooseBranch flag x =
  if flag then Just (x + 10) else Nothing

makeActiveToken :: Int -> String -> AuditToken
makeActiveToken n s = ActiveToken n s

readActiveTokenId :: AuditToken -> Int
readActiveTokenId = case _ of
  ActiveToken n _ -> n
  LegacyToken n _ _ -> n + 100
  UnusedToken _ -> -1

-- Cross-module literal constants exercising shouldInlineExternLiteral (including on typed tcorefn).
magicInt :: Int
magicInt = 42

magicNum :: Number
magicNum = 1.5

magicStr :: String
magicStr = "const-str"

magicBool :: Boolean
magicBool = true

-- Non-trivial top-level recursive factories returning 1-arg and 2-arg closures
-- (never inlined so `let f = makeUnaryOp k in \x -> f constArg` and `\x -> g x`
-- reach shouldEtaReduce).
makeUnaryOp :: Int -> Int -> Int
makeUnaryOp k =
  if k > 100000 then
    makeUnaryOp (k - 1)
  else
    \x -> x * 7 + (if k < 0 then k + 2 else k + 3)

makeSubOp :: Int -> Int -> Int -> Int
makeSubOp k =
  if k > 100000 then
    makeSubOp (k - 1)
  else
    \x y -> (x * 7 - y * 3) + (if k < 0 then k + 2 else k + 3)

pickColor :: Int -> Color
pickColor k =
  case mod k 4 of
    0 -> Red
    1 -> Green
    2 -> Blue
    _ -> Rgb k (k + 1) (k + 2)
