# pypurs: raw
# Native Python source-usage validator matching PureScript.Backend.Optimizer.CoreFn.Usage.

_NOTHING = (0,)
_UNIT = None


def _err(msg: str):
    return (0, (0, msg))


def _plain(ann):
    su = ann["sourceUsage"]
    if su[0] == 0:
        return None
    info = su[1]
    if info["bindingUsage"][0] != 0 or info["variableUse"][0] != 0:
        return _err("source usage facts on a nonlocal annotation")
    return None


def _register(mod_name, scope, undo, ann, ident, seen):
    su = ann["sourceUsage"]
    if su[0] == 0:
        prev = (ident, ident in scope, scope.get(ident))
        undo.append(prev)
        scope[ident] = None
        return None
    info = su[1]
    if info["variableUse"][0] != 0:
        return _err("variableUse on a binding annotation")
    bu = info["bindingUsage"]
    identity = None
    if bu[0] == 1:
        origin = bu[1]["binding"]
        if origin["moduleName"] != mod_name:
            return _err("source binding from another module")
        key = (origin["moduleName"], origin["bindingId"])
        if key in seen:
            return _err("duplicate source bindingId")
        seen.add(key)
        identity = origin
    undo.append((ident, ident in scope, scope.get(ident)))
    scope[ident] = identity
    return None


def _restore(scope, undo, mark):
    while len(undo) > mark:
        ident, had, prev = undo.pop()
        if had:
            scope[ident] = prev
        else:
            scope.pop(ident, None)


def _check_binder(mod_name, scope, undo, b, seen):
    tag = b[0]
    if tag == 0:  # BinderNull
        return _plain(b[1])
    if tag == 1:  # BinderVar
        return _register(mod_name, scope, undo, b[1], b[2], seen)
    if tag == 2:  # BinderNamed
        e = _register(mod_name, scope, undo, b[1], b[2], seen)
        if e is not None:
            return e
        return _check_binder(mod_name, scope, undo, b[3], seen)
    if tag == 3:  # BinderLit
        e = _plain(b[1])
        if e is not None:
            return e
        lit = b[2]
        lt = lit[0]
        if lt == 5:
            for item in lit[1]:
                e = _check_binder(mod_name, scope, undo, item, seen)
                if e is not None:
                    return e
        elif lt == 6:
            for prop in lit[1]:
                e = _check_binder(mod_name, scope, undo, prop[1], seen)
                if e is not None:
                    return e
        return None
    if tag == 4:  # BinderConstructor
        e = _plain(b[1])
        if e is not None:
            return e
        for pat in b[4]:
            e = _check_binder(mod_name, scope, undo, pat, seen)
            if e is not None:
                return e
        return None
    return None


