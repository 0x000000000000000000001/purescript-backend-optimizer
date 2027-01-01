package ffi.PureScript.Backend.Optimizer.CoreFn.Json;

import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.function.BiFunction;
import java.util.function.Function;

@SuppressWarnings("unchecked")
public final class Text {
    private static final Object[] EMPTY_ARRAY = new Object[0];
    private static final int PAD = 16;
    private static final int MAX_RETAINED_CHARS = 4 * 1024 * 1024;

    private static final ThreadLocal<char[]> CHAR_BUF = new ThreadLocal<>();

    private static volatile Object cachedBuildersKey;
    private static volatile Builders cachedBuilders;

    private static final class FallbackSignal extends RuntimeException {
        private static final long serialVersionUID = 1L;
        static final FallbackSignal INSTANCE = new FallbackSignal();

        private FallbackSignal() {
            super(null, null, false, false);
        }
    }

    public static Object parseModuleTextImpl(
        Function<Object, Object> fallback,
        Object validate,
        Object printError,
        Object rawBuilders,
        String text
    ) {
        if (text == null || rawBuilders == null) {
            return fallback.apply(text);
        }
        try {
            Builders b = getBuilders(rawBuilders);
            int len = text.length();
            char[] buf = acquireCharBuf(len);
            text.getChars(0, len, buf, 0);
            Arrays.fill(buf, len, len + PAD, '\0');
            StreamDecoder dec = new StreamDecoder(text, buf, len, b);
            Object mod = dec.parseModule();
            if (!dec.sawSourceUsage || Boolean.TRUE.equals(b.isValid.apply(mod))) {
                return b.right.apply(mod);
            }
            return fallback.apply(text);
        } catch (FallbackSignal signal) {
            return fallback.apply(text);
        }
    }

    private static char[] acquireCharBuf(int len) {
        int needed = len + PAD;
        char[] buf = CHAR_BUF.get();
        if (buf == null || buf.length < needed) {
            int alloc = Math.max(needed, 8192);
            buf = new char[alloc];
            if (alloc <= MAX_RETAINED_CHARS) {
                CHAR_BUF.set(buf);
            }
        }
        return buf;
    }

    private static Builders getBuilders(Object rawBuilders) {
        if (cachedBuildersKey == rawBuilders && cachedBuilders != null) {
            return cachedBuilders;
        }
        Builders b = new Builders((Map<String, Object>) rawBuilders);
        cachedBuilders = b;
        cachedBuildersKey = rawBuilders;
        return b;
    }

    private static final class Builders {
        final Object nothing;
        final Function<Object, Object> just;
        final Function<Object, Object> right;
        final BiFunction<Object, Object, Object> tuple;
        final BiFunction<Object, Object, Object> prop;
        final Function<Object, Object> ident;
        final Function<Object, Object> moduleName;
        final Function<Object, Object> properName;
        final BiFunction<Object, Object, Object> qualified;
        final BiFunction<Object, Object, Object> sourcePos;
        final Function<Object, Object> sourceSpan;
        final Object emptySpan;
        final Function<Object, Object> ann;
        final Function<Object, Object> annTypeOnly;
        final BiFunction<Object, Object, Object> sourceBindingId;
        final Function<Object, Object> bindingUsage;
        final BiFunction<Object, Object, Object> variableUse;
        final BiFunction<Object, Object, Object> sourceUsage;

        final Object tInt;
        final Object tNumber;
        final Object tString;
        final Object tChar;
        final Object tBoolean;
        final Object tUnit;
        final Object tAny;
        final Function<Object, Object> tTypeLevelString;
        final Function<Object, Object> tArray;
        final Function<Object, Object> tTypeVar;
        final Function<Object, Object> tAdt;
        final BiFunction<Object, Object, Object> tTypeApp;
        final BiFunction<Object, Object, Object> tFunc;
        final BiFunction<Object, Object, Object> tRow;
        final Function<Object, Object> tRecord;
        final BiFunction<Object, Object, Object> tForAll;
        final BiFunction<Object, Object, Object> tTypeLam;
        final BiFunction<Object, Object, Object> tConstrainedType;

        final Object productType;
        final Object sumType;
        final BiFunction<Object, Object, Object> isConstructor;
        final Object isNewtype;
        final Object isTypeClassConstructor;
        final Object isForeign;
        final Object isWhere;
        final Object isSyntheticApp;

        final Function<Object, Object> lineComment;
        final Function<Object, Object> blockComment;
        final BiFunction<Object, Object, Object> dataConstructor;
        final Function<Object, Object> dataDecl;
        final Function<Object, Object> classDecl;
        final BiFunction<Object, Object, Object> imp;
        final BiFunction<Object, Object, Object> reExport;
        final Function<Object, Object> nonRec;
        final Function<Object, Object> rec;
        final Function<Object, Object> binding;

        final BiFunction<Object, Object, Object> exprVar;
        final BiFunction<Object, Object, Object> exprVarLocal;
        final Function<Object, Object> exprVarQual;
        final BiFunction<Object, Object, Object> exprLit;
        final Function<Object, Object> exprConstructor;
        final Function<Object, Object> exprAccessor;
        final Function<Object, Object> exprUpdate;
        final Function<Object, Object> exprAbs;
        final Function<Object, Object> exprApp;
        final Function<Object, Object> exprCase;
        final Function<Object, Object> exprLet;
        final Function<Object, Object> exprTypeApp;

        final BiFunction<Object, Object, Object> caseAlternative;
        final Function<Object, Object> unconditional;
        final Function<Object, Object> guarded;
        final BiFunction<Object, Object, Object> guard;

        final Function<Object, Object> litInt;
        final Function<Object, Object> litNumber;
        final Function<Object, Object> litString;
        final Function<Object, Object> litChar;
        final Function<Object, Object> litBoolean;
        final Function<Object, Object> litArray;
        final Function<Object, Object> litRecord;

        final Function<Object, Object> binderNull;
        final BiFunction<Object, Object, Object> binderVar;
        final Function<Object, Object> binderNamed;
        final BiFunction<Object, Object, Object> binderLit;
        final Function<Object, Object> binderConstructor;

        final Function<Object, Object> mkForeignMap;
        final Function<Object, Object> mkModule;
        final Function<Object, Object> isValid;

        final Object emptyAnn;
        final Object justTrue;
        final Object justIsNewtype;
        final Object justIsTypeClassConstructor;
        final Object justIsForeign;
        final Object justIsWhere;
        final Object justIsSyntheticApp;
        final Object annIsForeign;
        final Object annIsSyntheticApp;
        final Object annIsNewtype;
        final Object annIsWhere;

        Builders(Map<String, Object> m) {
            this.nothing = m.get("nothing");
            this.just = fn(m, "just");
            this.right = fn(m, "right");
            this.tuple = bi(m, "tuple");
            this.prop = bi(m, "prop");
            this.ident = fn(m, "ident");
            this.moduleName = fn(m, "moduleName");
            this.properName = fn(m, "properName");
            this.qualified = bi(m, "qualified");
            this.sourcePos = bi(m, "sourcePos");
            this.sourceSpan = fn(m, "sourceSpan");
            this.emptySpan = m.get("emptySpan");
            this.ann = fn(m, "ann");
            this.annTypeOnly = fn(m, "annTypeOnly");
            this.sourceBindingId = bi(m, "sourceBindingId");
            this.bindingUsage = fn(m, "bindingUsage");
            this.variableUse = bi(m, "variableUse");
            this.sourceUsage = bi(m, "sourceUsage");

            this.tInt = m.get("tInt");
            this.tNumber = m.get("tNumber");
            this.tString = m.get("tString");
            this.tChar = m.get("tChar");
            this.tBoolean = m.get("tBoolean");
            this.tUnit = m.get("tUnit");
            this.tAny = m.get("tAny");
            this.tTypeLevelString = fn(m, "tTypeLevelString");
            this.tArray = fn(m, "tArray");
            this.tTypeVar = fn(m, "tTypeVar");
            this.tAdt = fn(m, "tAdt");
            this.tTypeApp = bi(m, "tTypeApp");
            this.tFunc = bi(m, "tFunc");
            this.tRow = bi(m, "tRow");
            this.tRecord = fn(m, "tRecord");
            this.tForAll = bi(m, "tForAll");
            this.tTypeLam = bi(m, "tTypeLam");
            this.tConstrainedType = bi(m, "tConstrainedType");

            this.productType = m.get("productType");
            this.sumType = m.get("sumType");
            this.isConstructor = bi(m, "isConstructor");
            this.isNewtype = m.get("isNewtype");
            this.isTypeClassConstructor = m.get("isTypeClassConstructor");
            this.isForeign = m.get("isForeign");
            this.isWhere = m.get("isWhere");
            this.isSyntheticApp = m.get("isSyntheticApp");

            this.lineComment = fn(m, "lineComment");
            this.blockComment = fn(m, "blockComment");
            this.dataConstructor = bi(m, "dataConstructor");
            this.dataDecl = fn(m, "dataDecl");
            this.classDecl = fn(m, "classDecl");
            this.imp = bi(m, "imp");
            this.reExport = bi(m, "reExport");
            this.nonRec = fn(m, "nonRec");
            this.rec = fn(m, "rec");
            this.binding = fn(m, "binding");

            this.exprVar = bi(m, "exprVar");
            this.exprVarLocal = bi(m, "exprVarLocal");
            this.exprVarQual = fn(m, "exprVarQual");
            this.exprLit = bi(m, "exprLit");
            this.exprConstructor = fn(m, "exprConstructor");
            this.exprAccessor = fn(m, "exprAccessor");
            this.exprUpdate = fn(m, "exprUpdate");
            this.exprAbs = fn(m, "exprAbs");
            this.exprApp = fn(m, "exprApp");
            this.exprCase = fn(m, "exprCase");
            this.exprLet = fn(m, "exprLet");
            this.exprTypeApp = fn(m, "exprTypeApp");

            this.caseAlternative = bi(m, "caseAlternative");
            this.unconditional = fn(m, "unconditional");
            this.guarded = fn(m, "guarded");
            this.guard = bi(m, "guard");

            this.litInt = fn(m, "litInt");
            this.litNumber = fn(m, "litNumber");
            this.litString = fn(m, "litString");
            this.litChar = fn(m, "litChar");
            this.litBoolean = fn(m, "litBoolean");
            this.litArray = fn(m, "litArray");
            this.litRecord = fn(m, "litRecord");

            this.binderNull = fn(m, "binderNull");
            this.binderVar = bi(m, "binderVar");
            this.binderNamed = fn(m, "binderNamed");
            this.binderLit = bi(m, "binderLit");
            this.binderConstructor = fn(m, "binderConstructor");

            this.mkForeignMap = fn(m, "mkForeignMap");
            this.mkModule = fn(m, "mkModule");
            this.isValid = fn(m, "isValid");

            this.emptyAnn = this.annTypeOnly.apply(this.nothing);
            this.justTrue = this.just.apply(Boolean.TRUE);
            this.justIsNewtype = this.just.apply(this.isNewtype);
            this.justIsTypeClassConstructor = this.just.apply(this.isTypeClassConstructor);
            this.justIsForeign = this.just.apply(this.isForeign);
            this.justIsWhere = this.just.apply(this.isWhere);
            this.justIsSyntheticApp = this.just.apply(this.isSyntheticApp);
            this.annIsForeign = mkAnn(this.emptySpan, this.justIsForeign, this.nothing, this.nothing);
            this.annIsSyntheticApp = mkAnn(this.emptySpan, this.justIsSyntheticApp, this.nothing, this.nothing);
            this.annIsNewtype = mkAnn(this.emptySpan, this.justIsNewtype, this.nothing, this.nothing);
            this.annIsWhere = mkAnn(this.emptySpan, this.justIsWhere, this.nothing, this.nothing);
        }

        private static Function<Object, Object> fn(Map<String, Object> m, String key) {
            Object v = m.get(key);
            if (!(v instanceof Function<?, ?>)) {
                throw FallbackSignal.INSTANCE;
            }
            return (Function<Object, Object>) v;
        }

        private static BiFunction<Object, Object, Object> bi(Map<String, Object> m, String key) {
            Object v = m.get(key);
            if (v instanceof BiFunction<?, ?, ?>) {
                return (BiFunction<Object, Object, Object>) v;
            }
            if (!(v instanceof Function<?, ?>)) {
                throw FallbackSignal.INSTANCE;
            }
            Function<Object, Object> f = (Function<Object, Object>) v;
            return (a, b) -> ((Function<Object, Object>) f.apply(a)).apply(b);
        }

        private static Object call3(Function<Object, Object> f, Object a, Object b, Object c) {
            Object f1 = f.apply(a);
            if (f1 instanceof BiFunction<?, ?, ?> bf) {
                return ((BiFunction<Object, Object, Object>) bf).apply(b, c);
            }
            return ((Function<Object, Object>) ((Function<Object, Object>) f1).apply(b)).apply(c);
        }

        private static Object call4(Function<Object, Object> f, Object a, Object b, Object c, Object d) {
            Object f1 = f.apply(a);
            Object f2 = ((Function<Object, Object>) f1).apply(b);
            if (f2 instanceof BiFunction<?, ?, ?> bf) {
                return ((BiFunction<Object, Object, Object>) bf).apply(c, d);
            }
            return ((Function<Object, Object>) ((Function<Object, Object>) f2).apply(c)).apply(d);
        }

        Object mkTuple(Object a, Object c) { return tuple.apply(a, c); }
        Object mkProp(Object k, Object v) { return prop.apply(k, v); }
        Object mkQualified(Object m, Object i) { return qualified.apply(m, i); }
        Object mkSourcePos(Object l, Object c) { return sourcePos.apply(l, c); }
        Object mkSourceSpan(Object p, Object st, Object en) { return call3(sourceSpan, p, st, en); }
        Object mkAnn(Object sp, Object mt, Object ty, Object us) { return call4(ann, sp, mt, ty, us); }
        Object mkSourceBindingId(Object mn, Object id) { return sourceBindingId.apply(mn, id); }
        Object mkBindingUsage(Object sb, Object mx, Object es) { return call3(bindingUsage, sb, mx, es); }
        Object mkVariableUse(Object sb, Object lu) { return variableUse.apply(sb, lu); }
        Object mkSourceUsage(Object bu, Object vu) { return sourceUsage.apply(bu, vu); }

        Object mkTAdt(Object nm, Object fq, Object ar) { return call3(tAdt, nm, fq, ar); }
        Object mkTTypeApp(Object c, Object ar) { return tTypeApp.apply(c, ar); }
        Object mkTFunc(Object ar, Object rt) { return tFunc.apply(ar, rt); }
        Object mkTRow(Object fs, Object tl) { return tRow.apply(fs, tl); }
        Object mkTForAll(Object vs, Object bd) { return tForAll.apply(vs, bd); }
        Object mkTTypeLam(Object vs, Object bd) { return tTypeLam.apply(vs, bd); }
        Object mkTConstrained(Object cs, Object bd) { return tConstrainedType.apply(cs, bd); }

        Object mkIsCtor(Object ct, Object ids) { return isConstructor.apply(ct, ids); }
        Object mkDataCtor(Object nm, Object fs) { return dataConstructor.apply(nm, fs); }
        Object mkDataDecl(Object nm, Object vs, Object cs) { return call3(dataDecl, nm, vs, cs); }
        Object mkClassDecl(Object nm, Object vs, Object su, Object ms) { return call4(classDecl, nm, vs, su, ms); }
        Object mkImp(Object a, Object m) { return imp.apply(a, m); }
        Object mkReExport(Object m, Object i) { return reExport.apply(m, i); }
        Object mkBinding(Object a, Object i, Object e) { return call3(binding, a, i, e); }

