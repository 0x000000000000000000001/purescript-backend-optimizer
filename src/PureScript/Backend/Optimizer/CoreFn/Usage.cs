using System;

namespace PureScript.Backend.Optimizer.CoreFn.Usage;

public static class FFI
{
    public static object ValidateSourceUsageModuleImpl(Func<object, object> fallback, object mod) =>
        fallback(mod);
}
