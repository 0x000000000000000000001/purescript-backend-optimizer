# frozen_string_literal: true
# Native Ruby CoreFn JSON decoder matching PureScript.Backend.Optimizer.CoreFn.Json
# and PureScript.Backend.Optimizer.CoreFn.TypeTable (same architecture as Json.go / Json.rs / Json.php / Json.py).

NOTHING = [0].freeze
EMPTY_SPAN = {
  "path" => "<internal>",
  "start" => { "line" => 0, "column" => 0 }.freeze,
  "end" => { "line" => 0, "column" => 0 }.freeze
}.freeze

STATIC_TYPES = {
  "Int" => [0].freeze,
  "Number" => [1].freeze,
  "String" => [2].freeze,
  "Char" => [3].freeze,
  "Boolean" => [4].freeze,
  "Unit" => [5].freeze,
  "Any" => [6].freeze
}.freeze

META_SIMPLE = {
  "IsNewtype" => [1].freeze,
  "IsTypeClassConstructor" => [2].freeze,
  "IsForeign" => [3].freeze,
  "IsWhere" => [4].freeze,
  "IsSyntheticApp" => [5].freeze
}.freeze

CTOR_TYPES = {
  "ProductType" => [0].freeze,
  "SumType" => [1].freeze
}.freeze

LEAF = [0].freeze
ANY_T = [6].freeze

class DecodeFail < StandardError
  attr_reader :err
  def initialize(err)
    @err = err
    super("DecodeFail")
  end
end

def _tm(msg)
  [0, msg]
end

def _ak(k, err)
  [3, k, err]
end

def _missing
  [5]
end

def _req(obj, k)
  raise DecodeFail.new(_ak(k, _missing)) unless obj.key?(k)
  obj[k]
end

def _str_lit(v)
  return v if v.is_a?(String)
  if v.is_a?(Array)
    out = +""
    i = 0
    n = v.length
    while i < n
      out << _int(v[i]).chr(Encoding::UTF_8)
      i += 1
    end
    return out
  end
  raise DecodeFail.new(_tm("StringLiteral"))
end

def _int(v)
  if v.is_a?(Integer)
    return v if v >= -2147483648 && v <= 2147483647
    return -2147483648 if v == 2147483648
    raise DecodeFail.new(_tm("Int"))
  end
  if v.is_a?(Float) && v.finite? && v.floor == v
    iv = v.to_i
    return iv if iv >= -2147483648 && iv <= 2147483647
    return -2147483648 if iv == 2147483648
  end
  raise DecodeFail.new(_tm("Int"))
end

def _parse_type_ref(j)
  if j.is_a?(String)
    st = STATIC_TYPES[j]
    return [0, st] unless st.nil?
    raise DecodeFail.new(_tm("TypeRef"))
  end
  if j.is_a?(Hash)
    if !j.key?("type") && j.key?("TypeVar")
      return [0, [9, _str_lit(j["TypeVar"])]]
    end
    t = j["type"]
    st = STATIC_TYPES[t]
    return [0, st] unless st.nil?
    return [0, [9, _str_lit(_req(j, "name"))]] if t == "TypeVar"
    return [0, [7, _str_lit(_req(j, "value"))]] if t == "TypeLevelString"
    if t == "Adt"
      fqn = _req(j, "fqn")
      return [1, fqn.join("."), fqn, _req(j, "args")]
    end
    return [2, _req(j, "constructor"), _req(j, "args")] if t == "TypeApp"
    return [3, _req(j, "args"), _req(j, "ret")] if t == "Func"
    return [4, _req(j, "element")] if t == "Array"
    return [5, _req(j, "row")] if t == "Record"
    if t == "Row"
      fields = _req(j, "fields").map { |f| [_str_lit(_req(f, "label")), _req(f, "type")] }
      return [6, fields, j["tail"]]
    end
    return [7, _req(j, "vars"), _req(j, "body")] if t == "ForAll"
    return [8, _req(j, "vars"), _req(j, "body")] if t == "TypeLam"
    if t == "ConstrainedType"
      cs = _req(j, "constraints").map { |c| [_req(c, "fqn"), _req(c, "args")] }
      return [9, cs, _req(j, "body")]
    end
  end
  raise DecodeFail.new(_tm("TypeRef"))
end