        Object mkExprVar(Object a, Object q) { return exprVar.apply(a, q); }
        Object mkExprVarLocal(Object a, Object i) { return exprVarLocal.apply(a, i); }
        Object mkExprVarQual(Object a, Object m, Object i) { return call3(exprVarQual, a, m, i); }
        Object mkExprLit(Object a, Object l) { return exprLit.apply(a, l); }
        Object mkExprCtor(Object a, Object tn, Object c, Object fs) { return call4(exprConstructor, a, tn, c, fs); }
        Object mkExprAcc(Object a, Object e, Object f) { return call3(exprAccessor, a, e, f); }
        Object mkExprUpd(Object a, Object e, Object us) { return call3(exprUpdate, a, e, us); }
        Object mkExprAbs(Object a, Object i, Object e) { return call3(exprAbs, a, i, e); }
        Object mkExprApp(Object a, Object e1, Object e2) { return call3(exprApp, a, e1, e2); }
        Object mkExprCase(Object a, Object cs, Object alts) { return call3(exprCase, a, cs, alts); }
        Object mkExprLet(Object a, Object bs, Object e) { return call3(exprLet, a, bs, e); }
        Object mkExprTypeApp(Object a, Object e, Object t) { return call3(exprTypeApp, a, e, t); }

        Object mkCaseAlt(Object bs, Object cg) { return caseAlternative.apply(bs, cg); }
        Object mkGuard(Object g, Object e) { return guard.apply(g, e); }
        Object mkBinderVar(Object a, Object i) { return binderVar.apply(a, i); }
        Object mkBinderLit(Object a, Object l) { return binderLit.apply(a, l); }
        Object mkBinderNamed(Object a, Object i, Object bd) { return call3(binderNamed, a, i, bd); }
        Object mkBinderCtor(Object a, Object tn, Object cn, Object bs) { return call4(binderConstructor, a, tn, cn, bs); }
    }

    private static final class FqnCacheEntry {
        final int start;
        final int sliceLen;
        final int hash;
        final Object[] parts;
        final String joined;
        final Object modName;

        FqnCacheEntry(int start, int sliceLen, int hash, Object[] parts, String joined, Object modName) {
            this.start = start;
            this.sliceLen = sliceLen;
            this.hash = hash;
            this.parts = parts;
            this.joined = joined;
            this.modName = modName;
        }
    }

    private static final class StreamDecoder {
        private static final int INTERN_SIZE = 2048;
        private static final int INTERN_MASK = INTERN_SIZE - 1;
        private static final int FQN_CACHE_SIZE = 512;
        private static final int FQN_CACHE_MASK = FQN_CACHE_SIZE - 1;

        // Flat Structure-of-Arrays TypeTable kinds (zero per-entry object allocation!)
        private static final byte TT_STATIC = 0;
        private static final byte TT_ADT = 1;
        private static final byte TT_TYPE_APP = 2;
        private static final byte TT_FUNC = 3;
        private static final byte TT_ARRAY = 4;
        private static final byte TT_RECORD = 5;
        private static final byte TT_ROW = 6;
        private static final byte TT_FORALL = 7;
        private static final byte TT_TYPELAM = 8;
        private static final byte TT_CONSTRAINED = 9;

        private final String s;
        private final char[] c;
        private final int len;
        private final Builders b;
        private int pos;
        private int kStart;
        private int kLen;
        boolean sawSourceUsage;
        private Object[] typeTable = EMPTY_ARRAY;
        private Object[] justTypeTable = EMPTY_ARRAY;
        private Object[] annTypeOnlyCache = EMPTY_ARRAY;
        private Object currentModuleName;
        private Object[] stack = new Object[128];
        private int sp;
        private final String[] internStr = new String[INTERN_SIZE];
        private final int[] internStart = new int[INTERN_SIZE];
        private final int[] internLen = new int[INTERN_SIZE];
        private final int[] internHash = new int[INTERN_SIZE];
        private final Object[] internIdent = new Object[INTERN_SIZE];
        private final FqnCacheEntry[] fqnCache = new FqnCacheEntry[FQN_CACHE_SIZE];

        // Flat pools used only during decodeTypeTable()
        private int[] intPool;
        private int intPoolLen;
        private Object[] objPool;
        private int objPoolLen;
        private int[] cArgStartPool;
        private int[] cArgLenPool;
        private int cPoolLen;

        StreamDecoder(String s, char[] c, int len, Builders b) {
            this.s = s;
            this.c = c;
            this.len = len;
            this.b = b;
            this.pos = 0;
            this.sp = 0;
        }

        private void push(Object v) {
            int i = sp;
            Object[] st = stack;
            if (i == st.length) {
                st = Arrays.copyOf(st, st.length << 1);
                stack = st;
            }
            st[i] = v;
            sp = i + 1;
        }

        private Object[] popArray(int base) {
            int count = sp - base;
            sp = base;
            if (count == 0) {
                return EMPTY_ARRAY;
            }
            Object[] out = new Object[count];
            System.arraycopy(stack, base, out, 0, count);
            return out;
        }

        private void pushIntPool(int v) {
            int i = intPoolLen;
            int[] p = intPool;
            if (i == p.length) {
                p = Arrays.copyOf(p, p.length << 1);
                intPool = p;
            }
            p[i] = v;
            intPoolLen = i + 1;
        }

        private void pushObjPool(Object v) {
            int i = objPoolLen;
            Object[] p = objPool;
            if (i == p.length) {
                p = Arrays.copyOf(p, p.length << 1);
                objPool = p;
            }
            p[i] = v;
            objPoolLen = i + 1;
        }

        private void pushConstraintPool(Object fqnParts, int argStart, int argLen) {
            pushObjPool(fqnParts);
            int i = cPoolLen;
            if (i == cArgStartPool.length) {
                int newCap = i << 1;
                cArgStartPool = Arrays.copyOf(cArgStartPool, newCap);
                cArgLenPool = Arrays.copyOf(cArgLenPool, newCap);
            }
            cArgStartPool[i] = argStart;
            cArgLenPool[i] = argLen;
            cPoolLen = i + 1;
        }

        private void skipWs() {
            if (c[pos] <= ' ') {
                skipWsSlow();
            }
        }

        private void skipWsSlow() {
            char[] buf = c;
            int p = pos;
            int n = len;
            while (p < n) {
                char ch = buf[p];
                if (ch == ' ' || ch == '\n' || ch == '\r' || ch == '\t') {
                    p++;
                } else {
                    break;
                }
            }
            pos = p;
        }

        private char peek() {
            char ch = c[pos];
            if (ch == '\0' && pos >= len) {
                throw FallbackSignal.INSTANCE;
            }
            return ch;
        }

        private void expectChar(char expected) {
            char[] buf = c;
            int p = pos;
            char ch = buf[p];
            if (ch == expected) {
                pos = p + 1;
                return;
            }
            if (ch <= ' ') {
                skipWsSlow();
                p = pos;
                if (p < len && buf[p] == expected) {
                    pos = p + 1;
                    return;
                }
            }
            throw FallbackSignal.INSTANCE;
        }

        private boolean matchLit(int p, String lit) {
            char[] buf = c;
            int n = lit.length();
            for (int i = 0; i < n; i++) {
                if (buf[p + i] != lit.charAt(i)) return false;
            }
            return true;
        }

        private boolean tryConsumeNull() {
            char[] buf = c;
            int p = pos;
            char ch = buf[p];
            if (ch <= ' ') {
                skipWsSlow();
                p = pos;
                ch = buf[p];
            }
            if (ch == 'n' && buf[p + 1] == 'u' && buf[p + 2] == 'l' && buf[p + 3] == 'l') {
                pos = p + 4;
                return true;
            }
            return false;
        }

        private boolean readBoolean() {
            char[] buf = c;
            int p = pos;
            char ch = buf[p];
            if (ch <= ' ') {
                skipWsSlow();
                p = pos;
                ch = buf[p];
            }
            if (ch == 't' && buf[p + 1] == 'r' && buf[p + 2] == 'u' && buf[p + 3] == 'e') {
                pos = p + 4;
                return true;
            }
            if (ch == 'f' && buf[p + 1] == 'a' && buf[p + 2] == 'l' && buf[p + 3] == 's' && buf[p + 4] == 'e') {
                pos = p + 5;
                return false;
            }
            throw FallbackSignal.INSTANCE;
        }

        // Fast zero-allocation plain key scanner on char[].
        // Single-check inner loop: stops at '"', '\\', or '\0' (all <= '\\' or '"').
        private int scanPlainKey() {
            char[] buf = c;
            int p = pos;
            char ch = buf[p];
            if (ch <= ' ') {
                skipWsSlow();
                p = pos;
                ch = buf[p];
            }
            if (ch != '"') {
                throw FallbackSignal.INSTANCE;
            }
            int start = p + 1;
            int q = start;
            char cur;
            while ((cur = buf[q]) != '"') {
                if (cur == '\\' || cur < 0x20) {
                    throw FallbackSignal.INSTANCE;
                }
                q++;
            }
            int slen = q - start;
            kStart = start;
            kLen = slen;
            pos = q + 1;
            return slen == 0 ? 0 : (slen << 8) | (buf[start] & 0xff);
        }

        private boolean keyEq(String lit) {
            int n = kLen;
            if (n != lit.length()) return false;
            char[] buf = c;
            int off = kStart;
            for (int i = 0; i < n; i++) {
                if (buf[off + i] != lit.charAt(i)) return false;
            }
            return true;
        }

        private boolean sliceEq(int startA, int startB, int slen) {
            char[] buf = c;
            for (int i = 0; i < slen; i++) {
                if (buf[startA + i] != buf[startB + i]) return false;
            }
            return true;
        }

        private String readInternedString() {
            char[] buf = c;
            int p = pos;
            char ch = buf[p];
            if (ch <= ' ') {
                skipWsSlow();
                p = pos;
                ch = buf[p];
            }
            if (ch != '"') {
                throw FallbackSignal.INSTANCE;
            }
            int start = p + 1;
            int q = start;
            int h = 0;
            while (true) {
                char cur = buf[q];
                if (cur == '"') {
                    int slen = q - start;
                    pos = q + 1;
                    if (slen == 0) return "";
                    if (slen <= 32) {
                        int slot = (h ^ (h >>> 11)) & INTERN_MASK;
                        if (internHash[slot] == h && internLen[slot] == slen && internStr[slot] != null
                            && sliceEq(start, internStart[slot], slen)) {
                            return internStr[slot];
                        }
                        String created = new String(buf, start, slen);
                        internStr[slot] = created;
                        internStart[slot] = start;
                        internLen[slot] = slen;
                        internHash[slot] = h;
                        internIdent[slot] = null;
                        return created;
                    }
                    return new String(buf, start, slen);
                }
                if (cur == '\\') {
                    pos = q;
                    return readEscapedString(start);
                }
                if (cur < 0x20) {
                    throw FallbackSignal.INSTANCE;
                }
                h = 31 * h + cur;
                q++;
            }
        }

        private Object readInternedIdent() {
            char[] buf = c;
            int p = pos;
            char ch = buf[p];
            if (ch <= ' ') {
                skipWsSlow();
                p = pos;
                ch = buf[p];
            }
            if (ch != '"') {
                throw FallbackSignal.INSTANCE;
            }
            int start = p + 1;
            int q = start;
            int h = 0;
            while (true) {
                char cur = buf[q];
                if (cur == '"') {
                    int slen = q - start;
                    pos = q + 1;
                    if (slen == 0) return b.ident.apply("");
                    if (slen <= 32) {
                        int slot = (h ^ (h >>> 11)) & INTERN_MASK;
                        if (internHash[slot] == h && internLen[slot] == slen && internStr[slot] != null
                            && sliceEq(start, internStart[slot], slen)) {
                            Object id = internIdent[slot];
                            if (id == null) {
                                id = b.ident.apply(internStr[slot]);
                                internIdent[slot] = id;
                            }
                            return id;
                        }
                        String created = new String(buf, start, slen);
                        Object id = b.ident.apply(created);
                        internStr[slot] = created;
                        internStart[slot] = start;
                        internLen[slot] = slen;
                        internHash[slot] = h;
                        internIdent[slot] = id;
                        return id;
                    }
                    return b.ident.apply(new String(buf, start, slen));
                }
                if (cur == '\\') {
                    pos = q;
                    return b.ident.apply(readEscapedString(start));
                }
                if (cur < 0x20) {
                    throw FallbackSignal.INSTANCE;
                }
                h = 31 * h + cur;
                q++;
            }
        }

        private String readString() {
            char[] buf = c;
            int p = pos;
            char ch = buf[p];
            if (ch <= ' ') {
                skipWsSlow();
                p = pos;
                ch = buf[p];
            }
            if (ch != '"') {
                throw FallbackSignal.INSTANCE;
            }
            int start = p + 1;
            int q = start;
            while (true) {
                char cur = buf[q];
                if (cur == '"') {
                    pos = q + 1;
                    return q == start ? "" : new String(buf, start, q - start);
                }
                if (cur == '\\') {
                    pos = q;
                    return readEscapedString(start);
                }
                if (cur < 0x20) {
                    throw FallbackSignal.INSTANCE;
                }
                q++;
            }
        }

        private String readEscapedString(int start) {
            char[] buf = c;
            int n = len;
            int p = pos;
            StringBuilder out = new StringBuilder(p - start + 16);
            out.append(buf, start, p - start);
            while (p < n) {
                char ch = buf[p++];
                if (ch == '"') {
                    pos = p;
                    return out.toString();
                }
                if (ch < 0x20) {
                    throw FallbackSignal.INSTANCE;
                }
                if (ch != '\\') {
                    out.append(ch);
                    continue;
                }
                if (p >= n) {
                    throw FallbackSignal.INSTANCE;
                }
                char esc = buf[p++];
                switch (esc) {
                    case '"' -> out.append('"');
                    case '\\' -> out.append('\\');
                    case '/' -> out.append('/');
                    case 'b' -> out.append('\b');
                    case 'f' -> out.append('\f');
                    case 'n' -> out.append('\n');
                    case 'r' -> out.append('\r');
                    case 't' -> out.append('\t');
                    case 'u' -> {
                        if (p + 4 > n) {
                            throw FallbackSignal.INSTANCE;
                        }
                        int codeUnit = 0;
                        for (int i = 0; i < 4; i++) {
                            int d = Character.digit(buf[p + i], 16);
                            if (d < 0) {
                                throw FallbackSignal.INSTANCE;
                            }
                            codeUnit = (codeUnit << 4) | d;
                        }
                        p += 4;
                        out.append((char) codeUnit);
                    }
                    default -> throw FallbackSignal.INSTANCE;
                }
            }
            throw FallbackSignal.INSTANCE;
        }

        private String readStringLiteral() {
            skipWs();
            char ch = c[pos];
            if (ch == '"') {
                return readString();
            }
            if (ch == '[') {
                pos++;
                skipWs();
                if (peek() == ']') {
                    pos++;
                    return "";
                }
                StringBuilder sb = new StringBuilder();
                while (true) {
                    int cp = readInt();
                    if (cp < 0 || cp > 0x10FFFF) {
                        throw FallbackSignal.INSTANCE;
                    }
                    sb.appendCodePoint(cp);
                    skipWs();
                    char sep = peek();
                    if (sep == ',') {
                        pos++;
                    } else if (sep == ']') {
                        pos++;
                        return sb.toString();
                    } else {
                        throw FallbackSignal.INSTANCE;
                    }
                }
            }
            throw FallbackSignal.INSTANCE;
        }

        private String readTypeTableString() {
            char[] buf = c;
            int p = pos;
            char ch = buf[p];
            if (ch <= ' ') {
                skipWsSlow();
                p = pos;
                ch = buf[p];
            }
            if (ch == '"') {
                return readInternedString();
            }
            if (ch == '[') {
                pos = p + 1;
                skipWs();
                if (peek() == ']') {
                    pos++;
                    return "";
                }
                StringBuilder sb = new StringBuilder();
                while (true) {
                    int cu = readInt();
                    if (cu < 0 || cu > 0xFFFF) {
                        throw FallbackSignal.INSTANCE;
                    }
                    sb.append((char) cu);
                    skipWs();
                    char sep = peek();
                    if (sep == ',') {
                        pos++;
                    } else if (sep == ']') {
                        pos++;
                        return sb.toString();
                    } else {
                        throw FallbackSignal.INSTANCE;
                    }
                }
            }
            throw FallbackSignal.INSTANCE;
        }

