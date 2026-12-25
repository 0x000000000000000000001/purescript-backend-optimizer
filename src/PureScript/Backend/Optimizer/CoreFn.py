# pypurs: raw
# Python fallback shims matching PureScript.Backend.Optimizer.CoreFn.js.


def compareQualifiedIdentImpl(reference):
    return lambda a: lambda b: reference(a)(b)


def eqQualifiedIdentImpl(reference):
    return lambda a: lambda b: reference(a)(b)
