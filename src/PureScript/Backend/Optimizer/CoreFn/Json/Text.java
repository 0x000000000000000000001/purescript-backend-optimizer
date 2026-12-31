package ffi.PureScript.Backend.Optimizer.CoreFn.Json;

import java.util.function.Function;

public final class TextFfi {
    public static Object parseModuleTextImpl(
        Function<Object, Object> fallback,
        Object validate,
        Object printError,
        String text
    ) {
        return fallback.apply(text);
    }
}
