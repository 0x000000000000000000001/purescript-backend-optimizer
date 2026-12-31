package ffi.PureScript.Backend.Optimizer.CoreFn;

import java.util.function.Function;

public final class JsonFfi {
    public static boolean isNonNegativeInteger(double value) {
        return Double.isFinite(value) && value >= 0.0 && Math.floor(value) == value;
    }

    public static Object decodeTypeTableImpl(Function<Object, Object> fallback, Object[] typeTableJson) {
        return fallback.apply(typeTableJson);
    }

    @SuppressWarnings("unchecked")
    public static Object decodeArrayImpl(Function<Object, Object> fallback, Object decoder, Object arr) {
        return ((Function<Object, Object>) fallback.apply(decoder)).apply(arr);
    }

    @SuppressWarnings("unchecked")
    public static Object decodeAnnWithUsageImpl(
        Function<Object, Object> fallback,
        Object moduleName,
        Object typeTable,
        Object path,
        Object json
    ) {
        Function<Object, Object> f1 = (Function<Object, Object>) fallback.apply(moduleName);
        Function<Object, Object> f2 = (Function<Object, Object>) f1.apply(typeTable);
        Function<Object, Object> f3 = (Function<Object, Object>) f2.apply(path);
        return f3.apply(json);
    }

    public static Object decodeModuleImpl(Function<Object, Object> fallback, Object validate, Object json) {
        return fallback.apply(json);
    }
}