        private double readNumber() {
            skipWs();
            char[] buf = c;
            int start = pos;
            int p = pos;
            boolean neg = false;
            if (buf[p] == '-') {
                neg = true;
                p++;
            }
            long iv = 0L;
            int digits = 0;
            char first = buf[p];
            if (first == '0') {
                p++;
                digits = 1;
                if (isDigit(buf[p])) {
                    throw FallbackSignal.INSTANCE;
                }
            } else if (first >= '1' && first <= '9') {
                iv = first - '0';
                digits = 1;
                p++;
                while (true) {
                    char ch = buf[p];
                    if (ch >= '0' && ch <= '9') {
                        if (digits < 16) {
                            iv = iv * 10L + (ch - '0');
                        }
                        digits++;
                        p++;
                    } else {
                        break;
                    }
                }
            } else {
                throw FallbackSignal.INSTANCE;
            }
            boolean hasFracOrExp = false;
            if (buf[p] == '.') {
                hasFracOrExp = true;
                p++;
                if (!isDigit(buf[p])) {
                    throw FallbackSignal.INSTANCE;
                }
                while (isDigit(buf[p])) {
                    p++;
                }
            }
            if (buf[p] == 'e' || buf[p] == 'E') {
                hasFracOrExp = true;
                p++;
                if (buf[p] == '+' || buf[p] == '-') {
                    p++;
                }
                if (!isDigit(buf[p])) {
                    throw FallbackSignal.INSTANCE;
                }
                while (isDigit(buf[p])) {
                    p++;
                }
            }
            pos = p;
            if (!hasFracOrExp && digits <= 15) {
                if (iv == 0L) {
                    return neg ? -0.0 : 0.0;
                }
                return (double) (neg ? -iv : iv);
            }
            return Double.parseDouble(s.substring(start, p));
        }

        private int readInt() {
            char[] buf = c;
            int p = pos;
            char first = buf[p];
            if (first <= ' ') {
                skipWsSlow();
                p = pos;
                first = buf[p];
            }
            if (first >= '1' && first <= '9') {
                int val = first - '0';
                int start = p;
                p++;
                char ch;
                while ((ch = buf[p]) >= '0' && ch <= '9') {
                    if (p - start >= 9) {
                        pos = start;
                        return readIntSlow();
                    }
                    val = val * 10 + (ch - '0');
                    p++;
                }
                if (ch == '.' || ch == 'e' || ch == 'E') {
                    pos = start;
                    return readIntSlow();
                }
                pos = p;
                return val;
            }
            if (first == '0') {
                char next = buf[p + 1];
                if (next < '0' || next > '9') {
                    if (next == '.' || next == 'e' || next == 'E') {
                        return readIntSlow();
                    }
                    pos = p + 1;
                    return 0;
                }
                throw FallbackSignal.INSTANCE;
            }
            return readIntSlow();
        }

        private int readIntSlow() {
            skipWs();
            char[] buf = c;
            int start = pos;
            int p = pos;
            boolean neg = false;
            if (buf[p] == '-') {
                neg = true;
                p++;
            }
            char first = buf[p];
            long iv = 0L;
            int digits = 0;
            if (first == '0') {
                p++;
                digits = 1;
                if (isDigit(buf[p])) {
                    throw FallbackSignal.INSTANCE;
                }
            } else if (first >= '1' && first <= '9') {
                iv = first - '0';
                digits = 1;
                p++;
                while (true) {
                    char ch = buf[p];
                    if (ch >= '0' && ch <= '9') {
                        if (digits < 12) {
                            iv = iv * 10L + (ch - '0');
                        }
                        digits++;
                        p++;
                    } else {
                        break;
                    }
                }
            } else {
                throw FallbackSignal.INSTANCE;
            }
            if (buf[p] == '.' || buf[p] == 'e' || buf[p] == 'E') {
                pos = start;
                double d = readNumber();
                if (d == 2147483648.0) {
                    return Integer.MIN_VALUE;
                }
                if (Double.isFinite(d) && Math.floor(d) == d && d >= Integer.MIN_VALUE && d <= Integer.MAX_VALUE) {
                    return (int) d;
                }
                throw FallbackSignal.INSTANCE;
            }
            pos = p;
            if (digits > 10) {
                throw FallbackSignal.INSTANCE;
            }
            long signed = neg ? -iv : iv;
            if (signed == 2147483648L) {
                return Integer.MIN_VALUE;
            }
            if (signed < Integer.MIN_VALUE || signed > Integer.MAX_VALUE) {
                throw FallbackSignal.INSTANCE;
            }
            return (int) signed;
        }

        private int readStrictNonNegInt() {
            char[] buf = c;
            int p = pos;
            char first = buf[p];
            if (first <= ' ') {
                skipWsSlow();
                p = pos;
                first = buf[p];
            }
            if (first >= '1' && first <= '9') {
                int val = first - '0';
                int start = p;
                p++;
                char ch;
                while ((ch = buf[p]) >= '0' && ch <= '9') {
                    if (p - start >= 9) {
                        pos = start;
                        return readStrictNonNegIntSlow();
                    }
                    val = val * 10 + (ch - '0');
                    p++;
                }
                if (ch == '.' || ch == 'e' || ch == 'E') {
                    pos = start;
                    return readStrictNonNegIntSlow();
                }
                pos = p;
                return val;
            }
            if (first == '0') {
                char next = buf[p + 1];
                if ((next < '0' || next > '9') && next != '.' && next != 'e' && next != 'E') {
                    pos = p + 1;
                    return 0;
                }
            }
            return readStrictNonNegIntSlow();
        }

        private int readStrictNonNegIntSlow() {
            double d = readNumber();
            if (Double.isFinite(d) && Math.floor(d) == d && d >= 0.0 && d <= Integer.MAX_VALUE) {
                return (int) d;
            }
            throw FallbackSignal.INSTANCE;
        }

        private static boolean isDigit(char ch) {
            return ch >= '0' && ch <= '9';
        }

        private void skipBalancedFast() {
            skipWs();
            char[] buf = c;
            int p = pos;
            int n = len;
            if (p >= n) throw FallbackSignal.INSTANCE;
            char first = buf[p];
            if (first != '{' && first != '[') {
                skipValue();
                return;
            }
            int depth = 1;
            p++;
            while (p < n && depth > 0) {
                char ch = buf[p++];
                if (ch == '"') {
                    while (p < n) {
                        char sc = buf[p++];
                        if (sc == '"') break;
                        if (sc == '\\') p++;
                    }
                } else if (ch == '{' || ch == '[') {
                    depth++;
                } else if (ch == '}' || ch == ']') {
                    depth--;
                }
            }
            if (depth != 0) throw FallbackSignal.INSTANCE;
            pos = p;
        }

        // Single-pass char[] validator & skipper for {"end":[int,int],"start":[int,int]}.
        private void skipSourceSpanFast() {
            char[] buf = c;
            int p = pos;
            if (buf[p] <= ' ') {
                skipWsSlow();
                p = pos;
            }
            if (buf[p] == '{' && buf[p + 1] == '"') {
                int q = p + 2;
                int limit = Math.min(len, p + 64);
                while (q < limit) {
                    char ch = buf[q];
                    if (ch == '}') {
                        if (buf[q - 1] == ']') {
                            pos = q + 1;
                            return;
                        }
                        break;
                    }
                    if (ch == '\\' || ch == '{' || ch < 0x20) {
                        break;
                    }
                    q++;
                }
            }
            skipValue();
        }

        private void skipString() {
            char[] buf = c;
            int p = pos + 1;
            int n = len;
            while (p < n) {
                char ch = buf[p];
                if (ch == '"') {
                    pos = p + 1;
                    return;
                }
                if (ch == '\\') {
                    p++;
                    if (p >= n) throw FallbackSignal.INSTANCE;
                    char esc = buf[p++];
                    switch (esc) {
                        case '"', '\\', '/', 'b', 'f', 'n', 'r', 't' -> {}
                        case 'u' -> {
                            if (p + 4 > n) throw FallbackSignal.INSTANCE;
                            for (int i = 0; i < 4; i++) {
                                if (Character.digit(buf[p + i], 16) < 0) throw FallbackSignal.INSTANCE;
                            }
                            p += 4;
                        }
                        default -> throw FallbackSignal.INSTANCE;
                    }
                    continue;
                }
                if (ch < 0x20) throw FallbackSignal.INSTANCE;
                p++;
            }
            throw FallbackSignal.INSTANCE;
        }

        private void skipValue() {
            skipWs();
            char ch = peek();
            switch (ch) {
                case '"' -> skipString();
                case 't' -> {
                    if (c[pos + 1] == 'r' && c[pos + 2] == 'u' && c[pos + 3] == 'e') pos += 4;
                    else throw FallbackSignal.INSTANCE;
                }
                case 'f' -> {
                    if (c[pos + 1] == 'a' && c[pos + 2] == 'l' && c[pos + 3] == 's' && c[pos + 4] == 'e') pos += 5;
                    else throw FallbackSignal.INSTANCE;
                }
                case 'n' -> {
                    if (c[pos + 1] == 'u' && c[pos + 2] == 'l' && c[pos + 3] == 'l') pos += 4;
                    else throw FallbackSignal.INSTANCE;
                }
                case '[' -> {
                    pos++;
                    skipWs();
                    if (peek() == ']') { pos++; return; }
                    while (true) {
                        skipValue();
                        skipWs();
                        char sep = peek();
                        if (sep == ',') pos++;
                        else if (sep == ']') { pos++; return; }
                        else throw FallbackSignal.INSTANCE;
                    }
                }
                case '{' -> {
                    pos++;
                    skipWs();
                    if (peek() == '}') { pos++; return; }
                    while (true) {
                        skipWs();
                        if (peek() != '"') throw FallbackSignal.INSTANCE;
                        skipString();
                        expectChar(':');
                        skipValue();
                        skipWs();
                        char sep = peek();
                        if (sep == ',') pos++;
                        else if (sep == '}') { pos++; return; }
                        else throw FallbackSignal.INSTANCE;
                    }
                }
                default -> skipNumber();
            }
        }

        private void skipNumber() {
            char[] buf = c;
            int p = pos;
            if (buf[p] == '-') p++;
            char first = buf[p];
            if (first == '0') {
                p++;
                if (isDigit(buf[p])) throw FallbackSignal.INSTANCE;
            } else if (first >= '1' && first <= '9') {
                p++;
                while (isDigit(buf[p])) p++;
            } else {
                throw FallbackSignal.INSTANCE;
            }
            if (buf[p] == '.') {
                p++;
                if (!isDigit(buf[p])) throw FallbackSignal.INSTANCE;
                while (isDigit(buf[p])) p++;
            }
            if (buf[p] == 'e' || buf[p] == 'E') {
                p++;
                if (buf[p] == '+' || buf[p] == '-') p++;
                if (!isDigit(buf[p])) throw FallbackSignal.INSTANCE;
                while (isDigit(buf[p])) p++;
            }
            pos = p;
        }