def _resolve_type_table(raw)
  n = raw.length
  refs = Array.new(n)
  i = 0
  while i < n
    refs[i] = _parse_type_ref(raw[i])
    i += 1
  end
  res = Array.new(n)
  pending = (0...n).to_a

  get_id = lambda do |force, idx|
    v = (idx >= 0 && idx < n) ? res[idx] : nil
    return v unless v.nil?
    force ? ANY_T : nil
  end

  get_args = lambda do |force, ids|
    out = Array.new(ids.length)
    k = 0
    m = ids.length
    while k < m
      v = get_id.call(force, ids[k])
      return nil if v.nil?
      out[k] = v
      k += 1
    end
    out
  end

  resolve_one = lambda do |force, r|
    k = r[0]
    return r[1] if k == 0
    if k == 1
      a = get_args.call(force, r[3])
      return a.nil? ? nil : [10, r[1], r[2], a]
    end
    if k == 2
      c = get_id.call(force, r[1])
      return nil if c.nil?
      a = get_args.call(force, r[2])
      return a.nil? ? nil : [11, c, a]
    end
    if k == 3
      a = get_args.call(force, r[1])
      ret = get_id.call(force, r[2])
      return (!a.nil? && !ret.nil?) ? [12, a, ret] : nil
    end
    if k == 4
      e = get_id.call(force, r[1])
      return e.nil? ? nil : [8, e]
    end
    if k == 5
      row = get_id.call(force, r[1])
      return row.nil? ? nil : [14, row]
    end
    if k == 6
      fs = []
      r[1].each do |label, tid|
        t = get_id.call(force, tid)
        return nil if t.nil?
        fs << [label, t]
      end
      tl_id = r[2]
      return [13, fs, NOTHING] if tl_id.nil?
      tl = get_id.call(force, tl_id)
      return tl.nil? ? nil : [13, fs, [1, tl]]
    end
    if k == 7
      b = get_id.call(force, r[2])
      return b.nil? ? nil : [15, r[1], b]
    end
    if k == 8
      b = get_id.call(force, r[2])
      return b.nil? ? nil : [16, r[1], b]
    end
    if k == 9
      cs = []
      r[1].each do |fqn, arg_ids|
        a = get_args.call(force, arg_ids)
        return nil if a.nil?
        cs << [fqn, a]
      end
      b = get_id.call(force, r[2])
      return b.nil? ? nil : [17, cs, b]
    end
    nil
  end

  settle = lambda do
    loop do
      nxt = []
      j = 0
      pn = pending.length
      while j < pn
        ix = pending[j]
        v = resolve_one.call(false, refs[ix])
        if v.nil?
          nxt << ix
        else
          res[ix] = v
        end
        j += 1
      end
      break if nxt.length == pn
      pending = nxt
    end
  end

  settle.call
  until pending.empty?
    ix = pending.shift
    res[ix] = resolve_one.call(true, refs[ix])
    settle.call
  end
  res
end

def _decode_usage(mod_name, obj)
  bu_raw = obj["bindingUsage"]
  vu_raw = obj["variableUse"]
  return NOTHING if bu_raw.nil? && vu_raw.nil?

  bu = NOTHING
  unless bu_raw.nil?
    raise DecodeFail.new(_ak("bindingUsage", _tm("Object"))) unless bu_raw.is_a?(Hash)
    bid = _int(_req(bu_raw, "bindingId"))
    mu = NOTHING
    mv = bu_raw["maxUses"]
    unless mv.nil?
      if mv == true || mv == false
        raise DecodeFail.new(_ak("bindingUsage", _ak("maxUses", _tm("Number"))))
      elsif mv.is_a?(Float)
        if !mv.finite? || mv.floor != mv || mv < 0
          raise DecodeFail.new(_ak("bindingUsage", _ak("maxUses", _tm("NonNegativeInteger"))))
        end
        mv = mv.to_i
      elsif mv.is_a?(Integer)
        if mv < 0
          raise DecodeFail.new(_ak("bindingUsage", _ak("maxUses", _tm("NonNegativeInteger"))))
        end
      else
        raise DecodeFail.new(_ak("bindingUsage", _ak("maxUses", _tm("Number"))))
      end
      mu = [1, mv] if mv <= 2147483647
    end
    esc_raw = bu_raw["hasEscapingUseContext"]
    esc = if esc_raw.nil?
            NOTHING
          elsif esc_raw == true || esc_raw == false
            [1, esc_raw]
          else
            raise DecodeFail.new(_ak("bindingUsage", _ak("hasEscapingUseContext", _tm("Boolean"))))
          end
    bu = [1, { "binding" => { "moduleName" => mod_name, "bindingId" => bid }, "maxUses" => mu, "hasEscapingUseContext" => esc }]
  end

  vu = NOTHING
  unless vu_raw.nil?
    raise DecodeFail.new(_ak("variableUse", _tm("Object"))) unless vu_raw.is_a?(Hash)
    bid = _int(_req(vu_raw, "bindingId"))
    llu_raw = vu_raw["lastLocalUse"]
    llu = if llu_raw.nil?
            NOTHING
          elsif llu_raw == true
            [1, true]
          else
            raise DecodeFail.new(_ak("variableUse", _ak("lastLocalUse", _tm("True"))))
          end
    vu = [1, { "binding" => { "moduleName" => mod_name, "bindingId" => bid }, "lastLocalUse" => llu }]
  end

  [1, { "bindingUsage" => bu, "variableUse" => vu }]
