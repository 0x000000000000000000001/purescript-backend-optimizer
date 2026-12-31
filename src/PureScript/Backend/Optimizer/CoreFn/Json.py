# pypurs: raw
# Native Python CoreFn JSON decoder matching PureScript.Backend.Optimizer.CoreFn.Json
# and PureScript.Backend.Optimizer.CoreFn.TypeTable (same architecture as Json.go / Json.rs / Json.php).
import math
from . import m_PureScript__Backend__Optimizer__CoreFn__TypeTable as _TypeTable

_NOTHING = (0,)
_EMPTY_SPAN = {
    "path": "<internal>",
    "start": {"line": 0, "column": 0},
    "end": {"line": 0, "column": 0},
}

_STATIC_TYPES = {
    "Int": (0,),
    "Number": (1,),
    "String": (2,),
    "Char": (3,),
    "Boolean": (4,),
    "Unit": (5,),
    "Any": (6,),
}

_META_SIMPLE = {
    "IsNewtype": (1,),
    "IsTypeClassConstructor": (2,),
    "IsForeign": (3,),
    "IsWhere": (4,),
    "IsSyntheticApp": (5,),
}

_CTOR_TYPES = {
    "ProductType": (0,),
    "SumType": (1,),
}

_LEAF = (0,)


class _DecodeFail(Exception):
    __slots__ = ("err",)

    def __init__(self, err):
        self.err = err


def _tm(msg: str):
    return (0, msg)


def _ak(k: str, err):
    return (3, k, err)


def _ai(i: int, err):
    return (2, i, err)


def _missing():
    return (5,)


def _req(obj: dict, k: str):
    if k not in obj:
        raise _DecodeFail(_ak(k, _missing()))
    return obj[k]


def _str(v, k=None) -> str:
    if type(v) is str:
        return v
    e = _tm("String")
    raise _DecodeFail(_ak(k, e) if k is not None else e)


def _str_lit(v) -> str:
    if type(v) is str:
        return v
    if type(v) is list:
        out = []
        for cp in v:
            c = _int(cp)
            out.append(chr(c))
        return "".join(out)
    raise _DecodeFail(_tm("StringLiteral"))


def _int(v) -> int:
    t = type(v)
    if t is int:
        if -2147483648 <= v <= 2147483647:
            return v
        if v == 2147483648:
            return -2147483648
        raise _DecodeFail(_tm("Int"))
    if t is float and math.isfinite(v) and math.floor(v) == v:
        iv = int(v)
        if -2147483648 <= iv <= 2147483647:
            return iv
        if iv == 2147483648:
            return -2147483648
    raise _DecodeFail(_tm("Int"))


def _parse_type_ref(j):
    if type(j) is str:
        st = _STATIC_TYPES.get(j)
        if st is not None:
            return (0, st)
        raise _DecodeFail(_tm("TypeRef"))
    if type(j) is dict:
        if "type" not in j and "TypeVar" in j:
            return (0, (9, _str_lit(j["TypeVar"])))
        t = j.get("type")
        st = _STATIC_TYPES.get(t)
        if st is not None:
            return (0, st)
        if t == "TypeVar":
            return (0, (9, _str_lit(_req(j, "name"))))
        if t == "TypeLevelString":
            return (0, (7, _str_lit(_req(j, "value"))))
        if t == "Adt":
            fqn = _req(j, "fqn")
            return (1, ".".join(fqn), fqn, _req(j, "args"))
        if t == "TypeApp":
            return (2, _req(j, "constructor"), _req(j, "args"))
        if t == "Func":
            return (3, _req(j, "args"), _req(j, "ret"))
        if t == "Array":
            return (4, _req(j, "element"))
        if t == "Record":
            return (5, _req(j, "row"))
        if t == "Row":
            fields = [(_str_lit(_req(f, "label")), _req(f, "type")) for f in _req(j, "fields")]
            return (6, fields, j.get("tail"))
        if t == "ForAll":
            return (7, _req(j, "vars"), _req(j, "body"))
        if t == "TypeLam":
            return (8, _req(j, "vars"), _req(j, "body"))
        if t == "ConstrainedType":
            cs = [(_req(c, "fqn"), _req(c, "args")) for c in _req(j, "constraints")]
            return (9, cs, _req(j, "body"))
    raise _DecodeFail(_tm("TypeRef"))


