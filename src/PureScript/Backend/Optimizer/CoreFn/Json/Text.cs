#nullable enable
using System;
using System.Buffers;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.CompilerServices;
using System.Text;
using System.Threading;

namespace PureScript.Backend.Optimizer.CoreFn.Json.Text;

public static class FFI
{
    private static readonly object[] EmptyObjects = Array.Empty<object>();
    private static readonly string[] EmptyStrings = Array.Empty<string>();
    private static readonly int[] EmptyInts = Array.Empty<int>();
    private static readonly object BoxedTrue = true;
    private static readonly object BoxedFalse = false;
    private static readonly object[] BoxedSmallInts = InitSmallInts();

    private static readonly SearchValues<char> StrSpecials = SearchValues.Create(
        "\"\\\u0000\u0001\u0002\u0003\u0004\u0005\u0006\u0007\u0008\u0009\u000A\u000B\u000C\u000D\u000E\u000F" +
        "\u0010\u0011\u0012\u0013\u0014\u0015\u0016\u0017\u0018\u0019\u001A\u001B\u001C\u001D\u001E\u001F");

    private static object? _cachedBuildersKey;
    private static Builders? _cachedBuilders;

    [ThreadStatic]
    private static ThreadScratch? _scratch;

    private static object[] InitSmallInts()
    {
        var arr = new object[512];
        for (int i = 0; i < arr.Length; i++) arr[i] = i;
        return arr;
    }

    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    private static object BoxInt(int v) =>
        (uint)v < (uint)BoxedSmallInts.Length ? BoxedSmallInts[v] : v;

    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    private static object BoxBool(bool v) => v ? BoxedTrue : BoxedFalse;

    private sealed class FallbackSignal : Exception
    {
        public static readonly FallbackSignal Instance = new FallbackSignal();
        private FallbackSignal() { }
    }

    public static object ParseModuleTextImpl(
        Func<string, object> fallback,
        object validate,
        object printError,
        IReadOnlyDictionary<string, object> builders,
        string text)
    {
        if (text == null || builders == null)
        {
            return fallback(text!);
        }
        try
        {
            Builders b = GetBuilders(builders);
            ThreadScratch sc = GetScratch(b);
            var dec = new StreamDecoder(text, b, sc);
            object mod;
            try
            {
                mod = dec.ParseModule();
            }
            finally
            {
                dec.ReleaseScratch();
            }
            if (!dec.NeedsPostValidate || (bool)b.IsValid(mod))
            {
                return b.Right(mod);
            }
            return fallback(text);
        }
        catch (FallbackSignal)
        {
            return fallback(text);
        }
    }

    private static Builders GetBuilders(IReadOnlyDictionary<string, object> raw)
    {
        object? key = Volatile.Read(ref _cachedBuildersKey);
        Builders? cur = Volatile.Read(ref _cachedBuilders);
        if (ReferenceEquals(key, raw) && cur != null)
        {
            return cur;
        }
        var created = new Builders(raw);
        Volatile.Write(ref _cachedBuilders, created);
        Volatile.Write(ref _cachedBuildersKey, raw);
        return created;
    }

    private static ThreadScratch GetScratch(Builders b)
    {
        ThreadScratch? sc = _scratch;
        if (sc == null)
        {
            sc = new ThreadScratch(b);
            _scratch = sc;
        }
        else if (!ReferenceEquals(sc.Owner, b))
        {
            sc.ResetOwner(b);
        }
        return sc;
    }

    private sealed class Builders
    {
        public readonly object Nothing;
        public readonly Func<object, object> Just;
        public readonly Func<object, object> Right;
        public readonly Func<object, object, object> Tuple;
        public readonly Func<object, object, object> Prop;
        public readonly Func<object, object> Ident;
        public readonly Func<object, object> ModuleName;
        public readonly Func<object, object> ProperName;
        public readonly Func<object, object, object> Qualified;
        public readonly Func<object, object, object> SourcePos;
        public readonly Func<object, object, object, object> SourceSpan;
        public readonly object EmptySpan;
        public readonly Func<object, object, object, object, object> Ann;
        public readonly Func<object, object> AnnTypeOnly;
        public readonly Func<object, object, object> SourceBindingId;
        public readonly Func<object, object, object, object> BindingUsage;
        public readonly Func<object, object, object> VariableUse;
        public readonly Func<object, object, object> SourceUsage;

        public readonly object TInt;
        public readonly object TNumber;
        public readonly object TString;
        public readonly object TChar;
        public readonly object TBoolean;
        public readonly object TUnit;
        public readonly object TAny;
        public readonly Func<object, object> TTypeLevelString;
        public readonly Func<object, object> TArray;
        public readonly Func<object, object> TTypeVar;
        public readonly Func<object, object, object, object> TAdt;
        public readonly Func<object, object, object> TTypeApp;
        public readonly Func<object, object, object> TFunc;
        public readonly Func<object, object, object> TRow;
        public readonly Func<object, object> TRecord;
        public readonly Func<object, object, object> TForAll;
        public readonly Func<object, object, object> TTypeLam;
        public readonly Func<object, object, object> TConstrainedType;

        public readonly object ProductType;
        public readonly object SumType;
        public readonly Func<object, object, object> IsConstructor;
        public readonly object IsNewtype;
        public readonly object IsTypeClassConstructor;
        public readonly object IsForeign;
        public readonly object IsWhere;
        public readonly object IsSyntheticApp;

        public readonly Func<object, object> LineComment;
        public readonly Func<object, object> BlockComment;
        public readonly Func<object, object, object> DataConstructor;
        public readonly Func<object, object, object, object> DataDecl;
        public readonly Func<object, object, object, object, object> ClassDecl;
        public readonly Func<object, object, object> Imp;
        public readonly Func<object, object, object> ReExport;
        public readonly Func<object, object> NonRec;
        public readonly Func<object, object> Rec;
        public readonly Func<object, object, object, object> Binding;

        public readonly Func<object, object, object> ExprVar;
        public readonly Func<object, object, object, object> ExprVarQ;
        public readonly Func<object, object, object> ExprLit;
        public readonly Func<object, object, object, object, object> ExprConstructor;
        public readonly Func<object, object, object, object> ExprAccessor;
        public readonly Func<object, object, object, object> ExprUpdate;
        public readonly Func<object, object, object, object> ExprAbs;
        public readonly Func<object, object, object, object> ExprApp;
        public readonly Func<object, object, object, object> ExprCase;
        public readonly Func<object, object, object, object> ExprLet;
        public readonly Func<object, object, object, object> ExprTypeApp;

        public readonly Func<object, object, object> CaseAlternative;
        public readonly Func<object, object> Unconditional;
        public readonly Func<object, object> Guarded;
        public readonly Func<object, object, object> Guard;

        public readonly Func<object, object> LitInt;
        public readonly Func<object, object> LitNumber;
        public readonly Func<object, object> LitString;
        public readonly Func<object, object> LitChar;
        public readonly Func<object, object> LitBoolean;
        public readonly Func<object, object> LitArray;
        public readonly Func<object, object> LitRecord;

        public readonly Func<object, object> BinderNull;
        public readonly Func<object, object, object> BinderVar;
        public readonly Func<object, object, object, object> BinderNamed;
        public readonly Func<object, object, object> BinderLit;
        public readonly Func<object, object, object, object, object> BinderConstructor;

        public readonly Func<object, object> MkForeignMap;
        public readonly Func<object, object, object, object, object, object, object> MkModule;
        public readonly Func<object, object> IsValid;

        public readonly object EmptyAnn;
        public readonly object AnnForeignNoType;
        public readonly object AnnSynthAppNoType;
        public readonly object AnnNewtypeNoType;
        public readonly object AnnTcCtorNoType;
        public readonly object AnnWhereNoType;
        public readonly object JustTrue;
        public readonly object JustFalse;
        public readonly object JustIsNewtype;
        public readonly object JustIsTypeClassConstructor;
        public readonly object JustIsForeign;
        public readonly object JustIsWhere;
        public readonly object JustIsSyntheticApp;
        public readonly object[] JustSmallInts;

        public Builders(IReadOnlyDictionary<string, object> m)
        {
            Nothing = Get(m, "nothing");
            Just = Fn1(m, "just");
            Right = Fn1(m, "right");
            Tuple = Fn2(m, "tuple");
            Prop = Fn2(m, "prop");
            Ident = Fn1(m, "ident");
            ModuleName = Fn1(m, "moduleName");
            ProperName = Fn1(m, "properName");
            Qualified = Fn2(m, "qualified");
            SourcePos = Fn2(m, "sourcePos");
            SourceSpan = Fn3(m, "sourceSpan");
            EmptySpan = Get(m, "emptySpan");
            Ann = Fn4(m, "ann");
            AnnTypeOnly = Fn1(m, "annTypeOnly");
            SourceBindingId = Fn2(m, "sourceBindingId");
            BindingUsage = Fn3(m, "bindingUsage");
            VariableUse = Fn2(m, "variableUse");
            SourceUsage = Fn2(m, "sourceUsage");

            TInt = Get(m, "tInt");
            TNumber = Get(m, "tNumber");
            TString = Get(m, "tString");
            TChar = Get(m, "tChar");
            TBoolean = Get(m, "tBoolean");
            TUnit = Get(m, "tUnit");
            TAny = Get(m, "tAny");
            TTypeLevelString = Fn1(m, "tTypeLevelString");
            TArray = Fn1(m, "tArray");
            TTypeVar = Fn1(m, "tTypeVar");
            TAdt = Fn3(m, "tAdt");
            TTypeApp = Fn2(m, "tTypeApp");
            TFunc = Fn2(m, "tFunc");
            TRow = Fn2(m, "tRow");
            TRecord = Fn1(m, "tRecord");
            TForAll = Fn2(m, "tForAll");
            TTypeLam = Fn2(m, "tTypeLam");
            TConstrainedType = Fn2(m, "tConstrainedType");

            ProductType = Get(m, "productType");
            SumType = Get(m, "sumType");
            IsConstructor = Fn2(m, "isConstructor");
            IsNewtype = Get(m, "isNewtype");
            IsTypeClassConstructor = Get(m, "isTypeClassConstructor");
            IsForeign = Get(m, "isForeign");
            IsWhere = Get(m, "isWhere");
            IsSyntheticApp = Get(m, "isSyntheticApp");

            LineComment = Fn1(m, "lineComment");
            BlockComment = Fn1(m, "blockComment");
            DataConstructor = Fn2(m, "dataConstructor");
            DataDecl = Fn3(m, "dataDecl");
            ClassDecl = Fn4(m, "classDecl");
            Imp = Fn2(m, "imp");
            ReExport = Fn2(m, "reExport");
            NonRec = Fn1(m, "nonRec");
            Rec = Fn1(m, "rec");
            Binding = Fn3(m, "binding");

            ExprVar = Fn2(m, "exprVar");
            ExprVarQ = Fn3(m, "exprVarQ");
            ExprLit = Fn2(m, "exprLit");
            ExprConstructor = Fn4(m, "exprConstructor");
            ExprAccessor = Fn3(m, "exprAccessor");
            ExprUpdate = Fn3(m, "exprUpdate");
            ExprAbs = Fn3(m, "exprAbs");
            ExprApp = Fn3(m, "exprApp");
            ExprCase = Fn3(m, "exprCase");
            ExprLet = Fn3(m, "exprLet");
            ExprTypeApp = Fn3(m, "exprTypeApp");

            CaseAlternative = Fn2(m, "caseAlternative");
            Unconditional = Fn1(m, "unconditional");
            Guarded = Fn1(m, "guarded");
            Guard = Fn2(m, "guard");

            LitInt = Fn1(m, "litInt");
            LitNumber = Fn1(m, "litNumber");
            LitString = Fn1(m, "litString");
            LitChar = Fn1(m, "litChar");
            LitBoolean = Fn1(m, "litBoolean");
            LitArray = Fn1(m, "litArray");
            LitRecord = Fn1(m, "litRecord");

            BinderNull = Fn1(m, "binderNull");
            BinderVar = Fn2(m, "binderVar");
            BinderNamed = Fn3(m, "binderNamed");
            BinderLit = Fn2(m, "binderLit");
            BinderConstructor = Fn4(m, "binderConstructor");

            MkForeignMap = Fn1(m, "mkForeignMap");
            MkModule = Fn6(m, "mkModule");
            IsValid = Fn1(m, "isValid");

            EmptyAnn = AnnTypeOnly(Nothing);
            JustTrue = Just(BoxedTrue);
            JustFalse = Just(BoxedFalse);
            JustIsNewtype = Just(IsNewtype);
            JustIsTypeClassConstructor = Just(IsTypeClassConstructor);
            JustIsForeign = Just(IsForeign);
            JustIsWhere = Just(IsWhere);
            JustIsSyntheticApp = Just(IsSyntheticApp);
            AnnForeignNoType = Ann(EmptySpan, JustIsForeign, Nothing, Nothing);
            AnnSynthAppNoType = Ann(EmptySpan, JustIsSyntheticApp, Nothing, Nothing);
            AnnNewtypeNoType = Ann(EmptySpan, JustIsNewtype, Nothing, Nothing);
            AnnTcCtorNoType = Ann(EmptySpan, JustIsTypeClassConstructor, Nothing, Nothing);
            AnnWhereNoType = Ann(EmptySpan, JustIsWhere, Nothing, Nothing);
            JustSmallInts = new object[16];
            for (int i = 0; i < JustSmallInts.Length; i++) JustSmallInts[i] = Just(BoxInt(i));
        }

        private static object Get(IReadOnlyDictionary<string, object> m, string key) =>
            m.TryGetValue(key, out object? v) && v != null ? v : throw FallbackSignal.Instance;

        private static Func<object, object> Fn1(IReadOnlyDictionary<string, object> m, string key) =>
            Get(m, key) as Func<object, object> ?? throw FallbackSignal.Instance;

        private static Func<object, object, object> Fn2(IReadOnlyDictionary<string, object> m, string key) =>
            Get(m, key) as Func<object, object, object> ?? throw FallbackSignal.Instance;

        private static Func<object, object, object, object> Fn3(IReadOnlyDictionary<string, object> m, string key) =>
            Get(m, key) as Func<object, object, object, object> ?? throw FallbackSignal.Instance;

        private static Func<object, object, object, object, object> Fn4(IReadOnlyDictionary<string, object> m, string key) =>
            Get(m, key) as Func<object, object, object, object, object> ?? throw FallbackSignal.Instance;

        private static Func<object, object, object, object, object, object, object> Fn6(IReadOnlyDictionary<string, object> m, string key) =>
            Get(m, key) as Func<object, object, object, object, object, object, object> ?? throw FallbackSignal.Instance;
    }

    private sealed class ThreadScratch
    {
        public const int InternSize = 1024;
        public const int InternMask = InternSize - 1;
        public const int ModCacheSize = 256;
        public const int ModCacheMask = ModCacheSize - 1;
        public const int QualCacheSize = 1024;
        public const int QualCacheMask = QualCacheSize - 1;

        public Builders Owner;
        public object[] Stack = new object[256];
        public string[] StrStack = new string[128];

        public readonly string?[] InternStr = new string?[InternSize];
        public readonly object?[] InternIdent = new object?[InternSize];
        public readonly object?[] InternLocalQual = new object?[InternSize];
        public readonly int[] InternHash = new int[InternSize];

        public readonly string?[] ModRaw = new string?[ModCacheSize];
        public readonly object?[] ModJust = new object?[ModCacheSize];
        public readonly int[] ModHash = new int[ModCacheSize];

        public readonly object?[] QualMod = new object?[QualCacheSize];
        public readonly object?[] QualIdent = new object?[QualCacheSize];
        public readonly object?[] QualVal = new object?[QualCacheSize];

        public readonly HashSet<int> SeenBindingIds = new HashSet<int>(64);
        public readonly Dictionary<string, int> Scope = new Dictionary<string, int>(32, StringComparer.Ordinal);
        public readonly List<(string Key, bool HadPrev, int Prev)> Undo = new List<(string, bool, int)>(64);

        public object?[] TypeResolved = new object?[256];
        public TypeEntry?[] TypePending = new TypeEntry?[256];
        public object?[] TypeJust = new object?[256];
        public object?[] TypeAnn = new object?[256];
        public object?[] TypeAnnFor = new object?[256];
        public object?[] TypeAnnSyn = new object?[256];
        public object?[] SourceBid = new object?[256];
        public int[] IntBuf = new int[64];

        public void EnsureTypeCap(int n)
        {
            if (n <= TypeJust.Length) return;
            int cap = TypeJust.Length;
            while (cap < n) cap <<= 1;
            TypeJust = new object?[cap];
            TypeAnn = new object?[cap];
            TypeAnnFor = new object?[cap];
            TypeAnnSyn = new object?[cap];
        }

