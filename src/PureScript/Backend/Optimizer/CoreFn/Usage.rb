# frozen_string_literal: true
# Native Ruby source-usage validator matching PureScript.Backend.Optimizer.CoreFn.Usage.

NOTHING = [0].freeze
UNIT_VAL = :undefined

def _err(msg)
  [0, [0, msg]]
end

def _plain(ann)
  su = ann["sourceUsage"]
  return nil if su[0] == 0
  info = su[1]
  return _err("source usage facts on a nonlocal annotation") if info["bindingUsage"][0] != 0 || info["variableUse"][0] != 0
  nil
end

def _register(mod_name, scope, undo, ann, ident, seen)
  su = ann["sourceUsage"]
  if su[0] == 0
    undo << [ident, scope.key?(ident), scope[ident]]
    scope[ident] = nil
    return nil
  end
  info = su[1]
  return _err("variableUse on a binding annotation") if info["variableUse"][0] != 0
  bu = info["bindingUsage"]
  identity = nil
  if bu[0] == 1
    origin = bu[1]["binding"]
    return _err("source binding from another module") if origin["moduleName"] != mod_name
    key = [origin["moduleName"], origin["bindingId"]]
    return _err("duplicate source bindingId") if seen.key?(key)
    seen[key] = true
    identity = origin
  end
  undo << [ident, scope.key?(ident), scope[ident]]
  scope[ident] = identity
  nil
end

def _restore(scope, undo, mark)
  while undo.length > mark
    ident, had, prev = undo.pop
    if had
      scope[ident] = prev
    else
      scope.delete(ident)
    end
  end
end

def _check_binder(mod_name, scope, undo, b, seen)
  tag = b[0]
  return _plain(b[1]) if tag == 0
  return _register(mod_name, scope, undo, b[1], b[2], seen) if tag == 1
  if tag == 2
    e = _register(mod_name, scope, undo, b[1], b[2], seen)
    return e unless e.nil?
    return _check_binder(mod_name, scope, undo, b[3], seen)
  end
  if tag == 3
    e = _plain(b[1])
    return e unless e.nil?
    lit = b[2]
    lt = lit[0]
    if lt == 5
      lit[1].each do |item|
        e = _check_binder(mod_name, scope, undo, item, seen)
        return e unless e.nil?
      end
    elsif lt == 6
      lit[1].each do |prop|
        e = _check_binder(mod_name, scope, undo, prop[1], seen)
        return e unless e.nil?
      end
    end
    return nil
  end
  if tag == 4
    e = _plain(b[1])
    return e unless e.nil?
    b[4].each do |pat|
      e = _check_binder(mod_name, scope, undo, pat, seen)
      return e unless e.nil?
    end
    return nil
  end
  nil
end