def _resolve_type_table(raw: list) -> list:
    n = len(raw)
    refs = [_parse_type_ref(x) for x in raw]
    res = [None] * n
    pending = list(range(n))
    any_t = (6,)

    def get_id(force: bool, idx: int):
        v = res[idx] if 0 <= idx < n else None
        if v is not None:
            return v
        return any_t if force else None

    def get_args(force: bool, ids: list):
        out = []
        for idx in ids:
            v = get_id(force, idx)
            if v is None:
                return None
            out.append(v)
        return out

    def resolve_one(force: bool, r):
        k = r[0]
        if k == 0:
            return r[1]
        if k == 1:
            a = get_args(force, r[3])
            return (10, r[1], r[2], a) if a is not None else None
        if k == 2:
            c = get_id(force, r[1])
            if c is None:
                return None
            a = get_args(force, r[2])
            return (11, c, a) if a is not None else None
        if k == 3:
            a = get_args(force, r[1])
            ret = get_id(force, r[2])
            return (12, a, ret) if (a is not None and ret is not None) else None
        if k == 4:
            e = get_id(force, r[1])
            return (8, e) if e is not None else None
        if k == 5:
            row = get_id(force, r[1])
            return (14, row) if row is not None else None
        if k == 6:
            fs = []
            for label, tid in r[1]:
                t = get_id(force, tid)
                if t is None:
                    return None
                fs.append((label, t))
            tl_id = r[2]
            if tl_id is None:
                return (13, fs, _NOTHING)
            tl = get_id(force, tl_id)
            return (13, fs, (1, tl)) if tl is not None else None
        if k == 7:
            b = get_id(force, r[2])
            return (15, r[1], b) if b is not None else None
        if k == 8:
            b = get_id(force, r[2])
            return (16, r[1], b) if b is not None else None
        if k == 9:
            cs = []
            for fqn, arg_ids in r[1]:
                a = get_args(force, arg_ids)
                if a is None:
                    return None
                cs.append((fqn, a))
            b = get_id(force, r[2])
            return (17, cs, b) if b is not None else None
        return None

    def settle():
        nonlocal pending
        while True:
            nxt = []
            for ix in pending:
                v = resolve_one(False, refs[ix])
                if v is not None:
                    res[ix] = v
                else:
                    nxt.append(ix)
            if len(nxt) == len(pending):
                break
            pending = nxt

    settle()
    while pending:
        ix = pending.pop(0)
        res[ix] = resolve_one(True, refs[ix])
        settle()
    return res


