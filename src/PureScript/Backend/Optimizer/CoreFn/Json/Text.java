package ffi.PureScript.Backend.Optimizer.CoreFn.Json;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.function.Function;

@SuppressWarnings("unchecked")
public final class TextFfi {
    private static final Object[] EMPTY_ARRAY = new Object[0];
    private static final int[] EMPTY_INTS = new int[0];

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
            Object mod = new StreamDecoder(text, b).parseModule();
            if (Boolean.TRUE.equals(b.isValid.apply(mod))) {
                return b.right.apply(mod);
            }
            return fallback.apply(text);
        } catch (FallbackSignal signal) {
            return fallback.apply(text);
        }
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
        final Function<Object, Object> tuple;
        final Function<Object, Object> prop;
        final Function<Object, Object> ident;
        final Function<Object, Object> moduleName;
        final Function<Object, Object> properName;
        final Function<Object, Object> qualified;
        final Function<Object, Object> sourcePos;
        final Function<Object, Object> sourceSpan;
        final Object emptySpan;
        final Function<Object, Object> ann;
        final Function<Object, Object> annTypeOnly;
        final Function<Object, Object> sourceBindingId;
        final Function<Object, Object> bindingUsage;
        final Function<Object, Object> variableUse;
        final Function<Object, Object> sourceUsage;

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
        final Function<Object, Object> tTypeApp;
        final Function<Object, Object> tFunc;
        final Function<Object, Object> tRow;
        final Function<Object, Object> tRecord;
        final Function<Object, Object> tForAll;
        final Function<Object, Object> tTypeLam;
        final Function<Object, Object> tConstrainedType;

        final Object productType;
        final Object sumType;
        final Function<Object, Object> isConstructor;
        final Object isNewtype;
        final Object isTypeClassConstructor;
        final Object isForeign;
        final Object isWhere;
        final Object isSyntheticApp;

        final Function<Object, Object> lineComment;
        final Function<Object, Object> blockComment;
        final Function<Object, Object> dataConstructor;
        final Function<Object, Object> dataDecl;
        final Function<Object, Object> classDecl;
        final Function<Object, Object> imp;
        final Function<Object, Object> reExport;
        final Function<Object, Object> nonRec;
        final Function<Object, Object> rec;
        final Function<Object, Object> binding;

        final Function<Object, Object> exprVar;
        final Function<Object, Object> exprVarLocal;
        final Function<Object, Object> exprVarQual;
        final Function<Object, Object> exprLit;
        final Function<Object, Object> exprConstructor;
        final Function<Object, Object> exprAccessor;
        final Function<Object, Object> exprUpdate;
        final Function<Object, Object> exprAbs;
        final Function<Object, Object> exprApp;
        final Function<Object, Object> exprCase;
        final Function<Object, Object> exprLet;
        final Function<Object, Object> exprTypeApp;

        final Function<Object, Object> caseAlternative;
        final Function<Object, Object> unconditional;
        final Function<Object, Object> guarded;
        final Function<Object, Object> guard;

        final Function<Object, Object> litInt;
        final Function<Object, Object> litNumber;
        final Function<Object, Object> litString;
        final Function<Object, Object> litChar;
        final Function<Object, Object> litBoolean;
        final Function<Object, Object> litArray;
        final Function<Object, Object> litRecord;

        final Function<Object, Object> binderNull;
        final Function<Object, Object> binderVar;
        final Function<Object, Object> binderNamed;
        final Function<Object, Object> binderLit;
        final Function<Object, Object> binderConstructor;

        final Function<Object, Object> mkForeignMap;
        final Function<Object, Object> mkModule;
        final Function<Object, Object> isValid;

        final Object emptyAnn;
        final Object justTrue;

        Builders(Map<String, Object> m) {
            this.nothing = m.get("nothing");
            this.just = fn(m, "just");
            this.right = fn(m, "right");
            this.tuple = fn(m, "tuple");
            this.prop = fn(m, "prop");
            this.ident = fn(m, "ident");
            this.moduleName = fn(m, "moduleName");
            this.properName = fn(m, "properName");
            this.qualified = fn(m, "qualified");
            this.sourcePos = fn(m, "sourcePos");
            this.sourceSpan = fn(m, "sourceSpan");
            this.emptySpan = m.get("emptySpan");
            this.ann = fn(m, "ann");
            this.annTypeOnly = fn(m, "annTypeOnly");
            this.sourceBindingId = fn(m, "sourceBindingId");
            this.bindingUsage = fn(m, "bindingUsage");
            this.variableUse = fn(m, "variableUse");
            this.sourceUsage = fn(m, "sourceUsage");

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
            this.tTypeApp = fn(m, "tTypeApp");
            this.tFunc = fn(m, "tFunc");
            this.tRow = fn(m, "tRow");
            this.tRecord = fn(m, "tRecord");
            this.tForAll = fn(m, "tForAll");
            this.tTypeLam = fn(m, "tTypeLam");
            this.tConstrainedType = fn(m, "tConstrainedType");

            this.productType = m.get("productType");
            this.sumType = m.get("sumType");
            this.isConstructor = fn(m, "isConstructor");
            this.isNewtype = m.get("isNewtype");
            this.isTypeClassConstructor = m.get("isTypeClassConstructor");
            this.isForeign = m.get("isForeign");
            this.isWhere = m.get("isWhere");
            this.isSyntheticApp = m.get("isSyntheticApp");

            this.lineComment = fn(m, "lineComment");
            this.blockComment = fn(m, "blockComment");
            this.dataConstructor = fn(m, "dataConstructor");
            this.dataDecl = fn(m, "dataDecl");
            this.classDecl = fn(m, "classDecl");
            this.imp = fn(m, "imp");
            this.reExport = fn(m, "reExport");
            this.nonRec = fn(m, "nonRec");
            this.rec = fn(m, "rec");
            this.binding = fn(m, "binding");

            this.exprVar = fn(m, "exprVar");
            this.exprVarLocal = fn(m, "exprVarLocal");
            this.exprVarQual = fn(m, "exprVarQual");
            this.exprLit = fn(m, "exprLit");
            this.exprConstructor = fn(m, "exprConstructor");
            this.exprAccessor = fn(m, "exprAccessor");
            this.exprUpdate = fn(m, "exprUpdate");
            this.exprAbs = fn(m, "exprAbs");
            this.exprApp = fn(m, "exprApp");
            this.exprCase = fn(m, "exprCase");
            this.exprLet = fn(m, "exprLet");
            this.exprTypeApp = fn(m, "exprTypeApp");

            this.caseAlternative = fn(m, "caseAlternative");
            this.unconditional = fn(m, "unconditional");
            this.guarded = fn(m, "guarded");
            this.guard = fn(m, "guard");

            this.litInt = fn(m, "litInt");
            this.litNumber = fn(m, "litNumber");
            this.litString = fn(m, "litString");
            this.litChar = fn(m, "litChar");
            this.litBoolean = fn(m, "litBoolean");
            this.litArray = fn(m, "litArray");
            this.litRecord = fn(m, "litRecord");

            this.binderNull = fn(m, "binderNull");
            this.binderVar = fn(m, "binderVar");
            this.binderNamed = fn(m, "binderNamed");
            this.binderLit = fn(m, "binderLit");
            this.binderConstructor = fn(m, "binderConstructor");

            this.mkForeignMap = fn(m, "mkForeignMap");
            this.mkModule = fn(m, "mkModule");
            this.isValid = fn(m, "isValid");

            this.emptyAnn = this.annTypeOnly.apply(this.nothing);
            this.justTrue = this.just.apply(Boolean.TRUE);
        }

        private static Function<Object, Object> fn(Map<String, Object> m, String key) {
            Object v = m.get(key);
            if (!(v instanceof Function<?, ?>)) {
                throw FallbackSignal.INSTANCE;
            }
            return (Function<Object, Object>) v;
        }

        // Dedicated monomorphic dispatch methods so HotSpot C2 inlines each
        // PureScript constructor and scalarizes intermediate curried lambdas.
        Object mkTuple(Object a, Object c) { return ((Function<Object, Object>) tuple.apply(a)).apply(c); }
        Object mkProp(Object k, Object v) { return ((Function<Object, Object>) prop.apply(k)).apply(v); }
        Object mkQualified(Object m, Object i) { return ((Function<Object, Object>) qualified.apply(m)).apply(i); }
        Object mkSourcePos(Object l, Object c) { return ((Function<Object, Object>) sourcePos.apply(l)).apply(c); }
        Object mkSourceSpan(Object p, Object st, Object en) { return ((Function<Object, Object>) ((Function<Object, Object>) sourceSpan.apply(p)).apply(st)).apply(en); }
        Object mkAnn(Object sp, Object mt, Object ty, Object us) { return ((Function<Object, Object>) ((Function<Object, Object>) ((Function<Object, Object>) ann.apply(sp)).apply(mt)).apply(ty)).apply(us); }
        Object mkSourceBindingId(Object mn, Object id) { return ((Function<Object, Object>) sourceBindingId.apply(mn)).apply(id); }
        Object mkBindingUsage(Object sb, Object mx, Object es) { return ((Function<Object, Object>) ((Function<Object, Object>) bindingUsage.apply(sb)).apply(mx)).apply(es); }
        Object mkVariableUse(Object sb, Object lu) { return ((Function<Object, Object>) variableUse.apply(sb)).apply(lu); }
        Object mkSourceUsage(Object bu, Object vu) { return ((Function<Object, Object>) sourceUsage.apply(bu)).apply(vu); }

        Object mkTAdt(Object nm, Object fq, Object ar) { return ((Function<Object, Object>) ((Function<Object, Object>) tAdt.apply(nm)).apply(fq)).apply(ar); }
        Object mkTTypeApp(Object c, Object ar) { return ((Function<Object, Object>) tTypeApp.apply(c)).apply(ar); }
        Object mkTFunc(Object ar, Object rt) { return ((Function<Object, Object>) tFunc.apply(ar)).apply(rt); }
        Object mkTRow(Object fs, Object tl) { return ((Function<Object, Object>) tRow.apply(fs)).apply(tl); }
        Object mkTForAll(Object vs, Object bd) { return ((Function<Object, Object>) tForAll.apply(vs)).apply(bd); }
        Object mkTTypeLam(Object vs, Object bd) { return ((Function<Object, Object>) tTypeLam.apply(vs)).apply(bd); }
        Object mkTConstrained(Object cs, Object bd) { return ((Function<Object, Object>) tConstrainedType.apply(cs)).apply(bd); }

        Object mkIsCtor(Object ct, Object ids) { return ((Function<Object, Object>) isConstructor.apply(ct)).apply(ids); }
        Object mkDataCtor(Object nm, Object fs) { return ((Function<Object, Object>) dataConstructor.apply(nm)).apply(fs); }
        Object mkDataDecl(Object nm, Object vs, Object cs) { return ((Function<Object, Object>) ((Function<Object, Object>) dataDecl.apply(nm)).apply(vs)).apply(cs); }
        Object mkClassDecl(Object nm, Object vs, Object su, Object ms) { return ((Function<Object, Object>) ((Function<Object, Object>) ((Function<Object, Object>) classDecl.apply(nm)).apply(vs)).apply(su)).apply(ms); }
        Object mkImp(Object a, Object m) { return ((Function<Object, Object>) imp.apply(a)).apply(m); }
        Object mkReExport(Object m, Object i) { return ((Function<Object, Object>) reExport.apply(m)).apply(i); }
        Object mkBinding(Object a, Object i, Object e) { return ((Function<Object, Object>) ((Function<Object, Object>) binding.apply(a)).apply(i)).apply(e); }

        Object mkExprVar(Object a, Object q) { return ((Function<Object, Object>) exprVar.apply(a)).apply(q); }
        Object mkExprVarLocal(Object a, Object i) { return ((Function<Object, Object>) exprVarLocal.apply(a)).apply(i); }
        Object mkExprVarQual(Object a, Object m, Object i) { return ((Function<Object, Object>) ((Function<Object, Object>) exprVarQual.apply(a)).apply(m)).apply(i); }
        Object mkExprLit(Object a, Object l) { return ((Function<Object, Object>) exprLit.apply(a)).apply(l); }
        Object mkExprCtor(Object a, Object tn, Object c, Object fs) { return ((Function<Object, Object>) ((Function<Object, Object>) ((Function<Object, Object>) exprConstructor.apply(a)).apply(tn)).apply(c)).apply(fs); }
        Object mkExprAcc(Object a, Object e, Object f) { return ((Function<Object, Object>) ((Function<Object, Object>) exprAccessor.apply(a)).apply(e)).apply(f); }
        Object mkExprUpd(Object a, Object e, Object us) { return ((Function<Object, Object>) ((Function<Object, Object>) exprUpdate.apply(a)).apply(e)).apply(us); }
        Object mkExprAbs(Object a, Object i, Object e) { return ((Function<Object, Object>) ((Function<Object, Object>) exprAbs.apply(a)).apply(i)).apply(e); }
        Object mkExprApp(Object a, Object e1, Object e2) { return ((Function<Object, Object>) ((Function<Object, Object>) exprApp.apply(a)).apply(e1)).apply(e2); }
        Object mkExprCase(Object a, Object cs, Object alts) { return ((Function<Object, Object>) ((Function<Object, Object>) exprCase.apply(a)).apply(cs)).apply(alts); }
        Object mkExprLet(Object a, Object bs, Object e) { return ((Function<Object, Object>) ((Function<Object, Object>) exprLet.apply(a)).apply(bs)).apply(e); }
        Object mkExprTypeApp(Object a, Object e, Object t) { return ((Function<Object, Object>) ((Function<Object, Object>) exprTypeApp.apply(a)).apply(e)).apply(t); }

        Object mkCaseAlt(Object bs, Object cg) { return ((Function<Object, Object>) caseAlternative.apply(bs)).apply(cg); }
        Object mkGuard(Object g, Object e) { return ((Function<Object, Object>) guard.apply(g)).apply(e); }
        Object mkBinderVar(Object a, Object i) { return ((Function<Object, Object>) binderVar.apply(a)).apply(i); }
        Object mkBinderLit(Object a, Object l) { return ((Function<Object, Object>) binderLit.apply(a)).apply(l); }
        Object mkBinderNamed(Object a, Object i, Object bd) { return ((Function<Object, Object>) ((Function<Object, Object>) binderNamed.apply(a)).apply(i)).apply(bd); }
        Object mkBinderCtor(Object a, Object tn, Object cn, Object bs) { return ((Function<Object, Object>) ((Function<Object, Object>) ((Function<Object, Object>) binderConstructor.apply(a)).apply(tn)).apply(cn)).apply(bs); }
    }

    private static final class TypeEntry {
        static final int STATIC = 0;
        static final int ADT = 1;
        static final int TYPE_APP = 2;
        static final int FUNC = 3;
        static final int ARRAY = 4;
        static final int RECORD = 5;
        static final int ROW = 6;
        static final int FORALL = 7;
        static final int TYPELAM = 8;
        static final int CONSTRAINED = 9;

        final int kind;
        Object staticVal;
        String str;
        Object[] strArr;
        int[] intArr;
        int id0;
        boolean hasTail;
        ArrayList<String> rowLabels;
        int[] rowIds;
        ArrayList<Object[]> cFqns;
        ArrayList<int[]> cArgs;

        TypeEntry(int kind) {
            this.kind = kind;
        }
    }

    private static final class StreamDecoder {
        private static final int INTERN_SIZE = 512;
        private static final int INTERN_MASK = INTERN_SIZE - 1;

        private final String s;
        private final int len;
        private final Builders b;
        private int pos;
        private int kStart;
        private int kLen;
        private Object[] typeTable = EMPTY_ARRAY;
        private Object[] justTypeTable = EMPTY_ARRAY;
        private Object[] annTypeOnlyCache = EMPTY_ARRAY;
        private Object currentModuleName;
        private Object[] stack = new Object[128];
        private int sp;
        private final String[] internStr = new String[INTERN_SIZE];
        private final int[] internHash = new int[INTERN_SIZE];

        StreamDecoder(String s, Builders b) {
            this.s = s;
            this.len = s.length();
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

        private void skipWs() {
            String str = s;
            int p = pos;
            int n = len;
            while (p < n) {
                char ch = str.charAt(p);
                if (ch > ' ') break;
                if (ch == ' ' || ch == '\n' || ch == '\r' || ch == '\t') {
                    p++;
                } else {
                    break;
                }
            }
            pos = p;
        }

        private char peek() {
            if (pos >= len) {
                throw FallbackSignal.INSTANCE;
            }
            return s.charAt(pos);
        }

        private void expectChar(char expected) {
            skipWs();
            if (pos >= len || s.charAt(pos) != expected) {
                throw FallbackSignal.INSTANCE;
            }
            pos++;
        }

        private boolean tryConsumeNull() {
            skipWs();
            if (pos + 4 <= len && s.charAt(pos) == 'n'
                && s.charAt(pos + 1) == 'u'
                && s.charAt(pos + 2) == 'l'
                && s.charAt(pos + 3) == 'l') {
                pos += 4;
                return true;
            }
            return false;
        }

        private boolean readBoolean() {
            skipWs();
            if (pos >= len) {
                throw FallbackSignal.INSTANCE;
            }
            char c = s.charAt(pos);
            if (c == 't' && s.startsWith("true", pos)) {
                pos += 4;
                return true;
            }
            if (c == 'f' && s.startsWith("false", pos)) {
                pos += 5;
                return false;
            }
            throw FallbackSignal.INSTANCE;
        }

        // Zero-allocation scan for a plain JSON key or enum tag string.
        // Sets kStart/kLen and returns (kLen << 8) | firstChar for O(1) switch.
        // Falls back if the key contains escapes (handled by FallbackSignal -> parseModulePS).
        private int scanPlainKey() {
            skipWs();
            String str = s;
            int p = pos;
            int n = len;
            if (p >= n || str.charAt(p) != '"') {
                throw FallbackSignal.INSTANCE;
            }
            int start = p + 1;
            int end = str.indexOf('"', start);
            if (end < 0) {
                throw FallbackSignal.INSTANCE;
            }
            int slen = end - start;
            kStart = start;
            kLen = slen;
            pos = end + 1;
            return slen == 0 ? 0 : (slen << 8) | (str.charAt(start) & 0xff);
        }

        private boolean keyEq(String lit) {
            int n = kLen;
            if (n != lit.length()) return false;
            String str = s;
            int off = kStart;
            for (int i = 0; i < n; i++) {
                if (str.charAt(off + i) != lit.charAt(i)) return false;
            }
            return true;
        }

        private String readInternedString() {
            skipWs();
            if (pos >= len || s.charAt(pos) != '"') {
                throw FallbackSignal.INSTANCE;
            }
            String str = s;
            int p = pos + 1;
            int start = p;
            int n = len;
            int h = 0;
            while (p < n) {
                char ch = str.charAt(p);
                if (ch == '"') {
                    int slen = p - start;
                    pos = p + 1;
                    if (slen == 0) return "";
                    if (slen <= 24) {
                        int slot = (h ^ (h >>> 9)) & INTERN_MASK;
                        if (internHash[slot] == h) {
                            String cached = internStr[slot];
                            if (cached != null && cached.length() == slen && str.regionMatches(start, cached, 0, slen)) {
                                return cached;
                            }
                        }
                        String created = str.substring(start, p);
                        internStr[slot] = created;
                        internHash[slot] = h;
                        return created;
                    }
                    return str.substring(start, p);
                }
                if (ch == '\\') {
                    pos = p;
                    return readEscapedString(start);
                }
                if (ch < 0x20) {
                    throw FallbackSignal.INSTANCE;
                }
                h = 31 * h + ch;
                p++;
            }
            throw FallbackSignal.INSTANCE;
        }

        private String readString() {
            skipWs();
            if (pos >= len || s.charAt(pos) != '"') {
                throw FallbackSignal.INSTANCE;
            }
            String str = s;
            int p = pos + 1;
            int start = p;
            int n = len;
            while (p < n) {
                char ch = str.charAt(p);
                if (ch == '"') {
                    pos = p + 1;
                    return p == start ? "" : str.substring(start, p);
                }
                if (ch == '\\') {
                    pos = p;
                    return readEscapedString(start);
                }
                if (ch < 0x20) {
                    throw FallbackSignal.INSTANCE;
                }
                p++;
            }
            throw FallbackSignal.INSTANCE;
        }

        private String readEscapedString(int start) {
            String str = s;
            int n = len;
            int p = pos;
            StringBuilder out = new StringBuilder(p - start + 16);
            out.append(str, start, p);
            while (p < n) {
                char ch = str.charAt(p++);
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
                char esc = str.charAt(p++);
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
                            int d = Character.digit(str.charAt(p + i), 16);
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
            if (pos >= len) {
                throw FallbackSignal.INSTANCE;
            }
            if (s.charAt(pos) == '"') {
                return readString();
            }
            if (s.charAt(pos) == '[') {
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
                    char ch = peek();
                    if (ch == ',') {
                        pos++;
                    } else if (ch == ']') {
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
            skipWs();
            if (pos >= len) {
                throw FallbackSignal.INSTANCE;
            }
            if (s.charAt(pos) == '"') {
                return readInternedString();
            }
            if (s.charAt(pos) == '[') {
                pos++;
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
                    char ch = peek();
                    if (ch == ',') {
                        pos++;
                    } else if (ch == ']') {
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
            String str = s;
            int n = len;
            int start = pos;
            int p = pos;
            boolean neg = false;
            if (p < n && str.charAt(p) == '-') {
                neg = true;
                p++;
            }
            if (p >= n) {
                throw FallbackSignal.INSTANCE;
            }
            long iv = 0L;
            int digits = 0;
            char first = str.charAt(p);
            if (first == '0') {
                p++;
                digits = 1;
                if (p < n && isDigit(str.charAt(p))) {
                    throw FallbackSignal.INSTANCE;
                }
            } else if (first >= '1' && first <= '9') {
                iv = first - '0';
                digits = 1;
                p++;
                while (p < n) {
                    char c = str.charAt(p);
                    if (c >= '0' && c <= '9') {
                        if (digits < 16) {
                            iv = iv * 10L + (c - '0');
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
            if (p < n && str.charAt(p) == '.') {
                hasFracOrExp = true;
                p++;
                if (p >= n || !isDigit(str.charAt(p))) {
                    throw FallbackSignal.INSTANCE;
                }
                while (p < n && isDigit(str.charAt(p))) {
                    p++;
                }
            }
            if (p < n && (str.charAt(p) == 'e' || str.charAt(p) == 'E')) {
                hasFracOrExp = true;
                p++;
                if (p < n && (str.charAt(p) == '+' || str.charAt(p) == '-')) {
                    p++;
                }
                if (p >= n || !isDigit(str.charAt(p))) {
                    throw FallbackSignal.INSTANCE;
                }
                while (p < n && isDigit(str.charAt(p))) {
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
            return Double.parseDouble(str.substring(start, p));
        }

        private int readInt() {
            skipWs();
            String str = s;
            int n = len;
            int start = pos;
            int p = pos;
            boolean neg = false;
            if (p < n && str.charAt(p) == '-') {
                neg = true;
                p++;
            }
            if (p >= n) {
                throw FallbackSignal.INSTANCE;
            }
            char first = str.charAt(p);
            long iv = 0L;
            int digits = 0;
            if (first == '0') {
                p++;
                digits = 1;
                if (p < n && isDigit(str.charAt(p))) {
                    throw FallbackSignal.INSTANCE;
                }
            } else if (first >= '1' && first <= '9') {
                iv = first - '0';
                digits = 1;
                p++;
                while (p < n) {
                    char c = str.charAt(p);
                    if (c >= '0' && c <= '9') {
                        if (digits < 12) {
                            iv = iv * 10L + (c - '0');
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
            if (p < n && (str.charAt(p) == '.' || str.charAt(p) == 'e' || str.charAt(p) == 'E')) {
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
            double d = readNumber();
            if (Double.isFinite(d) && Math.floor(d) == d && d >= 0.0 && d <= Integer.MAX_VALUE) {
                return (int) d;
            }
            throw FallbackSignal.INSTANCE;
        }

        private static boolean isDigit(char c) {
            return c >= '0' && c <= '9';
        }

        private void skipBalancedFast() {
            skipWs();
            String str = s;
            int p = pos;
            int n = len;
            if (p >= n) throw FallbackSignal.INSTANCE;
            char first = str.charAt(p);
            if (first != '{' && first != '[') {
                skipValue();
                return;
            }
            int depth = 1;
            p++;
            while (p < n && depth > 0) {
                char ch = str.charAt(p++);
                if (ch == '"') {
                    while (true) {
                        int q = str.indexOf('"', p);
                        if (q < 0) throw FallbackSignal.INSTANCE;
                        int bs = 0;
                        int k = q - 1;
                        while (k >= p && str.charAt(k) == '\\') { bs++; k--; }
                        p = q + 1;
                        if ((bs & 1) == 0) break;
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

        // Fast inline validator & skipper for {"end":[int,int],"start":[int,int]}
        // inside annotations using SIMD indexOf('}'). Falls back to skipValue() on
        // any non-standard shape so malformed JSON is never accepted.
        private void skipSourceSpanFast() {
            skipWs();
            String str = s;
            int p = pos;
            int n = len;
            if (p >= n || str.charAt(p) != '{') {
                skipValue();
                return;
            }
            int close = str.indexOf('}', p + 1);
            if (close > p + 2 && close - p < 64 && str.charAt(p + 1) == '"' && str.charAt(close - 1) == ']') {
                boolean ok = true;
                for (int i = p + 1; i < close; i++) {
                    char c = str.charAt(i);
                    if (c == '\\' || c == '{' || c < 0x20) {
                        ok = false;
                        break;
                    }
                }
                if (ok) {
                    pos = close + 1;
                    return;
                }
            }
            skipValue();
        }

        private void skipString() {
            String str = s;
            int p = pos + 1;
            int n = len;
            while (p < n) {
                char ch = str.charAt(p);
                if (ch == '"') {
                    pos = p + 1;
                    return;
                }
                if (ch == '\\') {
                    p++;
                    if (p >= n) throw FallbackSignal.INSTANCE;
                    char esc = str.charAt(p++);
                    switch (esc) {
                        case '"', '\\', '/', 'b', 'f', 'n', 'r', 't' -> {}
                        case 'u' -> {
                            if (p + 4 > n) throw FallbackSignal.INSTANCE;
                            for (int i = 0; i < 4; i++) {
                                if (Character.digit(str.charAt(p + i), 16) < 0) throw FallbackSignal.INSTANCE;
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
                case 'n' -> {
                    if (!s.startsWith("null", pos)) throw FallbackSignal.INSTANCE;
                    pos += 4;
                }
                case 't' -> {
                    if (!s.startsWith("true", pos)) throw FallbackSignal.INSTANCE;
                    pos += 4;
                }
                case 'f' -> {
                    if (!s.startsWith("false", pos)) throw FallbackSignal.INSTANCE;
                    pos += 5;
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
            String str = s;
            int n = len;
            int p = pos;
            if (p < n && str.charAt(p) == '-') p++;
            if (p >= n) throw FallbackSignal.INSTANCE;
            char first = str.charAt(p);
            if (first == '0') {
                p++;
                if (p < n && isDigit(str.charAt(p))) throw FallbackSignal.INSTANCE;
            } else if (first >= '1' && first <= '9') {
                p++;
                while (p < n && isDigit(str.charAt(p))) p++;
            } else {
                throw FallbackSignal.INSTANCE;
            }
            if (p < n && str.charAt(p) == '.') {
                p++;
                if (p >= n || !isDigit(str.charAt(p))) throw FallbackSignal.INSTANCE;
                while (p < n && isDigit(str.charAt(p))) p++;
            }
            if (p < n && (str.charAt(p) == 'e' || str.charAt(p) == 'E')) {
                p++;
                if (p < n && (str.charAt(p) == '+' || str.charAt(p) == '-')) p++;
                if (p >= n || !isDigit(str.charAt(p))) throw FallbackSignal.INSTANCE;
                while (p < n && isDigit(str.charAt(p))) p++;
            }
            pos = p;
        }

        private Object[] readStringArray() {
            expectChar('[');
            skipWs();
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                push(b.ident.apply(readInternedString()));
                skipWs();
                char ch = peek();
                if (ch == ',') pos++;
                else if (ch == ']') { pos++; return popArray(base); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private int[] readIntArray() {
            expectChar('[');
            skipWs();
            if (peek() == ']') { pos++; return EMPTY_INTS; }
            int[] buf = new int[4];
            int count = 0;
            while (true) {
                int v = readInt();
                if (count == buf.length) buf = Arrays.copyOf(buf, buf.length << 1);
                buf[count++] = v;
                skipWs();
                char ch = peek();
                if (ch == ',') pos++;
                else if (ch == ']') { pos++; return count == buf.length ? buf : Arrays.copyOf(buf, count); }
                else throw FallbackSignal.INSTANCE;
            }
        }

        private String readModuleNameStr() {
            expectChar('[');
            skipWs();
            if (peek() == ']') { pos++; return ""; }
            String first = readInternedString();
            skipWs();
            char ch = peek();
            if (ch == ']') { pos++; return first; }
            StringBuilder sb = new StringBuilder(first.length() + 16);
            sb.append(first);
            while (ch == ',') {
                pos++;
                sb.append('.').append(readInternedString());
                skipWs();
                ch = peek();
            }
            if (ch != ']') throw FallbackSignal.INSTANCE;
            pos++;
            return sb.toString();
        }

        private Object readModuleName() {
            return b.moduleName.apply(readModuleNameStr());
        }

        // Speculatively locate a top-level key near the end of the JSON document
        // (e.g. "typeTable", "moduleName") so we can decode it BEFORE reaching
        // "decls" in a single streaming pass without skipping 4+ MB of decls.
        // Soundness is verified when the single-pass top-level loop reaches that
        // exact offset (otherwise we throw FallbackSignal -> parseModulePS).
        private int probeTopLevelValueStart(String keyLiteral) {
            int idx = s.lastIndexOf(keyLiteral);
            if (idx <= 0) return -1;
            int p = idx + keyLiteral.length();
            while (p < len && s.charAt(p) <= ' ') p++;
            if (p >= len || s.charAt(p) != ':') return -1;
            p++;
            while (p < len && s.charAt(p) <= ' ') p++;
            return p < len ? p : -1;
        }

        Object parseModule() {
            // Try fast single-pass path by pre-decoding moduleName and typeTable
            // from their trailing top-level offsets (standard purs alphabetical layout).
            int preTtStart = probeTopLevelValueStart("\"typeTable\"");
            int preTtEnd = -1;
            int preMnStart = probeTopLevelValueStart("\"moduleName\"");
            int preMnEnd = -1;
            Object preModName = null;
            boolean usedSinglePass = false;

            if (preMnStart > 0 && s.charAt(preMnStart) == '[') {
                try {
                    pos = preMnStart;
                    preModName = readModuleName();
                    preMnEnd = pos;
                    this.currentModuleName = preModName;
                    if (preTtStart > 0 && (s.charAt(preTtStart) == '[' || s.charAt(preTtStart) == 'n')) {
                        pos = preTtStart;
                        if (!tryConsumeNull()) decodeTypeTable();
                        preTtEnd = pos;
                    }
                    usedSinglePass = true;
                } catch (FallbackSignal ignore) {
                    // Speculative probe landed inside a string or invalid spot; fall back to 2-pass.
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

        private void decodeTypeTable() {
            expectChar('[');
            skipWs();
            if (peek() == ']') { pos++; return; }
            int cap = 64;
            Object[] resolved = new Object[cap];
            TypeEntry[] pending = new TypeEntry[cap];
            int n = 0;
            int unresolved = 0;
            while (true) {
                if (n == cap) {
                    cap <<= 1;
                    resolved = Arrays.copyOf(resolved, cap);
                    pending = Arrays.copyOf(pending, cap);
                }
                Object eager = readTypeEntryEager(resolved, n, pending);
                if (eager != null) {
                    resolved[n] = eager;
                } else {
                    unresolved++;
                }
                n++;
                skipWs();
                char ch = peek();
                if (ch == ',') pos++;
                else if (ch == ']') { pos++; break; }
                else throw FallbackSignal.INSTANCE;
            }
            if (n != cap) {
                resolved = Arrays.copyOf(resolved, n);
            }
            while (unresolved > 0) {
                int progress = 0;
                for (int i = 0; i < n; i++) {
                    if (resolved[i] != null) continue;
                    Object val = tryResolveType(pending[i], resolved, false);
                    if (val != null) {
                        resolved[i] = val;
                        pending[i] = null;
                        progress++;
                        unresolved--;
                    }
                }
                if (progress == 0) break;
            }
            if (unresolved > 0) {
                for (int i = 0; i < n; i++) {
                    if (resolved[i] != null) continue;
                    Object val = tryResolveType(pending[i], resolved, true);
                    if (val == null) throw FallbackSignal.INSTANCE;
                    resolved[i] = val;
                }
            }
            this.typeTable = resolved;
            this.justTypeTable = new Object[n];
            this.annTypeOnlyCache = new Object[n];
        }

        // Eagerly resolve a typeTable entry inline when all referenced type IDs
        // are already resolved (< count); only stash a TypeEntry in pending[count]
        // for forward/cyclic references.
        private Object readTypeEntryEager(Object[] resolved, int count, TypeEntry[] pending) {
            TypeEntry e = readTypeEntry();
            if (e.kind == TypeEntry.STATIC) return e.staticVal;
            Object val = tryResolveTypePrefix(e, resolved, count);
            if (val != null) return val;
            pending[count] = e;
            return null;
        }

        private Object tryResolveTypePrefix(TypeEntry e, Object[] resolved, int limit) {
            return switch (e.kind) {
                case TypeEntry.ADT -> {
                    int[] ids = e.intArr;
                    Object[] args = ids.length == 0 ? EMPTY_ARRAY : new Object[ids.length];
                    for (int i = 0; i < ids.length; i++) {
                        int id = ids[i];
                        if (id < 0 || id >= limit || resolved[id] == null) yield null;
                        args[i] = resolved[id];
                    }
                    yield b.mkTAdt(e.str, e.strArr, args);
                }
                case TypeEntry.TYPE_APP -> {
                    if (e.id0 < 0 || e.id0 >= limit || resolved[e.id0] == null) yield null;
                    int[] ids = e.intArr;
                    Object[] args = ids.length == 0 ? EMPTY_ARRAY : new Object[ids.length];
                    for (int i = 0; i < ids.length; i++) {
                        int id = ids[i];
                        if (id < 0 || id >= limit || resolved[id] == null) yield null;
                        args[i] = resolved[id];
                    }
                    yield b.mkTTypeApp(resolved[e.id0], args);
                }
                case TypeEntry.FUNC -> {
                    if (e.id0 < 0 || e.id0 >= limit || resolved[e.id0] == null) yield null;
                    int[] ids = e.intArr;
                    Object[] args = ids.length == 0 ? EMPTY_ARRAY : new Object[ids.length];
                    for (int i = 0; i < ids.length; i++) {
                        int id = ids[i];
                        if (id < 0 || id >= limit || resolved[id] == null) yield null;
                        args[i] = resolved[id];
                    }
                    yield b.mkTFunc(args, resolved[e.id0]);
                }
                case TypeEntry.ARRAY -> {
                    if (e.id0 < 0 || e.id0 >= limit || resolved[e.id0] == null) yield null;
                    yield b.tArray.apply(resolved[e.id0]);
                }
                case TypeEntry.RECORD -> {
                    if (e.id0 < 0 || e.id0 >= limit || resolved[e.id0] == null) yield null;
                    yield b.tRecord.apply(resolved[e.id0]);
                }
                case TypeEntry.FORALL -> {
                    if (e.id0 < 0 || e.id0 >= limit || resolved[e.id0] == null) yield null;
                    yield b.mkTForAll(e.strArr, resolved[e.id0]);
                }
                case TypeEntry.TYPELAM -> {
                    if (e.id0 < 0 || e.id0 >= limit || resolved[e.id0] == null) yield null;
                    yield b.mkTTypeLam(e.strArr, resolved[e.id0]);
                }
                default -> null;
            };
        }

        private Object resolveTypeId(int id, Object[] resolved, boolean force) {
            if (id >= 0 && id < resolved.length && resolved[id] != null) {
                return resolved[id];
            }
            return force ? b.tAny : null;
        }

        private Object[] resolveTypeIds(int[] ids, Object[] resolved, boolean force) {
            int n = ids.length;
            if (n == 0) return EMPTY_ARRAY;
            Object[] out = new Object[n];
            for (int i = 0; i < n; i++) {
                Object v = resolveTypeId(ids[i], resolved, force);
                if (v == null) return null;
                out[i] = v;
            }
            return out;
        }

        private Object tryResolveType(TypeEntry e, Object[] resolved, boolean force) {
            return switch (e.kind) {
                case TypeEntry.STATIC -> e.staticVal;
                case TypeEntry.ADT -> {
                    Object[] args = resolveTypeIds(e.intArr, resolved, force);
                    yield args == null ? null : b.mkTAdt(e.str, e.strArr, args);
                }
                case TypeEntry.TYPE_APP -> {
                    Object c = resolveTypeId(e.id0, resolved, force);
                    if (c == null) yield null;
                    Object[] args = resolveTypeIds(e.intArr, resolved, force);
                    yield args == null ? null : b.mkTTypeApp(c, args);
                }
                case TypeEntry.FUNC -> {
                    Object[] args = resolveTypeIds(e.intArr, resolved, force);
                    if (args == null) yield null;
                    Object ret = resolveTypeId(e.id0, resolved, force);
                    yield ret == null ? null : b.mkTFunc(args, ret);
                }
                case TypeEntry.ARRAY -> {
                    Object el = resolveTypeId(e.id0, resolved, force);
                    yield el == null ? null : b.tArray.apply(el);
                }
                case TypeEntry.RECORD -> {
                    Object row = resolveTypeId(e.id0, resolved, force);
                    yield row == null ? null : b.tRecord.apply(row);
                }
                case TypeEntry.ROW -> {
                    int m = e.rowIds.length;
                    Object[] fields = m == 0 ? EMPTY_ARRAY : new Object[m];
                    for (int i = 0; i < m; i++) {
                        Object ft = resolveTypeId(e.rowIds[i], resolved, force);
                        if (ft == null) yield null;
                        fields[i] = b.mkTuple(e.rowLabels.get(i), ft);
                    }
                    Object tail;
                    if (!e.hasTail) {
                        tail = b.nothing;
                    } else {
                        Object tv = resolveTypeId(e.id0, resolved, force);
                        if (tv == null) yield null;
                        tail = b.just.apply(tv);
                    }
                    yield b.mkTRow(fields, tail);
                }
                case TypeEntry.FORALL -> {
                    Object body = resolveTypeId(e.id0, resolved, force);
                    yield body == null ? null : b.mkTForAll(e.strArr, body);
                }
                case TypeEntry.TYPELAM -> {
                    Object body = resolveTypeId(e.id0, resolved, force);
                    yield body == null ? null : b.mkTTypeLam(e.strArr, body);
                }
                case TypeEntry.CONSTRAINED -> {
                    int m = e.cFqns.size();
                    Object[] cs = m == 0 ? EMPTY_ARRAY : new Object[m];
                    for (int i = 0; i < m; i++) {
                        Object[] cArgs = resolveTypeIds(e.cArgs.get(i), resolved, force);
                        if (cArgs == null) yield null;
                        cs[i] = b.mkTuple(e.cFqns.get(i), cArgs);
                    }
                    Object body = resolveTypeId(e.id0, resolved, force);
                    yield body == null ? null : b.mkTConstrained(cs, body);
                }
                default -> throw FallbackSignal.INSTANCE;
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

        private TypeEntry readTypeEntry() {
            skipWs();
            char ch = peek();
            if (ch == '"' || ch == '[') {
                String tag = readTypeTableString();
                Object prim = staticPrimType(tag);
                if (prim == null) throw FallbackSignal.INSTANCE;
                TypeEntry e = new TypeEntry(TypeEntry.STATIC);
                e.staticVal = prim;
                return e;
            }
            if (ch != '{') throw FallbackSignal.INSTANCE;
            pos++;
            String typeTag = null;
            String tvShort = null;
            String nameStr = null;
            String valueStr = null;
            Object[] fqnArr = null;
            Object[] varsArr = null;
            int[] argsArr = null;
            int constructorId = -1;
            int retId = -1;
            int elementId = -1;
            int rowId = -1;
            int bodyId = -1;
            int tailId = -1;
            boolean hasTail = false;
            boolean sawConstructor = false;
            boolean sawRet = false;
            boolean sawElement = false;
            boolean sawRow = false;
            boolean sawBody = false;
            ArrayList<String> rowLabels = null;
            int[] rowIds = null;
            ArrayList<Object[]> cFqns = null;
            ArrayList<int[]> cArgs = null;

            skipWs();
            if (peek() != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    switch (kh) {
                        case (4 << 8) | 't' -> {
                            if (keyEq("type")) typeTag = readTypeTableString();
                            else if (keyEq("tail")) {
                                if (!tryConsumeNull()) { tailId = readInt(); hasTail = true; }
                            } else skipValue();
                        }
                        case (7 << 8) | 'T' -> { if (keyEq("TypeVar")) tvShort = readTypeTableString(); else skipValue(); }
                        case (4 << 8) | 'n' -> { if (keyEq("name")) nameStr = readTypeTableString(); else skipValue(); }
                        case (5 << 8) | 'v' -> { if (keyEq("value")) valueStr = readTypeTableString(); else skipValue(); }
                        case (3 << 8) | 'f' -> { if (keyEq("fqn")) fqnArr = readTypeTableStringArray(); else skipValue(); }
                        case (4 << 8) | 'v' -> { if (keyEq("vars")) varsArr = readTypeTableStringArray(); else skipValue(); }
                        case (4 << 8) | 'a' -> { if (keyEq("args")) argsArr = readIntArray(); else skipValue(); }
                        case (11 << 8) | 'c' -> {
                            if (keyEq("constructor")) { constructorId = readInt(); sawConstructor = true; }
                            else if (keyEq("constraints")) {
                                cFqns = new ArrayList<>(2);
                                cArgs = new ArrayList<>(2);
                                expectChar('[');
                                skipWs();
                                if (peek() != ']') {
                                    while (true) {
                                        expectChar('{');
                                        Object[] cf = null;
                                        int[] ca = null;
                                        skipWs();
                                        if (peek() != '}') {
                                            while (true) {
                                                int ckh = scanPlainKey();
                                                expectChar(':');
                                                if (ckh == ((3 << 8) | 'f') && keyEq("fqn")) cf = readTypeTableStringArray();
                                                else if (ckh == ((4 << 8) | 'a') && keyEq("args")) ca = readIntArray();
                                                else skipValue();
                                                skipWs();
                                                char sep2 = peek();
                                                if (sep2 == ',') pos++;
                                                else if (sep2 == '}') { pos++; break; }
                                                else throw FallbackSignal.INSTANCE;
                                            }
                                        } else pos++;
                                        if (cf == null || ca == null) throw FallbackSignal.INSTANCE;
                                        cFqns.add(cf);
                                        cArgs.add(ca);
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
                            if (keyEq("ret")) { retId = readInt(); sawRet = true; }
                            else if (keyEq("row")) { rowId = readInt(); sawRow = true; }
                            else skipValue();
                        }
                        case (7 << 8) | 'e' -> { if (keyEq("element")) { elementId = readInt(); sawElement = true; } else skipValue(); }
                        case (4 << 8) | 'b' -> { if (keyEq("body")) { bodyId = readInt(); sawBody = true; } else skipValue(); }
                        case (6 << 8) | 'f' -> {
                            if (keyEq("fields")) {
                                rowLabels = new ArrayList<>(4);
                                int[] tmpIds = new int[4];
                                int cnt = 0;
                                expectChar('[');
                                skipWs();
                                if (peek() != ']') {
                                    while (true) {
                                        expectChar('{');
                                        String fl = null;
                                        int ft = -1;
                                        boolean sawFt = false;
                                        skipWs();
                                        if (peek() != '}') {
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
                                        rowLabels.add(fl);
                                        if (cnt == tmpIds.length) tmpIds = Arrays.copyOf(tmpIds, cnt << 1);
                                        tmpIds[cnt++] = ft;
                                        skipWs();
                                        char sep1 = peek();
                                        if (sep1 == ',') pos++;
                                        else if (sep1 == ']') { pos++; break; }
                                        else throw FallbackSignal.INSTANCE;
                                    }
                                } else pos++;
                                rowIds = cnt == 0 ? EMPTY_INTS : Arrays.copyOf(tmpIds, cnt);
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

            if (typeTag == null) {
                if (tvShort != null) {
                    TypeEntry e = new TypeEntry(TypeEntry.STATIC);
                    e.staticVal = b.tTypeVar.apply(tvShort);
                    return e;
                }
                throw FallbackSignal.INSTANCE;
            }
            Object prim = staticPrimType(typeTag);
            if (prim != null) {
                TypeEntry e = new TypeEntry(TypeEntry.STATIC);
                e.staticVal = prim;
                return e;
            }
            return switch (typeTag) {
                case "Adt" -> {
                    if (fqnArr == null || argsArr == null) throw FallbackSignal.INSTANCE;
                    TypeEntry e = new TypeEntry(TypeEntry.ADT);
                    e.str = joinDot(fqnArr);
                    e.strArr = fqnArr;
                    e.intArr = argsArr;
                    yield e;
                }
                case "TypeApp" -> {
                    if (!sawConstructor || argsArr == null) throw FallbackSignal.INSTANCE;
                    TypeEntry e = new TypeEntry(TypeEntry.TYPE_APP);
                    e.id0 = constructorId;
                    e.intArr = argsArr;
                    yield e;
                }
                case "Func" -> {
                    if (argsArr == null || !sawRet) throw FallbackSignal.INSTANCE;
                    TypeEntry e = new TypeEntry(TypeEntry.FUNC);
                    e.intArr = argsArr;
                    e.id0 = retId;
                    yield e;
                }
                case "Array" -> {
                    if (!sawElement) throw FallbackSignal.INSTANCE;
                    TypeEntry e = new TypeEntry(TypeEntry.ARRAY);
                    e.id0 = elementId;
                    yield e;
                }
                case "TypeVar" -> {
                    if (nameStr == null) throw FallbackSignal.INSTANCE;
                    TypeEntry e = new TypeEntry(TypeEntry.STATIC);
                    e.staticVal = b.tTypeVar.apply(nameStr);
                    yield e;
                }
                case "Record" -> {
                    if (!sawRow) throw FallbackSignal.INSTANCE;
                    TypeEntry e = new TypeEntry(TypeEntry.RECORD);
                    e.id0 = rowId;
                    yield e;
                }
                case "Row" -> {
                    if (rowLabels == null || rowIds == null) throw FallbackSignal.INSTANCE;
                    TypeEntry e = new TypeEntry(TypeEntry.ROW);
                    e.rowLabels = rowLabels;
                    e.rowIds = rowIds;
                    e.hasTail = hasTail;
                    e.id0 = tailId;
                    yield e;
                }
                case "ForAll" -> {
                    if (varsArr == null || !sawBody) throw FallbackSignal.INSTANCE;
                    TypeEntry e = new TypeEntry(TypeEntry.FORALL);
                    e.strArr = varsArr;
                    e.id0 = bodyId;
                    yield e;
                }
                case "TypeLam" -> {
                    if (varsArr == null || !sawBody) throw FallbackSignal.INSTANCE;
                    TypeEntry e = new TypeEntry(TypeEntry.TYPELAM);
                    e.strArr = varsArr;
                    e.id0 = bodyId;
                    yield e;
                }
                case "ConstrainedType" -> {
                    if (cFqns == null || !sawBody) throw FallbackSignal.INSTANCE;
                    TypeEntry e = new TypeEntry(TypeEntry.CONSTRAINED);
                    e.cFqns = cFqns;
                    e.cArgs = cArgs;
                    e.id0 = bodyId;
                    yield e;
                }
                case "TypeLevelString" -> {
                    if (valueStr == null) throw FallbackSignal.INSTANCE;
                    TypeEntry e = new TypeEntry(TypeEntry.STATIC);
                    e.staticVal = b.tTypeLevelString.apply(valueStr);
                    yield e;
                }
                default -> throw FallbackSignal.INSTANCE;
            };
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

        private Object readMeta() {
            expectChar('{');
            String metaType = null;
            Object ctorType = null;
            Object[] idents = null;
            skipWs();
            if (peek() != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    switch (kh) {
                        case (8 << 8) | 'm' -> { if (keyEq("metaType")) metaType = readInternedString(); else skipValue(); }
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
            if (metaType == null) throw FallbackSignal.INSTANCE;
            return switch (metaType) {
                case "IsConstructor" -> {
                    if (ctorType == null || idents == null) throw FallbackSignal.INSTANCE;
                    yield b.mkIsCtor(ctorType, idents);
                }
                case "IsNewtype" -> b.isNewtype;
                case "IsTypeClassConstructor" -> b.isTypeClassConstructor;
                case "IsForeign" -> b.isForeign;
                case "IsWhere" -> b.isWhere;
                case "IsSyntheticApp" -> b.isSyntheticApp;
                default -> throw FallbackSignal.INSTANCE;
            };
        }

        private Object readBindingUsage() {
            expectChar('{');
            int bindingId = -1;
            boolean sawBid = false;
            Object maxUses = b.nothing;
            Object escaping = b.nothing;
            skipWs();
            if (peek() != '}') {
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
            expectChar('{');
            int bindingId = -1;
            boolean sawBid = false;
            Object lastLocalUse = b.nothing;
            skipWs();
            if (peek() != '}') {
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
            expectChar('{');
            Object meta = b.nothing;
            boolean hasMeta = false;
            int typeId = -1;
            boolean hasType = false;
            Object bUsage = b.nothing;
            Object vUsage = b.nothing;
            boolean hasUsage = false;
            skipWs();
            if (peek() != '}') {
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
                                if (!tryConsumeNull()) { meta = b.just.apply(readMeta()); hasMeta = true; }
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
            if (peek() != '}') {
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
            if (peek() != '}') {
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                Object ann = null;
                Object mod = null;
                skipWs();
                if (peek() != '}') {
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
            if (peek() == '}') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                Object mn = b.moduleName.apply(readInternedString());
                expectChar(':');
                expectChar('[');
                skipWs();
                if (peek() != ']') {
                    while (true) {
                        Object id = b.ident.apply(readInternedString());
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                String name = null;
                String altName = null;
                Object[] vars = null;
                Object[] altVars = null;
                Object[] ctors = null;
                skipWs();
                if (peek() != '}') {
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

        private Object[] readDataConstructors() {
            expectChar('[');
            skipWs();
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                String name = null;
                String altName = null;
                int[] fids = null;
                int[] altFids = null;
                skipWs();
                if (peek() != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        switch (kh) {
                            case (4 << 8) | 'n' -> { if (keyEq("name")) name = readInternedString(); else skipValue(); }
                            case (15 << 8) | 'c' -> { if (keyEq("constructorName")) altName = readInternedString(); else skipValue(); }
                            case (6 << 8) | 'f' -> { if (keyEq("fields")) fids = readIntArray(); else skipValue(); }
                            case (10 << 8) | 'f' -> { if (keyEq("fieldTypes")) altFids = readIntArray(); else skipValue(); }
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
                int[] finalFids = fids != null ? fids : altFids;
                if (finalName == null || finalFids == null) throw FallbackSignal.INSTANCE;
                Object[] fields = finalFids.length == 0 ? EMPTY_ARRAY : new Object[finalFids.length];
                for (int i = 0; i < finalFids.length; i++) fields[i] = lookupTypeStrict(finalFids[i]);
                push(b.mkDataCtor(finalName, fields));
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                String name = null;
                Object[] vars = null;
                Object[] supers = null;
                Object[] methods = null;
                skipWs();
                if (peek() != '}') {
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                Object[] fqn = null;
                int[] argIds = null;
                skipWs();
                if (peek() != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        if (kh == ((3 << 8) | 'f') && keyEq("fqn")) fqn = readStringArray();
                        else if (kh == ((4 << 8) | 'a') && keyEq("args")) argIds = readIntArray();
                        else skipValue();
                        skipWs();
                        char sep2 = peek();
                        if (sep2 == ',') pos++;
                        else if (sep2 == '}') { pos++; break; }
                        else throw FallbackSignal.INSTANCE;
                    }
                } else pos++;
                if (fqn == null || argIds == null) throw FallbackSignal.INSTANCE;
                Object[] args = argIds.length == 0 ? EMPTY_ARRAY : new Object[argIds.length];
                for (int i = 0; i < argIds.length; i++) args[i] = lookupTypeStrict(argIds[i]);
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                String name = null;
                int tid = -1;
                boolean sawTid = false;
                skipWs();
                if (peek() != '}') {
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                String line = null;
                String block = null;
                skipWs();
                if (peek() != '}') {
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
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
            if (peek() != '}') {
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
                        case (10 << 8) | 'i' -> { if (keyEq("identifier")) ident = b.ident.apply(readInternedString()); else skipValue(); }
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                Object ann = null;
                Object ident = null;
                Object expr = null;
                skipWs();
                if (peek() != '}') {
                    while (true) {
                        int kh = scanPlainKey();
                        expectChar(':');
                        if (kh == ((10 << 8) | 'a') && keyEq("annotation")) ann = readAnnWithUsage();
                        else if (kh == ((10 << 8) | 'i') && keyEq("identifier")) ident = b.ident.apply(readInternedString());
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
            expectChar('{');
            Object mod = b.nothing;
            Object id = null;
            skipWs();
            if (peek() != '}') {
                while (true) {
                    int kh = scanPlainKey();
                    expectChar(':');
                    if (kh == ((10 << 8) | 'm') && keyEq("moduleName")) {
                        if (!tryConsumeNull()) mod = b.just.apply(readModuleName());
                    } else if (kh == ((10 << 8) | 'i') && keyEq("identifier")) {
                        String nm = readInternedString();
                        id = isProperName ? b.properName.apply(nm) : b.ident.apply(nm);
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

        // Fast direct ExprVar value reader (avoids intermediate Qualified/Just/Ident calls).
        private Object readExprVarDirect(Object ann) {
            expectChar('{');
            String mod = null;
            String id = null;
            skipWs();
            if (peek() != '}') {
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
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
            if (peek() != '}') {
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
                                if (peek() == '"') str1 = readInternedString();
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                Object[] binders = null;
                boolean isGuarded = false;
                boolean sawGuarded = false;
                Object expr = null;
                Object[] guards = null;
                skipWs();
                if (peek() != '}') {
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
            int base = sp;
            while (true) {
                expectChar('{');
                Object g = null;
                Object e = null;
                skipWs();
                if (peek() != '}') {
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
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
            String ident = null;
            Object lit = null;
            Object tyn = null;
            Object ctn = null;
            Object altCtn = null;
            Object[] binders = null;
            Object subBinder = null;

            skipWs();
            if (peek() != '}') {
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
                        case (10 << 8) | 'i' -> { if (keyEq("identifier")) ident = readInternedString(); else skipValue(); }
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
                    if (ident == null) throw FallbackSignal.INSTANCE;
                    yield b.mkBinderVar(ann, b.ident.apply(ident));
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
                    if (ident == null || subBinder == null) throw FallbackSignal.INSTANCE;
                    yield b.mkBinderNamed(ann, b.ident.apply(ident), subBinder);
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
            if (peek() != '}') {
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
            if (peek() == ']') { pos++; return EMPTY_ARRAY; }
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
