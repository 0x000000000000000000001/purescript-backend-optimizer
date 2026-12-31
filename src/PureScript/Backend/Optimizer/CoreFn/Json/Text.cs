using System;

namespace PureScript.Backend.Optimizer.CoreFn.Json.Text;

public static class FFI
{
    public static object ParseModuleTextImpl(Func<string, object> fallback, object validate, object printError, string text) =>
        fallback(text);
}
