package ffi.PureScript.Backend.Optimizer;

import java.util.function.Function;

public final class CoreFnFfi {
    @SuppressWarnings("unchecked")
    public static Object compareQualifiedIdentImpl(Function<Object, Object> reference, Object a, Object b) {
        return ((Function<Object, Object>) reference.apply(a)).apply(b);
    }

    @SuppressWarnings("unchecked")
    public static Object eqQualifiedIdentImpl(Function<Object, Object> reference, Object a, Object b) {
        return ((Function<Object, Object>) reference.apply(a)).apply(b);
    }
}
