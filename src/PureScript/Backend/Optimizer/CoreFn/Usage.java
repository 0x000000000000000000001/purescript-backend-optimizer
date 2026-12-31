package ffi.PureScript.Backend.Optimizer.CoreFn;

import java.util.function.Function;

public final class UsageFfi {
    public static Object validateSourceUsageModuleImpl(Function<Object, Object> fallback, Object mod) {
        return fallback.apply(mod);
    }
}