def _check_expr(mod_name, scope, undo, expr, seen)
  tag = expr[0]
  if tag == 0
    su = expr[1]["sourceUsage"]
    return nil if su[0] == 0
    info = su[1]
    return _err("bindingUsage on a variable occurrence") if info["bindingUsage"][0] != 0
    vu = info["variableUse"]
    if vu[0] == 1
      qual = expr[2]
      target = qual[0][0] == 0 ? scope[qual[1]] : nil
      return _err("variableUse outside its lexical binding") if target != vu[1]["binding"]
    end
    return nil
  end
  if tag == 1
    e = _plain(expr[1])
    return e unless e.nil?
    lit = expr[2]
    lt = lit[0]
    if lt == 5
      lit[1].each do |item|
        e = _check_expr(mod_name, scope, undo, item, seen)
        return e unless e.nil?
      end
    elsif lt == 6
      lit[1].each do |prop|
        e = _check_expr(mod_name, scope, undo, prop[1], seen)
        return e unless e.nil?
      end
    end
    return nil
  end
  return _plain(expr[1]) if tag == 2
  if tag == 3
    e = _plain(expr[1])
    return e unless e.nil?
    return _check_expr(mod_name, scope, undo, expr[2], seen)
  end
  if tag == 4
    e = _plain(expr[1])
    return e unless e.nil?
    e = _check_expr(mod_name, scope, undo, expr[2], seen)
    return e unless e.nil?
    expr[3].each do |prop|
      e = _check_expr(mod_name, scope, undo, prop[1], seen)
      return e unless e.nil?
    end
    return nil
  end
  if tag == 5
    mark = undo.length
    e = _register(mod_name, scope, undo, expr[1], expr[2], seen)
    unless e.nil?
      _restore(scope, undo, mark)
      return e
    end
    e = _check_expr(mod_name, scope, undo, expr[3], seen)
    _restore(scope, undo, mark)
    return e
  end
  if tag == 6
    e = _plain(expr[1])
    return e unless e.nil?
    e = _check_expr(mod_name, scope, undo, expr[2], seen)
    return e unless e.nil?
    return _check_expr(mod_name, scope, undo, expr[3], seen)
  end
  if tag == 7
    e = _plain(expr[1])
    return e unless e.nil?
    expr[2].each do |val|
      e = _check_expr(mod_name, scope, undo, val, seen)
      return e unless e.nil?
    end
    expr[3].each do |alt|
      mark = undo.length
      alt[0].each do |pat|
        e = _check_binder(mod_name, scope, undo, pat, seen)
        unless e.nil?
          _restore(scope, undo, mark)
          return e
        end
      end
      grd = alt[1]
      if grd[0] == 0
        e = _check_expr(mod_name, scope, undo, grd[1], seen)
      else
        e = nil
        grd[1].each do |g|
          e = _check_expr(mod_name, scope, undo, g[0], seen)
          break unless e.nil?
          e = _check_expr(mod_name, scope, undo, g[1], seen)
          break unless e.nil?
        end
      end
      _restore(scope, undo, mark)
      return e unless e.nil?
    end
    return nil
  end
  if tag == 8
    e = _plain(expr[1])
    return e unless e.nil?
    mark = undo.length
    expr[2].each do |bind|
      if bind[0] == 0
        b = bind[1]
        e = _check_expr(mod_name, scope, undo, b[2], seen)
        unless e.nil?
          _restore(scope, undo, mark)
          return e
        end
        e = _register(mod_name, scope, undo, b[0], b[1], seen)
        unless e.nil?
          _restore(scope, undo, mark)
          return e
        end
      else
        grp = bind[1]
        grp.each do |b|
          e = _register(mod_name, scope, undo, b[0], b[1], seen)
          unless e.nil?
            _restore(scope, undo, mark)
            return e
          end
        end
        grp.each do |b|
          e = _check_expr(mod_name, scope, undo, b[2], seen)
          unless e.nil?
            _restore(scope, undo, mark)
            return e
          end
        end
      end
    end
    e = _check_expr(mod_name, scope, undo, expr[3], seen)
    _restore(scope, undo, mark)
    return e
  end
  if tag == 9
    e = _plain(expr[1])
    return e unless e.nil?
    return _check_expr(mod_name, scope, undo, expr[2], seen)
  end
  nil
end

def validate_module_fast(mod)
  mod_name = mod["name"]
  seen = {}
  mod["imports"].each do |imp|
    e = _plain(imp[0])
    return e unless e.nil?
  end
  scope = {}
  undo = []
  mod["decls"].each do |bind|
    if bind[0] == 0
      b = bind[1]
      e = _plain(b[0])
      return e unless e.nil?
      e = _check_expr(mod_name, scope, undo, b[2], seen)
      return e unless e.nil?
    else
      bind[1].each do |b|
        e = _plain(b[0])
        return e unless e.nil?
        e = _check_expr(mod_name, scope, undo, b[2], seen)
        return e unless e.nil?
      end
    end
  end
  [1, UNIT_VAL]
end

def validateSourceUsageModuleImpl(_fallback)
  ->(mod) { validate_module_fast(mod) }
end