end

def _decode_ann(mod_name, tt, tt_len, obj, with_usage)
  m_raw = obj["meta"]
  meta = if m_raw.nil?
           NOTHING
         else
           mt = m_raw["metaType"]
           if mt == "IsConstructor"
             [1, [0, CTOR_TYPES[m_raw["constructorType"]], m_raw["identifiers"]]]
           else
             [1, META_SIMPLE[mt]]
           end
         end
  tid = obj["type"]
  ty = (!tid.nil? && tid >= 0 && tid < tt_len) ? [1, tt[tid]] : NOTHING
  usage = with_usage ? _decode_usage(mod_name, obj) : NOTHING
  { "span" => EMPTY_SPAN, "meta" => meta, "type" => ty, "sourceUsage" => usage }
end

def _decode_qual(q)
  mn = q["moduleName"]
  [mn.nil? ? NOTHING : [1, mn.join(".")], q["identifier"]]
end

def _decode_lit(mod_name, tt, tt_len, is_expr, lit)
  lt = lit["literalType"]
  return [0, _int(lit["value"])] if lt == "IntLiteral"
  if lt == "NumberLiteral"
    v = lit["value"]
    return [1, v.is_a?(Integer) ? v.to_f : v]
  end
  return [2, _str_lit(lit["value"])] if lt == "StringLiteral"
  return [3, lit["value"]] if lt == "CharLiteral"
  return [4, lit["value"]] if lt == "BooleanLiteral"
  if lt == "ArrayLiteral"
    vals = lit["value"]
    n = vals.length
    out = Array.new(n)
    i = 0
    while i < n
      out[i] = is_expr ? _decode_expr(mod_name, tt, tt_len, vals[i]) : _decode_binder(mod_name, tt, tt_len, vals[i])
      i += 1
    end
    return [5, out]
  end
  if lt == "ObjectLiteral"
    vals = lit["value"]
    n = vals.length
    out = Array.new(n)
    i = 0
    while i < n
      kv = vals[i]
      out[i] = [_str_lit(kv[0]), is_expr ? _decode_expr(mod_name, tt, tt_len, kv[1]) : _decode_binder(mod_name, tt, tt_len, kv[1])]
      i += 1
    end
    return [6, out]
  end
  raise DecodeFail.new(_tm("Literal"))
end

def _decode_binder(mod_name, tt, tt_len, b)
  ann = _decode_ann(mod_name, tt, tt_len, b["annotation"], true)
  bt = b["binderType"]
  return [0, ann] if bt == "NullBinder"
  return [1, ann, b["identifier"]] if bt == "VarBinder"
  return [2, ann, b["identifier"], _decode_binder(mod_name, tt, tt_len, b["binder"])] if bt == "NamedBinder"
  return [3, ann, _decode_lit(mod_name, tt, tt_len, false, b["literal"])] if bt == "LiteralBinder"
  if bt == "ConstructorBinder"
    ct = b["name"].nil? ? b["constructorName"] : b["name"]
    raw_bs = b["binders"]
    n = raw_bs.length
    bs = Array.new(n)
    i = 0
    while i < n
      bs[i] = _decode_binder(mod_name, tt, tt_len, raw_bs[i])
      i += 1
    end
    return [4, ann, _decode_qual(b["typeName"]), _decode_qual(ct), bs]
  end
  raise DecodeFail.new(_tm("Binder"))
end