        public ThreadScratch(Builders owner)
        {
            Owner = owner;
        }

        public void ResetOwner(Builders owner)
        {
            Owner = owner;
            Array.Clear(InternStr);
            Array.Clear(InternIdent);
            Array.Clear(InternLocalQual);
            Array.Clear(InternHash);
            Array.Clear(ModRaw);
            Array.Clear(ModJust);
            Array.Clear(ModHash);
            Array.Clear(QualMod);
            Array.Clear(QualIdent);
            Array.Clear(QualVal);
        }
    }

    private struct AnnUsageInfo
    {
        public bool HasBindingUsage;
        public int BindingId;
        public bool HasVariableUse;
        public int VarUseBindingId;

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        public bool IsPlain() => !HasBindingUsage && !HasVariableUse;
    }

    private sealed class TypeEntry
    {
        public const int Static = 0;
        public const int Adt = 1;
        public const int TypeApp = 2;
        public const int Func = 3;
        public const int Array = 4;
        public const int Record = 5;
        public const int Row = 6;
        public const int ForAll = 7;
        public const int TypeLam = 8;
        public const int Constrained = 9;

        public readonly int Kind;
        public object? StaticVal;
        public string? Str;
        public string[]? StrArr;
        public int[]? IntArr;
        public int Id0;
        public bool HasTail;
        public List<string>? RowLabels;
        public int[]? RowIds;
        public List<string[]>? CFqns;
        public List<int[]>? CArgs;

        public TypeEntry(int kind) { Kind = kind; }
    }

    private sealed class StreamDecoder
    {
        private readonly string _s;
        private readonly int _len;
        private readonly Builders _b;
        private readonly ThreadScratch _sc;
        private int _pos;
        private int _kStart;
        private int _kLen;
        private int _sp;
        private int _maxSp;
        private int _ssp;
        private int _maxSsp;
        private object?[] _typeTable = EmptyObjects;
        private int _typeCount;
        private object?[] _justTypeTable = Array.Empty<object?>();
        private object?[] _annTypeOnlyCache = Array.Empty<object?>();
        private object?[] _annForeignCache = Array.Empty<object?>();
        private object?[] _annSynthAppCache = Array.Empty<object?>();
        private object?[] _sourceBindingIdCache = Array.Empty<object?>();
        private int _maxBindingId = -1;
        private object? _currentModuleName;
        public bool NeedsPostValidate;

        public StreamDecoder(string s, Builders b, ThreadScratch sc)
        {
            _s = s;
            _len = s.Length;
            _b = b;
            _sc = sc;
            _sourceBindingIdCache = sc.SourceBid;
            _sc.SeenBindingIds.Clear();
            _sc.Scope.Clear();
            _sc.Undo.Clear();
        }