def _decode_usage(mod_name: str, obj: dict):
    bu_raw = obj.get("bindingUsage")
    vu_raw = obj.get("variableUse")
    if bu_raw is None and vu_raw is None:
        return _NOTHING
    if bu_raw is not None:
        if type(bu_raw) is not dict:
            raise _DecodeFail(_ak("bindingUsage", _tm("Object")))
        bid = _int(_req(bu_raw, "bindingId"))
        mu = _NOTHING
        if "maxUses" in bu_raw and bu_raw["maxUses"] is not None:
            mv = bu_raw["maxUses"]
            if type(mv) is bool:
                raise _DecodeFail(_ak("bindingUsage", _ak("maxUses", _tm("Number"))))
            if type(mv) is float:
                if not math.isfinite(mv) or math.floor(mv) != mv or mv < 0:
                    raise _DecodeFail(_ak("bindingUsage", _ak("maxUses", _tm("NonNegativeInteger"))))
                mv = int(mv)
            elif type(mv) is int:
                if mv < 0:
                    raise _DecodeFail(_ak("bindingUsage", _ak("maxUses", _tm("NonNegativeInteger"))))
            else:
                raise _DecodeFail(_ak("bindingUsage", _ak("maxUses", _tm("Number"))))
            if mv <= 2147483647:
                mu = (1, mv)
        esc_raw = bu_raw.get("hasEscapingUseContext")
        if esc_raw is None:
            esc = _NOTHING
        elif type(esc_raw) is bool:
            esc = (1, esc_raw)
        else:
            raise _DecodeFail(_ak("bindingUsage", _ak("hasEscapingUseContext", _tm("Boolean"))))
        bu = (1, {"binding": {"moduleName": mod_name, "bindingId": bid}, "maxUses": mu, "hasEscapingUseContext": esc})
    else:
        bu = _NOTHING

    if vu_raw is not None:
        if type(vu_raw) is not dict:
            raise _DecodeFail(_ak("variableUse", _tm("Object")))
        bid = _int(_req(vu_raw, "bindingId"))
        llu_raw = vu_raw.get("lastLocalUse")
        if llu_raw is None:
            llu = _NOTHING
        elif llu_raw is True:
            llu = (1, True)
        else:
            raise _DecodeFail(_ak("variableUse", _ak("lastLocalUse", _tm("True"))))
        vu = (1, {"binding": {"moduleName": mod_name, "bindingId": bid}, "lastLocalUse": llu})
    else:
        vu = _NOTHING

    return (1, {"bindingUsage": bu, "variableUse": vu})


def _decode_ann(mod_name: str, tt: list, tt_len: int, obj: dict, with_usage: bool) -> dict:
    m_raw = obj.get("meta")
    if m_raw is None:
        meta = _NOTHING
    else:
        mt = m_raw["metaType"]
        if mt == "IsConstructor":
            meta = (1, (0, _CTOR_TYPES[m_raw["constructorType"]], m_raw["identifiers"]))
        else:
            meta = (1, _META_SIMPLE[mt])
    tid = obj.get("type")
    ty = (1, tt[tid]) if (tid is not None and 0 <= tid < tt_len) else _NOTHING
    usage = _decode_usage(mod_name, obj) if with_usage else _NOTHING
    return {"span": _EMPTY_SPAN, "meta": meta, "type": ty, "sourceUsage": usage}


def _decode_qual(q: dict):
    mn = q.get("moduleName")
    return (((1, ".".join(mn)) if mn is not None else _NOTHING), q["identifier"])


def _decode_lit(mod_name: str, tt: list, tt_len: int, is_expr: bool, lit: dict):
    lt = lit["literalType"]
    if lt == "IntLiteral":
        return (0, _int(lit["value"]))
    if lt == "NumberLiteral":
        v = lit["value"]
        return (1, float(v) if type(v) is int else v)
    if lt == "StringLiteral":
        return (2, _str_lit(lit["value"]))
    if lt == "CharLiteral":
        return (3, lit["value"])
    if lt == "BooleanLiteral":
        return (4, lit["value"])
    if lt == "ArrayLiteral":
        if is_expr:
            return (5, [_decode_expr(mod_name, tt, tt_len, item) for item in lit["value"]])
        return (5, [_decode_binder(mod_name, tt, tt_len, item) for item in lit["value"]])
    if lt == "ObjectLiteral":
        if is_expr:
            return (6, [(_str_lit(kv[0]), _decode_expr(mod_name, tt, tt_len, kv[1])) for kv in lit["value"]])
        return (6, [(_str_lit(kv[0]), _decode_binder(mod_name, tt, tt_len, kv[1])) for kv in lit["value"]])
    raise _DecodeFail(_tm("Literal"))


def _decode_binder(mod_name: str, tt: list, tt_len: int, b: dict):
    ann = _decode_ann(mod_name, tt, tt_len, b["annotation"], True)
    bt = b["binderType"]
    if bt == "NullBinder":
        return (0, ann)
    if bt == "VarBinder":
        return (1, ann, b["identifier"])
    if bt == "NamedBinder":
        return (2, ann, b["identifier"], _decode_binder(mod_name, tt, tt_len, b["binder"]))
    if bt == "LiteralBinder":
        return (3, ann, _decode_lit(mod_name, tt, tt_len, False, b["literal"]))
    if bt == "ConstructorBinder":
        ct = b.get("name")
        if ct is None:
            ct = b["constructorName"]
        return (
            4,
            ann,
            _decode_qual(b["typeName"]),
            _decode_qual(ct),
            [_decode_binder(mod_name, tt, tt_len, child) for child in b["binders"]],
        )
    raise _DecodeFail(_tm("Binder"))


