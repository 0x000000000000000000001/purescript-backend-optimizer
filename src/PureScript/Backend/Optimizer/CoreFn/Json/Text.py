# pypurs: raw
# Native Python text-to-CoreFn module parser matching Json/Text.go, Text.rs, and Text.php.
import json as _json
from . import f_PureScript__Backend__Optimizer__CoreFn__Json as _JsonFfi


def _reject_const(val):
    raise ValueError(f"Invalid JSON constant: {val}")


def parseModuleTextImpl(fallback):
    def _s1(validate):
        def _s2(print_error):
            def _s3(_builders):
                def _s4(text):
                    try:
                        decoded = _json.loads(text, parse_constant=_reject_const)
                    except Exception as exc:
                        return (0, str(exc))
                    res = _JsonFfi.decode_module_native(validate, decoded)
                    if res is None:
                        return fallback(text)
                    if res[0] == 0:
                        return (0, print_error(res[1]))
                    return res

                return _s4

            return _s3

        return _s2

    return _s1