        public void ReleaseScratch()
        {
            if (_maxSp > 0) Array.Clear(_sc.Stack, 0, Math.Min(_maxSp, _sc.Stack.Length));
            if (_maxSsp > 0) Array.Clear(_sc.StrStack, 0, Math.Min(_maxSsp, _sc.StrStack.Length));
            if (_typeCount > 0)
            {
                Array.Clear(_sc.TypeResolved, 0, _typeCount);
                Array.Clear(_sc.TypePending, 0, _typeCount);
                Array.Clear(_sc.TypeJust, 0, _typeCount);
                Array.Clear(_sc.TypeAnn, 0, _typeCount);
                Array.Clear(_sc.TypeAnnFor, 0, _typeCount);
                Array.Clear(_sc.TypeAnnSyn, 0, _typeCount);
            }
            if (_maxBindingId >= 0)
            {
                Array.Clear(_sc.SourceBid, 0, Math.Min(_maxBindingId + 1, _sc.SourceBid.Length));
            }
            _sc.SeenBindingIds.Clear();
            _sc.Scope.Clear();
            _sc.Undo.Clear();
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private void Push(object v)
        {
            int i = _sp;
            object[] st = _sc.Stack;
            if (i == st.Length)
            {
                Array.Resize(ref st, st.Length << 1);
                _sc.Stack = st;
            }
            st[i] = v;
            _sp = i + 1;
            if (_sp > _maxSp) _maxSp = _sp;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private object[] PopArray(int baseSp)
        {
            int count = _sp - baseSp;
            _sp = baseSp;
            if (count == 0) return EmptyObjects;
            var outArr = new object[count];
            Array.Copy(_sc.Stack, baseSp, outArr, 0, count);
            return outArr;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private void PushStr(string v)
        {
            int i = _ssp;
            string[] st = _sc.StrStack;
            if (i == st.Length)
            {
                Array.Resize(ref st, st.Length << 1);
                _sc.StrStack = st;
            }
            st[i] = v;
            _ssp = i + 1;
            if (_ssp > _maxSsp) _maxSsp = _ssp;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private string[] PopStrArray(int baseSsp)
        {
            int count = _ssp - baseSsp;
            _ssp = baseSsp;
            if (count == 0) return EmptyStrings;
            var outArr = new string[count];
            Array.Copy(_sc.StrStack, baseSsp, outArr, 0, count);
            return outArr;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private static void RequirePlain(in AnnUsageInfo u)
        {
            if (!u.IsPlain()) throw FallbackSignal.Instance;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private void RegisterBinding(string ident, in AnnUsageInfo u)
        {
            if (u.HasVariableUse) throw FallbackSignal.Instance;
            if (u.HasBindingUsage)
            {
                if (!_sc.SeenBindingIds.Add(u.BindingId)) throw FallbackSignal.Instance;
                if (_sc.Scope.TryGetValue(ident, out int prev))
                {
                    _sc.Undo.Add((ident, true, prev));
                }
                else
                {
                    _sc.Undo.Add((ident, false, 0));
                }
                _sc.Scope[ident] = u.BindingId;
            }
            else if (_sc.Scope.Count > 0 && _sc.Scope.TryGetValue(ident, out int prev))
            {
                _sc.Undo.Add((ident, true, prev));
                _sc.Scope[ident] = -1;
            }
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private void UnwindScope(int mark)
        {
            var undo = _sc.Undo;
            int i = undo.Count;
            if (i == mark) return;
            UnwindScopeSlow(mark);
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        private void UnwindScopeSlow(int mark)
        {
            var undo = _sc.Undo;
            var scope = _sc.Scope;
            int i = undo.Count;
            while (i > mark)
            {
                i--;
                var entry = undo[i];
                if (entry.HadPrev) scope[entry.Key] = entry.Prev;
                else scope.Remove(entry.Key);
            }
            undo.RemoveRange(mark, undo.Count - mark);
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private void ValidateVarUse(string ident, bool isLocal, in AnnUsageInfo u)
        {
            if (u.HasBindingUsage) throw FallbackSignal.Instance;
            if (!u.HasVariableUse) return;
            if (!isLocal || !_sc.Scope.TryGetValue(ident, out int boundId) || boundId != u.VarUseBindingId)
            {
                throw FallbackSignal.Instance;
            }
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private void SkipWs()
        {
            int p = _pos;
            if (p < _len && _s[p] <= ' ') SkipWsSlow();
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        private void SkipWsSlow()
        {
            string str = _s;
            int p = _pos;
            int n = _len;
            while (p < n)
            {
                char ch = str[p];
                if (ch > ' ') break;
                if (ch == ' ' || ch == '\n' || ch == '\r' || ch == '\t') p++;
                else break;
            }
            _pos = p;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private char Peek()
        {
            int p = _pos;
            if ((uint)p >= (uint)_len) throw FallbackSignal.Instance;
            return _s[p];
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private void ExpectChar(char expected)
        {
            int p = _pos;
            if (p < _len && _s[p] == expected)
            {
                _pos = p + 1;
                return;
            }
            ExpectCharSlow(expected);
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        private void ExpectCharSlow(char expected)
        {
            SkipWsSlow();
            if (_pos >= _len || _s[_pos] != expected) throw FallbackSignal.Instance;
            _pos++;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private bool TryConsumeNull()
        {
            int p = _pos;
            string str = _s;
            int n = _len;
            if (p < n && str[p] <= ' ') { SkipWsSlow(); p = _pos; }
            if (p + 4 <= n && str[p] == 'n' && str[p + 1] == 'u' && str[p + 2] == 'l' && str[p + 3] == 'l')
            {
                _pos = p + 4;
                return true;
            }
            return false;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private bool ReadBoolean()
        {
            SkipWs();
            int p = _pos;
            string str = _s;
            int n = _len;
            if (p >= n) throw FallbackSignal.Instance;
            char c = str[p];
            if (c == 't' && p + 4 <= n && str[p + 1] == 'r' && str[p + 2] == 'u' && str[p + 3] == 'e')
            {
                _pos = p + 4;
                return true;
            }
            if (c == 'f' && p + 5 <= n && str[p + 1] == 'a' && str[p + 2] == 'l' && str[p + 3] == 's' && str[p + 4] == 'e')
            {
                _pos = p + 5;
                return false;
            }
            throw FallbackSignal.Instance;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private int ScanPlainKey()
        {
            string str = _s;
            int p = _pos;
            int n = _len;
            if (p < n && str[p] <= ' ') { SkipWsSlow(); p = _pos; }
            if (p >= n || str[p] != '"') throw FallbackSignal.Instance;
            int start = ++p;
            while (p < n)
            {
                char ch = str[p];
                if (ch == '"')
                {
                    int slen = p - start;
                    _kStart = start;
                    _kLen = slen;
                    _pos = p + 1;
                    return slen == 0 ? 0 : (slen << 8) | (str[start] & 0xff);
                }
                if (ch == '\\' || ch < 0x20) throw FallbackSignal.Instance;
                p++;
            }
            throw FallbackSignal.Instance;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private bool KeyEq(string lit)
        {
            int len = _kLen;
            if (len != lit.Length) return false;
            string str = _s;
            int off = _kStart;
            for (int i = 1; i < len; i++)
            {
                if (str[off + i] != lit[i]) return false;
            }
            return true;
        }

        private string ReadInternedString()
        {
            string str = _s;
            int p = _pos;
            int n = _len;
            if (p < n && str[p] <= ' ') { SkipWsSlow(); p = _pos; }
            if (p >= n || str[p] != '"') throw FallbackSignal.Instance;
            int start = ++p;
            int h = 0;
            while (p < n)
            {
                char ch = str[p];
                if (ch == '"')
                {
                    int slen = p - start;
                    _pos = p + 1;
                    if (slen == 0) return "";
                    if (slen <= 24)
                    {
                        int slot = (h ^ (h >>> 10)) & ThreadScratch.InternMask;
                        if (_sc.InternHash[slot] == h)
                        {
                            string? cached = _sc.InternStr[slot];
                            if (cached != null && cached.Length == slen && str.AsSpan(start, slen).SequenceEqual(cached.AsSpan()))
                            {
                                return cached;
                            }
                        }
                        string created = str.Substring(start, slen);
                        _sc.InternStr[slot] = created;
                        _sc.InternIdent[slot] = null;
                        _sc.InternLocalQual[slot] = null;
                        _sc.InternHash[slot] = h;
                        return created;
                    }
                    return str.Substring(start, slen);
                }
                if (ch == '\\')
                {
                    _pos = p;
                    return ReadEscapedString(start);
                }
                if (ch < 0x20) throw FallbackSignal.Instance;
                h = 31 * h + ch;
                p++;
            }
            throw FallbackSignal.Instance;
        }

        private object ReadInternedIdent(out string name)
        {
            string str = _s;
            int p = _pos;
            int n = _len;
            if (p < n && str[p] <= ' ') { SkipWsSlow(); p = _pos; }
            if (p >= n || str[p] != '"') throw FallbackSignal.Instance;
            int start = ++p;
            int h = 0;
            while (p < n)
            {
                char ch = str[p];
                if (ch == '"')
                {
                    int slen = p - start;
                    _pos = p + 1;
                    if (slen == 0)
                    {
                        name = "";
                        return _b.Ident("");
                    }
                    if (slen <= 24)
                    {
                        int slot = (h ^ (h >>> 10)) & ThreadScratch.InternMask;
                        if (_sc.InternHash[slot] == h)
                        {
                            string? cached = _sc.InternStr[slot];
                            if (cached != null && cached.Length == slen && str.AsSpan(start, slen).SequenceEqual(cached.AsSpan()))
                            {
                                name = cached;
                                object? cachedId = _sc.InternIdent[slot];
                                if (cachedId == null)
                                {
                                    cachedId = _b.Ident(cached);
                                    _sc.InternIdent[slot] = cachedId;
                                }
                                return cachedId;
                            }
                        }
                        string created = str.Substring(start, slen);
                        object idVal = _b.Ident(created);
                        _sc.InternStr[slot] = created;
                        _sc.InternIdent[slot] = idVal;
                        _sc.InternLocalQual[slot] = null;
                        _sc.InternHash[slot] = h;
                        name = created;
                        return idVal;
                    }
                    name = str.Substring(start, slen);
                    return _b.Ident(name);
                }
                if (ch == '\\')
                {
                    _pos = p;
                    name = ReadEscapedString(start);
                    return _b.Ident(name);
                }
                if (ch < 0x20) throw FallbackSignal.Instance;
                h = 31 * h + ch;
                p++;
            }
            throw FallbackSignal.Instance;
        }

        private string ReadString()
        {
            string str = _s;
            int p = _pos;
            int n = _len;
            if (p < n && str[p] <= ' ') { SkipWsSlow(); p = _pos; }
            if (p >= n || str[p] != '"') throw FallbackSignal.Instance;
            int start = ++p;
            int fastEnd = Math.Min(n, start + 32);
            while (p < fastEnd)
            {
                char ch = str[p];
                if (ch == '"')
                {
                    _pos = p + 1;
                    return p == start ? "" : str.Substring(start, p - start);
                }
                if (ch == '\\')
                {
                    _pos = p;
                    return ReadEscapedString(start);
                }
                if (ch < 0x20) throw FallbackSignal.Instance;
                p++;
            }
            ReadOnlySpan<char> rem = str.AsSpan(p);
            int rel = rem.IndexOfAny(StrSpecials);
            if (rel < 0) throw FallbackSignal.Instance;
            char hit = rem[rel];
            if (hit == '"')
            {
                int end = p + rel;
                _pos = end + 1;
                return str.Substring(start, end - start);
            }
            if (hit == '\\')
            {
                _pos = p + rel;
                return ReadEscapedString(start);
            }
            throw FallbackSignal.Instance;
        }

        private string ReadEscapedString(int start)
        {
            string str = _s;
            int n = _len;
            int p = _pos;
            var sb = new StringBuilder(p - start + 16);
            sb.Append(str, start, p - start);
            while (p < n)
            {
                char ch = str[p++];
                if (ch == '"')
                {
                    _pos = p;
                    return sb.ToString();
                }
                if (ch < 0x20) throw FallbackSignal.Instance;
                if (ch != '\\')
                {
                    sb.Append(ch);
                    continue;
                }
                if (p >= n) throw FallbackSignal.Instance;
                char esc = str[p++];
                switch (esc)
                {
                    case '"': sb.Append('"'); break;
                    case '\\': sb.Append('\\'); break;
                    case '/': sb.Append('/'); break;
                    case 'b': sb.Append('\b'); break;
                    case 'f': sb.Append('\f'); break;
                    case 'n': sb.Append('\n'); break;
                    case 'r': sb.Append('\r'); break;
                    case 't': sb.Append('\t'); break;
                    case 'u':
                        if (p + 4 > n) throw FallbackSignal.Instance;
                        int cu = (HexDigit(str[p]) << 12) | (HexDigit(str[p + 1]) << 8) |
                                 (HexDigit(str[p + 2]) << 4) | HexDigit(str[p + 3]);
                        if (cu < 0) throw FallbackSignal.Instance;
                        p += 4;
                        sb.Append((char)cu);
                        break;
                    default:
                        throw FallbackSignal.Instance;
                }
            }
            throw FallbackSignal.Instance;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private static int HexDigit(char c)
        {
            if (c >= '0' && c <= '9') return c - '0';
            if (c >= 'a' && c <= 'f') return c - 'a' + 10;
            if (c >= 'A' && c <= 'F') return c - 'A' + 10;
            return -1;
        }

        private string ReadStringLiteral()
        {
            SkipWs();
            if (_pos >= _len) throw FallbackSignal.Instance;
            char first = _s[_pos];
            if (first == '"') return ReadString();
            if (first == '[')
            {
                _pos++;
                SkipWs();
                if (Peek() == ']') { _pos++; return ""; }
                var sb = new StringBuilder();
                while (true)
                {
                    int cp = ReadInt();
                    if (cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF))
                    {
                        throw FallbackSignal.Instance;
                    }
                    if (cp <= 0xFFFF) sb.Append((char)cp);
                    else sb.Append(char.ConvertFromUtf32(cp));
                    SkipWs();
                    char ch = Peek();
                    if (ch == ',') _pos++;
                    else if (ch == ']') { _pos++; return sb.ToString(); }
                    else throw FallbackSignal.Instance;
                }
            }
            throw FallbackSignal.Instance;
        }

        private string ReadTypeTableString()
        {
            SkipWs();
            if (_pos >= _len) throw FallbackSignal.Instance;
            char first = _s[_pos];
            if (first == '"') return ReadInternedString();
            if (first == '[')
            {
                _pos++;
                SkipWs();
                if (Peek() == ']') { _pos++; return ""; }
                var sb = new StringBuilder();
                while (true)
                {
                    int cu = ReadTypeTableInt();
                    if (cu < 0 || cu > 0xFFFF) throw FallbackSignal.Instance;
                    sb.Append((char)cu);
                    SkipWs();
                    char ch = Peek();
                    if (ch == ',') _pos++;
                    else if (ch == ']') { _pos++; return sb.ToString(); }
                    else throw FallbackSignal.Instance;
                }
            }
            throw FallbackSignal.Instance;
        }

        private double ReadNumber()
        {
            SkipWs();
            string str = _s;
            int n = _len;
            int start = _pos;
            int p = _pos;
            bool neg = false;
            if (p < n && str[p] == '-') { neg = true; p++; }
            if (p >= n) throw FallbackSignal.Instance;
            long iv = 0;
            int digits = 0;
            char first = str[p];
            if (first == '0')
            {
                p++;
                digits = 1;
                if (p < n && IsDigit(str[p])) throw FallbackSignal.Instance;
            }
            else if (first >= '1' && first <= '9')
            {
                iv = first - '0';
                digits = 1;
                p++;
                while (p < n)
                {
                    char c = str[p];
                    if (c >= '0' && c <= '9')
                    {
                        if (digits < 16) iv = iv * 10 + (c - '0');
                        digits++;
                        p++;
                    }
                    else break;
                }
            }
            else throw FallbackSignal.Instance;

            bool hasFracOrExp = false;
            if (p < n && str[p] == '.')
            {
                hasFracOrExp = true;
                p++;
                if (p >= n || !IsDigit(str[p])) throw FallbackSignal.Instance;
                while (p < n && IsDigit(str[p])) p++;
            }
            if (p < n && (str[p] == 'e' || str[p] == 'E'))
            {
                hasFracOrExp = true;
                p++;
                if (p < n && (str[p] == '+' || str[p] == '-')) p++;
                if (p >= n || !IsDigit(str[p])) throw FallbackSignal.Instance;
                while (p < n && IsDigit(str[p])) p++;
            }
            _pos = p;
            if (!hasFracOrExp && digits <= 15)
            {
                if (iv == 0) return neg ? -0.0 : 0.0;
                return neg ? -(double)iv : (double)iv;
            }
            if (!double.TryParse(str.AsSpan(start, p - start), NumberStyles.Float, CultureInfo.InvariantCulture, out double d))
            {
                throw FallbackSignal.Instance;
            }
            return d;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private int ReadInt()
        {
            string str = _s;
            int p = _pos;
            int n = _len;
            if (p < n && str[p] <= ' ') { SkipWsSlow(); p = _pos; }
            int start = p;
            bool neg = false;
            if (p < n && str[p] == '-') { neg = true; p++; }
            if (p >= n) throw FallbackSignal.Instance;
            char first = str[p];
            long iv = 0;
            int digits = 0;
            if (first == '0')
            {
                p++;
                digits = 1;
                if (p < n && IsDigit(str[p])) throw FallbackSignal.Instance;
            }
            else if (first >= '1' && first <= '9')
            {
                iv = first - '0';
                digits = 1;
                p++;
                while (p < n)
                {
                    char c = str[p];
                    if ((uint)(c - '0') <= 9u)
                    {
                        if (digits < 12) iv = iv * 10 + (c - '0');
                        digits++;
                        p++;
                    }
                    else break;
                }
            }
            else throw FallbackSignal.Instance;

            if (p < n && (str[p] == '.' || str[p] == 'e' || str[p] == 'E'))
            {
                return ReadIntFloatSlow(start);
            }
            _pos = p;
            if (digits > 10) throw FallbackSignal.Instance;
            long signed = neg ? -iv : iv;
            if (signed == 2147483648L) return int.MinValue;
            if (signed < int.MinValue || signed > int.MaxValue) throw FallbackSignal.Instance;
            return (int)signed;
        }

        [MethodImpl(MethodImplOptions.NoInlining)]
        private int ReadIntFloatSlow(int start)
        {
            _pos = start;
            double d = ReadNumber();
            if (d == 2147483648.0) return int.MinValue;
            if (double.IsFinite(d) && Math.Floor(d) == d && d >= int.MinValue && d <= int.MaxValue)
            {
                return (int)d;
            }
            throw FallbackSignal.Instance;
        }

        private int ReadTypeTableInt()
        {
            string str = _s;
            int p = _pos;
            int n = _len;
            if (p < n && str[p] <= ' ') { SkipWsSlow(); p = _pos; }
            int start = p;
            bool neg = false;
            if (p < n && str[p] == '-') { neg = true; p++; }
            if (p >= n) throw FallbackSignal.Instance;
            char first = str[p];
            long iv = 0;
            int digits = 0;
            if (first == '0')
            {
                p++;
                digits = 1;
                if (p < n && IsDigit(str[p])) throw FallbackSignal.Instance;
            }
            else if (first >= '1' && first <= '9')
            {
                iv = first - '0';
                digits = 1;
                p++;
                while (p < n)
                {
                    char c = str[p];
                    if ((uint)(c - '0') <= 9u)
                    {
                        if (digits < 12) iv = iv * 10 + (c - '0');
                        digits++;
                        p++;
                    }
                    else break;
                }
            }
            else throw FallbackSignal.Instance;

            if (p < n && (str[p] == '.' || str[p] == 'e' || str[p] == 'E'))
            {
                _pos = start;
                double d = ReadNumber();
                if (double.IsFinite(d) && Math.Floor(d) == d && d >= int.MinValue && d <= int.MaxValue)
                {
                    return (int)d;
                }
                throw FallbackSignal.Instance;
            }
            _pos = p;
            if (digits > 10) throw FallbackSignal.Instance;
            long signed = neg ? -iv : iv;
            if (signed < int.MinValue || signed > int.MaxValue) throw FallbackSignal.Instance;
            return (int)signed;
        }

        private int ReadStrictNonNegInt()
        {
            string str = _s;
            int p = _pos;
            int n = _len;
            if (p < n && str[p] <= ' ') { SkipWsSlow(); p = _pos; }
            if (p >= n) throw FallbackSignal.Instance;
            char first = str[p];
            if (first == '0')
            {
                int next = p + 1;
                if (next >= n || (!IsDigit(str[next]) && str[next] != '.' && str[next] != 'e' && str[next] != 'E'))
                {
                    _pos = next;
                    return 0;
                }
            }
            else if (first >= '1' && first <= '9')
            {
                long iv = first - '0';
                int digits = 1;
                int q = p + 1;
                while (q < n)
                {
                    char c = str[q];
                    if ((uint)(c - '0') <= 9u)
                    {
                        if (digits < 12) iv = iv * 10 + (c - '0');
                        digits++;
                        q++;
                    }
                    else break;
                }
                if (q >= n || (str[q] != '.' && str[q] != 'e' && str[q] != 'E'))
                {
                    if (digits <= 10 && iv <= int.MaxValue)
                    {
                        _pos = q;
                        return (int)iv;
                    }
                    throw FallbackSignal.Instance;
                }
            }
            double d = ReadNumber();
            if (double.IsFinite(d) && Math.Floor(d) == d && d >= 0.0 && d <= int.MaxValue)
            {
                return (int)d;
            }
            throw FallbackSignal.Instance;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private static bool IsDigit(char c) => (uint)(c - '0') <= 9u;

        private void SkipBalancedFast()
        {
            SkipWs();
            string str = _s;
            int p = _pos;
            int n = _len;
            if (p >= n) throw FallbackSignal.Instance;
            char first = str[p];
            if (first != '{' && first != '[')
            {
                SkipValue();
                return;
            }
            int depth = 1;
            p++;
            while (p < n && depth > 0)
            {
                char ch = str[p++];
                if (ch == '"')
                {
                    while (true)
                    {
                        int q = str.IndexOf('"', p);
                        if (q < 0) throw FallbackSignal.Instance;
                        int bs = 0;
                        int k = q - 1;
                        while (k >= p && str[k] == '\\') { bs++; k--; }
                        p = q + 1;
                        if ((bs & 1) == 0) break;
                    }
                }
                else if (ch == '{' || ch == '[') depth++;
                else if (ch == '}' || ch == ']') depth--;
            }
            if (depth != 0) throw FallbackSignal.Instance;
            _pos = p;
        }

        // Strict single-sweep fast skipper for {"end":[d,d],"start":[d,d]} / {"start":[d,d],"end":[d,d]}.
        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private void SkipSourceSpanFast()
        {
            string str = _s;
            int p = _pos;
            int n = _len;
            if (p < n && str[p] <= ' ') { SkipWsSlow(); p = _pos; }
            if (p + 26 < n && str[p] == '{')
            {
                int q = p + 1;
                if (MatchSpanField(str, ref q, n) && q < n && str[q] == ',')
                {
                    q++;
                    if (MatchSpanField(str, ref q, n) && q < n && str[q] == '}')
                    {
                        _pos = q + 1;
                        return;
                    }
                }
            }
            SkipValue();
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private static bool MatchSpanField(string str, ref int q, int end)
        {
            if (q + 11 > end || str[q] != '"') return false;
            if (str[q + 1] == 'e' && str[q + 2] == 'n' && str[q + 3] == 'd' && str[q + 4] == '"') q += 5;
            else if (q + 13 <= end && str[q + 1] == 's' && str[q + 2] == 't' && str[q + 3] == 'a' && str[q + 4] == 'r' && str[q + 5] == 't' && str[q + 6] == '"') q += 7;
            else return false;
            if (q + 5 > end || str[q] != ':' || str[q + 1] != '[') return false;
            q += 2;
            if (!SkipDigits(str, ref q, end) || q >= end || str[q] != ',') return false;
            q++;
            if (!SkipDigits(str, ref q, end) || q >= end || str[q] != ']') return false;
            q++;
            return true;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private static bool SkipDigits(string str, ref int q, int end)
        {
            if (q >= end) return false;
            char c = str[q];
            if (c == '0')
            {
                q++;
                return q >= end || !IsDigit(str[q]);
            }
            if (c < '1' || c > '9') return false;
            q++;
            while (q < end && IsDigit(str[q])) q++;
            return true;
        }

        private void SkipString()
        {
            string str = _s;
            int p = _pos + 1;
            int n = _len;
            int fastEnd = Math.Min(n, p + 32);
            while (p < fastEnd)
            {
                char ch = str[p];
                if (ch == '"') { _pos = p + 1; return; }
                if (ch == '\\' || ch < 0x20) break;
                p++;
            }
            while (p < n)
            {
                ReadOnlySpan<char> rem = str.AsSpan(p);
                int rel = rem.IndexOfAny(StrSpecials);
                if (rel < 0) throw FallbackSignal.Instance;
                char hit = rem[rel];
                if (hit == '"')
                {
                    _pos = p + rel + 1;
                    return;
                }
                if (hit == '\\')
                {
                    p += rel + 1;
                    if (p >= n) throw FallbackSignal.Instance;
                    char esc = str[p++];
                    switch (esc)
                    {
                        case '"':
                        case '\\':
                        case '/':
                        case 'b':
                        case 'f':
                        case 'n':
                        case 'r':
                        case 't':
                            break;
                        case 'u':
                            if (p + 4 > n) throw FallbackSignal.Instance;
                            if (HexDigit(str[p]) < 0 || HexDigit(str[p + 1]) < 0 ||
                                HexDigit(str[p + 2]) < 0 || HexDigit(str[p + 3]) < 0)
                            {
                                throw FallbackSignal.Instance;
                            }
                            p += 4;
                            break;
                        default:
                            throw FallbackSignal.Instance;
                    }
                    continue;
                }
                throw FallbackSignal.Instance;
            }
            throw FallbackSignal.Instance;
        }

        private void SkipValue()
        {
            SkipWs();
            char ch = Peek();
            switch (ch)
            {
                case '"': SkipString(); break;
                case 'n':
                    if (!TryConsumeNull()) throw FallbackSignal.Instance;
                    break;
                case 't':
                case 'f':
                    ReadBoolean();
                    break;
                case '[':
                    _pos++;
                    SkipWs();
                    if (Peek() == ']') { _pos++; return; }
                    while (true)
                    {
                        SkipValue();
                        SkipWs();
                        char sep = Peek();
                        if (sep == ',') _pos++;
                        else if (sep == ']') { _pos++; return; }
                        else throw FallbackSignal.Instance;
                    }
                case '{':
                    _pos++;
                    SkipWs();
                    if (Peek() == '}') { _pos++; return; }
                    while (true)
                    {
                        SkipWs();
                        if (Peek() != '"') throw FallbackSignal.Instance;
                        SkipString();
                        ExpectChar(':');
                        SkipValue();
                        SkipWs();
                        char sep = Peek();
                        if (sep == ',') _pos++;
                        else if (sep == '}') { _pos++; return; }
                        else throw FallbackSignal.Instance;
                    }
                default:
                    SkipNumber();
                    break;
            }
        }

        private void SkipNumber()
        {
            string str = _s;
            int n = _len;
            int p = _pos;
            if (p < n && str[p] == '-') p++;
            if (p >= n) throw FallbackSignal.Instance;
            char first = str[p];
            if (first == '0')
            {
                p++;
                if (p < n && IsDigit(str[p])) throw FallbackSignal.Instance;
            }
            else if (first >= '1' && first <= '9')
            {
                p++;
                while (p < n && IsDigit(str[p])) p++;
            }
            else throw FallbackSignal.Instance;
            if (p < n && str[p] == '.')
            {
                p++;
                if (p >= n || !IsDigit(str[p])) throw FallbackSignal.Instance;
                while (p < n && IsDigit(str[p])) p++;
            }
            if (p < n && (str[p] == 'e' || str[p] == 'E'))
            {
                p++;
                if (p < n && (str[p] == '+' || str[p] == '-')) p++;
                if (p >= n || !IsDigit(str[p])) throw FallbackSignal.Instance;
                while (p < n && IsDigit(str[p])) p++;
            }
            _pos = p;
        }

        private string[] ReadStringArray()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyStrings; }
            int baseSsp = _ssp;
            while (true)
            {
                PushStr(ReadInternedString());
                SkipWs();
                char ch = Peek();
                if (ch == ',') _pos++;
                else if (ch == ']') { _pos++; return PopStrArray(baseSsp); }
                else throw FallbackSignal.Instance;
            }
        }

        private string[] ReadTypeTableStringArray()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyStrings; }
            int baseSsp = _ssp;
            while (true)
            {
                PushStr(ReadTypeTableString());
                SkipWs();
                char ch = Peek();
                if (ch == ',') _pos++;
                else if (ch == ']') { _pos++; return PopStrArray(baseSsp); }
                else throw FallbackSignal.Instance;
            }
        }

        private string[] ReadStringLiteralArray()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyStrings; }
            int baseSsp = _ssp;
            while (true)
            {
                PushStr(ReadStringLiteral());
                SkipWs();
                char ch = Peek();
                if (ch == ',') _pos++;
                else if (ch == ']') { _pos++; return PopStrArray(baseSsp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadIdentArray()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                Push(ReadInternedIdent(out _));
                SkipWs();
                char ch = Peek();
                if (ch == ',') _pos++;
                else if (ch == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private int[] ReadIntArray(bool typeTableMode)
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyInts; }
            var buf = new int[4];
            int count = 0;
            while (true)
            {
                int v = typeTableMode ? ReadTypeTableInt() : ReadInt();
                if (count == buf.Length) Array.Resize(ref buf, buf.Length << 1);
                buf[count++] = v;
                SkipWs();
                char ch = Peek();
                if (ch == ',') _pos++;
                else if (ch == ']')
                {
                    _pos++;
                    if (count == buf.Length) return buf;
                    var trimmed = new int[count];
                    Array.Copy(buf, trimmed, count);
                    return trimmed;
                }
                else throw FallbackSignal.Instance;
            }
        }

        private string ReadModuleNameStr()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return ""; }
            string first = ReadInternedString();
            SkipWs();
            char ch = Peek();
            if (ch == ']') { _pos++; return first; }
            var sb = new StringBuilder(first.Length + 16);
            sb.Append(first);
            while (ch == ',')
            {
                _pos++;
                sb.Append('.').Append(ReadInternedString());
                SkipWs();
                ch = Peek();
            }
            if (ch != ']') throw FallbackSignal.Instance;
            _pos++;
            return sb.ToString();
        }

        private object ReadModuleName() => _b.ModuleName(ReadModuleNameStr());

        // Single-sweep zero-allocation cached reader for `Just (ModuleName ...)` inside Qualified refs.
        private object ReadJustModuleNameCached()
        {
            string str = _s;
            int start = _pos;
            int n = _len;
            if (start < n && str[start] <= ' ') { SkipWsSlow(); start = _pos; }
            if (start >= n || str[start] != '[') throw FallbackSignal.Instance;
            int limit = Math.Min(n, start + 64);
            int p = start + 1;
            int h = '[';
            while (p < limit)
            {
                char c = str[p];
                h = 31 * h + c;
                if (c == ']')
                {
                    int spanLen = p - start + 1;
                    int slot = (h ^ (h >>> 8)) & ThreadScratch.ModCacheMask;
                    if (_sc.ModHash[slot] == h)
                    {
                        string? cachedRaw = _sc.ModRaw[slot];
                        if (cachedRaw != null && cachedRaw.Length == spanLen && str.AsSpan(start, spanLen).SequenceEqual(cachedRaw.AsSpan()))
                        {
                            _pos = p + 1;
                            return _sc.ModJust[slot]!;
                        }
                    }
                    object justMn = _b.Just(ReadModuleName());
                    if (_pos == p + 1)
                    {
                        _sc.ModRaw[slot] = str.Substring(start, spanLen);
                        _sc.ModJust[slot] = justMn;
                        _sc.ModHash[slot] = h;
                    }
                    return justMn;
                }
                if (c == '\\') break;
                p++;
            }
            return _b.Just(ReadModuleName());
        }

        private int ProbeTopLevelValueStart(string keyLiteral, int searchEnd)
        {
            int idx = _s.LastIndexOf(keyLiteral, searchEnd, StringComparison.Ordinal);
            if (idx <= 0) return -1;
            int p = idx + keyLiteral.Length;
            while (p < _len && _s[p] <= ' ') p++;
            if (p >= _len || _s[p] != ':') return -1;
            p++;
            while (p < _len && _s[p] <= ' ') p++;
            return p < _len ? p : -1;
        }

        public object ParseModule()
        {
            int preTtStart = _len > 0 ? ProbeTopLevelValueStart("\"typeTable\"", _len - 1) : -1;
            int preTtEnd = -1;
            int mnLimit = preTtStart > 0 ? preTtStart : (_len - 1);
            int preMnStart = mnLimit > 0 ? ProbeTopLevelValueStart("\"moduleName\"", mnLimit) : -1;
            if (preMnStart < 0 && preTtStart > 0)
            {
                preMnStart = ProbeTopLevelValueStart("\"moduleName\"", _len - 1);
            }
            int preMnEnd = -1;
            object? preModName = null;
            bool usedSinglePass = false;

            if (preMnStart > 0 && _s[preMnStart] == '[')
            {
                try
                {
                    _pos = preMnStart;
                    preModName = ReadModuleName();
                    preMnEnd = _pos;
                    _currentModuleName = preModName;
                    if (preTtStart > 0 && (_s[preTtStart] == '[' || _s[preTtStart] == 'n'))
                    {
                        _pos = preTtStart;
                        if (!TryConsumeNull()) DecodeTypeTable();
                        preTtEnd = _pos;
                    }
                    usedSinglePass = true;
                }
                catch (FallbackSignal)
                {
                    _typeTable = EmptyObjects;
                    _justTypeTable = Array.Empty<object?>();
                    _annTypeOnlyCache = Array.Empty<object?>();
                    _annForeignCache = Array.Empty<object?>();
                    _annSynthAppCache = Array.Empty<object?>();
                    _sourceBindingIdCache = Array.Empty<object?>();
                    _currentModuleName = null;
                    preTtStart = -1;
                    preMnStart = -1;
                    preModName = null;
                    usedSinglePass = false;
                }
            }

            _pos = 0;
            if (usedSinglePass)
            {
                return ParseModuleSinglePass(preMnStart, preMnEnd, preModName!, preTtStart, preTtEnd);
            }
            return ParseModuleTwoPass();
        }

        private object ParseModuleSinglePass(
            int preMnStart, int preMnEnd, object preModName,
            int preTtStart, int preTtEnd)
        {
            ExpectChar('{');
            object? modName = null;
            string? modPath = null;
            int pSourceSpan = -1;
            object[]? imports = null;
            object[]? exports = null;
            object[]? reExports = null;
            object[] dataDecls = EmptyObjects;
            object[] classDecls = EmptyObjects;
            object[]? decls = null;
            string[]? foreignNames = null;
            Dictionary<string, object>? foreignTypes = null;
            object[]? comments = null;
            bool sawTypeTable = false;

            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    SkipWs();
                    int valPos = _pos;
                    switch (kh)
                    {
                        case (9 << 8) | 't':
                            if (KeyEq("typeTable"))
                            {
                                if (valPos != preTtStart || preTtEnd < 0) throw FallbackSignal.Instance;
                                _pos = preTtEnd;
                                sawTypeTable = true;
                            }
                            else SkipValue();
                            break;
                        case (10 << 8) | 'm':
                            if (KeyEq("moduleName"))
                            {
                                if (valPos != preMnStart || preMnEnd < 0) throw FallbackSignal.Instance;
                                _pos = preMnEnd;
                                modName = preModName;
                            }
                            else if (KeyEq("modulePath")) modPath = ReadString();
                            else SkipValue();
                            break;
                        case (10 << 8) | 's':
                            if (KeyEq("sourceSpan")) { pSourceSpan = valPos; SkipSourceSpanFast(); }
                            else SkipValue();
                            break;
                        case (7 << 8) | 'i':
                            if (KeyEq("imports")) imports = ReadImports();
                            else SkipValue();
                            break;
                        case (7 << 8) | 'e':
                            if (KeyEq("exports")) exports = ReadIdentArray();
                            else SkipValue();
                            break;
                        case (9 << 8) | 'r':
                            if (KeyEq("reExports")) reExports = ReadReExports();
                            else SkipValue();
                            break;
                        case (9 << 8) | 'd':
                            if (KeyEq("dataDecls")) { if (!TryConsumeNull()) dataDecls = ReadDataDecls(); }
                            else SkipValue();
                            break;
                        case (10 << 8) | 'c':
                            if (KeyEq("classDecls")) { if (!TryConsumeNull()) classDecls = ReadClassDecls(); }
                            else SkipValue();
                            break;
                        case (5 << 8) | 'd':
                            if (KeyEq("decls")) decls = ReadTopBinds();
                            else SkipValue();
                            break;
                        case (7 << 8) | 'f':
                            if (KeyEq("foreign")) foreignNames = ReadStringArray();
                            else SkipValue();
                            break;
                        case (18 << 8) | 'f':
                            if (KeyEq("foreignAnnotations")) { if (!TryConsumeNull()) foreignTypes = ReadForeignAnnotations(); }
                            else SkipValue();
                            break;
                        case (8 << 8) | 'c':
                            if (KeyEq("comments")) comments = ReadComments();
                            else SkipValue();
                            break;
                        default:
                            SkipValue();
                            break;
                    }
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;

            SkipWs();
            if (_pos != _len) throw FallbackSignal.Instance;
            if (preTtStart >= 0 && !sawTypeTable) throw FallbackSignal.Instance;
            if (modName == null || modPath == null || pSourceSpan < 0 || imports == null
                || exports == null || reExports == null || decls == null || foreignNames == null || comments == null)
            {
                throw FallbackSignal.Instance;
            }
            _pos = pSourceSpan;
            object span = ReadSourceSpan(modPath);
            return BuildModule(modName, modPath, span, imports, exports, reExports, dataDecls, classDecls, decls, foreignNames, foreignTypes, comments);
        }

        private object ParseModuleTwoPass()
        {
            ExpectChar('{');
            int pTypeTable = -1;
            int pModuleName = -1;
            int pModulePath = -1;
            int pSourceSpan = -1;
            int pImports = -1;
            int pExports = -1;
            int pReExports = -1;
            int pDataDecls = -1;
            int pClassDecls = -1;
            int pDecls = -1;
            int pForeign = -1;
            int pForeignAnns = -1;
            int pComments = -1;

            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    SkipWs();
                    int valPos = _pos;
                    bool known = true;
                    switch (kh)
                    {
                        case (9 << 8) | 't': if (KeyEq("typeTable")) pTypeTable = valPos; else known = false; break;
                        case (10 << 8) | 'm':
                            if (KeyEq("moduleName")) pModuleName = valPos;
                            else if (KeyEq("modulePath")) pModulePath = valPos;
                            else known = false;
                            break;
                        case (10 << 8) | 's': if (KeyEq("sourceSpan")) pSourceSpan = valPos; else known = false; break;
                        case (7 << 8) | 'i': if (KeyEq("imports")) pImports = valPos; else known = false; break;
                        case (7 << 8) | 'e': if (KeyEq("exports")) pExports = valPos; else known = false; break;
                        case (9 << 8) | 'r': if (KeyEq("reExports")) pReExports = valPos; else known = false; break;
                        case (9 << 8) | 'd': if (KeyEq("dataDecls")) pDataDecls = valPos; else known = false; break;
                        case (10 << 8) | 'c': if (KeyEq("classDecls")) pClassDecls = valPos; else known = false; break;
                        case (5 << 8) | 'd': if (KeyEq("decls")) pDecls = valPos; else known = false; break;
                        case (7 << 8) | 'f': if (KeyEq("foreign")) pForeign = valPos; else known = false; break;
                        case (18 << 8) | 'f': if (KeyEq("foreignAnnotations")) pForeignAnns = valPos; else known = false; break;
                        case (8 << 8) | 'c': if (KeyEq("comments")) pComments = valPos; else known = false; break;
                        default: known = false; break;
                    }
                    if (known) SkipBalancedFast();
                    else SkipValue();
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;

            SkipWs();
            if (_pos != _len) throw FallbackSignal.Instance;
            if (pModuleName < 0 || pModulePath < 0 || pSourceSpan < 0 || pImports < 0
                || pExports < 0 || pReExports < 0 || pDecls < 0 || pForeign < 0 || pComments < 0)
            {
                throw FallbackSignal.Instance;
            }

            if (pTypeTable >= 0)
            {
                _pos = pTypeTable;
                if (!TryConsumeNull()) DecodeTypeTable();
            }

            _pos = pModuleName;
            object modName = ReadModuleName();
            _currentModuleName = modName;

            _pos = pModulePath;
            string modPath = ReadString();

            _pos = pSourceSpan;
            object span = ReadSourceSpan(modPath);

            _pos = pImports;
            object[] imports = ReadImports();

            _pos = pExports;
            object[] exports = ReadIdentArray();

            _pos = pReExports;
            object[] reExports = ReadReExports();

            object[] dataDecls = EmptyObjects;
            if (pDataDecls >= 0)
            {
                _pos = pDataDecls;
                if (!TryConsumeNull()) dataDecls = ReadDataDecls();
            }

            object[] classDecls = EmptyObjects;
            if (pClassDecls >= 0)
            {
                _pos = pClassDecls;
                if (!TryConsumeNull()) classDecls = ReadClassDecls();
            }

            _pos = pDecls;
            object[] decls = ReadTopBinds();

            _pos = pForeign;
            string[] foreignNames = ReadStringArray();
            Dictionary<string, object>? foreignTypes = null;
            if (pForeignAnns >= 0)
            {
                _pos = pForeignAnns;
                if (!TryConsumeNull()) foreignTypes = ReadForeignAnnotations();
            }

            _pos = pComments;
            object[] comments = ReadComments();

            return BuildModule(modName, modPath, span, imports, exports, reExports, dataDecls, classDecls, decls, foreignNames, foreignTypes, comments);
        }

        private object BuildModule(
            object modName, string modPath, object span, object[] imports, object[] exports,
            object[] reExports, object[] dataDecls, object[] classDecls, object[] decls,
            string[] foreignNames, Dictionary<string, object>? foreignTypes, object[] comments)
        {
            object[] foreignPairs = foreignNames.Length == 0 ? EmptyObjects : new object[foreignNames.Length];
            for (int i = 0; i < foreignNames.Length; i++)
            {
                string fnm = foreignNames[i];
                object fty = (foreignTypes != null && foreignTypes.TryGetValue(fnm, out object? found)) ? found : _b.Nothing;
                foreignPairs[i] = _b.Tuple(_b.Ident(fnm), fty);
            }
            object foreignMap = _b.MkForeignMap(foreignPairs);

            var m2 = _b.MkModule(modName, modPath, span, imports, exports, reExports)
                as Func<object, object, object, object, object, object>
                ?? throw FallbackSignal.Instance;
            return m2(dataDecls, classDecls, decls, foreignMap, comments);
        }

        private int ReadIntArrayIntoScratch(bool typeTableMode)
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return 0; }
            int[] buf = _sc.IntBuf;
            int cnt = 0;
            while (true)
            {
                int v = typeTableMode ? ReadTypeTableInt() : ReadInt();
                if (cnt == buf.Length)
                {
                    Array.Resize(ref buf, cnt << 1);
                    _sc.IntBuf = buf;
                }
                buf[cnt++] = v;
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return cnt; }
                else throw FallbackSignal.Instance;
            }
        }

        private static string JoinFqn(string[] parts) => parts.Length switch
        {
            0 => "",
            1 => parts[0],
            2 => string.Concat(parts[0], ".", parts[1]),
            3 => string.Concat(parts[0], ".", parts[1], ".", parts[2]),
            _ => string.Join('.', parts),
        };

        private void DecodeTypeTable()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; _typeCount = 0; return; }
            object?[] resolved = _sc.TypeResolved;
            TypeEntry?[] pending = _sc.TypePending;
            int cap = resolved.Length;
            int n = 0;
            int unresolved = 0;
            while (true)
            {
                if (n == cap)
                {
                    cap <<= 1;
                    Array.Resize(ref resolved, cap);
                    Array.Resize(ref pending, cap);
                    _sc.TypeResolved = resolved;
                    _sc.TypePending = pending;
                }
                object? eager = ReadTypeEntryEager(resolved, n, pending);
                if (eager != null) resolved[n] = eager;
                else unresolved++;
                n++;
                SkipWs();
                char ch = Peek();
                if (ch == ',') _pos++;
                else if (ch == ']') { _pos++; break; }
                else throw FallbackSignal.Instance;
            }

            // Mirror TypeTable.purs exact settlement: settle fixed-point, force first unresolved, repeat.
            while (unresolved > 0)
            {
                bool progress = true;
                while (progress && unresolved > 0)
                {
                    progress = false;
                    for (int i = 0; i < n; i++)
                    {
                        if (resolved[i] != null) continue;
                        object? val = TryResolveType(pending[i]!, resolved, n, false);
                        if (val != null)
                        {
                            resolved[i] = val;
                            pending[i] = null;
                            unresolved--;
                            progress = true;
                        }
                    }
                }
                if (unresolved > 0)
                {
                    for (int i = 0; i < n; i++)
                    {
                        if (resolved[i] != null) continue;
                        object? val = TryResolveType(pending[i]!, resolved, n, true);
                        if (val == null) throw FallbackSignal.Instance;
                        resolved[i] = val;
                        pending[i] = null;
                        unresolved--;
                        break;
                    }
                }
            }
            _typeTable = resolved;
            _typeCount = n;
            _sc.EnsureTypeCap(n);
            _justTypeTable = _sc.TypeJust;
            _annTypeOnlyCache = _sc.TypeAnn;
            _annForeignCache = _sc.TypeAnnFor;
            _annSynthAppCache = _sc.TypeAnnSyn;
        }

        private object? ReadTypeEntryEager(object?[] resolved, int count, TypeEntry?[] pending)
        {
            SkipWs();
            char ch = Peek();
            if (ch == '"' || ch == '[')
            {
                string tag = ReadTypeTableString();
                object? prim = StaticPrimType(tag);
                if (prim == null) throw FallbackSignal.Instance;
                return prim;
            }
            if (ch != '{') throw FallbackSignal.Instance;
            _pos++;
            string? typeTag = null;
            string? tvShort = null;
            string? nameStr = null;
            string? valueStr = null;
            string[]? fqnArr = null;
            string[]? varsArr = null;
            bool sawArgs = false;
            int argsCount = 0;
            int constructorId = -1;
            int retId = -1;
            int elementId = -1;
            int rowId = -1;
            int bodyId = -1;
            int tailId = -1;
            bool hasTail = false;
            bool sawConstructor = false;
            bool sawRet = false;
            bool sawElement = false;
            bool sawRow = false;
            bool sawBody = false;
            List<string>? rowLabels = null;
            int[]? rowIds = null;
            List<string[]>? cFqns = null;
            List<int[]>? cArgs = null;

            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    switch (kh)
                    {
                        case (4 << 8) | 't':
                            if (KeyEq("type")) typeTag = ReadTypeTableString();
                            else if (KeyEq("tail"))
                            {
                                if (!TryConsumeNull()) { tailId = ReadTypeTableInt(); hasTail = true; }
                            }
                            else SkipValue();
                            break;
                        case (7 << 8) | 'T':
                            if (KeyEq("TypeVar")) tvShort = ReadTypeTableString();
                            else SkipValue();
                            break;
                        case (4 << 8) | 'n':
                            if (KeyEq("name")) nameStr = ReadTypeTableString();
                            else SkipValue();
                            break;
                        case (5 << 8) | 'v':
                            if (KeyEq("value")) valueStr = ReadTypeTableString();
                            else SkipValue();
                            break;
                        case (3 << 8) | 'f':
                            if (KeyEq("fqn")) fqnArr = ReadTypeTableStringArray();
                            else SkipValue();
                            break;
                        case (4 << 8) | 'v':
                            if (KeyEq("vars")) varsArr = ReadTypeTableStringArray();
                            else SkipValue();
                            break;
                        case (4 << 8) | 'a':
                            if (KeyEq("args")) { argsCount = ReadIntArrayIntoScratch(true); sawArgs = true; }
                            else SkipValue();
                            break;
                        case (11 << 8) | 'c':
                            if (KeyEq("constructor")) { constructorId = ReadTypeTableInt(); sawConstructor = true; }
                            else if (KeyEq("constraints"))
                            {
                                cFqns = new List<string[]>(2);
                                cArgs = new List<int[]>(2);
                                ExpectChar('[');
                                SkipWs();
                                if (Peek() != ']')
                                {
                                    while (true)
                                    {
                                        ExpectChar('{');
                                        string[]? cf = null;
                                        int[]? ca = null;
                                        SkipWs();
                                        if (Peek() != '}')
                                        {
                                            while (true)
                                            {
                                                int ckh = ScanPlainKey();
                                                ExpectChar(':');
                                                if (ckh == ((3 << 8) | 'f') && KeyEq("fqn")) cf = ReadTypeTableStringArray();
                                                else if (ckh == ((4 << 8) | 'a') && KeyEq("args")) ca = ReadIntArray(true);
                                                else SkipValue();
                                                SkipWs();
                                                char sep2 = Peek();
                                                if (sep2 == ',') _pos++;
                                                else if (sep2 == '}') { _pos++; break; }
                                                else throw FallbackSignal.Instance;
                                            }
                                        }
                                        else _pos++;
                                        if (cf == null || ca == null) throw FallbackSignal.Instance;
                                        cFqns.Add(cf);
                                        cArgs.Add(ca);
                                        SkipWs();
                                        char sep1 = Peek();
                                        if (sep1 == ',') _pos++;
                                        else if (sep1 == ']') { _pos++; break; }
                                        else throw FallbackSignal.Instance;
                                    }
                                }
                                else _pos++;
                            }
                            else SkipValue();
                            break;
                        case (3 << 8) | 'r':
                            if (KeyEq("ret")) { retId = ReadTypeTableInt(); sawRet = true; }
                            else if (KeyEq("row")) { rowId = ReadTypeTableInt(); sawRow = true; }
                            else SkipValue();
                            break;
                        case (7 << 8) | 'e':
                            if (KeyEq("element")) { elementId = ReadTypeTableInt(); sawElement = true; }
                            else SkipValue();
                            break;
                        case (4 << 8) | 'b':
                            if (KeyEq("body")) { bodyId = ReadTypeTableInt(); sawBody = true; }
                            else SkipValue();
                            break;
                        case (6 << 8) | 'f':
                            if (KeyEq("fields"))
                            {
                                rowLabels = new List<string>(4);
                                var tmpIds = new int[4];
                                int cnt = 0;
                                ExpectChar('[');
                                SkipWs();
                                if (Peek() != ']')
                                {
                                    while (true)
                                    {
                                        ExpectChar('{');
                                        string? fl = null;
                                        int ft = -1;
                                        bool sawFt = false;
                                        SkipWs();
                                        if (Peek() != '}')
                                        {
                                            while (true)
                                            {
                                                int fkh = ScanPlainKey();
                                                ExpectChar(':');
                                                if (fkh == ((5 << 8) | 'l') && KeyEq("label")) fl = ReadTypeTableString();
                                                else if (fkh == ((4 << 8) | 't') && KeyEq("type")) { ft = ReadTypeTableInt(); sawFt = true; }
                                                else SkipValue();
                                                SkipWs();
                                                char sep2 = Peek();
                                                if (sep2 == ',') _pos++;
                                                else if (sep2 == '}') { _pos++; break; }
                                                else throw FallbackSignal.Instance;
                                            }
                                        }
                                        else _pos++;
                                        if (fl == null || !sawFt) throw FallbackSignal.Instance;
                                        rowLabels.Add(fl);
                                        if (cnt == tmpIds.Length) Array.Resize(ref tmpIds, cnt << 1);
                                        tmpIds[cnt++] = ft;
                                        SkipWs();
                                        char sep1 = Peek();
                                        if (sep1 == ',') _pos++;
                                        else if (sep1 == ']') { _pos++; break; }
                                        else throw FallbackSignal.Instance;
                                    }
                                }
                                else _pos++;
                                if (cnt == 0) rowIds = EmptyInts;
                                else if (cnt == tmpIds.Length) rowIds = tmpIds;
                                else
                                {
                                    rowIds = new int[cnt];
                                    Array.Copy(tmpIds, rowIds, cnt);
                                }
                            }
                            else SkipValue();
                            break;
                        default:
                            SkipValue();
                            break;
                    }
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;

            if (typeTag == null)
            {
                if (tvShort != null) return _b.TTypeVar(tvShort);
                throw FallbackSignal.Instance;
            }
            object? primObj = StaticPrimType(typeTag);
            if (primObj != null) return primObj;

            int[] ibuf = _sc.IntBuf;
            switch (typeTag)
            {
                case "TypeVar":
                    if (nameStr == null) throw FallbackSignal.Instance;
                    return _b.TTypeVar(nameStr);
                case "TypeLevelString":
                    if (valueStr == null) throw FallbackSignal.Instance;
                    return _b.TTypeLevelString(valueStr);
                case "Array":
                    if (!sawElement) throw FallbackSignal.Instance;
                    if ((uint)elementId < (uint)count && resolved[elementId] != null) return _b.TArray(resolved[elementId]!);
                    pending[count] = new TypeEntry(TypeEntry.Array) { Id0 = elementId };
                    return null;
                case "Record":
                    if (!sawRow) throw FallbackSignal.Instance;
                    if ((uint)rowId < (uint)count && resolved[rowId] != null) return _b.TRecord(resolved[rowId]!);
                    pending[count] = new TypeEntry(TypeEntry.Record) { Id0 = rowId };
                    return null;
                case "ForAll":
                    if (varsArr == null || !sawBody) throw FallbackSignal.Instance;
                    if ((uint)bodyId < (uint)count && resolved[bodyId] != null) return _b.TForAll(varsArr, resolved[bodyId]!);
                    pending[count] = new TypeEntry(TypeEntry.ForAll) { StrArr = varsArr, Id0 = bodyId };
                    return null;
                case "TypeLam":
                    if (varsArr == null || !sawBody) throw FallbackSignal.Instance;
                    if ((uint)bodyId < (uint)count && resolved[bodyId] != null) return _b.TTypeLam(varsArr, resolved[bodyId]!);
                    pending[count] = new TypeEntry(TypeEntry.TypeLam) { StrArr = varsArr, Id0 = bodyId };
                    return null;
                case "Adt":
                {
                    if (fqnArr == null || !sawArgs) throw FallbackSignal.Instance;
                    string joined = JoinFqn(fqnArr);
                    object[]? args = TryResolveScratchIds(ibuf, argsCount, resolved, count);
                    if (args != null) return _b.TAdt(joined, fqnArr, args);
                    pending[count] = new TypeEntry(TypeEntry.Adt) { Str = joined, StrArr = fqnArr, IntArr = CopyScratchInts(ibuf, argsCount) };
                    return null;
                }
                case "TypeApp":
                {
                    if (!sawConstructor || !sawArgs) throw FallbackSignal.Instance;
                    if ((uint)constructorId < (uint)count && resolved[constructorId] != null)
                    {
                        object[]? args = TryResolveScratchIds(ibuf, argsCount, resolved, count);
                        if (args != null) return _b.TTypeApp(resolved[constructorId]!, args);
                    }
                    pending[count] = new TypeEntry(TypeEntry.TypeApp) { Id0 = constructorId, IntArr = CopyScratchInts(ibuf, argsCount) };
                    return null;
                }
                case "Func":
                {
                    if (!sawArgs || !sawRet) throw FallbackSignal.Instance;
                    if ((uint)retId < (uint)count && resolved[retId] != null)
                    {
                        object[]? args = TryResolveScratchIds(ibuf, argsCount, resolved, count);
                        if (args != null) return _b.TFunc(args, resolved[retId]!);
                    }
                    pending[count] = new TypeEntry(TypeEntry.Func) { IntArr = CopyScratchInts(ibuf, argsCount), Id0 = retId };
                    return null;
                }
                case "Row":
                {
                    if (rowLabels == null || rowIds == null) throw FallbackSignal.Instance;
                    int m = rowIds.Length;
                    bool ok = !hasTail || ((uint)tailId < (uint)count && resolved[tailId] != null);
                    if (ok)
                    {
                        for (int i = 0; i < m; i++)
                        {
                            int rid = rowIds[i];
                            if ((uint)rid >= (uint)count || resolved[rid] == null) { ok = false; break; }
                        }
                    }
                    if (ok)
                    {
                        object[] fields = m == 0 ? EmptyObjects : new object[m];
                        for (int i = 0; i < m; i++) fields[i] = _b.Tuple(rowLabels[i], resolved[rowIds[i]]!);
                        object tail = hasTail ? _b.Just(resolved[tailId]!) : _b.Nothing;
                        return _b.TRow(fields, tail);
                    }
                    pending[count] = new TypeEntry(TypeEntry.Row) { RowLabels = rowLabels, RowIds = rowIds, HasTail = hasTail, Id0 = tailId };
                    return null;
                }
                case "ConstrainedType":
                {
                    if (cFqns == null || !sawBody) throw FallbackSignal.Instance;
                    var ce = new TypeEntry(TypeEntry.Constrained) { CFqns = cFqns, CArgs = cArgs, Id0 = bodyId };
                    object? val = TryResolveTypePrefix(ce, resolved, count);
                    if (val != null) return val;
                    pending[count] = ce;
                    return null;
                }
                default:
                    throw FallbackSignal.Instance;
            }
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private static object[]? TryResolveScratchIds(int[] ibuf, int count, object?[] resolved, int limit)
        {
            if (count == 0) return EmptyObjects;
            for (int i = 0; i < count; i++)
            {
                int id = ibuf[i];
                if ((uint)id >= (uint)limit || resolved[id] == null) return null;
            }
            var outArr = new object[count];
            for (int i = 0; i < count; i++) outArr[i] = resolved[ibuf[i]]!;
            return outArr;
        }

        private static int[] CopyScratchInts(int[] ibuf, int count)
        {
            if (count == 0) return EmptyInts;
            var res = new int[count];
            Array.Copy(ibuf, res, count);
            return res;
        }

        private object? TryResolveTypePrefix(TypeEntry e, object?[] resolved, int limit)
        {
            if (e.Kind == TypeEntry.Constrained)
            {
                if ((uint)e.Id0 >= (uint)limit) return null;
                object? body = resolved[e.Id0];
                if (body == null) return null;
                int m = e.CFqns!.Count;
                object[] cs = m == 0 ? EmptyObjects : new object[m];
                for (int i = 0; i < m; i++)
                {
                    int[] ids = e.CArgs![i];
                    object[] cArgs = ids.Length == 0 ? EmptyObjects : new object[ids.Length];
                    for (int j = 0; j < ids.Length; j++)
                    {
                        int id = ids[j];
                        if ((uint)id >= (uint)limit) return null;
                        object? v = resolved[id];
                        if (v == null) return null;
                        cArgs[j] = v;
                    }
                    cs[i] = _b.Tuple(e.CFqns[i], cArgs);
                }
                return _b.TConstrainedType(cs, body);
            }
            return null;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private object? ResolveTypeId(int id, object?[] resolved, int count, bool force)
        {
            if ((uint)id < (uint)count)
            {
                object? v = resolved[id];
                if (v != null) return v;
            }
            return force ? _b.TAny : null;
        }

        private object[]? ResolveTypeIds(int[] ids, object?[] resolved, int count, bool force)
        {
            int n = ids.Length;
            if (n == 0) return EmptyObjects;
            var outArr = new object[n];
            for (int i = 0; i < n; i++)
            {
                object? v = ResolveTypeId(ids[i], resolved, count, force);
                if (v == null) return null;
                outArr[i] = v;
            }
            return outArr;
        }

        private object? TryResolveType(TypeEntry e, object?[] resolved, int count, bool force)
        {
            switch (e.Kind)
            {
                case TypeEntry.Static: return e.StaticVal;
                case TypeEntry.Adt:
                {
                    object[]? args = ResolveTypeIds(e.IntArr!, resolved, count, force);
                    return args == null ? null : _b.TAdt(e.Str!, e.StrArr!, args);
                }
                case TypeEntry.TypeApp:
                {
                    object? c = ResolveTypeId(e.Id0, resolved, count, force);
                    if (c == null) return null;
                    object[]? args = ResolveTypeIds(e.IntArr!, resolved, count, force);
                    return args == null ? null : _b.TTypeApp(c, args);
                }
                case TypeEntry.Func:
                {
                    object[]? args = ResolveTypeIds(e.IntArr!, resolved, count, force);
                    if (args == null) return null;
                    object? ret = ResolveTypeId(e.Id0, resolved, count, force);
                    return ret == null ? null : _b.TFunc(args, ret);
                }
                case TypeEntry.Array:
                {
                    object? el = ResolveTypeId(e.Id0, resolved, count, force);
                    return el == null ? null : _b.TArray(el);
                }
                case TypeEntry.Record:
                {
                    object? row = ResolveTypeId(e.Id0, resolved, count, force);
                    return row == null ? null : _b.TRecord(row);
                }
                case TypeEntry.Row:
                {
                    int[] rids = e.RowIds!;
                    int m = rids.Length;
                    object[] fields = m == 0 ? EmptyObjects : new object[m];
                    for (int i = 0; i < m; i++)
                    {
                        object? ft = ResolveTypeId(rids[i], resolved, count, force);
                        if (ft == null) return null;
                        fields[i] = _b.Tuple(e.RowLabels![i], ft);
                    }
                    object tail;
                    if (!e.HasTail) tail = _b.Nothing;
                    else
                    {
                        object? tv = ResolveTypeId(e.Id0, resolved, count, force);
                        if (tv == null) return null;
                        tail = _b.Just(tv);
                    }
                    return _b.TRow(fields, tail);
                }
                case TypeEntry.ForAll:
                {
                    object? body = ResolveTypeId(e.Id0, resolved, count, force);
                    return body == null ? null : _b.TForAll(e.StrArr!, body);
                }
                case TypeEntry.TypeLam:
                {
                    object? body = ResolveTypeId(e.Id0, resolved, count, force);
                    return body == null ? null : _b.TTypeLam(e.StrArr!, body);
                }
                case TypeEntry.Constrained:
                {
                    int m = e.CFqns!.Count;
                    object[] cs = m == 0 ? EmptyObjects : new object[m];
                    for (int i = 0; i < m; i++)
                    {
                        object[]? cArgs = ResolveTypeIds(e.CArgs![i], resolved, count, force);
                        if (cArgs == null) return null;
                        cs[i] = _b.Tuple(e.CFqns[i], cArgs);
                    }
                    object? body = ResolveTypeId(e.Id0, resolved, count, force);
                    return body == null ? null : _b.TConstrainedType(cs, body);
                }
                default:
                    throw FallbackSignal.Instance;
            }
        }

        private object? StaticPrimType(string name) => name switch
        {
            "Int" => _b.TInt,
            "Number" => _b.TNumber,
            "String" => _b.TString,
            "Char" => _b.TChar,
            "Boolean" => _b.TBoolean,
            "Unit" => _b.TUnit,
            "Any" => _b.TAny,
            _ => null,
        };

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private object LookupTypeStrict(int id)
        {
            if ((uint)id >= (uint)_typeCount) throw FallbackSignal.Instance;
            return _typeTable[id]!;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private object LookupTypeMaybe(int id)
        {
            if ((uint)id >= (uint)_typeCount) return _b.Nothing;
            object? cached = _justTypeTable[id];
            if (cached == null)
            {
                cached = _b.Just(_typeTable[id]!);
                _justTypeTable[id] = cached;
            }
            return cached;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private object LookupAnnTypeOnly(int id)
        {
            if ((uint)id >= (uint)_typeCount) return _b.EmptyAnn;
            object? cached = _annTypeOnlyCache[id];
            if (cached == null)
            {
                cached = _b.AnnTypeOnly(LookupTypeMaybe(id));
                _annTypeOnlyCache[id] = cached;
            }
            return cached;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private object LookupAnnForeign(int id)
        {
            if ((uint)id >= (uint)_typeCount) return _b.AnnForeignNoType;
            object? cached = _annForeignCache[id];
            if (cached == null)
            {
                cached = _b.Ann(_b.EmptySpan, _b.JustIsForeign, LookupTypeMaybe(id), _b.Nothing);
                _annForeignCache[id] = cached;
            }
            return cached;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private object LookupAnnSynthApp(int id)
        {
            if ((uint)id >= (uint)_typeCount) return _b.AnnSynthAppNoType;
            object? cached = _annSynthAppCache[id];
            if (cached == null)
            {
                cached = _b.Ann(_b.EmptySpan, _b.JustIsSyntheticApp, LookupTypeMaybe(id), _b.Nothing);
                _annSynthAppCache[id] = cached;
            }
            return cached;
        }

        [MethodImpl(MethodImplOptions.AggressiveInlining)]
        private object GetSourceBindingId(int bindingId)
        {
            if ((uint)bindingId < 4096u)
            {
                if (bindingId >= _sourceBindingIdCache.Length)
                {
                    int newLen = _sourceBindingIdCache.Length == 0 ? 64 : _sourceBindingIdCache.Length;
                    while (newLen <= bindingId) newLen <<= 1;
                    Array.Resize(ref _sourceBindingIdCache, newLen);
                    _sc.SourceBid = _sourceBindingIdCache;
                }
                if (bindingId > _maxBindingId) _maxBindingId = bindingId;
                object? cached = _sourceBindingIdCache[bindingId];
                if (cached == null)
                {
                    cached = _b.SourceBindingId(_currentModuleName!, BoxInt(bindingId));
                    _sourceBindingIdCache[bindingId] = cached;
                }
                return cached;
            }
            return _b.SourceBindingId(_currentModuleName!, BoxInt(bindingId));
        }

        private object ReadSourcePos()
        {
            ExpectChar('[');
            int line = ReadInt();
            ExpectChar(',');
            int col = ReadInt();
            ExpectChar(']');
            return _b.SourcePos(BoxInt(line), BoxInt(col));
        }

        private object ReadSourceSpan(string path)
        {
            ExpectChar('{');
            object? start = null;
            object? end = null;
            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    if (kh == ((5 << 8) | 's') && KeyEq("start")) start = ReadSourcePos();
                    else if (kh == ((3 << 8) | 'e') && KeyEq("end")) end = ReadSourcePos();
                    else SkipValue();
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;
            if (start == null || end == null) throw FallbackSignal.Instance;
            return _b.SourceSpan(path, start, end);
        }

        private object ReadJustMeta()
        {
            ExpectChar('{');
            int metaKind = 0; // 1=IsCtor 2=IsNewtype 3=IsTcCtor 4=IsForeign 5=IsWhere 6=IsSynthApp
            object? ctorType = null;
            object[]? idents = null;
            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    switch (kh)
                    {
                        case (8 << 8) | 'm':
                            if (KeyEq("metaType"))
                            {
                                int mh = ScanPlainKey();
                                metaKind = mh switch
                                {
                                    (13 << 8) | 'I' => KeyEq("IsConstructor") ? 1 : -1,
                                    (9 << 8) | 'I' => KeyEq("IsNewtype") ? 2 : (KeyEq("IsForeign") ? 4 : -1),
                                    (22 << 8) | 'I' => KeyEq("IsTypeClassConstructor") ? 3 : -1,
                                    (7 << 8) | 'I' => KeyEq("IsWhere") ? 5 : -1,
                                    (14 << 8) | 'I' => KeyEq("IsSyntheticApp") ? 6 : -1,
                                    _ => -1,
                                };
                                if (metaKind < 0) throw FallbackSignal.Instance;
                            }
                            else SkipValue();
                            break;
                        case (15 << 8) | 'c':
                            if (KeyEq("constructorType"))
                            {
                                int cth = ScanPlainKey();
                                if (cth == ((11 << 8) | 'P') && KeyEq("ProductType")) ctorType = _b.ProductType;
                                else if (cth == ((7 << 8) | 'S') && KeyEq("SumType")) ctorType = _b.SumType;
                                else throw FallbackSignal.Instance;
                            }
                            else SkipValue();
                            break;
                        case (11 << 8) | 'i':
                            if (KeyEq("identifiers")) idents = ReadIdentArray();
                            else SkipValue();
                            break;
                        default:
                            SkipValue();
                            break;
                    }
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;
            return metaKind switch
            {
                1 => (ctorType != null && idents != null) ? _b.Just(_b.IsConstructor(ctorType, idents)) : throw FallbackSignal.Instance,
                2 => _b.JustIsNewtype,
                3 => _b.JustIsTypeClassConstructor,
                4 => _b.JustIsForeign,
                5 => _b.JustIsWhere,
                6 => _b.JustIsSyntheticApp,
                _ => throw FallbackSignal.Instance,
            };
        }

        private object ReadBindingUsage(out int bindingIdOut)
        {
            ExpectChar('{');
            int bindingId = -1;
            bool sawBid = false;
            object maxUses = _b.Nothing;
            object escaping = _b.Nothing;
            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    switch (kh)
                    {
                        case (9 << 8) | 'b':
                            if (KeyEq("bindingId")) { bindingId = ReadStrictNonNegInt(); sawBid = true; }
                            else SkipValue();
                            break;
                        case (7 << 8) | 'm':
                            if (KeyEq("maxUses"))
                            {
                                if (!TryConsumeNull())
                                {
                                    double d = ReadNumber();
                                    if (!double.IsFinite(d) || d < 0.0 || Math.Floor(d) != d) throw FallbackSignal.Instance;
                                    if (d <= int.MaxValue)
                                    {
                                        int mu = (int)d;
                                        maxUses = (uint)mu < (uint)_b.JustSmallInts.Length ? _b.JustSmallInts[mu] : _b.Just(BoxInt(mu));
                                    }
                                    else maxUses = _b.Nothing;
                                }
                            }
                            else SkipValue();
                            break;
                        case (21 << 8) | 'h':
                            if (KeyEq("hasEscapingUseContext"))
                            {
                                if (!TryConsumeNull()) escaping = ReadBoolean() ? _b.JustTrue : _b.JustFalse;
                            }
                            else SkipValue();
                            break;
                        default:
                            SkipValue();
                            break;
                    }
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;
            if (!sawBid) throw FallbackSignal.Instance;
            bindingIdOut = bindingId;
            return _b.BindingUsage(GetSourceBindingId(bindingId), maxUses, escaping);
        }

        private object ReadVariableUse(out int bindingIdOut)
        {
            ExpectChar('{');
            int bindingId = -1;
            bool sawBid = false;
            object lastLocalUse = _b.Nothing;
            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    if (kh == ((9 << 8) | 'b') && KeyEq("bindingId"))
                    {
                        bindingId = ReadStrictNonNegInt();
                        sawBid = true;
                    }
                    else if (kh == ((12 << 8) | 'l') && KeyEq("lastLocalUse"))
                    {
                        if (!TryConsumeNull())
                        {
                            if (!ReadBoolean()) throw FallbackSignal.Instance;
                            lastLocalUse = _b.JustTrue;
                        }
                    }
                    else SkipValue();
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;
            if (!sawBid) throw FallbackSignal.Instance;
            bindingIdOut = bindingId;
            return _b.VariableUse(GetSourceBindingId(bindingId), lastLocalUse);
        }

        private object ReadAnnWithUsage(out AnnUsageInfo u)
        {
            ExpectChar('{');
            u = default;
            object meta = _b.Nothing;
            bool hasMeta = false;
            int typeId = -1;
            bool hasType = false;
            object bUsage = _b.Nothing;
            object vUsage = _b.Nothing;
            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    switch (kh)
                    {
                        case (10 << 8) | 's':
                            if (KeyEq("sourceSpan")) SkipSourceSpanFast();
                            else SkipValue();
                            break;
                        case (4 << 8) | 'm':
                            if (KeyEq("meta"))
                            {
                                if (!TryConsumeNull()) { meta = ReadJustMeta(); hasMeta = true; }
                            }
                            else SkipValue();
                            break;
                        case (4 << 8) | 't':
                            if (KeyEq("type"))
                            {
                                if (!TryConsumeNull()) { typeId = ReadInt(); hasType = true; }
                            }
                            else SkipValue();
                            break;
                        case (12 << 8) | 'b':
                            if (KeyEq("bindingUsage"))
                            {
                                if (!TryConsumeNull())
                                {
                                    bUsage = _b.Just(ReadBindingUsage(out int bid));
                                    u.HasBindingUsage = true;
                                    u.BindingId = bid;
                                }
                            }
                            else SkipValue();
                            break;
                        case (11 << 8) | 'v':
                            if (KeyEq("variableUse"))
                            {
                                if (!TryConsumeNull())
                                {
                                    vUsage = _b.Just(ReadVariableUse(out int vbid));
                                    u.HasVariableUse = true;
                                    u.VarUseBindingId = vbid;
                                }
                            }
                            else SkipValue();
                            break;
                        default:
                            SkipValue();
                            break;
                    }
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;

            if (u.IsPlain())
            {
                if (!hasMeta) return hasType ? LookupAnnTypeOnly(typeId) : _b.EmptyAnn;
                if (ReferenceEquals(meta, _b.JustIsForeign)) return hasType ? LookupAnnForeign(typeId) : _b.AnnForeignNoType;
                if (ReferenceEquals(meta, _b.JustIsSyntheticApp)) return hasType ? LookupAnnSynthApp(typeId) : _b.AnnSynthAppNoType;
                if (!hasType)
                {
                    if (ReferenceEquals(meta, _b.JustIsNewtype)) return _b.AnnNewtypeNoType;
                    if (ReferenceEquals(meta, _b.JustIsTypeClassConstructor)) return _b.AnnTcCtorNoType;
                    if (ReferenceEquals(meta, _b.JustIsWhere)) return _b.AnnWhereNoType;
                }
                return _b.Ann(_b.EmptySpan, meta, hasType ? LookupTypeMaybe(typeId) : _b.Nothing, _b.Nothing);
            }
            object typeVal = hasType ? LookupTypeMaybe(typeId) : _b.Nothing;
            object usageVal = _b.Just(_b.SourceUsage(bUsage, vUsage));
            return _b.Ann(_b.EmptySpan, meta, typeVal, usageVal);
        }

        private object ReadForeignAnnType()
        {
            ExpectChar('{');
            int typeId = -1;
            bool hasType = false;
            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    if (kh == ((4 << 8) | 't') && KeyEq("type"))
                    {
                        if (!TryConsumeNull()) { typeId = ReadInt(); hasType = true; }
                    }
                    else if (kh == ((4 << 8) | 'm') && KeyEq("meta"))
                    {
                        if (!TryConsumeNull()) ReadJustMeta();
                    }
                    else if (kh == ((10 << 8) | 's') && KeyEq("sourceSpan"))
                    {
                        SkipSourceSpanFast();
                    }
                    else SkipValue();
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;
            return hasType ? LookupTypeMaybe(typeId) : _b.Nothing;
        }

        private Dictionary<string, object> ReadForeignAnnotations()
        {
            ExpectChar('{');
            var map = new Dictionary<string, object>(StringComparer.Ordinal);
            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    string key = ReadString();
                    ExpectChar(':');
                    map[key] = ReadForeignAnnType();
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;
            return map;
        }

        private object[] ReadImports()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                ExpectChar('{');
                object? ann = null;
                object? mod = null;
                SkipWs();
                if (Peek() != '}')
                {
                    while (true)
                    {
                        int kh = ScanPlainKey();
                        ExpectChar(':');
                        if (kh == ((10 << 8) | 'a') && KeyEq("annotation"))
                        {
                            ann = ReadAnnWithUsage(out AnnUsageInfo u);
                            RequirePlain(in u);
                        }
                        else if (kh == ((10 << 8) | 'm') && KeyEq("moduleName")) mod = ReadModuleName();
                        else SkipValue();
                        SkipWs();
                        char sep2 = Peek();
                        if (sep2 == ',') _pos++;
                        else if (sep2 == '}') { _pos++; break; }
                        else throw FallbackSignal.Instance;
                    }
                }
                else _pos++;
                if (ann == null || mod == null) throw FallbackSignal.Instance;
                Push(_b.Imp(ann, mod));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadReExports()
        {
            ExpectChar('{');
            SkipWs();
            if (Peek() == '}') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            HashSet<string>? seenKeys = null;
            while (true)
            {
                string mnStr = ReadInternedString();
                if (seenKeys != null && !seenKeys.Add(mnStr)) throw FallbackSignal.Instance;
                object mn = _b.ModuleName(mnStr);
                ExpectChar(':');
                ExpectChar('[');
                SkipWs();
                if (Peek() != ']')
                {
                    while (true)
                    {
                        object id = ReadInternedIdent(out _);
                        Push(_b.ReExport(mn, id));
                        SkipWs();
                        char sep2 = Peek();
                        if (sep2 == ',') _pos++;
                        else if (sep2 == ']') { _pos++; break; }
                        else throw FallbackSignal.Instance;
                    }
                }
                else _pos++;
                SkipWs();
                char sep = Peek();
                if (sep == ',')
                {
                    if (seenKeys == null) seenKeys = new HashSet<string>(StringComparer.Ordinal) { mnStr };
                    _pos++;
                }
                else if (sep == '}') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadDataDecls()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                ExpectChar('{');
                string? name = null;
                string? altName = null;
                string[]? vars = null;
                string[]? altVars = null;
                object[]? ctors = null;
                SkipWs();
                if (Peek() != '}')
                {
                    while (true)
                    {
                        int kh = ScanPlainKey();
                        ExpectChar(':');
                        switch (kh)
                        {
                            case (4 << 8) | 'n': if (KeyEq("name")) name = ReadInternedString(); else SkipValue(); break;
                            case (8 << 8) | 't':
                                if (KeyEq("typeName")) altName = ReadInternedString();
                                else if (KeyEq("typeVars")) { if (!TryConsumeNull()) altVars = ReadStringArray(); }
                                else SkipValue();
                                break;
                            case (4 << 8) | 'v': if (KeyEq("vars")) { if (!TryConsumeNull()) vars = ReadStringArray(); } else SkipValue(); break;
                            case (12 << 8) | 'c': if (KeyEq("constructors")) ctors = ReadDataConstructors(); else SkipValue(); break;
                            default: SkipValue(); break;
                        }
                        SkipWs();
                        char sep2 = Peek();
                        if (sep2 == ',') _pos++;
                        else if (sep2 == '}') { _pos++; break; }
                        else throw FallbackSignal.Instance;
                    }
                }
                else _pos++;
                string? finalName = name ?? altName;
                string[] finalVars = vars ?? altVars ?? EmptyStrings;
                if (finalName == null || ctors == null) throw FallbackSignal.Instance;
                Push(_b.DataDecl(finalName, finalVars, ctors));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadDataConstructors()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                ExpectChar('{');
                string? name = null;
                string? altName = null;
                int[]? fids = null;
                int[]? altFids = null;
                SkipWs();
                if (Peek() != '}')
                {
                    while (true)
                    {
                        int kh = ScanPlainKey();
                        ExpectChar(':');
                        switch (kh)
                        {
                            case (4 << 8) | 'n': if (KeyEq("name")) name = ReadInternedString(); else SkipValue(); break;
                            case (15 << 8) | 'c': if (KeyEq("constructorName")) altName = ReadInternedString(); else SkipValue(); break;
                            case (6 << 8) | 'f': if (KeyEq("fields")) fids = ReadIntArray(false); else SkipValue(); break;
                            case (10 << 8) | 'f': if (KeyEq("fieldTypes")) altFids = ReadIntArray(false); else SkipValue(); break;
                            default: SkipValue(); break;
                        }
                        SkipWs();
                        char sep2 = Peek();
                        if (sep2 == ',') _pos++;
                        else if (sep2 == '}') { _pos++; break; }
                        else throw FallbackSignal.Instance;
                    }
                }
                else _pos++;
                string? finalName = name ?? altName;
                int[]? finalFids = fids ?? altFids;
                if (finalName == null || finalFids == null) throw FallbackSignal.Instance;
                object[] fields = finalFids.Length == 0 ? EmptyObjects : new object[finalFids.Length];
                for (int i = 0; i < finalFids.Length; i++) fields[i] = LookupTypeStrict(finalFids[i]);
                Push(_b.DataConstructor(finalName, fields));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadClassDecls()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                ExpectChar('{');
                string? name = null;
                string[]? vars = null;
                object[]? supers = null;
                object[]? methods = null;
                SkipWs();
                if (Peek() != '}')
                {
                    while (true)
                    {
                        int kh = ScanPlainKey();
                        ExpectChar(':');
                        switch (kh)
                        {
                            case (4 << 8) | 'n': if (KeyEq("name")) name = ReadInternedString(); else SkipValue(); break;
                            case (4 << 8) | 'v': if (KeyEq("vars")) { if (!TryConsumeNull()) vars = ReadStringArray(); } else SkipValue(); break;
                            case (12 << 8) | 's': if (KeyEq("superclasses")) supers = ReadConstraints(); else SkipValue(); break;
                            case (7 << 8) | 'm': if (KeyEq("methods")) methods = ReadMethods(); else SkipValue(); break;
                            default: SkipValue(); break;
                        }
                        SkipWs();
                        char sep2 = Peek();
                        if (sep2 == ',') _pos++;
                        else if (sep2 == '}') { _pos++; break; }
                        else throw FallbackSignal.Instance;
                    }
                }
                else _pos++;
                if (name == null || supers == null || methods == null) throw FallbackSignal.Instance;
                Push(_b.ClassDecl(name, vars ?? EmptyStrings, supers, methods));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadConstraints()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                ExpectChar('{');
                string[]? fqn = null;
                int[]? argIds = null;
                SkipWs();
                if (Peek() != '}')
                {
                    while (true)
                    {
                        int kh = ScanPlainKey();
                        ExpectChar(':');
                        if (kh == ((3 << 8) | 'f') && KeyEq("fqn")) fqn = ReadStringArray();
                        else if (kh == ((4 << 8) | 'a') && KeyEq("args")) argIds = ReadIntArray(false);
                        else SkipValue();
                        SkipWs();
                        char sep2 = Peek();
                        if (sep2 == ',') _pos++;
                        else if (sep2 == '}') { _pos++; break; }
                        else throw FallbackSignal.Instance;
                    }
                }
                else _pos++;
                if (fqn == null || argIds == null) throw FallbackSignal.Instance;
                object[] args = argIds.Length == 0 ? EmptyObjects : new object[argIds.Length];
                for (int i = 0; i < argIds.Length; i++) args[i] = LookupTypeStrict(argIds[i]);
                Push(_b.Tuple(fqn, args));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadMethods()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                ExpectChar('{');
                string? name = null;
                int tid = -1;
                bool sawTid = false;
                SkipWs();
                if (Peek() != '}')
                {
                    while (true)
                    {
                        int kh = ScanPlainKey();
                        ExpectChar(':');
                        if (kh == ((4 << 8) | 'n') && KeyEq("name")) name = ReadInternedString();
                        else if (kh == ((4 << 8) | 't') && KeyEq("type")) { tid = ReadInt(); sawTid = true; }
                        else SkipValue();
                        SkipWs();
                        char sep2 = Peek();
                        if (sep2 == ',') _pos++;
                        else if (sep2 == '}') { _pos++; break; }
                        else throw FallbackSignal.Instance;
                    }
                }
                else _pos++;
                if (name == null || !sawTid) throw FallbackSignal.Instance;
                Push(_b.Tuple(name, LookupTypeStrict(tid)));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadComments()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                ExpectChar('{');
                string? line = null;
                string? block = null;
                SkipWs();
                if (Peek() != '}')
                {
                    while (true)
                    {
                        int kh = ScanPlainKey();
                        ExpectChar(':');
                        if (kh == ((11 << 8) | 'L') && KeyEq("LineComment")) line = ReadString();
                        else if (kh == ((12 << 8) | 'B') && KeyEq("BlockComment")) block = ReadString();
                        else SkipValue();
                        SkipWs();
                        char sep2 = Peek();
                        if (sep2 == ',') _pos++;
                        else if (sep2 == '}') { _pos++; break; }
                        else throw FallbackSignal.Instance;
                    }
                }
                else _pos++;
                if (line != null) Push(_b.LineComment(line));
                else if (block != null) Push(_b.BlockComment(block));
                else throw FallbackSignal.Instance;
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadTopBinds()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                Push(ReadBind(isTopLevel: true));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadLocalBinds()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                Push(ReadBind(isTopLevel: false));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object ReadBind(bool isTopLevel)
        {
            ExpectChar('{');
            int bindKind = 0; // 1=NonRec, 2=Rec
            object? ann = null;
            AnnUsageInfo annUsage = default;
            object? ident = null;
            string? identStr = null;
            object? expr = null;
            object[]? binds = null;
            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    switch (kh)
                    {
                        case (8 << 8) | 'b':
                            if (KeyEq("bindType"))
                            {
                                int vh = ScanPlainKey();
                                if (vh == ((6 << 8) | 'N') && KeyEq("NonRec")) bindKind = 1;
                                else if (vh == ((3 << 8) | 'R') && KeyEq("Rec")) bindKind = 2;
                                else throw FallbackSignal.Instance;
                            }
                            else SkipValue();
                            break;
                        case (10 << 8) | 'a':
                            if (KeyEq("annotation")) ann = ReadAnnWithUsage(out annUsage);
                            else SkipValue();
                            break;
                        case (10 << 8) | 'i':
                            if (KeyEq("identifier")) ident = ReadInternedIdent(out identStr);
                            else SkipValue();
                            break;
                        case (10 << 8) | 'e':
                            if (KeyEq("expression")) expr = ReadExpr();
                            else SkipValue();
                            break;
                        case (5 << 8) | 'b':
                            if (KeyEq("binds")) binds = isTopLevel ? ReadTopRecBindings() : ReadLocalRecBindings();
                            else SkipValue();
                            break;
                        default:
                            SkipValue();
                            break;
                    }
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;

            if (bindKind == 1)
            {
                if (ann == null || ident == null || expr == null) throw FallbackSignal.Instance;
                if (isTopLevel) RequirePlain(in annUsage);
                else RegisterBinding(identStr!, in annUsage);
                return _b.NonRec(_b.Binding(ann, ident, expr));
            }
            if (bindKind == 2)
            {
                if (binds == null) throw FallbackSignal.Instance;
                return _b.Rec(binds);
            }
            throw FallbackSignal.Instance;
        }

        private object[] ReadTopRecBindings()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                ExpectChar('{');
                object? ann = null;
                object? ident = null;
                object? expr = null;
                SkipWs();
                if (Peek() != '}')
                {
                    while (true)
                    {
                        int kh = ScanPlainKey();
                        ExpectChar(':');
                        if (kh == ((10 << 8) | 'a') && KeyEq("annotation"))
                        {
                            ann = ReadAnnWithUsage(out AnnUsageInfo u);
                            RequirePlain(in u);
                        }
                        else if (kh == ((10 << 8) | 'i') && KeyEq("identifier")) ident = ReadInternedIdent(out _);
                        else if (kh == ((10 << 8) | 'e') && KeyEq("expression")) expr = ReadExpr();
                        else SkipValue();
                        SkipWs();
                        char sep2 = Peek();
                        if (sep2 == ',') _pos++;
                        else if (sep2 == '}') { _pos++; break; }
                        else throw FallbackSignal.Instance;
                    }
                }
                else _pos++;
                if (ann == null || ident == null || expr == null) throw FallbackSignal.Instance;
                Push(_b.Binding(ann, ident, expr));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadLocalRecBindings()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            var entries = new List<(object Ann, object Ident, int ExprPos)>(4);
            while (true)
            {
                ExpectChar('{');
                object? ann = null;
                AnnUsageInfo annUsage = default;
                object? ident = null;
                string? identStr = null;
                int exprPos = -1;
                SkipWs();
                if (Peek() != '}')
                {
                    while (true)
                    {
                        int kh = ScanPlainKey();
                        ExpectChar(':');
                        if (kh == ((10 << 8) | 'a') && KeyEq("annotation")) ann = ReadAnnWithUsage(out annUsage);
                        else if (kh == ((10 << 8) | 'i') && KeyEq("identifier")) ident = ReadInternedIdent(out identStr);
                        else if (kh == ((10 << 8) | 'e') && KeyEq("expression"))
                        {
                            SkipWs();
                            exprPos = _pos;
                            SkipBalancedFast();
                        }
                        else SkipValue();
                        SkipWs();
                        char sep2 = Peek();
                        if (sep2 == ',') _pos++;
                        else if (sep2 == '}') { _pos++; break; }
                        else throw FallbackSignal.Instance;
                    }
                }
                else _pos++;
                if (ann == null || ident == null || exprPos < 0) throw FallbackSignal.Instance;
                RegisterBinding(identStr!, in annUsage);
                entries.Add((ann, ident, exprPos));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; break; }
                else throw FallbackSignal.Instance;
            }
            int endPos = _pos;
            var outArr = new object[entries.Count];
            for (int i = 0; i < entries.Count; i++)
            {
                _pos = entries[i].ExprPos;
                object expr = ReadExpr();
                outArr[i] = _b.Binding(entries[i].Ann, entries[i].Ident, expr);
            }
            _pos = endPos;
            return outArr;
        }

        private object ReadQualified(bool isProperName, out bool isLocal, out string identStr)
        {
            ExpectChar('{');
            object mod = _b.Nothing;
            isLocal = true;
            object? id = null;
            identStr = "";
            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    if (kh == ((10 << 8) | 'm') && KeyEq("moduleName"))
                    {
                        if (!TryConsumeNull())
                        {
                            mod = ReadJustModuleNameCached();
                            isLocal = false;
                        }
                    }
                    else if (kh == ((10 << 8) | 'i') && KeyEq("identifier"))
                    {
                        if (isProperName)
                        {
                            identStr = ReadInternedString();
                            id = _b.ProperName(identStr);
                        }
                        else
                        {
                            id = ReadInternedIdent(out identStr);
                        }
                    }
                    else SkipValue();
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;
            if (id == null) throw FallbackSignal.Instance;
            return _b.Qualified(mod, id);
        }

        private object ReadExprVarDirect(object ann, in AnnUsageInfo annUsage)
        {
            ExpectChar('{');
            object? mod = null;
            object? id = null;
            string? idStr = null;
            int internSlot = -1;
            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    if (kh == ((10 << 8) | 'm') && KeyEq("moduleName"))
                    {
                        if (!TryConsumeNull())
                        {
                            mod = ReadJustModuleNameCached();
                        }
                    }
                    else if (kh == ((10 << 8) | 'i') && KeyEq("identifier"))
                    {
                        id = ReadInternedIdentSlot(out idStr, out internSlot);
                    }
                    else SkipValue();
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;
            if (id == null) throw FallbackSignal.Instance;
            bool isLocal = mod == null;
            ValidateVarUse(idStr!, isLocal, in annUsage);
            if (isLocal)
            {
                if (internSlot >= 0)
                {
                    object? lq = _sc.InternLocalQual[internSlot];
                    if (lq == null)
                    {
                        lq = _b.Qualified(_b.Nothing, id);
                        _sc.InternLocalQual[internSlot] = lq;
                    }
                    return _b.ExprVar(ann, lq);
                }
                return _b.ExprVarQ(ann, _b.Nothing, id);
            }
            int qh = RuntimeHelpers.GetHashCode(mod) * 31 + RuntimeHelpers.GetHashCode(id);
            int qslot = (qh ^ (qh >>> 10)) & ThreadScratch.QualCacheMask;
            if (ReferenceEquals(_sc.QualMod[qslot], mod) && ReferenceEquals(_sc.QualIdent[qslot], id))
            {
                return _b.ExprVar(ann, _sc.QualVal[qslot]!);
            }
            object qv = _b.Qualified(mod!, id);
            _sc.QualMod[qslot] = mod;
            _sc.QualIdent[qslot] = id;
            _sc.QualVal[qslot] = qv;
            return _b.ExprVar(ann, qv);
        }

        private object ReadInternedIdentSlot(out string name, out int slotOut)
        {
            string str = _s;
            int p = _pos;
            int n = _len;
            if (p < n && str[p] <= ' ') { SkipWsSlow(); p = _pos; }
            if (p >= n || str[p] != '"') throw FallbackSignal.Instance;
            int start = ++p;
            int h = 0;
            while (p < n)
            {
                char ch = str[p];
                if (ch == '"')
                {
                    int slen = p - start;
                    _pos = p + 1;
                    if (slen == 0)
                    {
                        name = "";
                        slotOut = -1;
                        return _b.Ident("");
                    }
                    if (slen <= 24)
                    {
                        int slot = (h ^ (h >>> 10)) & ThreadScratch.InternMask;
                        slotOut = slot;
                        if (_sc.InternHash[slot] == h)
                        {
                            string? cached = _sc.InternStr[slot];
                            if (cached != null && cached.Length == slen && str.AsSpan(start, slen).SequenceEqual(cached.AsSpan()))
                            {
                                name = cached;
                                object? cachedId = _sc.InternIdent[slot];
                                if (cachedId == null)
                                {
                                    cachedId = _b.Ident(cached);
                                    _sc.InternIdent[slot] = cachedId;
                                }
                                return cachedId;
                            }
                        }
                        string created = str.Substring(start, slen);
                        object idVal = _b.Ident(created);
                        _sc.InternStr[slot] = created;
                        _sc.InternIdent[slot] = idVal;
                        _sc.InternLocalQual[slot] = null;
                        _sc.InternHash[slot] = h;
                        name = created;
                        return idVal;
                    }
                    slotOut = -1;
                    name = str.Substring(start, slen);
                    return _b.Ident(name);
                }
                if (ch == '\\')
                {
                    _pos = p;
                    slotOut = -1;
                    name = ReadEscapedString(start);
                    return _b.Ident(name);
                }
                if (ch < 0x20) throw FallbackSignal.Instance;
                h = 31 * h + ch;
                p++;
            }
            throw FallbackSignal.Instance;
        }

        private object[] ReadExprArray()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                Push(ReadExpr());
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object ReadExpr()
        {
            ExpectChar('{');
            object? ann = null;
            AnnUsageInfo annUsage = default;
            int kind = 0; // 1=Var 2=Literal 3=Constructor 4=Accessor 5=ObjectUpdate 6=Abs 7=App 8=TypeApp 9=Case 10=Let
            int valuePos = -1;
            object? expr1 = null;
            object? expr2 = null;
            object? varNode = null;
            object? argIdent = null;
            string? str1 = null;
            string? str2 = null;
            string? str3 = null;
            object[]? arr1 = null;
            object[]? arr2 = null;
            string[]? strArr1 = null;
            string[]? strArr2 = null;
            int int1 = -1;
            bool sawInt1 = false;
            bool varIsLocal = false;
            string varIdentStr = "";
            int scopeMark = _sc.Undo.Count;
            bool registeredAbs = false;

            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    switch (kh)
                    {
                        case (10 << 8) | 'a':
                            if (KeyEq("annotation")) ann = ReadAnnWithUsage(out annUsage);
                            else SkipValue();
                            break;
                        case (4 << 8) | 't':
                            if (KeyEq("type"))
                            {
                                int th = ScanPlainKey();
                                kind = th switch
                                {
                                    (3 << 8) | 'V' => KeyEq("Var") ? 1 : -1,
                                    (7 << 8) | 'L' => KeyEq("Literal") ? 2 : -1,
                                    (11 << 8) | 'C' => KeyEq("Constructor") ? 3 : -1,
                                    (8 << 8) | 'A' => KeyEq("Accessor") ? 4 : -1,
                                    (12 << 8) | 'O' => KeyEq("ObjectUpdate") ? 5 : -1,
                                    (3 << 8) | 'A' => KeyEq("Abs") ? 6 : (KeyEq("App") ? 7 : -1),
                                    (7 << 8) | 'T' => KeyEq("TypeApp") ? 8 : -1,
                                    (4 << 8) | 'C' => KeyEq("Case") ? 9 : -1,
                                    (3 << 8) | 'L' => KeyEq("Let") ? 10 : -1,
                                    _ => -1,
                                };
                                if (kind < 0) throw FallbackSignal.Instance;
                            }
                            else SkipValue();
                            break;
                        case (5 << 8) | 'v':
                            if (KeyEq("value"))
                            {
                                SkipWs();
                                if (kind == 1 && ann != null) varNode = ReadExprVarDirect(ann, in annUsage);
                                else if (kind == 1) expr1 = ReadQualified(false, out varIsLocal, out varIdentStr);
                                else if (kind == 2) expr1 = ReadLiteral(true);
                                else { valuePos = _pos; SkipValue(); }
                            }
                            else SkipValue();
                            break;
                        case (8 << 8) | 'a':
                            if (KeyEq("argument"))
                            {
                                SkipWs();
                                if (Peek() == '"') argIdent = ReadInternedIdent(out str1);
                                else expr2 = ReadExpr();
                            }
                            else SkipValue();
                            break;
                        case (11 << 8) | 'a':
                            if (KeyEq("abstraction")) expr1 = ReadExpr();
                            else SkipValue();
                            break;
                        case (4 << 8) | 'b':
                            if (KeyEq("body"))
                            {
                                if (ann != null && str1 != null && !registeredAbs)
                                {
                                    RegisterBinding(str1, in annUsage);
                                    registeredAbs = true;
                                }
                                else if (!registeredAbs)
                                {
                                    NeedsPostValidate = true;
                                }
                                expr1 = ReadExpr();
                            }
                            else SkipValue();
                            break;
                        case (10 << 8) | 'e':
                            if (KeyEq("expression")) expr1 = ReadExpr();
                            else SkipValue();
                            break;
                        case (12 << 8) | 't':
                            if (KeyEq("typeArgument")) { int1 = ReadInt(); sawInt1 = true; }
                            else SkipValue();
                            break;
                        case (5 << 8) | 'b':
                            if (KeyEq("binds"))
                            {
                                if (expr1 != null) NeedsPostValidate = true;
                                arr1 = ReadLocalBinds();
                            }
                            else SkipValue();
                            break;
                        case (9 << 8) | 'f':
                            if (KeyEq("fieldName")) str1 = ReadStringLiteral();
                            else SkipValue();
                            break;
                        case (7 << 8) | 'u':
                            if (KeyEq("updates")) arr1 = ReadRecordProps(true);
                            else SkipValue();
                            break;
                        case (15 << 8) | 'c':
                            if (KeyEq("caseExpressions")) arr1 = ReadExprArray();
                            else if (KeyEq("constructorName")) str3 = ReadInternedString();
                            else SkipValue();
                            break;
                        case (16 << 8) | 'c':
                            if (KeyEq("caseAlternatives")) arr2 = ReadCaseAlternatives();
                            else SkipValue();
                            break;
                        case (8 << 8) | 't':
                            if (KeyEq("typeName")) str1 = ReadInternedString();
                            else SkipValue();
                            break;
                        case (4 << 8) | 'n':
                            if (KeyEq("name")) str2 = ReadInternedString();
                            else SkipValue();
                            break;
                        case (6 << 8) | 'f':
                            if (KeyEq("fields")) strArr1 = ReadStringLiteralArray();
                            else SkipValue();
                            break;
                        case (10 << 8) | 'f':
                            if (KeyEq("fieldNames")) strArr2 = ReadStringLiteralArray();
                            else SkipValue();
                            break;
                        default:
                            SkipValue();
                            break;
                    }
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;

            if (ann == null || kind <= 0) throw FallbackSignal.Instance;
            if (varNode != null)
            {
                UnwindScope(scopeMark);
                return varNode;
            }
            object res;
            switch (kind)
            {
                case 1:
                    if (expr1 == null && valuePos >= 0)
                    {
                        int savedPos = _pos;
                        _pos = valuePos;
                        expr1 = ReadQualified(false, out varIsLocal, out varIdentStr);
                        _pos = savedPos;
                    }
                    if (expr1 == null) throw FallbackSignal.Instance;
                    ValidateVarUse(varIdentStr, varIsLocal, in annUsage);
                    res = _b.ExprVar(ann, expr1);
                    break;
                case 2:
                    RequirePlain(in annUsage);
                    if (expr1 == null && valuePos >= 0)
                    {
                        int savedPos = _pos;
                        _pos = valuePos;
                        expr1 = ReadLiteral(true);
                        _pos = savedPos;
                    }
                    if (expr1 == null) throw FallbackSignal.Instance;
                    res = _b.ExprLit(ann, expr1);
                    break;
                case 3:
                    RequirePlain(in annUsage);
                    string? con = str2 ?? str3;
                    string[]? flds = strArr1 ?? strArr2;
                    if (str1 == null || con == null || flds == null) throw FallbackSignal.Instance;
                    res = _b.ExprConstructor(ann, _b.ProperName(str1), _b.Ident(con), flds);
                    break;
                case 4:
                    RequirePlain(in annUsage);
                    if (expr1 == null || str1 == null) throw FallbackSignal.Instance;
                    res = _b.ExprAccessor(ann, expr1, str1);
                    break;
                case 5:
                    RequirePlain(in annUsage);
                    if (expr1 == null || arr1 == null) throw FallbackSignal.Instance;
                    res = _b.ExprUpdate(ann, expr1, arr1);
                    break;
                case 6:
                    if (argIdent == null || expr1 == null) throw FallbackSignal.Instance;
                    if (!registeredAbs) NeedsPostValidate = true;
                    res = _b.ExprAbs(ann, argIdent, expr1);
                    break;
                case 7:
                    RequirePlain(in annUsage);
                    if (expr1 == null || expr2 == null) throw FallbackSignal.Instance;
                    res = _b.ExprApp(ann, expr1, expr2);
                    break;
                case 8:
                    RequirePlain(in annUsage);
                    if (expr1 == null || !sawInt1) throw FallbackSignal.Instance;
                    res = _b.ExprTypeApp(ann, expr1, LookupTypeStrict(int1));
                    break;
                case 9:
                    RequirePlain(in annUsage);
                    if (arr1 == null || arr2 == null) throw FallbackSignal.Instance;
                    res = _b.ExprCase(ann, arr1, arr2);
                    break;
                case 10:
                    RequirePlain(in annUsage);
                    if (arr1 == null || expr1 == null) throw FallbackSignal.Instance;
                    res = _b.ExprLet(ann, arr1, expr1);
                    break;
                default:
                    throw FallbackSignal.Instance;
            }
            UnwindScope(scopeMark);
            return res;
        }

        private object[] ReadCaseAlternatives()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                ExpectChar('{');
                object[]? binders = null;
                bool isGuarded = false;
                bool sawGuarded = false;
                object? expr = null;
                object[]? guards = null;
                int scopeMark = _sc.Undo.Count;
                SkipWs();
                if (Peek() != '}')
                {
                    while (true)
                    {
                        int kh = ScanPlainKey();
                        ExpectChar(':');
                        switch (kh)
                        {
                            case (7 << 8) | 'b':
                                if (KeyEq("binders"))
                                {
                                    if (expr != null || guards != null) NeedsPostValidate = true;
                                    binders = ReadBinders();
                                }
                                else SkipValue();
                                break;
                            case (9 << 8) | 'i':
                                if (KeyEq("isGuarded")) { isGuarded = ReadBoolean(); sawGuarded = true; }
                                else SkipValue();
                                break;
                            case (10 << 8) | 'e':
                                if (KeyEq("expression")) expr = ReadExpr();
                                else SkipValue();
                                break;
                            case (11 << 8) | 'e':
                                if (KeyEq("expressions")) guards = ReadGuards();
                                else SkipValue();
                                break;
                            default:
                                SkipValue();
                                break;
                        }
                        SkipWs();
                        char sep2 = Peek();
                        if (sep2 == ',') _pos++;
                        else if (sep2 == '}') { _pos++; break; }
                        else throw FallbackSignal.Instance;
                    }
                }
                else _pos++;
                UnwindScope(scopeMark);
                if (binders == null || !sawGuarded) throw FallbackSignal.Instance;
                object cg;
                if (isGuarded)
                {
                    if (guards == null) throw FallbackSignal.Instance;
                    cg = _b.Guarded(guards);
                }
                else
                {
                    if (expr == null) throw FallbackSignal.Instance;
                    cg = _b.Unconditional(expr);
                }
                Push(_b.CaseAlternative(binders, cg));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadGuards()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                ExpectChar('{');
                object? g = null;
                object? e = null;
                SkipWs();
                if (Peek() != '}')
                {
                    while (true)
                    {
                        int kh = ScanPlainKey();
                        ExpectChar(':');
                        if (kh == ((5 << 8) | 'g') && KeyEq("guard")) g = ReadExpr();
                        else if (kh == ((10 << 8) | 'e') && KeyEq("expression")) e = ReadExpr();
                        else SkipValue();
                        SkipWs();
                        char sep2 = Peek();
                        if (sep2 == ',') _pos++;
                        else if (sep2 == '}') { _pos++; break; }
                        else throw FallbackSignal.Instance;
                    }
                }
                else _pos++;
                if (g == null || e == null) throw FallbackSignal.Instance;
                Push(_b.Guard(g, e));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object[] ReadBinders()
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                Push(ReadBinder());
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }

        private object ReadBinder()
        {
            ExpectChar('{');
            object? ann = null;
            AnnUsageInfo annUsage = default;
            int bKind = 0; // 1=Null 2=Var 3=Literal 4=Constructor 5=Named
            object? ident = null;
            string? identStr = null;
            object? lit = null;
            object? tyn = null;
            object? ctn = null;
            object? altCtn = null;
            object[]? binders = null;
            object? subBinder = null;
            int subBinderPos = -1;

            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    switch (kh)
                    {
                        case (10 << 8) | 'a':
                            if (KeyEq("annotation")) ann = ReadAnnWithUsage(out annUsage);
                            else SkipValue();
                            break;
                        case (10 << 8) | 'b':
                            if (KeyEq("binderType"))
                            {
                                int bh = ScanPlainKey();
                                bKind = bh switch
                                {
                                    (10 << 8) | 'N' => KeyEq("NullBinder") ? 1 : -1,
                                    (9 << 8) | 'V' => KeyEq("VarBinder") ? 2 : -1,
                                    (13 << 8) | 'L' => KeyEq("LiteralBinder") ? 3 : -1,
                                    (17 << 8) | 'C' => KeyEq("ConstructorBinder") ? 4 : -1,
                                    (11 << 8) | 'N' => KeyEq("NamedBinder") ? 5 : -1,
                                    _ => -1,
                                };
                                if (bKind < 0) throw FallbackSignal.Instance;
                            }
                            else SkipValue();
                            break;
                        case (10 << 8) | 'i':
                            if (KeyEq("identifier")) ident = ReadInternedIdent(out identStr);
                            else SkipValue();
                            break;
                        case (7 << 8) | 'l':
                            if (KeyEq("literal")) lit = ReadLiteral(false);
                            else SkipValue();
                            break;
                        case (8 << 8) | 't':
                            if (KeyEq("typeName")) tyn = ReadQualified(true, out _, out _);
                            else SkipValue();
                            break;
                        case (4 << 8) | 'n':
                            if (KeyEq("name")) ctn = ReadQualified(false, out _, out _);
                            else SkipValue();
                            break;
                        case (15 << 8) | 'c':
                            if (KeyEq("constructorName")) altCtn = ReadQualified(false, out _, out _);
                            else SkipValue();
                            break;
                        case (7 << 8) | 'b':
                            if (KeyEq("binders")) binders = ReadBinders();
                            else SkipValue();
                            break;
                        case (6 << 8) | 'b':
                            if (KeyEq("binder"))
                            {
                                SkipWs();
                                subBinderPos = _pos;
                                SkipBalancedFast();
                            }
                            else SkipValue();
                            break;
                        default:
                            SkipValue();
                            break;
                    }
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;

            if (ann == null || bKind <= 0) throw FallbackSignal.Instance;
            switch (bKind)
            {
                case 1:
                    RequirePlain(in annUsage);
                    return _b.BinderNull(ann);
                case 2:
                    if (ident == null) throw FallbackSignal.Instance;
                    RegisterBinding(identStr!, in annUsage);
                    return _b.BinderVar(ann, ident);
                case 3:
                    RequirePlain(in annUsage);
                    if (lit == null) throw FallbackSignal.Instance;
                    return _b.BinderLit(ann, lit);
                case 4:
                    RequirePlain(in annUsage);
                    object? con = ctn ?? altCtn;
                    if (tyn == null || con == null || binders == null) throw FallbackSignal.Instance;
                    return _b.BinderConstructor(ann, tyn, con, binders);
                case 5:
                    if (ident == null || subBinderPos < 0) throw FallbackSignal.Instance;
                    RegisterBinding(identStr!, in annUsage);
                    int savedPos = _pos;
                    _pos = subBinderPos;
                    subBinder = ReadBinder();
                    _pos = savedPos;
                    return _b.BinderNamed(ann, ident, subBinder);
                default:
                    throw FallbackSignal.Instance;
            }
        }

        private object ReadLiteral(bool isExpr)
        {
            ExpectChar('{');
            int lKind = 0; // 1=Int 2=Num 3=Str 4=Char 5=Bool 6=Arr 7=Obj
            int valPos = -1;
            object? decoded = null;
            SkipWs();
            if (Peek() != '}')
            {
                while (true)
                {
                    int kh = ScanPlainKey();
                    ExpectChar(':');
                    if (kh == ((11 << 8) | 'l') && KeyEq("literalType"))
                    {
                        int lh = ScanPlainKey();
                        lKind = lh switch
                        {
                            (10 << 8) | 'I' => KeyEq("IntLiteral") ? 1 : -1,
                            (13 << 8) | 'N' => KeyEq("NumberLiteral") ? 2 : -1,
                            (13 << 8) | 'S' => KeyEq("StringLiteral") ? 3 : -1,
                            (11 << 8) | 'C' => KeyEq("CharLiteral") ? 4 : -1,
                            (14 << 8) | 'B' => KeyEq("BooleanLiteral") ? 5 : -1,
                            (12 << 8) | 'A' => KeyEq("ArrayLiteral") ? 6 : -1,
                            (13 << 8) | 'O' => KeyEq("ObjectLiteral") ? 7 : -1,
                            _ => -1,
                        };
                        if (lKind < 0) throw FallbackSignal.Instance;
                    }
                    else if (kh == ((5 << 8) | 'v') && KeyEq("value"))
                    {
                        SkipWs();
                        if (lKind > 0) decoded = DecodeLiteralValue(lKind, isExpr);
                        else { valPos = _pos; SkipValue(); }
                    }
                    else SkipValue();
                    SkipWs();
                    char sep = Peek();
                    if (sep == ',') _pos++;
                    else if (sep == '}') { _pos++; break; }
                    else throw FallbackSignal.Instance;
                }
            }
            else _pos++;
            if (lKind <= 0) throw FallbackSignal.Instance;
            if (decoded != null) return decoded;
            if (valPos < 0) throw FallbackSignal.Instance;
            int saved = _pos;
            _pos = valPos;
            object res = DecodeLiteralValue(lKind, isExpr);
            _pos = saved;
            return res;
        }

        private object DecodeLiteralValue(int lKind, bool isExpr)
        {
            switch (lKind)
            {
                case 1: return _b.LitInt(BoxInt(ReadInt()));
                case 2: return _b.LitNumber(ReadNumber());
                case 3: return _b.LitString(ReadStringLiteral());
                case 4:
                    string cs = ReadString();
                    if (cs.Length != 1) throw FallbackSignal.Instance;
                    return _b.LitChar(cs[0]);
                case 5: return _b.LitBoolean(BoxBool(ReadBoolean()));
                case 6: return _b.LitArray(isExpr ? ReadExprArray() : ReadBinders());
                case 7: return _b.LitRecord(ReadRecordProps(isExpr));
                default: throw FallbackSignal.Instance;
            }
        }

        private object[] ReadRecordProps(bool isExpr)
        {
            ExpectChar('[');
            SkipWs();
            if (Peek() == ']') { _pos++; return EmptyObjects; }
            int baseSp = _sp;
            while (true)
            {
                ExpectChar('[');
                string k = ReadStringLiteral();
                ExpectChar(',');
                object v = isExpr ? ReadExpr() : ReadBinder();
                ExpectChar(']');
                Push(_b.Prop(k, v));
                SkipWs();
                char sep = Peek();
                if (sep == ',') _pos++;
                else if (sep == ']') { _pos++; return PopArray(baseSp); }
                else throw FallbackSignal.Instance;
            }
        }
    }
}
