using System;

namespace PureScript.Backend.Optimizer.CoreFn.Json;

public static class FFI
{
    public static bool IsNonNegativeInteger(double value) =>
        double.IsFinite(value) && value >= 0.0 && Math.Floor(value) == value;

    public static object DecodeTypeTableImpl(Func<object, object> fallback, object typeTableJson) =>
        fallback(typeTableJson);

    public static object DecodeArrayImpl(Func<object, object, object> fallback, object decoder, object arr) =>
        fallback(decoder, arr);

    public static object DecodeAnnWithUsageImpl(
        Func<object, object, string, object, object> fallback,
        object moduleName,
        object typeTable,
        string path,
        object json) =>
        fallback(moduleName, typeTable, path, json);

    public static object DecodeModuleImpl(Func<object, object> fallback, object validate, object json) =>
        fallback(json);
}