def _check_expr(mod_name, scope, undo, expr, seen):
    tag = expr[0]
    if tag == 0:  # ExprVar
        su = expr[1]["sourceUsage"]
        if su[0] == 0:
            return None
        info = su[1]
        if info["bindingUsage"][0] != 0:
            return _err("bindingUsage on a variable occurrence")
        vu = info["variableUse"]
        if vu[0] == 1:
            qual = expr[2]
            target = scope.get(qual[1]) if qual[0][0] == 0 else None
            if target != vu[1]["binding"]:
                return _err("variableUse outside its lexical binding")
        return None
    if tag == 1:  # ExprLit
        e = _plain(expr[1])
        if e is not None:
            return e
        lit = expr[2]
        lt = lit[0]
        if lt == 5:
            for item in lit[1]:
                e = _check_expr(mod_name, scope, undo, item, seen)
                if e is not None:
                    return e
        elif lt == 6:
            for prop in lit[1]:
                e = _check_expr(mod_name, scope, undo, prop[1], seen)
                if e is not None:
                    return e
        return None
    if tag == 2:  # ExprConstructor
        return _plain(expr[1])
    if tag == 3:  # ExprAccessor
        e = _plain(expr[1])
        return e if e is not None else _check_expr(mod_name, scope, undo, expr[2], seen)
    if tag == 4:  # ExprUpdate
        e = _plain(expr[1])
        if e is not None:
            return e
        e = _check_expr(mod_name, scope, undo, expr[2], seen)
        if e is not None:
            return e
        for prop in expr[3]:
            e = _check_expr(mod_name, scope, undo, prop[1], seen)
            if e is not None:
                return e
        return None
    if tag == 5:  # ExprAbs
        mark = len(undo)
        e = _register(mod_name, scope, undo, expr[1], expr[2], seen)
        if e is not None:
            _restore(scope, undo, mark)
            return e
        e = _check_expr(mod_name, scope, undo, expr[3], seen)
        _restore(scope, undo, mark)
        return e
    if tag == 6:  # ExprApp
        e = _plain(expr[1])
        if e is not None:
            return e
        e = _check_expr(mod_name, scope, undo, expr[2], seen)
        return e if e is not None else _check_expr(mod_name, scope, undo, expr[3], seen)
    if tag == 7:  # ExprCase
        e = _plain(expr[1])
        if e is not None:
            return e
        for val in expr[2]:
            e = _check_expr(mod_name, scope, undo, val, seen)
            if e is not None:
                return e
        for alt in expr[3]:
            mark = len(undo)
            for pat in alt[0]:
                e = _check_binder(mod_name, scope, undo, pat, seen)
                if e is not None:
                    _restore(scope, undo, mark)
                    return e
            grd = alt[1]
            if grd[0] == 0:
                e = _check_expr(mod_name, scope, undo, grd[1], seen)
            else:
                e = None
                for g in grd[1]:
                    e = _check_expr(mod_name, scope, undo, g[0], seen)
                    if e is not None:
                        break
                    e = _check_expr(mod_name, scope, undo, g[1], seen)
                    if e is not None:
                        break
            _restore(scope, undo, mark)
            if e is not None:
                return e
        return None
    if tag == 8:  # ExprLet
        e = _plain(expr[1])
        if e is not None:
            return e
        mark = len(undo)
        for bind in expr[2]:
            if bind[0] == 0:  # NonRec
                b = bind[1]
                e = _check_expr(mod_name, scope, undo, b[2], seen)
                if e is not None:
                    _restore(scope, undo, mark)
                    return e
                e = _register(mod_name, scope, undo, b[0], b[1], seen)
                if e is not None:
                    _restore(scope, undo, mark)
                    return e
            else:  # Rec
                grp = bind[1]
                for b in grp:
                    e = _register(mod_name, scope, undo, b[0], b[1], seen)
                    if e is not None:
                        _restore(scope, undo, mark)
                        return e
                for b in grp:
                    e = _check_expr(mod_name, scope, undo, b[2], seen)
                    if e is not None:
                        _restore(scope, undo, mark)
                        return e
        e = _check_expr(mod_name, scope, undo, expr[3], seen)
        _restore(scope, undo, mark)
        return e
    if tag == 9:  # ExprTypeApp
        e = _plain(expr[1])
        return e if e is not None else _check_expr(mod_name, scope, undo, expr[2], seen)
    return None


def validate_module_fast(mod):
    mod_name = mod["name"]
    seen = set()
    for imp in mod["imports"]:
        e = _plain(imp[0])
        if e is not None:
            return e
    scope = {}
    undo = []
    for bind in mod["decls"]:
        if bind[0] == 0:
            b = bind[1]
            e = _plain(b[0])
            if e is not None:
                return e
            e = _check_expr(mod_name, scope, undo, b[2], seen)
            if e is not None:
                return e
        else:
            for b in bind[1]:
                e = _plain(b[0])
                if e is not None:
                    return e
                e = _check_expr(mod_name, scope, undo, b[2], seen)
                if e is not None:
                    return e
    return (1, _UNIT)


def validateSourceUsageModuleImpl(_fallback):
    return validate_module_fast