def _decode_expr(mod_name, tt, tt_len, e)
  ann = _decode_ann(mod_name, tt, tt_len, e["annotation"], true)
  et = e["type"]
  return [0, ann, _decode_qual(e["value"])] if et == "Var"
  return [1, ann, _decode_lit(mod_name, tt, tt_len, true, e["value"])] if et == "Literal"
  if et == "Constructor"
    raw_fs = e["fields"].nil? ? e["fieldNames"] : e["fields"]
    ct = e["name"].nil? ? e["constructorName"] : e["name"]
    n = raw_fs.length
    fs = Array.new(n)
    i = 0
    while i < n
      fs[i] = _str_lit(raw_fs[i])
      i += 1
    end
    return [2, ann, e["typeName"], ct, fs]
  end
  return [3, ann, _decode_expr(mod_name, tt, tt_len, e["expression"]), _str_lit(e["fieldName"])] if et == "Accessor"
  if et == "ObjectUpdate"
    raw_us = e["updates"]
    n = raw_us.length
    us = Array.new(n)
    i = 0
    while i < n
      kv = raw_us[i]
      us[i] = [_str_lit(kv[0]), _decode_expr(mod_name, tt, tt_len, kv[1])]
      i += 1
    end
    return [4, ann, _decode_expr(mod_name, tt, tt_len, e["expression"]), us]
  end
  return [5, ann, e["argument"], _decode_expr(mod_name, tt, tt_len, e["body"])] if et == "Abs"
  return [6, ann, _decode_expr(mod_name, tt, tt_len, e["abstraction"]), _decode_expr(mod_name, tt, tt_len, e["argument"])] if et == "App"
  if et == "Case"
    raw_es = e["caseExpressions"]
    ne = raw_es.length
    es = Array.new(ne)
    i = 0
    while i < ne
      es[i] = _decode_expr(mod_name, tt, tt_len, raw_es[i])
      i += 1
    end
    raw_alts = e["caseAlternatives"]
    na = raw_alts.length
    alts = Array.new(na)
    i = 0
    while i < na
      a = raw_alts[i]
      raw_bs = a["binders"]
      nb = raw_bs.length
      bs = Array.new(nb)
      j = 0
      while j < nb
        bs[j] = _decode_binder(mod_name, tt, tt_len, raw_bs[j])
        j += 1
      end
      g = if a["isGuarded"]
            raw_gs = a["expressions"]
            ng = raw_gs.length
            gs = Array.new(ng)
            k = 0
            while k < ng
              ge = raw_gs[k]
              gs[k] = [_decode_expr(mod_name, tt, tt_len, ge["guard"]), _decode_expr(mod_name, tt, tt_len, ge["expression"])]
              k += 1
            end
            [1, gs]
          else
            [0, _decode_expr(mod_name, tt, tt_len, a["expression"])]
          end
      alts[i] = [bs, g]
      i += 1
    end
    return [7, ann, es, alts]
  end
  if et == "Let"
    raw_bs = e["binds"]
    nb = raw_bs.length
    bs = Array.new(nb)
    i = 0
    while i < nb
      bs[i] = _decode_bind(mod_name, tt, tt_len, raw_bs[i])
      i += 1
    end
    return [8, ann, bs, _decode_expr(mod_name, tt, tt_len, e["expression"])]
  end
  return [9, ann, _decode_expr(mod_name, tt, tt_len, e["expression"]), tt[e["typeArgument"]]] if et == "TypeApp"
  raise DecodeFail.new(_tm("Expr"))
end

def _decode_bind(mod_name, tt, tt_len, b)
  if b["bindType"] == "NonRec"
    return [0, [_decode_ann(mod_name, tt, tt_len, b["annotation"], true), b["identifier"], _decode_expr(mod_name, tt, tt_len, b["expression"])]]
  end
  raw = b["binds"]
  n = raw.length
  bs = Array.new(n)
  i = 0
  while i < n
    item = raw[i]
    bs[i] = [_decode_ann(mod_name, tt, tt_len, item["annotation"], true), item["identifier"], _decode_expr(mod_name, tt, tt_len, item["expression"])]
    i += 1
  end
  [1, bs]
end

def _build_balanced_map(items, lo, hi)
  return [LEAF, 0, 0] if lo >= hi
  mid = (lo + hi) >> 1
  left, hl, sl = _build_balanced_map(items, lo, mid)
  right, hr, sr = _build_balanced_map(items, mid + 1, hi)
  h = 1 + (hl >= hr ? hl : hr)
  sz = 1 + sl + sr
  k, v = items[mid]
  [[1, h, sz, k, v, left, right], h, sz]
end