def _decode_expr(mod_name: str, tt: list, tt_len: int, e: dict):
    ann = _decode_ann(mod_name, tt, tt_len, e["annotation"], True)
    et = e["type"]
    if et == "Var":
        return (0, ann, _decode_qual(e["value"]))
    if et == "Literal":
        return (1, ann, _decode_lit(mod_name, tt, tt_len, True, e["value"]))
    if et == "Constructor":
        raw_fs = e.get("fields")
        if raw_fs is None:
            raw_fs = e["fieldNames"]
        ct = e.get("name")
        if ct is None:
            ct = e["constructorName"]
        return (2, ann, e["typeName"], ct, [_str_lit(f) for f in raw_fs])
    if et == "Accessor":
        return (3, ann, _decode_expr(mod_name, tt, tt_len, e["expression"]), _str_lit(e["fieldName"]))
    if et == "ObjectUpdate":
        return (
            4,
            ann,
            _decode_expr(mod_name, tt, tt_len, e["expression"]),
            [(_str_lit(kv[0]), _decode_expr(mod_name, tt, tt_len, kv[1])) for kv in e["updates"]],
        )
    if et == "Abs":
        return (5, ann, e["argument"], _decode_expr(mod_name, tt, tt_len, e["body"]))
    if et == "App":
        return (6, ann, _decode_expr(mod_name, tt, tt_len, e["abstraction"]), _decode_expr(mod_name, tt, tt_len, e["argument"]))
    if et == "Case":
        es = [_decode_expr(mod_name, tt, tt_len, ce) for ce in e["caseExpressions"]]
        alts = []
        for a in e["caseAlternatives"]:
            bs = [_decode_binder(mod_name, tt, tt_len, bd) for bd in a["binders"]]
            if a.get("isGuarded"):
                gs = [
                    (_decode_expr(mod_name, tt, tt_len, ge["guard"]), _decode_expr(mod_name, tt, tt_len, ge["expression"]))
                    for ge in a["expressions"]
                ]
                g = (1, gs)
            else:
                g = (0, _decode_expr(mod_name, tt, tt_len, a["expression"]))
            alts.append((bs, g))
        return (7, ann, es, alts)
    if et == "Let":
        return (8, ann, [_decode_bind(mod_name, tt, tt_len, b) for b in e["binds"]], _decode_expr(mod_name, tt, tt_len, e["expression"]))
    if et == "TypeApp":
        return (9, ann, _decode_expr(mod_name, tt, tt_len, e["expression"]), tt[e["typeArgument"]])
    raise _DecodeFail(_tm("Expr"))


def _decode_bind(mod_name: str, tt: list, tt_len: int, b: dict):
    if b["bindType"] == "NonRec":
        return (0, (_decode_ann(mod_name, tt, tt_len, b["annotation"], True), b["identifier"], _decode_expr(mod_name, tt, tt_len, b["expression"])))
    return (
        1,
        [
            (_decode_ann(mod_name, tt, tt_len, item["annotation"], True), item["identifier"], _decode_expr(mod_name, tt, tt_len, item["expression"]))
            for item in b["binds"]
        ],
    )


def _build_balanced_map(items: list, lo: int, hi: int):
    if lo >= hi:
        return _LEAF, 0, 0
    mid = (lo + hi) >> 1
    left, hl, sl = _build_balanced_map(items, lo, mid)
    right, hr, sr = _build_balanced_map(items, mid + 1, hi)
    h = 1 + (hl if hl >= hr else hr)
    sz = 1 + sl + sr
    k, v = items[mid]
    return (1, h, sz, k, v, left, right), h, sz


