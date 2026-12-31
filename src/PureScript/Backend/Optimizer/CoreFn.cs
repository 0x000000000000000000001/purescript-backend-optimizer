using System;

namespace PureScript.Backend.Optimizer.CoreFn;

public static class FFI
{
    public static object CompareQualifiedIdentImpl(Func<object, object, object> reference, object a, object b) =>
        reference(a, b);

    public static bool EqQualifiedIdentImpl(Func<object, object, bool> reference, object a, object b) =>
        reference(a, b);
}