def decode_module_native(validate, obj)
  return [0, _tm("Object")] unless obj.is_a?(Hash)
  begin
    tt_raw = obj["typeTable"]
    tt = tt_raw.nil? ? [] : _resolve_type_table(tt_raw)
    tt_len = tt.length
    name = obj["moduleName"].join(".")
    path = obj["modulePath"]
    sp = obj["sourceSpan"]
    span = {
      "path" => path,
      "start" => { "line" => sp["start"][0], "column" => sp["start"][1] },
      "end" => { "line" => sp["end"][0], "column" => sp["end"][1] }
    }
    raw_imports = obj["imports"]
    imports = Array.new(raw_imports.length)
    i = 0
    while i < raw_imports.length
      im = raw_imports[i]
      imports[i] = [_decode_ann(name, tt, tt_len, im["annotation"], true), im["moduleName"].join(".")]
      i += 1
    end
    re_exports = []
    obj["reExports"].each do |mn, arr|
      arr.each { |ident| re_exports << [mn.to_s, ident] }
    end
    data_decls = []
    (obj["dataDecls"] || []).each do |d|
      cs = []
      d["constructors"].each do |c|
        raw_fs = c["fields"].nil? ? c["fieldTypes"] : c["fields"]
        cn = c["name"].nil? ? c["constructorName"] : c["name"]
        cs << { "name" => cn, "fields" => raw_fs.map { |fid| tt[fid] } }
      end
      dn = d["name"].nil? ? d["typeName"] : d["name"]
      dv = d["vars"].nil? ? (d["typeVars"] || []) : d["vars"]
      data_decls << { "name" => dn, "vars" => dv, "constructors" => cs }
    end
    class_decls = []
    (obj["classDecls"] || []).each do |c|
      scs = c["superclasses"].map { |s| [s["fqn"], s["args"].map { |aid| tt[aid] }] }
      ms = c["methods"].map { |m| [m["name"], tt[m["type"]]] }
      class_decls << { "name" => c["name"], "vars" => c["vars"] || [], "superclasses" => scs, "methods" => ms }
    end
    raw_decls = obj["decls"]
    decls = Array.new(raw_decls.length)
    i = 0
    while i < raw_decls.length
      decls[i] = _decode_bind(name, tt, tt_len, raw_decls[i])
      i += 1
    end
    f_anns = obj["foreignAnnotations"] || {}
    f_items = obj["foreign"].map do |ident|
      ty = f_anns.key?(ident) ? _decode_ann(name, tt, tt_len, f_anns[ident], false)["type"] : NOTHING
      [ident, ty]
    end
    f_items.sort_by! { |kv| kv[0] }
    foreign_map, _, _ = _build_balanced_map(f_items, 0, f_items.length)
    comments = obj["comments"].map { |c| c.key?("LineComment") ? [0, c["LineComment"]] : [1, c["BlockComment"]] }
    mod = {
      "name" => name,
      "path" => path,
      "span" => span,
      "imports" => imports,
      "exports" => obj["exports"],
      "reExports" => re_exports,
      "dataDecls" => data_decls,
      "classDecls" => class_decls,
      "decls" => decls,
      "foreign" => foreign_map,
      "comments" => comments
    }
  rescue DecodeFail => exc
    return [0, exc.err]
  rescue StandardError
    return nil
  end
  v_res = validate.call(mod)
  return v_res if v_res[0] == 0
  [1, mod]
end

def isNonNegativeInteger(value)
  return false if value == true || value == false
  return value >= 0 if value.is_a?(Integer)
  return value.finite? && value >= 0.0 && value.floor == value if value.is_a?(Float)
  false
end

def decodeTypeTableImpl(typeTableJson)
  [1, _resolve_type_table(typeTableJson)]
rescue DecodeFail => exc
  [0, exc.err]
rescue StandardError => exc
  [0, [0, exc.message]]
end

def decodeArrayImpl(fallback)
  ->(decoder) { ->(arr) { fallback.call(decoder).call(arr) } }
end

def decodeAnnWithUsageImpl(fallback)
  ->(moduleName) { ->(typeTable) { ->(path) { ->(j) { fallback.call(moduleName).call(typeTable).call(path).call(j) } } } }
end

def decodeModuleImpl(fallback)
  ->(validate) do
    ->(j) do
      res = decode_module_native(validate, j)
      res.nil? ? fallback.call(j) : res
    end
  end
end

::Object.const_set(:CoreFnNativeJson, self) unless ::Object.const_defined?(:CoreFnNativeJson)