def decode_module_native(validate, obj):
    if type(obj) is not dict:
        return (0, _tm("Object"))
    try:
        tt_raw = obj.get("typeTable")
        tt = _resolve_type_table(tt_raw) if tt_raw is not None else []
        tt_len = len(tt)
        name = ".".join(obj["moduleName"])
        path = obj["modulePath"]
        sp = obj["sourceSpan"]
        span = {
            "path": path,
            "start": {"line": sp["start"][0], "column": sp["start"][1]},
            "end": {"line": sp["end"][0], "column": sp["end"][1]},
        }
        imports = [(_decode_ann(name, tt, tt_len, im["annotation"], True), ".".join(im["moduleName"])) for im in obj["imports"]]
        re_exports = [(str(mn), ident) for mn, arr in obj["reExports"].items() for ident in arr]
        data_decls = []
        for d in obj.get("dataDecls") or ():
            cs = []
            for c in d["constructors"]:
                raw_fs = c.get("fields")
                if raw_fs is None:
                    raw_fs = c["fieldTypes"]
                cn = c.get("name")
                if cn is None:
                    cn = c["constructorName"]
                cs.append({"name": cn, "fields": [tt[fid] for fid in raw_fs]})
            dn = d.get("name")
            if dn is None:
                dn = d["typeName"]
            dv = d.get("vars")
            if dv is None:
                dv = d.get("typeVars") or []
            data_decls.append({"name": dn, "vars": dv, "constructors": cs})
        class_decls = []
        for c in obj.get("classDecls") or ():
            scs = [(s["fqn"], [tt[aid] for aid in s["args"]]) for s in c["superclasses"]]
            ms = [(m["name"], tt[m["type"]]) for m in c["methods"]]
            class_decls.append({"name": c["name"], "vars": c.get("vars") or [], "superclasses": scs, "methods": ms})
        decls = [_decode_bind(name, tt, tt_len, b) for b in obj["decls"]]
        f_anns = obj.get("foreignAnnotations") or {}
        f_items = []
        for ident in obj["foreign"]:
            if ident in f_anns:
                ty = _decode_ann(name, tt, tt_len, f_anns[ident], False)["type"]
            else:
                ty = _NOTHING
            f_items.append((ident, ty))
        f_items.sort(key=lambda kv: kv[0])
        foreign_map, _, _ = _build_balanced_map(f_items, 0, len(f_items))
        comments = [
            (0, c["LineComment"]) if "LineComment" in c else (1, c["BlockComment"])
            for c in obj["comments"]
        ]
        mod = {
            "name": name,
            "path": path,
            "span": span,
            "imports": imports,
            "exports": obj["exports"],
            "reExports": re_exports,
            "dataDecls": data_decls,
            "classDecls": class_decls,
            "decls": decls,
            "foreign": foreign_map,
            "comments": comments,
        }
    except _DecodeFail as exc:
        return (0, exc.err)
    except Exception:
        return None
    v_res = validate(mod)
    if v_res[0] == 0:
        return v_res
    return (1, mod)


def isNonNegativeInteger(value):
    if isinstance(value, bool):
        return False
    if isinstance(value, int):
        return value >= 0
    if isinstance(value, float):
        return math.isfinite(value) and value >= 0.0 and math.floor(value) == value
    return False


def decodeTypeTableImpl(fallback):
    def _step(typeTableJson):
        try:
            return (1, _resolve_type_table(typeTableJson))
        except Exception:
            return fallback(typeTableJson)
    return _step


def decodeArrayImpl(fallback):
    return lambda decoder: lambda arr: fallback(decoder)(arr)


def decodeAnnWithUsageImpl(fallback):
    return (
        lambda moduleName: lambda typeTable: lambda path: lambda j:
        fallback(moduleName)(typeTable)(path)(j)
    )


def decodeModuleImpl(fallback):
    def _s1(validate):
        def _s2(j):
            res = decode_module_native(validate, j)
            return fallback(j) if res is None else res

        return _s2

    return _s1
