module Corpus.EffectsAndAbstractions where

import Prelude

import Control.Monad.Except (ExceptT, catchError, runExceptT, throwError)
import Control.Monad.Reader (ReaderT, ask, runReaderT)
import Control.Monad.ST as ST
import Control.Monad.ST.Ref as STRef
import Control.Monad.State (StateT, get, modify_, runStateT)
import Corpus.Primitives (DynInput)
import Corpus.Types (class Digest, Color(..), digest)
import Data.Array as Array
import Data.Array.ST as STArray
import Data.Either (Either(..))
import Data.Exists (Exists, mkExists, runExists)
import Data.Foldable (foldl)
import Data.Identity (Identity)
import Data.Lens (Lens', lens, over, set, traversed, view)
import Data.Lens.Prism.Maybe (_Just)
import Data.Lens.Record (prop)
import Data.Maybe (Maybe(..), fromMaybe)
import Data.Newtype (class Newtype, unwrap)
import Data.Symbol (class IsSymbol, reflectSymbol)
import Data.Traversable (traverse)
import Data.Tuple (Tuple(..))
import Effect (Effect)
import Effect.Exception as Exception
import Effect.Ref as Ref
import Prim.Row as Row
import Prim.RowList as RL
import Record as Record
import Record.Builder as Builder
import Type.Proxy (Proxy(..))

-- 1. STArray & STRef aliasing + multi-type mutation order
testSTArrayAndAliasing :: DynInput -> String
testSTArrayAndAliasing inp = ST.run do
  -- Int STArray with explicit aliasing
  arr1 <- STArray.new
  _ <- STArray.push inp.seed arr1
  _ <- STArray.push (inp.seed + 1) arr1
  _ <- STArray.push (inp.seed + 2) arr1
  let alias1 = arr1
  _ <- STArray.poke 1 (inp.n * 10) alias1
  v1 <- STArray.peek 1 arr1
  _ <- STArray.poke 2 (fromMaybe 0 v1 + 7) arr1
  frozenInt <- STArray.freeze alias1

  -- Number STArray with IEEE-754 signed zero / NaN preservation
  arrNum <- STArray.thaw [ inp.negZero, 1.5, inp.nan, 2.25 ]
  let aliasNum = arrNum
  _ <- STArray.poke 1 (inp.negZero * 3.0) aliasNum
  frozenNum <- STArray.unsafeFreeze arrNum

  -- String STArray
  arrStr <- STArray.thaw [ inp.text, "mid" ]
  _ <- STArray.push "end" arrStr
  _ <- STArray.poke 0 (inp.text <> "!") arrStr
  frozenStr <- STArray.freeze arrStr

  -- Record STArray
  arrRec <- STArray.thaw [ { k: inp.seed, v: 0.5 }, { k: inp.n, v: 1.5 } ]
  let aliasRec = arrRec
  _ <- STArray.poke 0 { k: inp.seed + 100, v: inp.negZero } aliasRec
  frozenRec <- STArray.freeze arrRec

  -- STRef aliasing and strict sequencing
  r1 <- STRef.new 10
  let r2 = r1
  _ <- STRef.modify (_ + inp.seed) r1
  a <- STRef.read r2
  _ <- STRef.write (a * 2) r2
  b <- STRef.read r1

  let
    sInt = show frozenInt
    sNum = Array.intercalate "," (map digest frozenNum)
    sStr = Array.intercalate "|" frozenStr
    sRec = Array.intercalate ";" (map (\r -> show r.k <> ":" <> digest r.v) frozenRec)
  pure ("st[" <> sInt <> "|" <> sNum <> "|" <> sStr <> "|" <> sRec <> "|ref=" <> show a <> "/" <> show b <> "]")

-- 2. try / catch with side-effects before exception in branches and loops
testTryCatch :: DynInput -> Effect String
testTryCatch inp = do
  counter <- Ref.new 0
  let
    runLoop i
      | i >= 5 = pure "completed"
      | otherwise = do
          Ref.modify_ (_ + (i + 1)) counter
          if i == 2 && inp.flag then
            Exception.throw ("boom@" <> show i <> ":" <> show inp.seed)
          else
            runLoop (i + 1)
  res1 <- Exception.try (runLoop 0)
  c1 <- Ref.read counter
  -- Nested try/catch where inner throws after mutation and outer continues
  res2 <- Exception.try do
    inner <- Exception.try do
      Ref.modify_ (_ + 100) counter
      Exception.throw "inner-err"
    case inner of
      Left e -> do
        Ref.modify_ (_ + 1) counter
        pure ("caught:" <> Exception.message e)
      Right v -> pure v
  c2 <- Ref.read counter
  let
    s1 = case res1 of
      Left e -> "Err(" <> Exception.message e <> ")"
      Right v -> "Ok(" <> v <> ")"
    s2 = case res2 of
      Left e -> "Err(" <> Exception.message e <> ")"
      Right v -> "Ok(" <> v <> ")"
  pure ("try[" <> s1 <> ",c1=" <> show c1 <> "|" <> s2 <> ",c2=" <> show c2 <> "]")

-- 3. RowToList heterogeneous record encoder + Record.Builder codec
class EncodeRow (rl :: RL.RowList Type) (r :: Row Type) | rl -> r where
  encodeRow :: Proxy rl -> Record r -> Array String

instance EncodeRow RL.Nil () where
  encodeRow _ _ = []

instance
  ( IsSymbol sym
  , Digest ty
  , Row.Cons sym ty tail r
  , Row.Lacks sym tail
  , EncodeRow rlTail tail
  ) =>
  EncodeRow (RL.Cons sym ty rlTail) r where
  encodeRow _ rec =
    let
      k = reflectSymbol (Proxy :: Proxy sym)
      v = Record.get (Proxy :: Proxy sym) rec
      rest = Record.delete (Proxy :: Proxy sym) rec
    in
      Array.cons (k <> "=" <> digest v) (encodeRow (Proxy :: Proxy rlTail) rest)

encodeRecord :: forall r rl. RL.RowToList r rl => EncodeRow rl r => Record r -> String
encodeRecord r = "{" <> Array.intercalate "," (encodeRow (Proxy :: Proxy rl) r) <> "}"

class ZeroVal a where
  zeroVal :: a

instance ZeroVal Int where
  zeroVal = 0

instance ZeroVal Number where
  zeroVal = 0.0

instance ZeroVal String where
  zeroVal = ""

instance ZeroVal Boolean where
  zeroVal = false

class DefaultRow (rl :: RL.RowList Type) (r :: Row Type) | rl -> r where
  defaultBuilder :: Proxy rl -> Builder.Builder {} (Record r)

instance DefaultRow RL.Nil () where
  defaultBuilder _ = identity

instance
  ( IsSymbol sym
  , ZeroVal ty
  , Row.Lacks sym tail
  , Row.Cons sym ty tail r
  , DefaultRow rlTail tail
  ) =>
  DefaultRow (RL.Cons sym ty rlTail) r where
  defaultBuilder _ =
    Builder.insert (Proxy :: Proxy sym) zeroVal <<< defaultBuilder (Proxy :: Proxy rlTail)

defaultRecord :: forall r rl. RL.RowToList r rl => DefaultRow rl r => Record r
defaultRecord = Builder.build (defaultBuilder (Proxy :: Proxy rl)) {}

testRowToList :: DynInput -> String
testRowToList inp =
  let
    rec =
      { alpha: inp.seed
      , beta: inp.negZero
      , gamma: inp.text
      , delta: inp.flag
      , epsilon: Just (Rgb 1 2 inp.n)
      }
    defRec :: { a :: Int, b :: Number, c :: String, d :: Boolean }
    defRec = defaultRecord
  in
    "rtl[" <> encodeRecord rec <> "|def=" <> encodeRecord defRec <> "]"

-- 4. MTL Stack: ReaderT + StateT + ExceptT + Identity
type AppConfig = { mult :: Int, limit :: Int }
type AppState = { acc :: Int, steps :: Int }

newtype AppM a = AppM (ReaderT AppConfig (StateT AppState (ExceptT String Identity)) a)

derive instance Newtype (AppM a) _
derive newtype instance Functor AppM
derive newtype instance Apply AppM
derive newtype instance Applicative AppM
derive newtype instance Bind AppM
derive newtype instance Monad AppM

runAppM :: forall a. AppConfig -> AppState -> AppM a -> Either String (Tuple a AppState)
runAppM cfg st (AppM m) = unwrap (runExceptT (runStateT (runReaderT m cfg) st))

appStep :: Int -> AppM Int
appStep x = AppM do
  cfg <- ask
  modify_ \s -> s { acc = s.acc + x * cfg.mult, steps = s.steps + 1 }
  s <- get
  if s.acc > cfg.limit then
    throwError ("limit:" <> show s.acc)
  else
    pure s.acc

appProgram :: Int -> AppM Int
appProgram base = do
  a <- appStep base
  b <- AppM (catchError (unwrap (appStep (base + 50))) (\_ -> pure (a + 1)))
  c <- appStep 3
  pure (a + b + c)

testMTL :: DynInput -> String
testMTL inp =
  let
    r1 = runAppM { mult: 2, limit: 500 } { acc: 0, steps: 0 } (appProgram inp.seed)
    r2 = runAppM { mult: 3, limit: 20 } { acc: 0, steps: 0 } (appProgram (inp.seed + 10))
    fmt = case _ of
      Left e -> "L(" <> e <> ")"
      Right (Tuple v s) -> "R(" <> show v <> "," <> show s.acc <> "," <> show s.steps <> ")"
  in
    "mtl[" <> fmt r1 <> "|" <> fmt r2 <> "]"

-- 5. Profunctor Optics (Data.Lens) + Data.Traversable.traverse
type Profile =
  { name :: String
  , stats :: { score :: Int, ratio :: Number }
  , badge :: Maybe Int
  , items :: Array Int
  }

_stats :: Lens' Profile { score :: Int, ratio :: Number }
_stats = prop (Proxy :: Proxy "stats")

_score :: Lens' { score :: Int, ratio :: Number } Int
_score = prop (Proxy :: Proxy "score")

_ratio :: Lens' { score :: Int, ratio :: Number } Number
_ratio = prop (Proxy :: Proxy "ratio")

_badge :: Lens' Profile (Maybe Int)
_badge = prop (Proxy :: Proxy "badge")

_items :: Lens' Profile (Array Int)
_items = prop (Proxy :: Proxy "items")

customPairLens :: forall a b. Lens' (Tuple a b) a
customPairLens = lens (\(Tuple a _) -> a) (\(Tuple _ b) a' -> Tuple a' b)

testOptics :: DynInput -> String
testOptics inp =
  let
    p0 :: Profile
    p0 =
      { name: inp.text
      , stats: { score: inp.seed, ratio: if inp.flag then 1.5 else inp.negZero }
      , badge: if inp.flag then Just inp.n else Nothing
      , items: [ inp.seed, inp.n, inp.seed + inp.n ]
      }
    p1 = over (_stats <<< _score) (\x -> x * 3 + 1)
      ( set (_stats <<< _ratio) (view (_stats <<< _ratio) p0 + 0.5)
          ( over (_badge <<< _Just) (_ + 10)
              (over (_items <<< traversed) (_ + 2) p0)
          )
      )
    pairRes = over customPairLens (_ + 5) (Tuple inp.seed "ok")
    travOk = traverse (\x -> if x >= 0 then Just (x * 2) else Nothing) p1.items
    travFail = traverse (\x -> if x > 100 then Left "big" else Right (x + 1)) [ 1, 2, if inp.flag then 200 else 3 ]
  in
    "opt[" <> show (view (_stats <<< _score) p1) <> "," <> digest (view (_stats <<< _ratio) p1)
      <> "," <> digest p1.badge <> "," <> show p1.items
      <> "|pair=" <> show (view customPairLens pairRes)
      <> "|t1=" <> show travOk <> "|t2=" <> show travFail <> "]"

-- 6. Church/CPS Streams + Existential Fold (Data.Exists)
newtype Stream a = Stream (forall r. (r -> a -> r) -> r -> r)

sRange :: Int -> Int -> Stream Int
sRange lo hi = Stream \step init ->
  let
    go i acc
      | i > hi = acc
      | otherwise = go (i + 1) (step acc i)
  in
    go lo init

sMap :: forall a b. (a -> b) -> Stream a -> Stream b
sMap f (Stream run) = Stream \step init -> run (\acc a -> step acc (f a)) init

sFilter :: forall a. (a -> Boolean) -> Stream a -> Stream a
sFilter p (Stream run) = Stream \step init -> run (\acc a -> if p a then step acc a else acc) init

sMapMaybe :: forall a b. (a -> Maybe b) -> Stream a -> Stream b
sMapMaybe f (Stream run) = Stream \step init -> run
  (\acc a -> case f a of
    Just b -> step acc b
    Nothing -> acc)
  init

sFold :: forall a r. (r -> a -> r) -> r -> Stream a -> r
sFold step init (Stream run) = run step init

-- Existential Fold i o = exists s. { step :: s -> i -> s, init :: s, done :: s -> o }
data FoldBox i o s = FoldBox (s -> i -> s) s (s -> o)
newtype Fold i o = Fold (Exists (FoldBox i o))

mkFold :: forall i o s. (s -> i -> s) -> s -> (s -> o) -> Fold i o
mkFold step init done = Fold (mkExists (FoldBox step init done))

runFold :: forall i o. Fold i o -> Array i -> o
runFold (Fold ex) xs = runExists (\(FoldBox step init done) -> done (foldl step init xs)) ex

instance Functor (Fold i) where
  map f (Fold ex) = runExists (\(FoldBox step init done) -> mkFold step init (f <<< done)) ex

instance Apply (Fold i) where
  apply (Fold exF) (Fold exA) =
    runExists
      (\(FoldBox stepF initF doneF) ->
        runExists
          (\(FoldBox stepA initA doneA) ->
            mkFold
              (\(Tuple sf sa) i -> Tuple (stepF sf i) (stepA sa i))
              (Tuple initF initA)
              (\(Tuple sf sa) -> doneF sf (doneA sa)))
          exA)
      exF

testStreamsAndExistentialFold :: DynInput -> String
testStreamsAndExistentialFold inp =
  let
    hi = inp.n + 12
    -- CPS Stream pipeline on Int -> Record -> Int
    streamSum =
      sRange 1 hi
        # sMap (\x -> { raw: x, scaled: x * 3 + inp.seed })
        # sFilter (\r -> mod r.raw 2 == 1)
        # sMapMaybe (\r -> if r.scaled > 5 then Just (r.scaled + r.raw) else Nothing)
        # sFold (+) 0

    -- CPS Stream on Number (left-to-right IEEE-754 order)
    streamNum =
      sRange 1 8
        # sMap (\x -> if x == 1 then 1.0e16 else if x == 8 then -1.0e16 else 0.5)
        # sFold (+) inp.negZero

    -- Existential Fold combining sum, count, and label join in one pass
    sumFold = mkFold (+) 0 identity
    cntFold = mkFold (\c _ -> c + 1) 0 identity
    maxFold = mkFold (\m x -> if x > m then x else m) (-999999) identity
    combined = (\s c m -> show s <> ":" <> show c <> ":" <> show m) <$> sumFold <*> cntFold <*> maxFold
    foldOut = runFold combined [ inp.seed, inp.n, inp.seed * 2, negate inp.n, 17 ]
  in
    "strf[" <> show streamSum <> "|" <> digest streamNum <> "|" <> foldOut <> "]"