        private Object[] readStringArray() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                push(readInternedString());
                skipWs();
                char ch = peek();
                if (ch == ',') pos++;
                else if (ch == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readTypeTableStringArray() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                push(readTypeTableString());
                skipWs();
                char ch = peek();
                if (ch == ',') pos++;
                else if (ch == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readStringLiteralArray() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                push(readStringLiteral());
                skipWs();
                char ch = peek();
                if (ch == ',') pos++;
                else if (ch == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readIdentArray() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                push(readInternedIdent());
                skipWs();
                char ch = peek();
                if (ch == ',') pos++;
                else if (ch == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        // Read a JSON int array directly into intPool, returning count (start = caller's intPoolLen).
        private int readIntArrayIntoPool() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return 0; }
            int start = intPoolLen;
            while (true) {
                pushIntPool(readInt());
                skipWs();
                char ch = peek();
                if (ch == ',') pos++;
                else if (ch == ']') { pos++; return intPoolLen - start; }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private FqnCacheEntry readCachedFqn(boolean needModName) {
            char[] buf = c;
            int p = pos;
            if (buf[p] <= ' ') {
                skipWsSlow();
                p = pos;
            }
            if (buf[p] == '[') {
                int q = p + 1;
                int limit = Math.min(len, p + 96);
                int h = 0;
                boolean plain = true;
                while (q < limit) {
                    char ch = buf[q];
                    if (ch == ']') {
                        int sliceLen = q - p + 1;
                        int slot = (h ^ (h >>> 9)) & FQN_CACHE_MASK;
                        FqnCacheEntry e = fqnCache[slot];
                        if (e != null && e.hash == h && e.sliceLen == sliceLen && sliceEq(p, e.start, sliceLen)) {
                            if (!needModName || e.modName != null) {
                                pos = q + 1;
                                return e;
                            }
                        }
                        Object[] parts = readTypeTableStringArray();
                        String joined = joinDot(parts);
                        Object mn = needModName ? b.moduleName.apply(joined) : null;
                        FqnCacheEntry created = new FqnCacheEntry(p, sliceLen, h, parts, joined, mn);
                        fqnCache[slot] = created;
                        return created;
                    }
                    if (ch == '\\' || ch == '[' || ch < 0x20) {
                        plain = false;
                        break;
                    }
                    h = 31 * h + ch;
                    q++;
                }
                if (!plain || q >= limit) {
                    Object[] parts = readTypeTableStringArray();
                    String joined = joinDot(parts);
                    Object mn = needModName ? b.moduleName.apply(joined) : null;
                    return new FqnCacheEntry(p, 0, 0, parts, joined, mn);
                }
            }
            Object[] parts = readTypeTableStringArray();
            String joined = joinDot(parts);
            Object mn = needModName ? b.moduleName.apply(joined) : null;
            return new FqnCacheEntry(p, 0, 0, parts, joined, mn);
        }

        private String readModuleNameStr() {
            return readCachedFqn(false).joined;
        }

        private Object readModuleName() {
            return readCachedFqn(true).modName;
        }

        // Fast Horspool backwards search on char[] for a quoted ASCII key (e.g. "typeTable").
        private int lastIndexOfKey(int fromExclusive, String keyLiteral) {
            char[] buf = c;
            int klen = keyLiteral.length();
            if (fromExclusive < klen) return -1;
            int[] skip = new int[128];
            Arrays.fill(skip, klen);
            // Reverse Horspool: inspect buf[start] (first char of pattern) to skip left!
            for (int j = klen - 1; j >= 1; j--) {
                char kc = keyLiteral.charAt(j);
                if (kc < 128) skip[kc] = j;
            }
            char firstChar = keyLiteral.charAt(0);
            int start = fromExclusive - klen;
            while (start >= 0) {
                char ch = buf[start];
                if (ch == firstChar) {
                    boolean match = true;
                    for (int j = 1; j < klen; j++) {
                        if (buf[start + j] != keyLiteral.charAt(j)) {
                            match = false;
                            break;
                        }
                    }
                    if (match) return start;
                    start--;
                } else {
                    start -= (ch < 128 ? skip[ch] : klen);
                }
            }
            return -1;
        }

        private int valueStartAfterKey(int keyPos, int keyLen) {
            if (keyPos <= 0) return -1;
            char[] buf = c;
            int p = keyPos + keyLen;
            while (p < len && buf[p] <= ' ') p++;
            if (p >= len || buf[p] != ':') return -1;
            p++;
            while (p < len && buf[p] <= ' ') p++;
            return p < len ? p : -1;
        }

        Object parseModule() {
            int ttKeyPos = lastIndexOfKey(len, "\"typeTable\"");
            int preTtStart = valueStartAfterKey(ttKeyPos, 11);
            int preTtEnd = -1;
            int mnSearchLimit = ttKeyPos > 0 ? ttKeyPos : len;
            int mnKeyPos = lastIndexOfKey(mnSearchLimit, "\"moduleName\"");
            if (mnKeyPos < 0 && ttKeyPos > 0) {
                mnKeyPos = lastIndexOfKey(len, "\"moduleName\"");
            }
            int preMnStart = valueStartAfterKey(mnKeyPos, 12);
            int preMnEnd = -1;
            Object preModName = null;
            boolean usedSinglePass = false;

            if (preMnStart > 0 && c[preMnStart] == '[') {
                try {
                    pos = preMnStart;
                    preModName = readModuleName();
                    preMnEnd = pos;
                    this.currentModuleName = preModName;
                    if (preTtStart > 0 && (c[preTtStart] == '[' || c[preTtStart] == 'n')) {
                        pos = preTtStart;
                        if (!tryConsumeNull()) decodeTypeTable();
                        preTtEnd = pos;
                    }
                    usedSinglePass = true;
                } catch (FallbackSignal ignore) {
                    this.typeTable = EMPTY_ARRAY;
                    this.justTypeTable = EMPTY_ARRAY;
                    this.annTypeOnlyCache = EMPTY_ARRAY;
                    this.currentModuleName = null;
                    preTtStart = -1;
                    preMnStart = -1;
                    preModName = null;
                    usedSinglePass = false;
                }
            }

            pos = 0;
            if (usedSinglePass) {
                return parseModuleSinglePass(preMnStart, preMnEnd, preModName, preTtStart, preTtEnd);
            }
            return parseModuleTwoPass();
        }

        private Object parseModuleSinglePass(
            int preMnStart, int preMnEnd, Object preModName,
            int preTtStart, int preTtEnd
        ) {
            expectChar('{');
            Object modName = null;
            String modPath = null;
            int pSourceSpan = -1;
            Object[] imports = null;
            Object[] exports = null;
            Object[] reExports = null;
            Object[] dataDecls = EMPTY_ARRAY;
            Object[] classDecls = EMPTY_ARRAY;
            Object[] decls = null;
            Object[] foreignNames = null;
            Map<String, Object> foreignTypes = null;
            Object[] comments = null;
            boolean sawTypeTable = false;

            skipWs();
            if (peek() != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    skipWs();
                    int valPos = pos;
                    switch (kh) {
                        case (9 << 8) | 't' -> {
                            if (keyEq("typeTable")) {
                                if (valPos != preTtStart || preTtEnd < 0) throw FallbackSignal.INSTANCE;
                                pos = preTtEnd;
                                sawTypeTable = true;
                            } else skipValue();
                        }
                        case (10 << 8) | 'm' -> {
                            if (keyEq("moduleName")) {
                                if (valPos != preMnStart || preMnEnd < 0) throw FallbackSignal.INSTANCE;
                                pos = preMnEnd;
                                modName = preModName;
                            } else if (keyEq("modulePath")) {
                                modPath = readString();
                            } else skipValue();
                        }
                        case (10 << 8) | 's' -> {
                            if (keyEq("sourceSpan")) { pSourceSpan = valPos; skipSourceSpanFast(); }
                            else skipValue();
                        }
                        case (7 << 8) | 'i' -> { if (keyEq("imports")) imports = readImports(); else skipValue(); }
                        case (7 << 8) | 'e' -> { if (keyEq("exports")) exports = readIdentArray(); else skipValue(); }
                        case (9 << 8) | 'r' -> { if (keyEq("reExports")) reExports = readReExports(); else skipValue(); }
                        case (9 << 8) | 'd' -> {
                            if (keyEq("dataDecls")) { if (!tryConsumeNull()) dataDecls = readDataDecls(); }
                            else skipValue();
                        }
                        case (10 << 8) | 'c' -> {
                            if (keyEq("classDecls")) { if (!tryConsumeNull()) classDecls = readClassDecls(); }
                            else skipValue();
                        }
                        case (5 << 8) | 'd' -> { if (keyEq("decls")) decls = readBinds(); else skipValue(); }
                        case (7 << 8) | 'f' -> { if (keyEq("foreign")) foreignNames = readStringArray(); else skipValue(); }
                        case (18 << 8) | 'f' -> {
                            if (keyEq("foreignAnnotations")) { if (!tryConsumeNull()) foreignTypes = readForeignAnnotations(); }
                            else skipValue();
                        }
                        case (8 << 8) | 'c' -> { if (keyEq("comments")) comments = readComments(); else skipValue(); }
                        default -> skipValue();
                    }
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else {
                pos++;
            }
            skipWs();
            if (pos != len) throw FallbackSignal.INSTANCE;
            if (preTtStart >= 0 && !sawTypeTable) throw FallbackSignal.INSTANCE;
            if (modName == null || modPath == null || pSourceSpan < 0 || imports == null
                || exports == null || reExports == null || decls == null || foreignNames == null || comments == null) {
                throw FallbackSignal.INSTANCE;
            }
            pos = pSourceSpan;
            Object span = readSourceSpan(modPath);

            Object[] foreignPairs = new Object[foreignNames.length];
            for (int i = 0; i < foreignNames.length; i++) {
                String fnm = (String) foreignNames[i];
                Object fty = foreignTypes != null ? foreignTypes.get(fnm) : null;
                foreignPairs[i] = b.mkTuple(b.ident.apply(fnm), fty != null ? fty : b.nothing);
            }
            Object foreignMap = b.mkForeignMap.apply(foreignPairs);

            Function<Object, Object> m1 = (Function<Object, Object>) b.mkModule.apply(modName);
            Function<Object, Object> m2 = (Function<Object, Object>) m1.apply(modPath);
            Function<Object, Object> m3 = (Function<Object, Object>) m2.apply(span);
            Function<Object, Object> m4 = (Function<Object, Object>) m3.apply(imports);
            Function<Object, Object> m5 = (Function<Object, Object>) m4.apply(exports);
            Function<Object, Object> m6 = (Function<Object, Object>) m5.apply(reExports);
            Function<Object, Object> m7 = (Function<Object, Object>) m6.apply(dataDecls);
            Function<Object, Object> m8 = (Function<Object, Object>) m7.apply(classDecls);
            Function<Object, Object> m9 = (Function<Object, Object>) m8.apply(decls);
            Function<Object, Object> m10 = (Function<Object, Object>) m9.apply(foreignMap);
            return m10.apply(comments);
        }

        private Object parseModuleTwoPass() {
            expectChar('{');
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

            skipWs();
            if (peek() != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    skipWs();
                    int valPos = pos;
                    boolean known = true;
                    switch (kh) {
                        case (9 << 8) | 't' -> { if (keyEq("typeTable")) pTypeTable = valPos; else known = false; }
                        case (10 << 8) | 'm' -> {
                            if (keyEq("moduleName")) pModuleName = valPos;
                            else if (keyEq("modulePath")) pModulePath = valPos;
                            else known = false;
                        }
                        case (10 << 8) | 's' -> { if (keyEq("sourceSpan")) pSourceSpan = valPos; else known = false; }
                        case (7 << 8) | 'i' -> { if (keyEq("imports")) pImports = valPos; else known = false; }
                        case (7 << 8) | 'e' -> { if (keyEq("exports")) pExports = valPos; else known = false; }
                        case (9 << 8) | 'r' -> { if (keyEq("reExports")) pReExports = valPos; else known = false; }
                        case (9 << 8) | 'd' -> { if (keyEq("dataDecls")) pDataDecls = valPos; else known = false; }
                        case (10 << 8) | 'c' -> { if (keyEq("classDecls")) pClassDecls = valPos; else known = false; }
                        case (5 << 8) | 'd' -> { if (keyEq("decls")) pDecls = valPos; else known = false; }
                        case (7 << 8) | 'f' -> { if (keyEq("foreign")) pForeign = valPos; else known = false; }
                        case (18 << 8) | 'f' -> { if (keyEq("foreignAnnotations")) pForeignAnns = valPos; else known = false; }
                        case (8 << 8) | 'c' -> { if (keyEq("comments")) pComments = valPos; else known = false; }
                        default -> known = false;
                    }
                    if (known) skipBalancedFast();
                    else skipValue();
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else {
                pos++;
            }
            skipWs();
            if (pos != len) throw FallbackSignal.INSTANCE;
            if (pModuleName < 0 || pModulePath < 0 || pSourceSpan < 0 || pImports < 0
                || pExports < 0 || pReExports < 0 || pDecls < 0 || pForeign < 0 || pComments < 0) {
                throw FallbackSignal.INSTANCE;
            }

            if (pTypeTable >= 0) {
                pos = pTypeTable;
                if (!tryConsumeNull()) decodeTypeTable();
            }

            pos = pModuleName;
            Object modName = readModuleName();
            this.currentModuleName = modName;

            pos = pModulePath;
            String modPath = readString();

            pos = pSourceSpan;
            Object span = readSourceSpan(modPath);

            pos = pImports;
            Object[] imports = readImports();

            pos = pExports;
            Object[] exports = readIdentArray();

            pos = pReExports;
            Object[] reExports = readReExports();

            Object[] dataDecls = EMPTY_ARRAY;
            if (pDataDecls >= 0) {
                pos = pDataDecls;
                if (!tryConsumeNull()) dataDecls = readDataDecls();
            }

            Object[] classDecls = EMPTY_ARRAY;
            if (pClassDecls >= 0) {
                pos = pClassDecls;
                if (!tryConsumeNull()) classDecls = readClassDecls();
            }

            pos = pDecls;
            Object[] decls = readBinds();

            pos = pForeign;
            Object[] foreignNames = readStringArray();
            Map<String, Object> foreignTypes = null;
            if (pForeignAnns >= 0) {
                pos = pForeignAnns;
                if (!tryConsumeNull()) foreignTypes = readForeignAnnotations();
            }
            Object[] foreignPairs = new Object[foreignNames.length];
            for (int i = 0; i < foreignNames.length; i++) {
                String fnm = (String) foreignNames[i];
                Object fty = foreignTypes != null ? foreignTypes.get(fnm) : null;
                foreignPairs[i] = b.mkTuple(b.ident.apply(fnm), fty != null ? fty : b.nothing);
            }
            Object foreignMap = b.mkForeignMap.apply(foreignPairs);

            pos = pComments;
            Object[] comments = readComments();

            Function<Object, Object> m1 = (Function<Object, Object>) b.mkModule.apply(modName);
            Function<Object, Object> m2 = (Function<Object, Object>) m1.apply(modPath);
            Function<Object, Object> m3 = (Function<Object, Object>) m2.apply(span);
            Function<Object, Object> m4 = (Function<Object, Object>) m3.apply(imports);
            Function<Object, Object> m5 = (Function<Object, Object>) m4.apply(exports);
            Function<Object, Object> m6 = (Function<Object, Object>) m5.apply(reExports);
            Function<Object, Object> m7 = (Function<Object, Object>) m6.apply(dataDecls);
            Function<Object, Object> m8 = (Function<Object, Object>) m7.apply(classDecls);
            Function<Object, Object> m9 = (Function<Object, Object>) m8.apply(decls);
            Function<Object, Object> m10 = (Function<Object, Object>) m9.apply(foreignMap);
            return m10.apply(comments);
        }

        private Object staticPrimFromKey(int kh) {
            return switch (kh) {
                case (3 << 8) | 'I' -> keyEq("Int") ? b.tInt : null;
                case (6 << 8) | 'N' -> keyEq("Number") ? b.tNumber : null;
                case (6 << 8) | 'S' -> keyEq("String") ? b.tString : null;
                case (4 << 8) | 'C' -> keyEq("Char") ? b.tChar : null;
                case (7 << 8) | 'B' -> keyEq("Boolean") ? b.tBoolean : null;
                case (4 << 8) | 'U' -> keyEq("Unit") ? b.tUnit : null;
                case (3 << 8) | 'A' -> keyEq("Any") ? b.tAny : null;
                default -> null;
            };
        }

        private Object staticPrimType(String name) {
            return switch (name) {
                case "Int" -> b.tInt;
                case "Number" -> b.tNumber;
                case "String" -> b.tString;
                case "Char" -> b.tChar;
                case "Boolean" -> b.tBoolean;
                case "Unit" -> b.tUnit;
                case "Any" -> b.tAny;
                default -> null;
            };
        }

        // Flat Structure-of-Arrays single-pass parse + O(N) memoized DFS resolution.
        // Zero TypeEntry objects, zero per-entry int[] or ArrayList allocations,
        // and zero wasted forward-reference retries!
        private void decodeTypeTable() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return; }

            int cap = 256;
            byte[] ttKind = new byte[cap];
            int[] ttId0 = new int[cap];
            int[] ttStart = new int[cap];
            int[] ttLen = new int[cap];
            int[] ttAux = new int[cap]; // objStart for Row/Constrained, or hasTail flag
            Object[] ttObj = new Object[cap];
            Object[] resolved = new Object[cap];

            this.intPool = new int[512];
            this.intPoolLen = 0;
            this.objPool = new Object[256];
            this.objPoolLen = 0;
            this.cArgStartPool = new int[128];
            this.cArgLenPool = new int[128];
            this.cPoolLen = 0;

            int n = 0;
            char[] buf = c;
            while (true) {
                if (n == cap) {
                    cap <<= 1;
                    ttKind = Arrays.copyOf(ttKind, cap);
                    ttId0 = Arrays.copyOf(ttId0, cap);
                    ttStart = Arrays.copyOf(ttStart, cap);
                    ttLen = Arrays.copyOf(ttLen, cap);
                    ttAux = Arrays.copyOf(ttAux, cap);
                    ttObj = Arrays.copyOf(ttObj, cap);
                    resolved = Arrays.copyOf(resolved, cap);
                }
                skipWs();
                char ch = buf[pos];
                if (ch == '"') {
                    int kh = scanPlainKey();
                    Object prim = staticPrimFromKey(kh);
                    if (prim == null) throw FallbackSignal.INSTANCE;
                    ttKind[n] = TT_STATIC;
                    resolved[n] = prim;
                } else if (ch == '[') {
                    String tag = readTypeTableString();
                    Object prim = staticPrimType(tag);
                    if (prim == null) throw FallbackSignal.INSTANCE;
                    ttKind[n] = TT_STATIC;
                    resolved[n] = prim;
                } else if (ch == '{') {
                    parseTypeEntrySoA(n, ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved);
                } else {
                    throw FallbackSignal.INSTANCE;
                }
                n++;
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; break; }
                else throw FallbackSignal.INSTANCE;
            }

            if (n != cap) {
                resolved = Arrays.copyOf(resolved, n);
            }

            // O(N) memoized resolution: walk backwards (matches purs top-down emit order!)
            // state: 0=unvisited, 1=visiting(cycle), 2=done
            byte[] state = new byte[n];
            for (int i = n - 1; i >= 0; i--) {
                if (resolved[i] == null) {
                    resolveSoA(i, ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state);
                } else {
                    state[i] = 2;
                }
            }

            this.intPool = null;
            this.objPool = null;
            this.cArgStartPool = null;
            this.cArgLenPool = null;
            this.typeTable = resolved;
            this.justTypeTable = new Object[n];
            this.annTypeOnlyCache = new Object[n];
        }

        private Object resolveSoA(
            int idx,
            byte[] ttKind, int[] ttId0, int[] ttStart, int[] ttLen, int[] ttAux, Object[] ttObj,
            Object[] resolved, byte[] state
        ) {
            if (idx < 0 || idx >= resolved.length) return b.tAny;
            Object existing = resolved[idx];
            if (existing != null) return existing;
            byte st = state[idx];
            if (st == 1) return b.tAny; // cycle fallback matching tryResolveType(..., force=true)
            state[idx] = 1;

            int[] iPool = this.intPool;
            Object[] oPool = this.objPool;
            Object val = switch (ttKind[idx]) {
                case TT_FUNC -> {
                    int start = ttStart[idx];
                    int cnt = ttLen[idx];
                    Object[] args = cnt == 0 ? EMPTY_ARRAY : new Object[cnt];
                    for (int i = 0; i < cnt; i++) {
                        args[i] = resolveSoA(iPool[start + i], ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state);
                    }
                    Object ret = resolveSoA(ttId0[idx], ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state);
                    yield b.mkTFunc(args, ret);
                }
                case TT_ADT -> {
                    int start = ttStart[idx];
                    int cnt = ttLen[idx];
                    Object[] args = cnt == 0 ? EMPTY_ARRAY : new Object[cnt];
                    for (int i = 0; i < cnt; i++) {
                        args[i] = resolveSoA(iPool[start + i], ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state);
                    }
                    FqnCacheEntry fqn = (FqnCacheEntry) ttObj[idx];
                    yield b.mkTAdt(fqn.joined, fqn.parts, args);
                }
                case TT_TYPE_APP -> {
                    Object base = resolveSoA(ttId0[idx], ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state);
                    int start = ttStart[idx];
                    int cnt = ttLen[idx];
                    Object[] args = cnt == 0 ? EMPTY_ARRAY : new Object[cnt];
                    for (int i = 0; i < cnt; i++) {
                        args[i] = resolveSoA(iPool[start + i], ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state);
                    }
                    yield b.mkTTypeApp(base, args);
                }
                case TT_ARRAY -> b.tArray.apply(
                    resolveSoA(ttId0[idx], ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state)
                );
                case TT_RECORD -> b.tRecord.apply(
                    resolveSoA(ttId0[idx], ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state)
                );
                case TT_FORALL -> b.mkTForAll(
                    ttObj[idx],
                    resolveSoA(ttId0[idx], ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state)
                );
                case TT_TYPELAM -> b.mkTTypeLam(
                    ttObj[idx],
                    resolveSoA(ttId0[idx], ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state)
                );
                case TT_ROW -> {
                    int iStart = ttStart[idx];
                    int cnt = ttLen[idx];
                    int oStart = ttAux[idx];
                    Object[] fields = cnt == 0 ? EMPTY_ARRAY : new Object[cnt];
                    for (int i = 0; i < cnt; i++) {
                        Object ft = resolveSoA(iPool[iStart + i], ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state);
                        fields[i] = b.mkTuple(oPool[oStart + i], ft);
                    }
                    int tailId = ttId0[idx];
                    Object tail = tailId == Integer.MIN_VALUE ? b.nothing : b.just.apply(
                        resolveSoA(tailId, ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state)
                    );
                    yield b.mkTRow(fields, tail);
                }
                case TT_CONSTRAINED -> {
                    int cStart = ttStart[idx];
                    int cnt = ttLen[idx];
                    int oStart = ttAux[idx];
                    Object[] cs = cnt == 0 ? EMPTY_ARRAY : new Object[cnt];
                    for (int i = 0; i < cnt; i++) {
                        int aStart = cArgStartPool[cStart + i];
                        int aLen = cArgLenPool[cStart + i];
                        Object[] cArgs = aLen == 0 ? EMPTY_ARRAY : new Object[aLen];
                        for (int j = 0; j < aLen; j++) {
                            cArgs[j] = resolveSoA(iPool[aStart + j], ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state);
                        }
                        cs[i] = b.mkTuple(oPool[oStart + i], cArgs);
                    }
                    Object body = resolveSoA(ttId0[idx], ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved, state);
                    yield b.mkTConstrained(cs, body);
                }
                default -> throw FallbackSignal.INSTANCE;
            };
            resolved[idx] = val;
            state[idx] = 2;
            return val;
        }

        private void parseTypeEntrySoA(
            int idx,
            byte[] ttKind, int[] ttId0, int[] ttStart, int[] ttLen, int[] ttAux, Object[] ttObj,
            Object[] resolved
        ) {
            char[] buf = c;
            int p = pos + 1; // past '{'

            // Ultra-fast canonical-order checks for the top 4 CoreFn typeTable entry shapes (~85% of all entries!):
            // 1. {"args":[...],"ret":N,"type":"Func"} or {"args":[...],"fqn":[...],"type":"Adt"}
            if (buf[p] == '"' && buf[p + 1] == 'a' && buf[p + 2] == 'r' && buf[p + 3] == 'g'
                && buf[p + 4] == 's' && buf[p + 5] == '"' && buf[p + 6] == ':') {
                int saved = pos;
                pos = p + 7;
                int aStart = intPoolLen;
                int aLen = readIntArrayIntoPool();
                int q = pos;
                if (buf[q] == ',' && buf[q + 1] == '"') {
                    // Func: ,"ret":N,"type":"Func"}
                    if (buf[q + 2] == 'r' && buf[q + 3] == 'e' && buf[q + 4] == 't'
                        && buf[q + 5] == '"' && buf[q + 6] == ':') {
                        pos = q + 7;
                        int retId = readInt();
                        int r = pos;
                        if (matchLit(r, ",\"type\":\"Func\"}")) {
                            pos = r + 15;
                            ttKind[idx] = TT_FUNC;
                            ttId0[idx] = retId;
                            ttStart[idx] = aStart;
                            ttLen[idx] = aLen;
                            return;
                        }
                    } else if (buf[q + 2] == 'f' && buf[q + 3] == 'q' && buf[q + 4] == 'n'
                        && buf[q + 5] == '"' && buf[q + 6] == ':') {
                        pos = q + 7;
                        FqnCacheEntry fqn = readCachedFqn(false);
                        int r = pos;
                        if (matchLit(r, ",\"type\":\"Adt\"}")) {
                            pos = r + 14;
                            ttKind[idx] = TT_ADT;
                            ttStart[idx] = aStart;
                            ttLen[idx] = aLen;
                            ttObj[idx] = fqn;
                            return;
                        }
                    } else if (matchLit(q + 2, "constructor\":")) {
                        pos = q + 15;
                        int cid = readInt();
                        int r = pos;
                        if (matchLit(r, ",\"type\":\"TypeApp\"}")) {
                            pos = r + 18;
                            ttKind[idx] = TT_TYPE_APP;
                            ttId0[idx] = cid;
                            ttStart[idx] = aStart;
                            ttLen[idx] = aLen;
                            return;
                        }
                    }
                }
                // Rewind intPool & pos and fall through to general object parser
                intPoolLen = aStart;
                pos = saved;
            } else if (buf[p] == '"' && buf[p + 1] == 'n' && buf[p + 2] == 'a' && buf[p + 3] == 'm'
                && buf[p + 4] == 'e' && buf[p + 5] == '"' && buf[p + 6] == ':') {
                // {"name":"a","type":"TypeVar"}
                int saved = pos;
                pos = p + 7;
                String nm = readTypeTableString();
                int r = pos;
                if (matchLit(r, ",\"type\":\"TypeVar\"}")) {
                    pos = r + 18;
                    ttKind[idx] = TT_STATIC;
                    resolved[idx] = b.tTypeVar.apply(nm);
                    return;
                }
                pos = saved;
            } else if (buf[p] == '"' && buf[p + 1] == 'b' && buf[p + 2] == 'o' && buf[p + 3] == 'd'
                && buf[p + 4] == 'y' && buf[p + 5] == '"' && buf[p + 6] == ':') {
                // {"body":N,"type":"ForAll","vars":[...]}
                int saved = pos;
                pos = p + 7;
                int bodyId = readInt();
                int r = pos;
                if (matchLit(r, ",\"type\":\"ForAll\",\"vars\":")) {
                    pos = r + 24;
                    Object[] vars = readTypeTableStringArray();
                    if (buf[pos] == '}') {
                        pos++;
                        ttKind[idx] = TT_FORALL;
                        ttId0[idx] = bodyId;
                        ttObj[idx] = vars;
                        return;
                    }
                } else if (matchLit(r, ",\"constraints\":[")) {
                    pos = r + 16;
                    int csStart = cPoolLen;
                    int csObjStart = objPoolLen;
                    int csCount = 0;
                    boolean ok = true;
                    if (buf[pos] != ']') {
                        while (true) {
                            if (buf[pos] == '{' && matchLit(pos + 1, "\"args\":")) {
                                pos += 8;
                                int caStart = intPoolLen;
                                int caLen = readIntArrayIntoPool();
                                if (matchLit(pos, ",\"fqn\":")) {
                                    pos += 7;
                                    Object[] cf = readCachedFqn(false).parts;
                                    if (buf[pos] == '}') {
                                        pos++;
                                        pushConstraintPool(cf, caStart, caLen);
                                        csCount++;
                                        if (buf[pos] == ',') { pos++; continue; }
                                        if (buf[pos] == ']') { pos++; break; }
                                    }
                                }
                            }
                            ok = false;
                            break;
                        }
                    } else pos++;
                    if (ok && matchLit(pos, ",\"type\":\"ConstrainedType\"}")) {
                        pos += 26;
                        ttKind[idx] = TT_CONSTRAINED;
                        ttId0[idx] = bodyId;
                        ttStart[idx] = csStart;
                        ttLen[idx] = csCount;
                        ttAux[idx] = csObjStart;
                        return;
                    }
                    cPoolLen = csStart;
                    objPoolLen = csObjStart;
                }
                pos = saved;
            } else if (matchLit(p, "\"row\":")) {
                int saved = pos;
                pos = p + 6;
                int rowId = readInt();
                if (matchLit(pos, ",\"type\":\"Record\"}")) {
                    pos += 17;
                    ttKind[idx] = TT_RECORD;
                    ttId0[idx] = rowId;
                    return;
                }
                pos = saved;
            } else if (matchLit(p, "\"element\":")) {
                int saved = pos;
                pos = p + 10;
                int elId = readInt();
                if (matchLit(pos, ",\"type\":\"Array\"}")) {
                    pos += 16;
                    ttKind[idx] = TT_ARRAY;
                    ttId0[idx] = elId;
                    return;
                }
                pos = saved;
            }

            parseTypeEntrySoASlow(idx, ttKind, ttId0, ttStart, ttLen, ttAux, ttObj, resolved);
        }

        private void parseTypeEntrySoASlow(
            int idx,
            byte[] ttKind, int[] ttId0, int[] ttStart, int[] ttLen, int[] ttAux, Object[] ttObj,
            Object[] resolved
        ) {
            char[] buf = c;
            // General order-independent SoA object parser (handles every valid CoreFn typeTable entry)
            pos++;
            int kind = 0; // 1=Adt 2=TypeApp 3=Func 4=Array 5=TypeVar 6=Record 7=Row 8=ForAll 9=TypeLam 10=Constrained 11=TypeLevelString 12=Static
            Object staticVal = null;
            String tvShort = null;
            String nameStr = null;
            String valueStr = null;
            FqnCacheEntry fqnEntry = null;
            Object[] varsArr = null;
            int argsStart = -1;
            int argsLen = 0;
            int id0 = -1;
            int tailId = Integer.MIN_VALUE;
            boolean sawConstructor = false;
            boolean sawRet = false;
            boolean sawElement = false;
            boolean sawRow = false;
            boolean sawBody = false;
            int rowIntStart = -1;
            int rowObjStart = -1;
            int rowCount = 0;
            int cStart = -1;
            int cObjStart = -1;
            int cCount = 0;

            skipWs();
            if (buf[pos] != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    switch (kh) {
                        case (4 << 8) | 't' -> {
                            if (keyEq("type")) {
                                skipWs();
                                if (buf[pos] == '"') {
                                    int th = scanPlainKey();
                                    Object prim = staticPrimFromKey(th);
                                    if (prim != null) {
                                        kind = 12;
                                        staticVal = prim;
                                    } else {
                                        kind = switch (th) {
                                            case (3 << 8) | 'A' -> keyEq("Adt") ? 1 : -1;
                                            case (7 << 8) | 'T' -> keyEq("TypeApp") ? 2 : (keyEq("TypeVar") ? 5 : (keyEq("TypeLam") ? 9 : -1));
                                            case (4 << 8) | 'F' -> keyEq("Func") ? 3 : -1;
                                            case (5 << 8) | 'A' -> keyEq("Array") ? 4 : -1;
                                            case (6 << 8) | 'R' -> keyEq("Record") ? 6 : -1;
                                            case (3 << 8) | 'R' -> keyEq("Row") ? 7 : -1;
                                            case (6 << 8) | 'F' -> keyEq("ForAll") ? 8 : -1;
                                            case (15 << 8) | 'C' -> keyEq("ConstrainedType") ? 10 : -1;
                                            case (15 << 8) | 'T' -> keyEq("TypeLevelString") ? 11 : -1;
                                            default -> -1;
                                        };
                                        if (kind < 0) throw FallbackSignal.INSTANCE;
                                    }
                                } else {
                                    String tag = readTypeTableString();
                                    Object prim = staticPrimType(tag);
                                    if (prim != null) { kind = 12; staticVal = prim; }
                                    else {
                                        kind = switch (tag) {
                                            case "Adt" -> 1;
                                            case "TypeApp" -> 2;
                                            case "Func" -> 3;
                                            case "Array" -> 4;
                                            case "TypeVar" -> 5;
                                            case "Record" -> 6;
                                            case "Row" -> 7;
                                            case "ForAll" -> 8;
                                            case "TypeLam" -> 9;
                                            case "ConstrainedType" -> 10;
                                            case "TypeLevelString" -> 11;
                                            default -> -1;
                                        };
                                        if (kind < 0) throw FallbackSignal.INSTANCE;
                                    }
                                }
                            } else if (keyEq("tail")) {
                                if (!tryConsumeNull()) { tailId = readInt(); }
                            } else skipValue();
                        }
                        case (7 << 8) | 'T' -> { if (keyEq("TypeVar")) tvShort = readTypeTableString(); else skipValue(); }
                        case (4 << 8) | 'n' -> { if (keyEq("name")) nameStr = readTypeTableString(); else skipValue(); }
                        case (5 << 8) | 'v' -> { if (keyEq("value")) valueStr = readTypeTableString(); else skipValue(); }
                        case (3 << 8) | 'f' -> { if (keyEq("fqn")) fqnEntry = readCachedFqn(false); else skipValue(); }
                        case (4 << 8) | 'v' -> { if (keyEq("vars")) varsArr = readTypeTableStringArray(); else skipValue(); }
                        case (4 << 8) | 'a' -> {
                            if (keyEq("args")) {
                                argsStart = intPoolLen;
                                argsLen = readIntArrayIntoPool();
                            } else skipValue();
                        }
                        case (11 << 8) | 'c' -> {
                            if (keyEq("constructor")) { id0 = readInt(); sawConstructor = true; }
                            else if (keyEq("constraints")) {
                                cStart = cPoolLen;
                                cObjStart = objPoolLen;
                                cCount = 0;
                                expectChar('[');
                                skipWs();
                                if (buf[pos] != ']') {
                                    while (true) {
                                        expectChar('{');
                                        Object[] cf = null;
                                        int caStart = -1;
                                        int caLen = 0;
                                        skipWs();
                                        if (buf[pos] != '}') {
                                            while (true) {
                                                int ckh = scanPlainKey();
                                                expectChar(':');
                                                if (ckh == ((3 << 8) | 'f') && keyEq("fqn")) cf = readCachedFqn(false).parts;
                                                else if (ckh == ((4 << 8) | 'a') && keyEq("args")) {
                                                    caStart = intPoolLen;
                                                    caLen = readIntArrayIntoPool();
                                                } else skipValue();
                                                skipWs();
                                                char sep2 = peek();
                                                if (sep2 == ',') pos++;
                                                else if (sep2 == '}') { pos++; break; }
                                                else throw FallbackSignal.INSTANCE;
                                            }
                                        } else pos++;
                                        if (cf == null || caStart < 0) throw FallbackSignal.INSTANCE;
                                        pushConstraintPool(cf, caStart, caLen);
                                        cCount++;
                                        skipWs();
                                        char sep1 = peek();
                                        if (sep1 == ',') pos++;
                                        else if (sep1 == ']') { pos++; break; }
                                        else throw FallbackSignal.INSTANCE;
                                    }
                                } else pos++;
                            } else skipValue();
                        }
                        case (3 << 8) | 'r' -> {
                            if (keyEq("ret")) { id0 = readInt(); sawRet = true; }
                            else if (keyEq("row")) { id0 = readInt(); sawRow = true; }
                            else skipValue();
                        }
                        case (7 << 8) | 'e' -> { if (keyEq("element")) { id0 = readInt(); sawElement = true; } else skipValue(); }
                        case (4 << 8) | 'b' -> { if (keyEq("body")) { id0 = readInt(); sawBody = true; } else skipValue(); }
                        case (6 << 8) | 'f' -> {
                            if (keyEq("fields")) {
                                rowIntStart = intPoolLen;
                                rowObjStart = objPoolLen;
                                rowCount = 0;
                                expectChar('[');
                                skipWs();
                                if (buf[pos] != ']') {
                                    while (true) {
                                        expectChar('{');
                                        String fl = null;
                                        int ft = -1;
                                        boolean sawFt = false;
                                        skipWs();
                                        if (buf[pos] != '}') {
                                            while (true) {
                                                int fkh = scanPlainKey();
                                                expectChar(':');
                                                if (fkh == ((5 << 8) | 'l') && keyEq("label")) fl = readTypeTableString();
                                                else if (fkh == ((4 << 8) | 't') && keyEq("type")) { ft = readInt(); sawFt = true; }
                                                else skipValue();
                                                skipWs();
                                                char sep2 = peek();
                                                if (sep2 == ',') pos++;
                                                else if (sep2 == '}') { pos++; break; }
                                                else throw FallbackSignal.INSTANCE;
                                            }
                                        } else pos++;
                                        if (fl == null || !sawFt) throw FallbackSignal.INSTANCE;
                                        pushObjPool(fl);
                                        pushIntPool(ft);
                                        rowCount++;
                                        skipWs();
                                        char sep1 = peek();
                                        if (sep1 == ',') pos++;
                                        else if (sep1 == ']') { pos++; break; }
                                        else throw FallbackSignal.INSTANCE;
                                    }
                                } else pos++;
                            } else skipValue();
                        }
                        default -> skipValue();
                    }
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;

            if (kind == 0) {
                if (tvShort != null) {
                    ttKind[idx] = TT_STATIC;
                    resolved[idx] = b.tTypeVar.apply(tvShort);
                    return;
                }
                throw FallbackSignal.INSTANCE;
            }
            switch (kind) {
                case 12 -> { ttKind[idx] = TT_STATIC; resolved[idx] = staticVal; }
                case 1 -> {
                    if (fqnEntry == null || argsStart < 0) throw FallbackSignal.INSTANCE;
                    ttKind[idx] = TT_ADT;
                    ttStart[idx] = argsStart;
                    ttLen[idx] = argsLen;
                    ttObj[idx] = fqnEntry;
                }
                case 2 -> {
                    if (!sawConstructor || argsStart < 0) throw FallbackSignal.INSTANCE;
                    ttKind[idx] = TT_TYPE_APP;
                    ttId0[idx] = id0;
                    ttStart[idx] = argsStart;
                    ttLen[idx] = argsLen;
                }
                case 3 -> {
                    if (argsStart < 0 || !sawRet) throw FallbackSignal.INSTANCE;
                    ttKind[idx] = TT_FUNC;
                    ttId0[idx] = id0;
                    ttStart[idx] = argsStart;
                    ttLen[idx] = argsLen;
                }
                case 4 -> {
                    if (!sawElement) throw FallbackSignal.INSTANCE;
                    ttKind[idx] = TT_ARRAY;
                    ttId0[idx] = id0;
                }
                case 5 -> {
                    if (nameStr == null) throw FallbackSignal.INSTANCE;
                    ttKind[idx] = TT_STATIC;
                    resolved[idx] = b.tTypeVar.apply(nameStr);
                }
                case 6 -> {
                    if (!sawRow) throw FallbackSignal.INSTANCE;
                    ttKind[idx] = TT_RECORD;
                    ttId0[idx] = id0;
                }
                case 7 -> {
                    if (rowIntStart < 0) throw FallbackSignal.INSTANCE;
                    ttKind[idx] = TT_ROW;
                    ttId0[idx] = tailId;
                    ttStart[idx] = rowIntStart;
                    ttLen[idx] = rowCount;
                    ttAux[idx] = rowObjStart;
                }
                case 8 -> {
                    if (varsArr == null || !sawBody) throw FallbackSignal.INSTANCE;
                    ttKind[idx] = TT_FORALL;
                    ttId0[idx] = id0;
                    ttObj[idx] = varsArr;
                }
                case 9 -> {
                    if (varsArr == null || !sawBody) throw FallbackSignal.INSTANCE;
                    ttKind[idx] = TT_TYPELAM;
                    ttId0[idx] = id0;
                    ttObj[idx] = varsArr;
                }
                case 10 -> {
                    if (cStart < 0 || !sawBody) throw FallbackSignal.INSTANCE;
                    ttKind[idx] = TT_CONSTRAINED;
                    ttId0[idx] = id0;
                    ttStart[idx] = cStart;
                    ttLen[idx] = cCount;
                    ttAux[idx] = cObjStart;
                }
                case 11 -> {
                    if (valueStr == null) throw FallbackSignal.INSTANCE;
                    ttKind[idx] = TT_STATIC;
                    resolved[idx] = b.tTypeLevelString.apply(valueStr);
                }
                default -> throw FallbackSignal.INSTANCE;
            }
        }

        private static String joinDot(Object[] arr) {
            if (arr.length == 0) return "";
            if (arr.length == 1) return (String) arr[0];
            StringBuilder sb = new StringBuilder();
            sb.append((String) arr[0]);
            for (int i = 1; i < arr.length; i++) sb.append('.').append((String) arr[i]);
            return sb.toString();
        }

        private Object lookupTypeStrict(int id) {
            if (id < 0 || id >= typeTable.length) throw FallbackSignal.INSTANCE;
            return typeTable[id];
        }

        private Object lookupTypeMaybe(int id) {
            if (id < 0 || id >= typeTable.length) return b.nothing;
            Object cached = justTypeTable[id];
            if (cached == null) {
                cached = b.just.apply(typeTable[id]);
                justTypeTable[id] = cached;
            }
            return cached;
        }

        private Object lookupAnnTypeOnly(int id) {
            if (id < 0 || id >= typeTable.length) return b.emptyAnn;
            Object cached = annTypeOnlyCache[id];
            if (cached == null) {
                cached = b.annTypeOnly.apply(lookupTypeMaybe(id));
                annTypeOnlyCache[id] = cached;
            }
            return cached;
        }

        private Object readSourcePos() {
            expectChar('[');
            int line = readInt();
            expectChar(',');
            int col = readInt();
            expectChar(']');
            return b.mkSourcePos(line, col);
        }

        private Object readSourceSpan(String path) {
            expectChar('{');
            Object start = null;
            Object end = null;
            skipWs();
            if (peek() != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    if (kh == ((5 << 8) | 's') && keyEq("start")) start = readSourcePos();
                    else if (kh == ((3 << 8) | 'e') && keyEq("end")) end = readSourcePos();
                    else skipValue();
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            if (start == null || end == null) throw FallbackSignal.INSTANCE;
            return b.mkSourceSpan(path, start, end);
        }

        private Object readMetaJust() {
            char[] buf = c;
            int p = pos;
            // Fast path for {"metaType":"IsSyntheticApp"} / IsForeign / IsNewtype / IsWhere / IsTypeClassConstructor
            if (buf[p] == '{' && matchLit(p + 1, "\"metaType\":\"Is")) {
                int q = p + 15;
                if (matchLit(q, "SyntheticApp\"}")) { pos = q + 14; return b.justIsSyntheticApp; }
                if (matchLit(q, "Foreign\"}")) { pos = q + 9; return b.justIsForeign; }
                if (matchLit(q, "Newtype\"}")) { pos = q + 9; return b.justIsNewtype; }
                if (matchLit(q, "Where\"}")) { pos = q + 7; return b.justIsWhere; }
                if (matchLit(q, "TypeClassConstructor\"}")) { pos = q + 22; return b.justIsTypeClassConstructor; }
            }
            return b.just.apply(readMeta());
        }

        private Object readMeta() {
            expectChar('{');
            int metaKind = 0; // 1=IsConstructor 2=IsNewtype 3=IsTypeClassConstructor 4=IsForeign 5=IsWhere 6=IsSyntheticApp
            Object ctorType = null;
            Object[] idents = null;
            skipWs();
            if (c[pos] != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    switch (kh) {
                        case (8 << 8) | 'm' -> {
                            if (keyEq("metaType")) {
                                int mh = scanPlainKey();
                                metaKind = switch (mh) {
                                    case (13 << 8) | 'I' -> keyEq("IsConstructor") ? 1 : -1;
                                    case (9 << 8) | 'I' -> keyEq("IsNewtype") ? 2 : (keyEq("IsForeign") ? 4 : -1);
                                    case (22 << 8) | 'I' -> keyEq("IsTypeClassConstructor") ? 3 : -1;
                                    case (7 << 8) | 'I' -> keyEq("IsWhere") ? 5 : -1;
                                    case (14 << 8) | 'I' -> keyEq("IsSyntheticApp") ? 6 : -1;
                                    default -> -1;
                                };
                                if (metaKind < 0) throw FallbackSignal.INSTANCE;
                            } else skipValue();
                        }
                        case (15 << 8) | 'c' -> {
                            if (keyEq("constructorType")) {
                                int cth = scanPlainKey();
                                if (cth == ((11 << 8) | 'P') && keyEq("ProductType")) ctorType = b.productType;
                                else if (cth == ((7 << 8) | 'S') && keyEq("SumType")) ctorType = b.sumType;
                                else throw FallbackSignal.INSTANCE;
                            } else skipValue();
                        }
                        case (11 << 8) | 'i' -> { if (keyEq("identifiers")) idents = readIdentArray(); else skipValue(); }
                        default -> skipValue();
                    }
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            return switch (metaKind) {
                case 1 -> {
                    if (ctorType == null || idents == null) throw FallbackSignal.INSTANCE;
                    yield b.mkIsCtor(ctorType, idents);
                }
                case 2 -> b.isNewtype;
                case 3 -> b.isTypeClassConstructor;
                case 4 -> b.isForeign;
                case 5 -> b.isWhere;
                case 6 -> b.isSyntheticApp;
                default -> throw FallbackSignal.INSTANCE;
            };
        }

        private Object readBindingUsage() {
            this.sawSourceUsage = true;
            expectChar('{');
            int bindingId = -1;
            boolean sawBid = false;
            Object maxUses = b.nothing;
            Object escaping = b.nothing;
            skipWs();
            if (c[pos] != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    switch (kh) {
                        case (9 << 8) | 'b' -> { if (keyEq("bindingId")) { bindingId = readStrictNonNegInt(); sawBid = true; } else skipValue(); }
                        case (7 << 8) | 'm' -> {
                            if (keyEq("maxUses")) {
                                if (!tryConsumeNull()) {
                                    double d = readNumber();
                                    if (!Double.isFinite(d) || d < 0.0 || Math.floor(d) != d) throw FallbackSignal.INSTANCE;
                                    maxUses = d <= Integer.MAX_VALUE ? b.just.apply((int) d) : b.nothing;
                                }
                            } else skipValue();
                        }
                        case (21 << 8) | 'h' -> {
                            if (keyEq("hasEscapingUseContext")) {
                                if (!tryConsumeNull()) escaping = b.just.apply(readBoolean());
                            } else skipValue();
                        }
                        default -> skipValue();
                    }
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            if (!sawBid) throw FallbackSignal.INSTANCE;
            Object sbid = b.mkSourceBindingId(currentModuleName, bindingId);
            return b.mkBindingUsage(sbid, maxUses, escaping);
        }

        private Object readVariableUse() {
            this.sawSourceUsage = true;
            expectChar('{');
            int bindingId = -1;
            boolean sawBid = false;
            Object lastLocalUse = b.nothing;
            skipWs();
            if (c[pos] != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    if (kh == ((9 << 8) | 'b') && keyEq("bindingId")) {
                        bindingId = readStrictNonNegInt();
                        sawBid = true;
                    } else if (kh == ((12 << 8) | 'l') && keyEq("lastLocalUse")) {
                        if (!tryConsumeNull()) {
                            if (!readBoolean()) throw FallbackSignal.INSTANCE;
                            lastLocalUse = b.justTrue;
                        }
                    } else skipValue();
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            if (!sawBid) throw FallbackSignal.INSTANCE;
            Object sbid = b.mkSourceBindingId(currentModuleName, bindingId);
            return b.mkVariableUse(sbid, lastLocalUse);
        }

        private Object readAnnWithUsage() {
            char[] buf = c;
            int p = pos;
            if (buf[p] <= ' ') {
                skipWsSlow();
                p = pos;
            }
            // Fast path for canonical alphabetical compact CoreFn annotations:
            // {"meta":...,"sourceSpan":{...},"type":null|int}
            if (buf[p] == '{' && matchLit(p + 1, "\"meta\":")) {
                int saved = p;
                pos = p + 8;
                Object metaJust = null; // null means Nothing
                if (buf[pos] == 'n' && buf[pos + 1] == 'u' && buf[pos + 2] == 'l' && buf[pos + 3] == 'l') {
                    pos += 4;
                } else {
                    metaJust = readMetaJust();
                }
                int q = pos;
                if (matchLit(q, ",\"sourceSpan\":")) {
                    pos = q + 14;
                    skipSourceSpanFast();
                    int r = pos;
                    if (matchLit(r, ",\"type\":")) {
                        pos = r + 8;
                        if (buf[pos] == 'n' && buf[pos + 1] == 'u' && buf[pos + 2] == 'l' && buf[pos + 3] == 'l') {
                            pos += 4;
                            if (buf[pos] == '}') {
                                pos++;
                                if (metaJust == null) return b.emptyAnn;
                                if (metaJust == b.justIsForeign) return b.annIsForeign;
                                if (metaJust == b.justIsSyntheticApp) return b.annIsSyntheticApp;
                                if (metaJust == b.justIsNewtype) return b.annIsNewtype;
                                if (metaJust == b.justIsWhere) return b.annIsWhere;
                                return b.mkAnn(b.emptySpan, metaJust, b.nothing, b.nothing);
                            }
                            if (matchLit(pos, ",\"variableUse\":")) {
                                pos += 15;
                                Object vu = tryConsumeNull() ? b.nothing : b.just.apply(readVariableUse());
                                if (buf[pos] == '}') {
                                    pos++;
                                    Object mVal = metaJust != null ? metaJust : b.nothing;
                                    Object uVal = vu != b.nothing ? b.just.apply(b.mkSourceUsage(b.nothing, vu)) : b.nothing;
                                    if (mVal == b.nothing && uVal == b.nothing) return b.emptyAnn;
                                    return b.mkAnn(b.emptySpan, mVal, b.nothing, uVal);
                                }
                            }
                        } else if (buf[pos] >= '0' && buf[pos] <= '9') {
                            int tid = readInt();
                            if (buf[pos] == '}') {
                                pos++;
                                if (metaJust == null) return lookupAnnTypeOnly(tid);
                                return b.mkAnn(b.emptySpan, metaJust, lookupTypeMaybe(tid), b.nothing);
                            }
                            if (matchLit(pos, ",\"variableUse\":")) {
                                pos += 15;
                                Object vu = tryConsumeNull() ? b.nothing : b.just.apply(readVariableUse());
                                if (buf[pos] == '}') {
                                    pos++;
                                    Object mVal = metaJust != null ? metaJust : b.nothing;
                                    Object uVal = vu != b.nothing ? b.just.apply(b.mkSourceUsage(b.nothing, vu)) : b.nothing;
                                    if (mVal == b.nothing && uVal == b.nothing) return lookupAnnTypeOnly(tid);
                                    return b.mkAnn(b.emptySpan, mVal, lookupTypeMaybe(tid), uVal);
                                }
                            }
                        }
                    }
                }
                pos = saved;
            }

            return readAnnWithUsageSlow();
        }

        private Object readAnnWithUsageSlow() {
            char[] buf = c;
            expectChar('{');
            Object meta = b.nothing;
            boolean hasMeta = false;
            int typeId = -1;
            boolean hasType = false;
            Object bUsage = b.nothing;
            Object vUsage = b.nothing;
            boolean hasUsage = false;
            skipWs();
            if (buf[pos] != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    switch (kh) {
                        case (10 << 8) | 's' -> {
                            if (keyEq("sourceSpan")) skipSourceSpanFast();
                            else skipValue();
                        }
                        case (4 << 8) | 'm' -> {
                            if (keyEq("meta")) {
                                if (!tryConsumeNull()) { meta = readMetaJust(); hasMeta = true; }
                            } else skipValue();
                        }
                        case (4 << 8) | 't' -> {
                            if (keyEq("type")) {
                                if (!tryConsumeNull()) { typeId = readInt(); hasType = true; }
                            } else skipValue();
                        }
                        case (12 << 8) | 'b' -> {
                            if (keyEq("bindingUsage")) {
                                if (!tryConsumeNull()) { bUsage = b.just.apply(readBindingUsage()); hasUsage = true; }
                            } else skipValue();
                        }
                        case (11 << 8) | 'v' -> {
                            if (keyEq("variableUse")) {
                                if (!tryConsumeNull()) { vUsage = b.just.apply(readVariableUse()); hasUsage = true; }
                            } else skipValue();
                        }
                        default -> skipValue();
                    }
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            if (!hasMeta && !hasUsage) {
                return hasType ? lookupAnnTypeOnly(typeId) : b.emptyAnn;
            }
            Object typeVal = hasType ? lookupTypeMaybe(typeId) : b.nothing;
            Object usageVal = hasUsage ? b.just.apply(b.mkSourceUsage(bUsage, vUsage)) : b.nothing;
            return b.mkAnn(b.emptySpan, meta, typeVal, usageVal);
        }

        private Object readForeignAnnType() {
            expectChar('{');
            int typeId = -1;
            boolean hasType = false;
            skipWs();
            if (c[pos] != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    if (kh == ((4 << 8) | 't') && keyEq("type")) {
                        if (!tryConsumeNull()) { typeId = readInt(); hasType = true; }
                    } else if (kh == ((4 << 8) | 'm') && keyEq("meta")) {
                        if (!tryConsumeNull()) readMeta();
                    } else if (kh == ((10 << 8) | 's') && keyEq("sourceSpan")) {
                        skipSourceSpanFast();
                    } else skipValue();
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            return hasType ? lookupTypeMaybe(typeId) : b.nothing;
        }

        private Map<String, Object> readForeignAnnotations() {
            expectChar('{');
            Map<String, Object> map = new LinkedHashMap<>();
            skipWs();
            if (c[pos] != '}') {
                while (true) {
                    String key = readString();
                    expectChar(':');
                    map.put(key, readForeignAnnType());
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            return map;
        }

        private Object[] readImports() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                Object ann = null;
                Object mod = null;
                skipWs();
                if (c[pos] != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        if (kh == ((10 << 8) | 'a') && keyEq("annotation")) ann = readAnnWithUsage();
                        else if (kh == ((10 << 8) | 'm') && keyEq("moduleName")) mod = readModuleName();
                        else skipValue();
                        skipWs();
                        char sep2 = peek();
                        if (sep2 == ',') pos++;
                        else if (sep2 == '}') { pos++; break; }
                        else throw FallbackSignal.INSTANCE;
                    }
                } else pos++;
                if (ann == null || mod == null) throw FallbackSignal.INSTANCE;
                push(b.mkImp(ann, mod));
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readReExports() {
            expectChar('{');
            skipWs();
            if (c[pos] == '}') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                Object mn = b.moduleName.apply(readInternedString());
                expectChar(':');
                expectChar('[');
                skipWs();
                if (c[pos] != ']') {
                    while (true) {
                        Object id = readInternedIdent();
                        push(b.mkReExport(mn, id));
                        skipWs();
                        char sep2 = peek();
                        if (sep2 == ',') pos++;
                        else if (sep2 == ']') { pos++; break; }
                        else throw FallbackSignal.INSTANCE;
                    }
                } else pos++;
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == '}') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readDataDecls() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                String name = null;
                String altName = null;
                Object[] vars = null;
                Object[] altVars = null;
                Object[] ctors = null;
                skipWs();
                if (c[pos] != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        switch (kh) {
                            case (4 << 8) | 'n' -> { if (keyEq("name")) name = readInternedString(); else skipValue(); }
                            case (8 << 8) | 't' -> {
                                if (keyEq("typeName")) altName = readInternedString();
                                else if (keyEq("typeVars")) { if (!tryConsumeNull()) altVars = readStringArray(); }
                                else skipValue();
                            }
                            case (4 << 8) | 'v' -> { if (keyEq("vars")) { if (!tryConsumeNull()) vars = readStringArray(); } else skipValue(); }
                            case (12 << 8) | 'c' -> { if (keyEq("constructors")) ctors = readDataConstructors(); else skipValue(); }
                            default -> skipValue();
                        }
                        skipWs();
                        char sep2 = peek();
                        if (sep2 == ',') pos++;
                        else if (sep2 == '}') { pos++; break; }
                        else throw FallbackSignal.INSTANCE;
                    }
                } else pos++;
                String finalName = name != null ? name : altName;
                Object[] finalVars = vars != null ? vars : (altVars != null ? altVars : EMPTY_ARRAY);
                if (finalName == null || ctors == null) throw FallbackSignal.INSTANCE;
                push(b.mkDataDecl(finalName, finalVars, ctors));
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readResolvedStrictTypeArray() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                push(lookupTypeStrict(readInt()));
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readDataConstructors() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                String name = null;
                String altName = null;
                Object[] fields = null;
                Object[] altFields = null;
                skipWs();
                if (c[pos] != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        switch (kh) {
                            case (4 << 8) | 'n' -> { if (keyEq("name")) name = readInternedString(); else skipValue(); }
                            case (15 << 8) | 'c' -> { if (keyEq("constructorName")) altName = readInternedString(); else skipValue(); }
                            case (6 << 8) | 'f' -> { if (keyEq("fields")) fields = readResolvedStrictTypeArray(); else skipValue(); }
                            case (10 << 8) | 'f' -> { if (keyEq("fieldTypes")) altFields = readResolvedStrictTypeArray(); else skipValue(); }
                            default -> skipValue();
                        }
                        skipWs();
                        char sep2 = peek();
                        if (sep2 == ',') pos++;
                        else if (sep2 == '}') { pos++; break; }
                        else throw FallbackSignal.INSTANCE;
                    }
                } else pos++;
                String finalName = name != null ? name : altName;
                Object[] finalFields = fields != null ? fields : altFields;
                if (finalName == null || finalFields == null) throw FallbackSignal.INSTANCE;
                push(b.mkDataCtor(finalName, finalFields));
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readClassDecls() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                String name = null;
                Object[] vars = null;
                Object[] supers = null;
                Object[] methods = null;
                skipWs();
                if (c[pos] != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        switch (kh) {
                            case (4 << 8) | 'n' -> { if (keyEq("name")) name = readInternedString(); else skipValue(); }
                            case (4 << 8) | 'v' -> { if (keyEq("vars")) { if (!tryConsumeNull()) vars = readStringArray(); } else skipValue(); }
                            case (12 << 8) | 's' -> { if (keyEq("superclasses")) supers = readConstraints(); else skipValue(); }
                            case (7 << 8) | 'm' -> { if (keyEq("methods")) methods = readMethods(); else skipValue(); }
                            default -> skipValue();
                        }
                        skipWs();
                        char sep2 = peek();
                        if (sep2 == ',') pos++;
                        else if (sep2 == '}') { pos++; break; }
                        else throw FallbackSignal.INSTANCE;
                    }
                } else pos++;
                if (name == null || supers == null || methods == null) throw FallbackSignal.INSTANCE;
                push(b.mkClassDecl(name, vars != null ? vars : EMPTY_ARRAY, supers, methods));
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readConstraints() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                Object[] fqn = null;
                Object[] args = null;
                skipWs();
                if (c[pos] != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        if (kh == ((3 << 8) | 'f') && keyEq("fqn")) fqn = readCachedFqn(false).parts;
                        else if (kh == ((4 << 8) | 'a') && keyEq("args")) args = readResolvedStrictTypeArray();
                        else skipValue();
                        skipWs();
                        char sep2 = peek();
                        if (sep2 == ',') pos++;
                        else if (sep2 == '}') { pos++; break; }
                        else throw FallbackSignal.INSTANCE;
                    }
                } else pos++;
                if (fqn == null || args == null) throw FallbackSignal.INSTANCE;
                push(b.mkTuple(fqn, args));
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readMethods() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                String name = null;
                int tid = -1;
                boolean sawTid = false;
                skipWs();
                if (c[pos] != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        if (kh == ((4 << 8) | 'n') && keyEq("name")) name = readInternedString();
                        else if (kh == ((4 << 8) | 't') && keyEq("type")) { tid = readInt(); sawTid = true; }
                        else skipValue();
                        skipWs();
                        char sep2 = peek();
                        if (sep2 == ',') pos++;
                        else if (sep2 == '}') { pos++; break; }
                        else throw FallbackSignal.INSTANCE;
                    }
                } else pos++;
                if (name == null || !sawTid) throw FallbackSignal.INSTANCE;
                push(b.mkTuple(name, lookupTypeStrict(tid)));
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readComments() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                String line = null;
                String block = null;
                skipWs();
                if (c[pos] != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        if (kh == ((11 << 8) | 'L') && keyEq("LineComment")) line = readString();
                        else if (kh == ((12 << 8) | 'B') && keyEq("BlockComment")) block = readString();
                        else skipValue();
                        skipWs();
                        char sep2 = peek();
                        if (sep2 == ',') pos++;
                        else if (sep2 == '}') { pos++; break; }
                        else throw FallbackSignal.INSTANCE;
                    }
                } else pos++;
                if (line != null) push(b.lineComment.apply(line));
                else if (block != null) push(b.blockComment.apply(block));
                else throw FallbackSignal.INSTANCE;
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readBinds() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                push(readBind());
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object readBind() {
            expectChar('{');
            int bindKind = 0; // 1=NonRec, 2=Rec
            Object ann = null;
            Object ident = null;
            Object expr = null;
            Object[] binds = null;
            skipWs();
            if (c[pos] != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    switch (kh) {
                        case (8 << 8) | 'b' -> {
                            if (keyEq("bindType")) {
                                int vh = scanPlainKey();
                                if (vh == ((6 << 8) | 'N') && keyEq("NonRec")) bindKind = 1;
                                else if (vh == ((3 << 8) | 'R') && keyEq("Rec")) bindKind = 2;
                                else throw FallbackSignal.INSTANCE;
                            } else skipValue();
                        }
                        case (10 << 8) | 'a' -> { if (keyEq("annotation")) ann = readAnnWithUsage(); else skipValue(); }
                        case (10 << 8) | 'i' -> { if (keyEq("identifier")) ident = readInternedIdent(); else skipValue(); }
                        case (10 << 8) | 'e' -> { if (keyEq("expression")) expr = readExpr(); else skipValue(); }
                        case (5 << 8) | 'b' -> { if (keyEq("binds")) binds = readBindings(); else skipValue(); }
                        default -> skipValue();
                    }
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            if (bindKind == 1) {
                if (ann == null || ident == null || expr == null) throw FallbackSignal.INSTANCE;
                return b.nonRec.apply(b.mkBinding(ann, ident, expr));
            }
            if (bindKind == 2) {
                if (binds == null) throw FallbackSignal.INSTANCE;
                return b.rec.apply(binds);
            }
            throw FallbackSignal.INSTANCE;
        }

        private Object[] readBindings() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                Object ann = null;
                Object ident = null;
                Object expr = null;
                skipWs();
                if (c[pos] != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        if (kh == ((10 << 8) | 'a') && keyEq("annotation")) ann = readAnnWithUsage();
                        else if (kh == ((10 << 8) | 'i') && keyEq("identifier")) ident = readInternedIdent();
                        else if (kh == ((10 << 8) | 'e') && keyEq("expression")) expr = readExpr();
                        else skipValue();
                        skipWs();
                        char sep2 = peek();
                        if (sep2 == ',') pos++;
                        else if (sep2 == '}') { pos++; break; }
                        else throw FallbackSignal.INSTANCE;
                    }
                } else pos++;
                if (ann == null || ident == null || expr == null) throw FallbackSignal.INSTANCE;
                push(b.mkBinding(ann, ident, expr));
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object readQualified(boolean isProperName) {
            char[] buf = c;
            int p = pos;
            if (buf[p] <= ' ') {
                skipWsSlow();
                p = pos;
            }
            // Canonical alphabetical fast path: {"identifier":"...","moduleName":null|[...]}
            if (buf[p] == '{' && matchLit(p + 1, "\"identifier\":")) {
                int saved = p;
                pos = p + 14;
                Object id = isProperName ? b.properName.apply(readInternedString()) : readInternedIdent();
                int q = pos;
                if (matchLit(q, ",\"moduleName\":")) {
                    pos = q + 14;
                    Object mod;
                    if (buf[pos] == 'n' && buf[pos + 1] == 'u' && buf[pos + 2] == 'l' && buf[pos + 3] == 'l') {
                        pos += 4;
                        mod = b.nothing;
                    } else {
                        mod = b.just.apply(readModuleName());
                    }
                    if (buf[pos] == '}') {
                        pos++;
                        return b.mkQualified(mod, id);
                    }
                }
                pos = saved;
            }
            expectChar('{');
            Object mod = b.nothing;
            Object id = null;
            skipWs();
            if (buf[pos] != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    if (kh == ((10 << 8) | 'm') && keyEq("moduleName")) {
                        if (!tryConsumeNull()) mod = b.just.apply(readModuleName());
                    } else if (kh == ((10 << 8) | 'i') && keyEq("identifier")) {
                        id = isProperName ? b.properName.apply(readInternedString()) : readInternedIdent();
                    } else skipValue();
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            if (id == null) throw FallbackSignal.INSTANCE;
            return b.mkQualified(mod, id);
        }

        private Object readExprVarDirect(Object ann) {
            char[] buf = c;
            int p = pos;
            if (buf[p] <= ' ') {
                skipWsSlow();
                p = pos;
            }
            // Canonical alphabetical fast path: {"identifier":"...","moduleName":null|[...]}
            if (buf[p] == '{' && matchLit(p + 1, "\"identifier\":")) {
                int saved = p;
                pos = p + 14;
                String id = readInternedString();
                int q = pos;
                if (matchLit(q, ",\"moduleName\":")) {
                    pos = q + 14;
                    if (buf[pos] == 'n' && buf[pos + 1] == 'u' && buf[pos + 2] == 'l' && buf[pos + 3] == 'l' && buf[pos + 4] == '}') {
                        pos += 5;
                        return b.mkExprVarLocal(ann, id);
                    }
                    String mod = readModuleNameStr();
                    if (buf[pos] == '}') {
                        pos++;
                        return b.mkExprVarQual(ann, mod, id);
                    }
                }
                pos = saved;
            }
            expectChar('{');
            String mod = null;
            String id = null;
            skipWs();
            if (buf[pos] != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    if (kh == ((10 << 8) | 'm') && keyEq("moduleName")) {
                        if (!tryConsumeNull()) mod = readModuleNameStr();
                    } else if (kh == ((10 << 8) | 'i') && keyEq("identifier")) {
                        id = readInternedString();
                    } else skipValue();
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            if (id == null) throw FallbackSignal.INSTANCE;
            return mod == null ? b.mkExprVarLocal(ann, id) : b.mkExprVarQual(ann, mod, id);
        }

        private Object[] readExprArray() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                push(readExpr());
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object readExpr() {
            char[] buf = c;
            int p = pos;
            if (buf[p] <= ' ') {
                skipWsSlow();
                p = pos;
            }
            // Fast paths for the 3 dominant canonical CoreFn Expr shapes (>80% of AST nodes!):
            // 1. App: {"abstraction":E1,"annotation":A,"argument":E2,"type":"App"}
            if (buf[p] == '{' && buf[p + 1] == '"') {
                char c2 = buf[p + 2];
                if (c2 == 'a') {
                    char c3 = buf[p + 3];
                    if (c3 == 'b' && matchLit(p + 2, "abstraction\":")) {
                        int saved = p;
                        pos = p + 15;
                        Object e1 = readExpr();
                        if (matchLit(pos, ",\"annotation\":")) {
                            pos += 14;
                            Object ann = readAnnWithUsage();
                            if (matchLit(pos, ",\"argument\":")) {
                                pos += 12;
                                Object e2 = readExpr();
                                if (matchLit(pos, ",\"type\":\"App\"}")) {
                                    pos += 14;
                                    return b.mkExprApp(ann, e1, e2);
                                }
                            }
                        }
                        pos = saved;
                    } else if (c3 == 'n' && matchLit(p + 2, "annotation\":")) {
                        int saved = p;
                        pos = p + 14;
                        Object ann = readAnnWithUsage();
                        int q = pos;
                        // 2. Var: ,"type":"Var","value":{...}}
                        if (matchLit(q, ",\"type\":\"Var\",\"value\":")) {
                            pos = q + 22;
                            Object v = readExprVarDirect(ann);
                            if (buf[pos] == '}') {
                                pos++;
                                return v;
                            }
                        } else if (matchLit(q, ",\"argument\":\"")) {
                            // 3. Abs: ,"argument":"x","body":E,"type":"Abs"}
                            pos = q + 12;
                            Object id = readInternedIdent();
                            if (matchLit(pos, ",\"body\":")) {
                                pos += 8;
                                Object body = readExpr();
                                if (matchLit(pos, ",\"type\":\"Abs\"}")) {
                                    pos += 14;
                                    return b.mkExprAbs(ann, id, body);
                                }
                            }
                        } else if (matchLit(q, ",\"type\":\"Literal\",\"value\":")) {
                            // 4. Literal: ,"type":"Literal","value":{...}}
                            pos = q + 26;
                            Object lit = readLiteral(true);
                            if (buf[pos] == '}') {
                                pos++;
                                return b.mkExprLit(ann, lit);
                            }
                        } else if (matchLit(q, ",\"expression\":")) {
                            // 5. TypeApp: ,"expression":E,"type":"TypeApp","typeArgument":N}
                            pos = q + 14;
                            Object e1 = readExpr();
                            if (matchLit(pos, ",\"type\":\"TypeApp\",\"typeArgument\":")) {
                                pos += 33;
                                int tid = readInt();
                                if (buf[pos] == '}') {
                                    pos++;
                                    return b.mkExprTypeApp(ann, e1, lookupTypeStrict(tid));
                                }
                            }
                        }
                        pos = saved;
                    }
                }
            }

            return readExprSlow();
        }

        private Object readExprSlow() {
            char[] buf = c;
            expectChar('{');
            Object ann = null;
            int kind = 0; // 1=Var 2=Literal 3=Constructor 4=Accessor 5=ObjectUpdate 6=Abs 7=App 8=TypeApp 9=Case 10=Let
            int valuePos = -1;
            Object expr1 = null;
            Object expr2 = null;
            Object varNode = null;
            String str1 = null;
            String str2 = null;
            String str3 = null;
            Object[] arr1 = null;
            Object[] arr2 = null;
            int int1 = -1;
            boolean sawInt1 = false;

            skipWs();
            if (buf[pos] != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    switch (kh) {
                        case (10 << 8) | 'a' -> { if (keyEq("annotation")) ann = readAnnWithUsage(); else skipValue(); }
                        case (4 << 8) | 't' -> {
                            if (keyEq("type")) {
                                int th = scanPlainKey();
                                kind = switch (th) {
                                    case (3 << 8) | 'V' -> keyEq("Var") ? 1 : -1;
                                    case (7 << 8) | 'L' -> keyEq("Literal") ? 2 : -1;
                                    case (11 << 8) | 'C' -> keyEq("Constructor") ? 3 : -1;
                                    case (8 << 8) | 'A' -> keyEq("Accessor") ? 4 : -1;
                                    case (12 << 8) | 'O' -> keyEq("ObjectUpdate") ? 5 : -1;
                                    case (3 << 8) | 'A' -> keyEq("Abs") ? 6 : (keyEq("App") ? 7 : -1);
                                    case (7 << 8) | 'T' -> keyEq("TypeApp") ? 8 : -1;
                                    case (4 << 8) | 'C' -> keyEq("Case") ? 9 : -1;
                                    case (3 << 8) | 'L' -> keyEq("Let") ? 10 : -1;
                                    default -> -1;
                                };
                                if (kind < 0) throw FallbackSignal.INSTANCE;
                            } else skipValue();
                        }
                        case (5 << 8) | 'v' -> {
                            if (keyEq("value")) {
                                skipWs();
                                if (kind == 1 && ann != null) varNode = readExprVarDirect(ann);
                                else if (kind == 1) expr1 = readQualified(false);
                                else if (kind == 2) expr1 = readLiteral(true);
                                else { valuePos = pos; skipValue(); }
                            } else skipValue();
                        }
                        case (8 << 8) | 'a' -> {
                            if (keyEq("argument")) {
                                skipWs();
                                if (buf[pos] == '"') str1 = readInternedString();
                                else expr2 = readExpr();
                            } else skipValue();
                        }
                        case (11 << 8) | 'a' -> { if (keyEq("abstraction")) expr1 = readExpr(); else skipValue(); }
                        case (4 << 8) | 'b' -> { if (keyEq("body")) expr1 = readExpr(); else skipValue(); }
                        case (10 << 8) | 'e' -> { if (keyEq("expression")) expr1 = readExpr(); else skipValue(); }
                        case (12 << 8) | 't' -> { if (keyEq("typeArgument")) { int1 = readInt(); sawInt1 = true; } else skipValue(); }
                        case (5 << 8) | 'b' -> { if (keyEq("binds")) arr1 = readBinds(); else skipValue(); }
                        case (9 << 8) | 'f' -> { if (keyEq("fieldName")) str1 = readStringLiteral(); else skipValue(); }
                        case (7 << 8) | 'u' -> { if (keyEq("updates")) arr1 = readRecordProps(true); else skipValue(); }
                        case (15 << 8) | 'c' -> {
                            if (keyEq("caseExpressions")) arr1 = readExprArray();
                            else if (keyEq("constructorName")) str3 = readInternedString();
                            else skipValue();
                        }
                        case (16 << 8) | 'c' -> { if (keyEq("caseAlternatives")) arr2 = readCaseAlternatives(); else skipValue(); }
                        case (8 << 8) | 't' -> { if (keyEq("typeName")) str1 = readInternedString(); else skipValue(); }
                        case (4 << 8) | 'n' -> { if (keyEq("name")) str2 = readInternedString(); else skipValue(); }
                        case (6 << 8) | 'f' -> { if (keyEq("fields")) arr1 = readStringLiteralArray(); else skipValue(); }
                        case (10 << 8) | 'f' -> { if (keyEq("fieldNames")) arr2 = readStringLiteralArray(); else skipValue(); }
                        default -> skipValue();
                    }
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            if (ann == null || kind <= 0) throw FallbackSignal.INSTANCE;
            if (varNode != null) return varNode;
            int savedPos = pos;
            try {
                return switch (kind) {
                    case 1 -> {
                        if (expr1 == null && valuePos >= 0) { pos = valuePos; expr1 = readQualified(false); }
                        if (expr1 == null) throw FallbackSignal.INSTANCE;
                        yield b.mkExprVar(ann, expr1);
                    }
                    case 2 -> {
                        if (expr1 == null && valuePos >= 0) { pos = valuePos; expr1 = readLiteral(true); }
                        if (expr1 == null) throw FallbackSignal.INSTANCE;
                        yield b.mkExprLit(ann, expr1);
                    }
                    case 3 -> {
                        String con = str2 != null ? str2 : str3;
                        Object[] flds = arr1 != null ? arr1 : arr2;
                        if (str1 == null || con == null || flds == null) throw FallbackSignal.INSTANCE;
                        yield b.mkExprCtor(ann, b.properName.apply(str1), b.ident.apply(con), flds);
                    }
                    case 4 -> {
                        if (expr1 == null || str1 == null) throw FallbackSignal.INSTANCE;
                        yield b.mkExprAcc(ann, expr1, str1);
                    }
                    case 5 -> {
                        if (expr1 == null || arr1 == null) throw FallbackSignal.INSTANCE;
                        yield b.mkExprUpd(ann, expr1, arr1);
                    }
                    case 6 -> {
                        if (str1 == null || expr1 == null) throw FallbackSignal.INSTANCE;
                        yield b.mkExprAbs(ann, b.ident.apply(str1), expr1);
                    }
                    case 7 -> {
                        if (expr1 == null || expr2 == null) throw FallbackSignal.INSTANCE;
                        yield b.mkExprApp(ann, expr1, expr2);
                    }
                    case 8 -> {
                        if (expr1 == null || !sawInt1) throw FallbackSignal.INSTANCE;
                        yield b.mkExprTypeApp(ann, expr1, lookupTypeStrict(int1));
                    }
                    case 9 -> {
                        if (arr1 == null || arr2 == null) throw FallbackSignal.INSTANCE;
                        yield b.mkExprCase(ann, arr1, arr2);
                    }
                    case 10 -> {
                        if (arr1 == null || expr1 == null) throw FallbackSignal.INSTANCE;
                        yield b.mkExprLet(ann, arr1, expr1);
                    }
                    default -> throw FallbackSignal.INSTANCE;
                };
            } finally {
                pos = savedPos;
            }
        }

        private Object[] readCaseAlternatives() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                Object[] binders = null;
                boolean isGuarded = false;
                boolean sawGuarded = false;
                Object expr = null;
                Object[] guards = null;
                skipWs();
                if (c[pos] != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        switch (kh) {
                            case (7 << 8) | 'b' -> { if (keyEq("binders")) binders = readBinders(); else skipValue(); }
                            case (9 << 8) | 'i' -> { if (keyEq("isGuarded")) { isGuarded = readBoolean(); sawGuarded = true; } else skipValue(); }
                            case (10 << 8) | 'e' -> { if (keyEq("expression")) expr = readExpr(); else skipValue(); }
                            case (11 << 8) | 'e' -> { if (keyEq("expressions")) guards = readGuards(); else skipValue(); }
                            default -> skipValue();
                        }
                        skipWs();
                        char sep2 = peek();
                        if (sep2 == ',') pos++;
                        else if (sep2 == '}') { pos++; break; }
                        else throw FallbackSignal.INSTANCE;
                    }
                } else pos++;
                if (binders == null || !sawGuarded) throw FallbackSignal.INSTANCE;
                Object cg;
                if (isGuarded) {
                    if (guards == null) throw FallbackSignal.INSTANCE;
                    cg = b.guarded.apply(guards);
                } else {
                    if (expr == null) throw FallbackSignal.INSTANCE;
                    cg = b.unconditional.apply(expr);
                }
                push(b.mkCaseAlt(binders, cg));
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readGuards() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                Object g = null;
                Object e = null;
                skipWs();
                if (c[pos] != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        if (kh == ((5 << 8) | 'g') && keyEq("guard")) g = readExpr();
                        else if (kh == ((10 << 8) | 'e') && keyEq("expression")) e = readExpr();
                        else skipValue();
                        skipWs();
                        char sep2 = peek();
                        if (sep2 == ',') pos++;
                        else if (sep2 == '}') { pos++; break; }
                        else throw FallbackSignal.INSTANCE;
                    }
                } else pos++;
                if (g == null || e == null) throw FallbackSignal.INSTANCE;
                push(b.mkGuard(g, e));
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object[] readBinders() {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                push(readBinder());
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private Object readBinder() {
            expectChar('{');
            Object ann = null;
            int bKind = 0; // 1=Null 2=Var 3=Literal 4=Constructor 5=Named
            Object identObj = null;
            Object lit = null;
            Object tyn = null;
            Object ctn = null;
            Object altCtn = null;
            Object[] binders = null;
            Object subBinder = null;

            skipWs();
            if (c[pos] != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    switch (kh) {
                        case (10 << 8) | 'a' -> { if (keyEq("annotation")) ann = readAnnWithUsage(); else skipValue(); }
                        case (10 << 8) | 'b' -> {
                            if (keyEq("binderType")) {
                                int bh = scanPlainKey();
                                bKind = switch (bh) {
                                    case (10 << 8) | 'N' -> keyEq("NullBinder") ? 1 : -1;
                                    case (9 << 8) | 'V' -> keyEq("VarBinder") ? 2 : -1;
                                    case (13 << 8) | 'L' -> keyEq("LiteralBinder") ? 3 : -1;
                                    case (17 << 8) | 'C' -> keyEq("ConstructorBinder") ? 4 : -1;
                                    case (11 << 8) | 'N' -> keyEq("NamedBinder") ? 5 : -1;
                                    default -> -1;
                                };
                                if (bKind < 0) throw FallbackSignal.INSTANCE;
                            } else skipValue();
                        }
                        case (10 << 8) | 'i' -> { if (keyEq("identifier")) identObj = readInternedIdent(); else skipValue(); }
                        case (7 << 8) | 'l' -> { if (keyEq("literal")) lit = readLiteral(false); else skipValue(); }
                        case (8 << 8) | 't' -> { if (keyEq("typeName")) tyn = readQualified(true); else skipValue(); }
                        case (4 << 8) | 'n' -> { if (keyEq("name")) ctn = readQualified(false); else skipValue(); }
                        case (15 << 8) | 'c' -> { if (keyEq("constructorName")) altCtn = readQualified(false); else skipValue(); }
                        case (7 << 8) | 'b' -> { if (keyEq("binders")) binders = readBinders(); else skipValue(); }
                        case (6 << 8) | 'b' -> { if (keyEq("binder")) subBinder = readBinder(); else skipValue(); }
                        default -> skipValue();
                    }
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            if (ann == null || bKind <= 0) throw FallbackSignal.INSTANCE;
            return switch (bKind) {
                case 1 -> b.binderNull.apply(ann);
                case 2 -> {
                    if (identObj == null) throw FallbackSignal.INSTANCE;
                    yield b.mkBinderVar(ann, identObj);
                }
                case 3 -> {
                    if (lit == null) throw FallbackSignal.INSTANCE;
                    yield b.mkBinderLit(ann, lit);
                }
                case 4 -> {
                    Object con = ctn != null ? ctn : altCtn;
                    if (tyn == null || con == null || binders == null) throw FallbackSignal.INSTANCE;
                    yield b.mkBinderCtor(ann, tyn, con, binders);
                }
                case 5 -> {
                    if (identObj == null || subBinder == null) throw FallbackSignal.INSTANCE;
                    yield b.mkBinderNamed(ann, identObj, subBinder);
                }
                default -> throw FallbackSignal.INSTANCE;
            };
        }

        private Object readLiteral(boolean isExpr) {
            expectChar('{');
            int lKind = 0; // 1=Int 2=Num 3=Str 4=Char 5=Bool 6=Arr 7=Obj
            int valPos = -1;
            Object decoded = null;
            skipWs();
            if (c[pos] != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    if (kh == ((11 << 8) | 'l') && keyEq("literalType")) {
                        int lh = scanPlainKey();
                        lKind = switch (lh) {
                            case (10 << 8) | 'I' -> keyEq("IntLiteral") ? 1 : -1;
                            case (13 << 8) | 'N' -> keyEq("NumberLiteral") ? 2 : -1;
                            case (13 << 8) | 'S' -> keyEq("StringLiteral") ? 3 : -1;
                            case (11 << 8) | 'C' -> keyEq("CharLiteral") ? 4 : -1;
                            case (14 << 8) | 'B' -> keyEq("BooleanLiteral") ? 5 : -1;
                            case (12 << 8) | 'A' -> keyEq("ArrayLiteral") ? 6 : -1;
                            case (13 << 8) | 'O' -> keyEq("ObjectLiteral") ? 7 : -1;
                            default -> -1;
                        };
                        if (lKind < 0) throw FallbackSignal.INSTANCE;
                    } else if (kh == ((5 << 8) | 'v') && keyEq("value")) {
                        skipWs();
                        if (lKind > 0) decoded = decodeLiteralValue(lKind, isExpr);
                        else { valPos = pos; skipValue(); }
                    } else skipValue();
                    skipWs();
                    char sep = peek();
                    if (sep == ',') pos++;
                    else if (sep == '}') { pos++; break; }
                    else throw FallbackSignal.INSTANCE;
                }
            } else pos++;
            if (lKind <= 0) throw FallbackSignal.INSTANCE;
            if (decoded != null) return decoded;
            if (valPos < 0) throw FallbackSignal.INSTANCE;
            int saved = pos;
            try {
                pos = valPos;
                return decodeLiteralValue(lKind, isExpr);
            } finally {
                pos = saved;
            }
        }

        private Object decodeLiteralValue(int lKind, boolean isExpr) {
            return switch (lKind) {
                case 1 -> b.litInt.apply(readInt());
                case 2 -> b.litNumber.apply(readNumber());
                case 3 -> b.litString.apply(readStringLiteral());
                case 4 -> {
                    String cs = readString();
                    if (cs.length() != 1) throw FallbackSignal.INSTANCE;
                    yield b.litChar.apply(cs);
                }
                case 5 -> b.litBoolean.apply(readBoolean());
                case 6 -> b.litArray.apply(isExpr ? readExprArray() : readBinders());
                case 7 -> b.litRecord.apply(readRecordProps(isExpr));
                default -> throw FallbackSignal.INSTANCE;
            };
        }

        private Object[] readRecordProps(boolean isExpr) {
            expectChar('[');
            skipWs();
            if (c[pos] == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('[');
                String k = readStringLiteral();
                expectChar(',');
                Object v = isExpr ? readExpr() : readBinder();
                expectChar(']');
                push(b.mkProp(k, v));
                skipWs();
                char sep = peek();
                if (sep == ',') pos++;
                else if (sep == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }
    }
}
