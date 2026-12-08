// Native CoreFn text decoder: parse a corefn.json document directly into the
// Module TAST on the runtime's validated offset tape, so the ordinary
// Argonaut Value tree is never materialized. The tables, annotations, module
// shell and expression body mirror Json.rs (purust_type_table, purust_ann,
// purust_module) exactly, with cursor input in place of runtime Values.
//
// Strictness contract: any unsupported shape -- an unknown tag, a wrong JSON
// type, a cycle or missing index in the type table, a key spelling that the
// generated decoders would reject -- returns None so the caller replays the
// validated PureScript decoder. Malformed input therefore keeps the exact
// parse error, error value and error precedence of parseModulePS. Cold
// structures (reExports, comments, data and class declarations, source spans)
// are materialized with PurustJsonCursor::materialize and handed to their
// existing validated generated decoders. Validation (usage) runs exactly once
// on the native module, as in Json.rs.

mod purust_text {
    use super::*;
    use std::rc::Rc;
    use purust_core::{mk_array, mk_bool, mk_int, Value};
    use Purs_Data_Maybe::Maybe;
    use Purs_PureScript_Backend_Optimizer_CoreFn::{
        Bind, Binder, Binding, CaseAlternative, CaseGuard, ConstructorType, Expr, ExprType,
        Guard, Import, Literal, Meta, Prop, Qualified,
    };

    pub(super) type TC<'a> = Purs_Data_Argonaut_Core::PurustJsonCursor<'a>;

    struct DecodeCtx<'a> {
        module_name: &'a str,
        table_tys: &'a [Rc<ExprType>],
        table_just_vals: Vec<Value>,
        empty_span: Value,
        nothing: Value,
        maybe_nothing_rc: Rc<Maybe>,
        meta_newtype: Value,
        meta_tc_ctor: Value,
        meta_foreign: Value,
        meta_where: Value,
        meta_synth_app: Value,
        bool_true_just: Value,
        bool_false_just: Value,
        max_uses_just: [Value; 9],
        empty_array: Value,
    }

    impl<'a> DecodeCtx<'a> {
        fn new(module_name: &'a str, table_tys: &'a [Rc<ExprType>], table_vals: &[Value]) -> Self {
            let maybe_nothing_rc = Rc::new(Maybe::Nothing);
            let nothing = Value::ClassShared(maybe_nothing_rc.clone());
            let just = |v: Value| Value::ClassShared(Rc::new(Maybe::Just(v)));
            let meta = |m: Meta| just(Value::ClassShared(Rc::new(m)));
            let table_just_vals = table_vals.iter().map(|v| just(v.clone())).collect();
            let max_uses_just = std::array::from_fn(|i| just(mk_int(i as i64)));
            Self {
                module_name,
                table_tys,
                table_just_vals,
                empty_span: Purs_PureScript_Backend_Optimizer_CoreFn::PureScript_Backend_Optimizer_CoreFn_emptySpan(),
                nothing,
                maybe_nothing_rc,
                meta_newtype: meta(Meta::IsNewtype),
                meta_tc_ctor: meta(Meta::IsTypeClassConstructor),
                meta_foreign: meta(Meta::IsForeign),
                meta_where: meta(Meta::IsWhere),
                meta_synth_app: meta(Meta::IsSyntheticApp),
                bool_true_just: just(mk_bool(true)),
                bool_false_just: just(mk_bool(false)),
                max_uses_just,
                empty_array: mk_array(Vec::new()),
            }
        }

        #[inline]
        fn just(&self, value: Value) -> Value {
            Value::ClassShared(Rc::new(Maybe::Just(value)))
        }
    }

    #[inline]
    fn as_object(input: TC) -> Option<TC> { (input.kind() == b'{').then_some(input) }
    #[inline]
    fn as_null(input: TC) -> bool { input.kind() == b'n' }

    #[inline]
    fn get_field<'a>(input: TC<'a>, key: &str) -> Option<TC<'a>> {
        let [value] = input.fields([key])?;
        value
    }

    #[inline(always)]
    fn as_text(input: TC) -> Option<String> {
        input.as_string()
    }

    #[inline(always)]
    fn as_number(input: TC) -> Option<f64> {
        input.as_f64()
    }

    #[inline]
    fn as_integer(input: TC) -> Option<i64> {
        input.as_i64()
    }

    #[inline]
    fn as_index(input: TC) -> Option<usize> { usize::try_from(input.as_i64()?).ok() }

    #[inline]
    fn as_bool(input: TC) -> Option<bool> {
        match input.kind() {
            b't' => Some(true),
            b'f' => Some(false),
            _ => None,
        }
    }

    #[inline]
    fn field_text(input: TC, key: &str) -> Option<String> { as_text(get_field(input, key)?) }

    fn text_array(input: TC) -> Option<Vec<String>> {
        let items = input.array()?;
        let mut out = Vec::with_capacity(items.len());
        for item in items {
            out.push(as_text(item)?);
        }
        Some(out)
    }

    fn mk_strings(values: Vec<String>) -> Value {
        mk_array(values.into_iter().map(Value::String).collect())
    }

    fn strings_value(input: TC) -> Option<Value> {
        let items = input.array()?;
        let mut out = Vec::with_capacity(items.len());
        for item in items {
            out.push(Value::String(as_text(item)?));
        }
        Some(mk_array(out))
    }

    fn index_array(input: TC) -> Option<Vec<usize>> {
        let items = input.array()?;
        let mut out = Vec::with_capacity(items.len());
        for item in items {
            out.push(as_index(item)?);
        }
        Some(out)
    }

    #[inline]
    fn array_of<'a, F: FnMut(TC<'a>) -> Option<Value>>(input: TC<'a>, mut decode: F) -> Option<Value> {
        let items = input.array()?;
        let len = items.len();
        if len == 0 {
            return Some(mk_array(Vec::new()));
        }
        let mut decoded = Vec::with_capacity(len);
        for item in items {
            decoded.push(decode(item)?);
        }
        Some(mk_array(decoded))
    }

    #[inline]
    fn array_of_ctx<'a, F: FnMut(TC<'a>) -> Option<Value>>(ctx: &DecodeCtx, input: TC<'a>, mut decode: F) -> Option<Value> {
        let items = input.array()?;
        let len = items.len();
        if len == 0 {
            return Some(ctx.empty_array.clone());
        }
        let mut decoded = Vec::with_capacity(len);
        for item in items {
            decoded.push(decode(item)?);
        }
        Some(mk_array(decoded))
    }

    #[inline]
    fn optional_array<'a, F: FnMut(TC<'a>) -> Option<Value>>(
        ctx: &DecodeCtx,
        value: Option<TC<'a>>,
        decode: F,
    ) -> Option<Value> {
        match value {
            None => Some(ctx.empty_array.clone()),
            Some(value) if as_null(value) => Some(ctx.empty_array.clone()),
            Some(value) => array_of_ctx(ctx, value, decode),
        }
    }

    fn module_name(input: TC) -> Option<String> {
        let items = input.array()?;
        let mut out = String::new();
        for (i, item) in items.enumerate() {
            if i > 0 { out.push('.'); }
            let part = item.as_str_cow()?;
            out.push_str(part.as_ref());
        }
        Some(out)
    }

    mod purust_text_table {
        use super::*;
        use Purs_PureScript_Backend_Optimizer_CoreFn::ExprType as Ty;

        enum Ref {
            Ready(Rc<Ty>),
            Adt(String, Value, Vec<usize>),
            App(usize, Vec<usize>),
            Func(Vec<usize>, usize),
            Array(usize),
            Record(usize),
            Row(Vec<(String, usize)>, Option<usize>),
            ForAll(Value, usize),
            Constrained(Vec<(Value, Vec<usize>)>, usize),
        }

        struct ScalarTypes {
            ty_int: Rc<Ty>,
            ty_number: Rc<Ty>,
            ty_string: Rc<Ty>,
            ty_char: Rc<Ty>,
            ty_boolean: Rc<Ty>,
            ty_unit: Rc<Ty>,
            ty_any: Rc<Ty>,
            nothing_rc: Rc<Maybe>,
        }

        impl ScalarTypes {
            fn new() -> Self {
                Self {
                    ty_int: Rc::new(Ty::Int),
                    ty_number: Rc::new(Ty::Number),
                    ty_string: Rc::new(Ty::String),
                    ty_char: Rc::new(Ty::Char),
                    ty_boolean: Rc::new(Ty::Boolean),
                    ty_unit: Rc::new(Ty::Unit),
                    ty_any: Rc::new(Ty::Any),
                    nothing_rc: Rc::new(Maybe::Nothing),
                }
            }
            #[inline]
            fn lookup(&self, tag: &str) -> Option<Rc<Ty>> {
                Some(match tag {
                    "Int" => self.ty_int.clone(),
                    "Number" => self.ty_number.clone(),
                    "String" => self.ty_string.clone(),
                    "Char" => self.ty_char.clone(),
                    "Boolean" => self.ty_boolean.clone(),
                    "Unit" => self.ty_unit.clone(),
                    "Any" => self.ty_any.clone(),
                    _ => return None,
                })
            }
        }

        fn decode_ref(scalars: &ScalarTypes, input: TC) -> Option<Ref> {
            if input.kind() == b'"' {
                let s = input.as_str_cow()?;
                return scalars.lookup(s.as_ref()).map(Ref::Ready);
            }
            if input.kind() != b'{' { return None; }
            let mut f_type = None;
            let mut f_type_var = None;
            let mut f_fqn = None;
            let mut f_args = None;
            let mut f_constructor = None;
            let mut f_ret = None;
            let mut f_element = None;
            let mut f_row = None;
            let mut f_name = None;
            let mut f_value = None;
            let mut f_fields = None;
            let mut f_tail = None;
            let mut f_vars = None;
            let mut f_body = None;
            let mut f_constraints = None;
            input.for_each_field(|k, v| match k {
                "type" => if f_type.is_none() { f_type = Some(v); },
                "TypeVar" => if f_type_var.is_none() { f_type_var = Some(v); },
                "fqn" => if f_fqn.is_none() { f_fqn = Some(v); },
                "args" => if f_args.is_none() { f_args = Some(v); },
                "constructor" => if f_constructor.is_none() { f_constructor = Some(v); },
                "ret" => if f_ret.is_none() { f_ret = Some(v); },
                "element" => if f_element.is_none() { f_element = Some(v); },
                "row" => if f_row.is_none() { f_row = Some(v); },
                "name" => if f_name.is_none() { f_name = Some(v); },
                "value" => if f_value.is_none() { f_value = Some(v); },
                "fields" => if f_fields.is_none() { f_fields = Some(v); },
                "tail" => if f_tail.is_none() { f_tail = Some(v); },
                "vars" => if f_vars.is_none() { f_vars = Some(v); },
                "body" => if f_body.is_none() { f_body = Some(v); },
                "constraints" => if f_constraints.is_none() { f_constraints = Some(v); },
                _ => {}
            })?;
            let tag_cow = match f_type.and_then(|v| v.as_str_cow()) {
                Some(t) => t,
                None => return Some(Ref::Ready(Rc::new(Ty::TypeVar(as_text(f_type_var?)?)))),
            };
            let tag = tag_cow.as_ref();
            if let Some(ty) = scalars.lookup(tag) { return Some(Ref::Ready(ty)); }
            Some(match tag {
                "Adt" => {
                    let names = text_array(f_fqn?)?;
                    let name = names.join(".");
                    let fqn = mk_strings(names);
                    Ref::Adt(name, fqn, index_array(f_args?)?)
                }
                "TypeApp" => Ref::App(as_index(f_constructor?)?, index_array(f_args?)?),
                "Func" => Ref::Func(index_array(f_args?)?, as_index(f_ret?)?),
                "Array" => Ref::Array(as_index(f_element?)?),
                "Record" => Ref::Record(as_index(f_row?)?),
                "TypeVar" => Ref::Ready(Rc::new(Ty::TypeVar(as_text(f_name?)?))),
                "TypeLevelString" => Ref::Ready(Rc::new(Ty::TypeLevelString(as_text(f_value?)?))),
                "Row" => {
                    let items = f_fields?.array()?;
                    let mut fields = Vec::with_capacity(items.len());
                    for item in items {
                        let [lbl, ty_f] = item.fields(["label", "type"])?;
                        fields.push((as_text(lbl?)?, as_index(ty_f?)?));
                    }
                    let tail = match f_tail {
                        None => None,
                        Some(value) if as_null(value) => None,
                        Some(value) => Some(as_index(value)?),
                    };
                    Ref::Row(fields, tail)
                }
                "ForAll" => Ref::ForAll(strings_value(f_vars?)?, as_index(f_body?)?),
                "ConstrainedType" => {
                    let items = f_constraints?.array()?;
                    let mut constraints = Vec::with_capacity(items.len());
                    for item in items {
                        let [fqn_f, args_f] = item.fields(["fqn", "args"])?;
                        constraints.push((strings_value(fqn_f?)?, index_array(args_f?)?));
                    }
                    Ref::Constrained(constraints, as_index(f_body?)?)
                }
                _ => return None,
            })
        }

        #[inline]
        fn boxed(ty: Rc<Ty>) -> Value { Value::ClassShared(ty) }
        #[inline]
        fn tuple(first: Value, second: Value) -> Value {
            Value::ClassShared(Rc::new(Purs_Data_Tuple::Tuple::Tuple(first, second)))
        }
        #[inline]
        fn get(rows: &[Option<Rc<Ty>>], index: usize) -> Option<Rc<Ty>> { rows.get(index)?.clone() }
        fn args(rows: &[Option<Rc<Ty>>], indices: &[usize]) -> Option<Value> {
            let mut out = Vec::with_capacity(indices.len());
            for &i in indices {
                out.push(boxed(get(rows, i)?));
            }
            Some(mk_array(out))
        }

        fn resolve(scalars: &ScalarTypes, reference: &Ref, rows: &[Option<Rc<Ty>>]) -> Option<Rc<Ty>> {
            Some(Rc::new(match reference {
                Ref::Ready(ty) => return Some(ty.clone()),
                Ref::Adt(name, fqn, indices) => Ty::ADT(name.clone(), fqn.clone(), args(rows, indices)?),
                Ref::App(constructor, indices) => Ty::TypeApp(get(rows, *constructor)?, args(rows, indices)?),
                Ref::Func(indices, ret) => Ty::Func(args(rows, indices)?, get(rows, *ret)?),
                Ref::Array(element) => Ty::Array(get(rows, *element)?),
                Ref::Record(row) => Ty::Record(get(rows, *row)?),
                Ref::Row(fields, tail) => {
                    let mut out = Vec::with_capacity(fields.len());
                    for (name, i) in fields {
                        out.push(tuple(Value::String(name.clone()), boxed(get(rows, *i)?)));
                    }
                    let tail = match tail {
                        None => scalars.nothing_rc.clone(),
                        Some(i) => Rc::new(Maybe::Just(boxed(get(rows, *i)?))),
                    };
                    Ty::Row(mk_array(out), tail)
                }
                Ref::ForAll(vars, body) => Ty::ForAll(vars.clone(), get(rows, *body)?),
                Ref::Constrained(constraints, body) => {
                    let mut out = Vec::with_capacity(constraints.len());
                    for (fqn, indices) in constraints {
                        out.push(tuple(fqn.clone(), args(rows, indices)?));
                    }
                    Ty::ConstrainedType(mk_array(out), get(rows, *body)?)
                }
            }))
        }

        pub(super) fn decode(input: TC) -> Option<(Vec<Rc<Ty>>, Vec<Value>)> {
            let scalars = ScalarTypes::new();
            let items = input.array()?;
            let mut refs = Vec::with_capacity(items.len());
            for item in items {
                refs.push(decode_ref(&scalars, item)?);
            }
            let mut rows: Vec<Option<Rc<Ty>>> = vec![None; refs.len()];
            let mut pending: Vec<usize> = (0..refs.len()).collect();
            while !pending.is_empty() {
                let before = pending.len();
                pending.retain(|&i| match resolve(&scalars, &refs[i], &rows) {
                    Some(ty) => { rows[i] = Some(ty); false }
                    None => true,
                });
                if pending.len() == before { return None; }
            }
            let mut tys = Vec::with_capacity(rows.len());
            let mut vals = Vec::with_capacity(rows.len());
            for r in rows {
                let ty = r.unwrap();
                vals.push(boxed(ty.clone()));
                tys.push(ty);
            }
            Some((tys, vals))
        }
    }

    mod purust_text_ann {
        use super::*;

        fn constructor_type(input: TC) -> Option<ConstructorType> {
            let s = input.as_str_cow()?;
            match s.as_ref() {
                "ProductType" => Some(ConstructorType::ProductType),
                "SumType" => Some(ConstructorType::SumType),
                _ => None,
            }
        }

        fn decode_meta(ctx: &DecodeCtx, input: TC) -> Option<Value> {
            let mut f_meta_type = None;
            let mut f_ctor_type = None;
            let mut f_idents = None;
            input.for_each_field(|k, v| match k {
                "metaType" => if f_meta_type.is_none() { f_meta_type = Some(v); },
                "constructorType" => if f_ctor_type.is_none() { f_ctor_type = Some(v); },
                "identifiers" => if f_idents.is_none() { f_idents = Some(v); },
                _ => {}
            })?;
            let tag_cow = f_meta_type?.as_str_cow()?;
            match tag_cow.as_ref() {
                "IsConstructor" => {
                    let constructor = constructor_type(f_ctor_type?)?;
                    let idents_tc = f_idents?;
                    if idents_tc.kind() != b'[' { return None; }
                    let identifiers = strings_value(idents_tc)?;
                    Some(ctx.just(Value::ClassShared(Rc::new(Meta::IsConstructor(constructor, identifiers)))))
                }
                "IsNewtype" => Some(ctx.meta_newtype.clone()),
                "IsTypeClassConstructor" => Some(ctx.meta_tc_ctor.clone()),
                "IsForeign" => Some(ctx.meta_foreign.clone()),
                "IsWhere" => Some(ctx.meta_where.clone()),
                "IsSyntheticApp" => Some(ctx.meta_synth_app.clone()),
                _ => None,
            }
        }

        #[inline]
        fn decode_type(ctx: &DecodeCtx, input: TC) -> Option<Value> {
            let index = if let Some(int) = as_integer(input) {
                if int < 0 { return Some(ctx.nothing.clone()); }
                int as usize
            } else {
                let number = as_number(input)?;
                if number == 2147483648.0 { return Some(ctx.nothing.clone()); }
                return None;
            };
            if let Some(entry) = ctx.table_just_vals.get(index) {
                Some(entry.clone())
            } else {
                Some(ctx.nothing.clone())
            }
        }

        #[inline]
        fn decode_binding_id(ctx: &DecodeCtx, input: TC) -> Option<Value> {
            let binding_id = as_integer(input)?;
            if binding_id < 0 { return None; }
            Some(Value::Record_bindingId_moduleName(perceus_ptr::PerceusPtr::new(
                purust_core::Record_bindingId_moduleName {
                    moduleName: Some(Value::String(ctx.module_name.to_owned())),
                    bindingId: Some(mk_int(binding_id)),
                })))
        }

        fn decode_max_uses(ctx: &DecodeCtx, value: Option<TC>) -> Option<Value> {
            match value {
                None => Some(ctx.nothing.clone()),
                Some(value) if as_null(value) => Some(ctx.nothing.clone()),
                Some(value) => {
                    if let Some(int) = as_integer(value) {
                        if int < 0 { return None; }
                        if let Some(cached) = ctx.max_uses_just.get(int as usize) {
                            return Some(cached.clone());
                        }
                        return Some(ctx.just(mk_int(int)));
                    }
                    let number = as_number(value)?;
                    if !(number.is_finite() && number >= 0.0 && number.fract() == 0.0) {
                        return None;
                    }
                    Some(ctx.nothing.clone())
                }
            }
        }

        #[inline]
        fn decode_escaping_use_context(ctx: &DecodeCtx, value: Option<TC>) -> Option<Value> {
            match value {
                None => Some(ctx.nothing.clone()),
                Some(value) if as_null(value) => Some(ctx.nothing.clone()),
                Some(value) => match as_bool(value)? {
                    true => Some(ctx.bool_true_just.clone()),
                    false => Some(ctx.bool_false_just.clone()),
                },
            }
        }

        #[inline]
        fn decode_last_local_use(ctx: &DecodeCtx, value: Option<TC>) -> Option<Value> {
            match value {
                None => Some(ctx.nothing.clone()),
                Some(value) if as_null(value) => Some(ctx.nothing.clone()),
                Some(value) => match as_bool(value) {
                    Some(true) => Some(ctx.bool_true_just.clone()),
                    _ => None,
                },
            }
        }

        fn decode_binding_usage(ctx: &DecodeCtx, input: TC) -> Option<Value> {
            let mut f_bid = None;
            let mut f_max = None;
            let mut f_esc = None;
            input.for_each_field(|k, v| match k {
                "bindingId" => if f_bid.is_none() { f_bid = Some(v); },
                "maxUses" => if f_max.is_none() { f_max = Some(v); },
                "hasEscapingUseContext" => if f_esc.is_none() { f_esc = Some(v); },
                _ => {}
            })?;
            let binding = decode_binding_id(ctx, f_bid?)?;
            let max_uses = decode_max_uses(ctx, f_max)?;
            let escaping = decode_escaping_use_context(ctx, f_esc)?;
            Some(Value::Record_binding_hasEscapingUseContext_maxUses(perceus_ptr::PerceusPtr::new(
                purust_core::Record_binding_hasEscapingUseContext_maxUses {
                    binding: Some(binding),
                    maxUses: Some(max_uses),
                    hasEscapingUseContext: Some(escaping),
                })))
        }

        fn decode_variable_use(ctx: &DecodeCtx, input: TC) -> Option<Value> {
            let mut f_bid = None;
            let mut f_llu = None;
            input.for_each_field(|k, v| match k {
                "bindingId" => if f_bid.is_none() { f_bid = Some(v); },
                "lastLocalUse" => if f_llu.is_none() { f_llu = Some(v); },
                _ => {}
            })?;
            let binding = decode_binding_id(ctx, f_bid?)?;
            let last_local_use = decode_last_local_use(ctx, f_llu)?;
            Some(Value::Record_binding_lastLocalUse(perceus_ptr::PerceusPtr::new(
                purust_core::Record_binding_lastLocalUse {
                    binding: Some(binding),
                    lastLocalUse: Some(last_local_use),
                })))
        }

        fn decode_inner(with_usage: bool, ctx: &DecodeCtx, input: TC) -> Option<Value> {
            let mut f_meta = None;
            let mut f_type = None;
            let mut f_bu = None;
            let mut f_vu = None;
            input.for_each_field(|k, v| match k {
                "meta" => if f_meta.is_none() { f_meta = Some(v); },
                "type" => if f_type.is_none() { f_type = Some(v); },
                "bindingUsage" => if with_usage && f_bu.is_none() { f_bu = Some(v); },
                "variableUse" => if with_usage && f_vu.is_none() { f_vu = Some(v); },
                _ => {}
            })?;
            let meta = match f_meta {
                None => ctx.nothing.clone(),
                Some(v) if as_null(v) => ctx.nothing.clone(),
                Some(v) => decode_meta(ctx, v)?,
            };
            let type_value = match f_type {
                None => ctx.nothing.clone(),
                Some(v) if as_null(v) => ctx.nothing.clone(),
                Some(v) => decode_type(ctx, v)?,
            };
            let source_usage = if with_usage {
                let bu = match f_bu {
                    None => None,
                    Some(v) if as_null(v) => None,
                    Some(v) => Some(decode_binding_usage(ctx, v)?),
                };
                let vu = match f_vu {
                    None => None,
                    Some(v) if as_null(v) => None,
                    Some(v) => Some(decode_variable_use(ctx, v)?),
                };
                match (bu, vu) {
                    (None, None) => ctx.nothing.clone(),
                    (bu, vu) => ctx.just(Value::Record_bindingUsage_variableUse(
                        perceus_ptr::PerceusPtr::new(purust_core::Record_bindingUsage_variableUse {
                            bindingUsage: Some(match bu { Some(x) => ctx.just(x), None => ctx.nothing.clone() }),
                            variableUse: Some(match vu { Some(x) => ctx.just(x), None => ctx.nothing.clone() }),
                        }))),
                }
            } else {
                ctx.nothing.clone()
            };
            Some(Value::Record_meta_sourceUsage_span_type_kw(perceus_ptr::PerceusPtr::new(
                purust_core::Record_meta_sourceUsage_span_type_kw {
                    span: Some(ctx.empty_span.clone()),
                    meta: Some(meta),
                    type_kw: Some(type_value),
                    sourceUsage: Some(source_usage),
                })))
        }

        #[inline]
        pub(super) fn decode(ctx: &DecodeCtx, input: TC) -> Option<Value> {
            decode_inner(true, ctx, input)
        }

        pub(super) fn decode_plain(ctx: &DecodeCtx, input: TC) -> Option<Value> {
            decode_inner(false, ctx, input)
        }
    }

    mod purust_text_module {
        use super::*;

        #[inline]
        fn box_expr(node: Rc<Expr>) -> Value { Value::ClassShared(node) }
        #[inline]
        fn box_binder(node: Rc<Binder>) -> Value { Value::ClassShared(node) }
        #[inline]
        fn box_bind(node: Rc<Bind>) -> Value { Value::ClassShared(node) }
        #[inline]
        fn box_binding(node: Rc<Binding>) -> Value { Value::ClassShared(node) }
        #[inline]
        fn box_alternative(node: Rc<CaseAlternative>) -> Value { Value::ClassShared(node) }
        #[inline]
        fn box_guard(node: Rc<Guard>) -> Value { Value::ClassShared(node) }
        #[inline]
        fn box_prop(node: Prop) -> Value { Value::ClassShared(Rc::new(node)) }
        #[inline]
        fn box_import(node: Import) -> Value { Value::ClassShared(Rc::new(node)) }

        fn qualified(ctx: &DecodeCtx, input: TC) -> Option<Rc<Qualified>> {
            let mut f_mod = None;
            let mut f_id = None;
            input.for_each_field(|k, v| match k {
                "moduleName" => if f_mod.is_none() { f_mod = Some(v); },
                "identifier" => if f_id.is_none() { f_id = Some(v); },
                _ => {}
            })?;
            let module_rc = match f_mod {
                None => ctx.maybe_nothing_rc.clone(),
                Some(value) if as_null(value) => ctx.maybe_nothing_rc.clone(),
                Some(value) => Rc::new(Maybe::Just(Value::String(module_name(value)?))),
            };
            let identifier = as_text(f_id?)?;
            Some(Rc::new(Qualified::Qualified(module_rc, Value::String(identifier))))
        }

        fn literal<'a, F: FnMut(TC<'a>) -> Option<Value>>(ctx: &DecodeCtx, input: TC<'a>, decode: F) -> Option<Rc<Literal>> {
            let mut f_tag = None;
            let mut f_val = None;
            input.for_each_field(|k, v| match k {
                "literalType" => if f_tag.is_none() { f_tag = Some(v); },
                "value" => if f_val.is_none() { f_val = Some(v); },
                _ => {}
            })?;
            let tag_cow = f_tag?.as_str_cow()?;
            let val = f_val?;
            let node = match tag_cow.as_ref() {
                "IntLiteral" => Literal::LitInt(as_integer(val)?),
                "NumberLiteral" => Literal::LitNumber(as_number(val)?),
                "StringLiteral" => Literal::LitString(as_text(val)?),
                "CharLiteral" => {
                    let text = val.as_str_cow()?;
                    let mut units = text.chars();
                    let character = units.next()?;
                    if units.next().is_some() { return None; }
                    Literal::LitChar(character)
                }
                "BooleanLiteral" => Literal::LitBoolean(as_bool(val)?),
                "ArrayLiteral" => Literal::LitArray(array_of_ctx(ctx, val, decode)?),
                "ObjectLiteral" => Literal::LitRecord(record(ctx, val, decode)?),
                _ => return None,
            };
            Some(Rc::new(node))
        }

        fn record<'a, F: FnMut(TC<'a>) -> Option<Value>>(ctx: &DecodeCtx, input: TC<'a>, mut decode: F) -> Option<Value> {
            let items = input.array()?;
            if items.len() == 0 { return Some(ctx.empty_array.clone()); }
            let mut props = Vec::with_capacity(items.len());
            for item in items {
                let mut pair = item.array()?;
                let key = as_text(pair.next()?)?;
                let value = decode(pair.next()?)?;
                if pair.next().is_some() { return None; }
                props.push(box_prop(Prop::Prop(key, value)));
            }
            Some(mk_array(props))
        }

        fn binder<'a>(ctx: &DecodeCtx, input: TC<'a>) -> Option<Rc<Binder>> {
            let mut f_ann = None;
            let mut f_tag = None;
            let mut f_ident = None;
            let mut f_lit = None;
            let mut f_type_name = None;
            let mut f_name = None;
            let mut f_ctor_name = None;
            let mut f_binders = None;
            let mut f_binder = None;
            input.for_each_field(|k, v| match k {
                "annotation" => if f_ann.is_none() { f_ann = Some(v); },
                "binderType" => if f_tag.is_none() { f_tag = Some(v); },
                "identifier" => if f_ident.is_none() { f_ident = Some(v); },
                "literal" => if f_lit.is_none() { f_lit = Some(v); },
                "typeName" => if f_type_name.is_none() { f_type_name = Some(v); },
                "name" => if f_name.is_none() { f_name = Some(v); },
                "constructorName" => if f_ctor_name.is_none() { f_ctor_name = Some(v); },
                "binders" => if f_binders.is_none() { f_binders = Some(v); },
                "binder" => if f_binder.is_none() { f_binder = Some(v); },
                _ => {}
            })?;
            let annotation = super::purust_text_ann::decode(ctx, f_ann?)?;
            let tag_cow = f_tag?.as_str_cow()?;
            let node = match tag_cow.as_ref() {
                "NullBinder" => Binder::BinderNull(annotation),
                "VarBinder" => Binder::BinderVar(annotation, as_text(f_ident?)?),
                "LiteralBinder" => {
                    let literal = literal(ctx, f_lit?, |inner| boxed_binder(ctx, inner))?;
                    Binder::BinderLit(annotation, literal)
                }
                "ConstructorBinder" => {
                    let type_name = qualified(ctx, f_type_name?)?;
                    let constructor = match f_name {
                        Some(name) => match qualified(ctx, name) {
                            Some(constructor) => constructor,
                            None => qualified(ctx, f_ctor_name?)?,
                        },
                        None => qualified(ctx, f_ctor_name?)?,
                    };
                    let binders = array_of_ctx(ctx, f_binders?, |inner| boxed_binder(ctx, inner))?;
                    Binder::BinderConstructor(annotation, type_name, constructor, binders)
                }
                "NamedBinder" => {
                    let identifier = as_text(f_ident?)?;
                    let inner = binder(ctx, f_binder?)?;
                    Binder::BinderNamed(annotation, identifier, inner)
                }
                _ => return None,
            };
            Some(Rc::new(node))
        }

        #[inline]
        fn boxed_binder(ctx: &DecodeCtx, input: TC) -> Option<Value> {
            Some(box_binder(binder(ctx, input)?))
        }

        fn expr<'a>(ctx: &DecodeCtx, input: TC<'a>) -> Option<Rc<Expr>> {
            let mut f_ann = None;
            let mut f_type = None;
            let mut f_value = None;
            let mut f_abstraction = None;
            let mut f_argument = None;
            let mut f_expression = None;
            let mut f_field_name = None;
            let mut f_body = None;
            let mut f_binds = None;
            let mut f_case_exprs = None;
            let mut f_case_alts = None;
            let mut f_type_arg = None;
            let mut f_type_name = None;
            let mut f_name = None;
            let mut f_ctor_name = None;
            let mut f_fields = None;
            let mut f_field_names = None;
            let mut f_updates = None;
            input.for_each_field(|k, v| match k {
                "annotation" => if f_ann.is_none() { f_ann = Some(v); },
                "type" => if f_type.is_none() { f_type = Some(v); },
                "value" => if f_value.is_none() { f_value = Some(v); },
                "abstraction" => if f_abstraction.is_none() { f_abstraction = Some(v); },
                "argument" => if f_argument.is_none() { f_argument = Some(v); },
                "expression" => if f_expression.is_none() { f_expression = Some(v); },
                "fieldName" => if f_field_name.is_none() { f_field_name = Some(v); },
                "body" => if f_body.is_none() { f_body = Some(v); },
                "binds" => if f_binds.is_none() { f_binds = Some(v); },
                "caseExpressions" => if f_case_exprs.is_none() { f_case_exprs = Some(v); },
                "caseAlternatives" => if f_case_alts.is_none() { f_case_alts = Some(v); },
                "typeArgument" => if f_type_arg.is_none() { f_type_arg = Some(v); },
                "typeName" => if f_type_name.is_none() { f_type_name = Some(v); },
                "name" => if f_name.is_none() { f_name = Some(v); },
                "constructorName" => if f_ctor_name.is_none() { f_ctor_name = Some(v); },
                "fields" => if f_fields.is_none() { f_fields = Some(v); },
                "fieldNames" => if f_field_names.is_none() { f_field_names = Some(v); },
                "updates" => if f_updates.is_none() { f_updates = Some(v); },
                _ => {}
            })?;
            let annotation = super::purust_text_ann::decode(ctx, f_ann?)?;
            let tag_cow = f_type?.as_str_cow()?;
            let node = match tag_cow.as_ref() {
                "Var" => Expr::ExprVar(annotation, qualified(ctx, f_value?)?),
                "App" => {
                    let abstraction = expr(ctx, f_abstraction?)?;
                    let argument = expr(ctx, f_argument?)?;
                    Expr::ExprApp(annotation, abstraction, argument)
                }
                "TypeApp" => {
                    let expression = expr(ctx, f_expression?)?;
                    let type_argument = as_integer(f_type_arg?)?;
                    if type_argument < 0 { return None; }
                    let ty = ctx.table_tys.get(type_argument as usize)?.clone();
                    Expr::ExprTypeApp(annotation, expression, ty)
                }
                "Abs" => {
                    let argument = as_text(f_argument?)?;
                    let body = expr(ctx, f_body?)?;
                    Expr::ExprAbs(annotation, argument, body)
                }
                "Literal" => {
                    let literal = literal(ctx, f_value?, |inner| boxed_expr(ctx, inner))?;
                    Expr::ExprLit(annotation, literal)
                }
                "Accessor" => {
                    let expression = expr(ctx, f_expression?)?;
                    let field = as_text(f_field_name?)?;
                    Expr::ExprAccessor(annotation, expression, field)
                }
                "Case" => {
                    let expressions = array_of_ctx(ctx, f_case_exprs?, |inner| boxed_expr(ctx, inner))?;
                    let alternatives = array_of_ctx(ctx, f_case_alts?, |inner| boxed_alternative(ctx, inner))?;
                    Expr::ExprCase(annotation, expressions, alternatives)
                }
                "Let" => {
                    let binds = array_of_ctx(ctx, f_binds?, |inner| boxed_bind(ctx, inner))?;
                    let body = expr(ctx, f_expression?)?;
                    Expr::ExprLet(annotation, binds, body)
                }
                "Constructor" => {
                    let type_name = as_text(f_type_name?)?;
                    let constructor = match f_name {
                        Some(name) => match as_text(name) {
                            Some(constructor) => constructor,
                            None => as_text(f_ctor_name?)?,
                        },
                        None => as_text(f_ctor_name?)?,
                    };
                    let fields = match f_fields {
                        Some(fields) => match strings_value(fields) {
                            Some(fields) => fields,
                            None => strings_value(f_field_names?)?,
                        },
                        None => strings_value(f_field_names?)?,
                    };
                    Expr::ExprConstructor(annotation, type_name, constructor, fields)
                }
                "ObjectUpdate" => {
                    let expression = expr(ctx, f_expression?)?;
                    let updates = record(ctx, f_updates?, |inner| boxed_expr(ctx, inner))?;
                    Expr::ExprUpdate(annotation, expression, updates)
                }
                _ => return None,
            };
            Some(Rc::new(node))
        }

        #[inline]
        fn boxed_expr(ctx: &DecodeCtx, input: TC) -> Option<Value> {
            Some(box_expr(expr(ctx, input)?))
        }

        fn alternative<'a>(ctx: &DecodeCtx, input: TC<'a>) -> Option<Rc<CaseAlternative>> {
            let mut f_binders = None;
            let mut f_guarded = None;
            let mut f_exprs = None;
            let mut f_expr = None;
            input.for_each_field(|k, v| match k {
                "binders" => if f_binders.is_none() { f_binders = Some(v); },
                "isGuarded" => if f_guarded.is_none() { f_guarded = Some(v); },
                "expressions" => if f_exprs.is_none() { f_exprs = Some(v); },
                "expression" => if f_expr.is_none() { f_expr = Some(v); },
                _ => {}
            })?;
            let binders = array_of_ctx(ctx, f_binders?, |inner| boxed_binder(ctx, inner))?;
            let guarded = as_bool(f_guarded?)?;
            let result = if guarded {
                let expressions = array_of_ctx(ctx, f_exprs?, |inner| boxed_guard(ctx, inner))?;
                CaseGuard::Guarded(expressions)
            } else {
                CaseGuard::Unconditional(expr(ctx, f_expr?)?)
            };
            Some(Rc::new(CaseAlternative::CaseAlternative(binders, Rc::new(result))))
        }

        #[inline]
        fn boxed_alternative(ctx: &DecodeCtx, input: TC) -> Option<Value> {
            Some(box_alternative(alternative(ctx, input)?))
        }

        fn guard<'a>(ctx: &DecodeCtx, input: TC<'a>) -> Option<Rc<Guard>> {
            let mut f_guard = None;
            let mut f_expr = None;
            input.for_each_field(|k, v| match k {
                "guard" => if f_guard.is_none() { f_guard = Some(v); },
                "expression" => if f_expr.is_none() { f_expr = Some(v); },
                _ => {}
            })?;
            let condition = expr(ctx, f_guard?)?;
            let result = expr(ctx, f_expr?)?;
            Some(Rc::new(Guard::Guard(condition, result)))
        }

        #[inline]
        fn boxed_guard(ctx: &DecodeCtx, input: TC) -> Option<Value> {
            Some(box_guard(guard(ctx, input)?))
        }

        fn bind<'a>(ctx: &DecodeCtx, input: TC<'a>) -> Option<Rc<Bind>> {
            let mut f_tag = None;
            let mut f_binds = None;
            let mut f_ann = None;
            let mut f_ident = None;
            let mut f_expr = None;
            input.for_each_field(|k, v| match k {
                "bindType" => if f_tag.is_none() { f_tag = Some(v); },
                "binds" => if f_binds.is_none() { f_binds = Some(v); },
                "annotation" => if f_ann.is_none() { f_ann = Some(v); },
                "identifier" => if f_ident.is_none() { f_ident = Some(v); },
                "expression" => if f_expr.is_none() { f_expr = Some(v); },
                _ => {}
            })?;
            let tag_cow = f_tag?.as_str_cow()?;
            let node = match tag_cow.as_ref() {
                "NonRec" => {
                    let annotation = super::purust_text_ann::decode(ctx, f_ann?)?;
                    let identifier = as_text(f_ident?)?;
                    let expression = expr(ctx, f_expr?)?;
                    Bind::NonRec(Rc::new(Binding::Binding(annotation, identifier, expression)))
                }
                "Rec" => {
                    let items = f_binds?.array()?;
                    let mut binds = Vec::with_capacity(items.len());
                    for item in items {
                        binds.push(box_binding(binding(ctx, item)?));
                    }
                    Bind::Rec(mk_array(binds))
                }
                _ => return None,
            };
            Some(Rc::new(node))
        }

        #[inline]
        fn boxed_bind(ctx: &DecodeCtx, input: TC) -> Option<Value> {
            Some(box_bind(bind(ctx, input)?))
        }

        fn binding<'a>(ctx: &DecodeCtx, obj: TC<'a>) -> Option<Rc<Binding>> {
            let mut f_ann = None;
            let mut f_ident = None;
            let mut f_expr = None;
            obj.for_each_field(|k, v| match k {
                "annotation" => if f_ann.is_none() { f_ann = Some(v); },
                "identifier" => if f_ident.is_none() { f_ident = Some(v); },
                "expression" => if f_expr.is_none() { f_expr = Some(v); },
                _ => {}
            })?;
            let annotation = super::purust_text_ann::decode(ctx, f_ann?)?;
            let identifier = as_text(f_ident?)?;
            let expression = expr(ctx, f_expr?)?;
            Some(Rc::new(Binding::Binding(annotation, identifier, expression)))
        }

        fn import<'a>(ctx: &DecodeCtx, input: TC<'a>) -> Option<Value> {
            let mut f_ann = None;
            let mut f_mod = None;
            input.for_each_field(|k, v| match k {
                "annotation" => if f_ann.is_none() { f_ann = Some(v); },
                "moduleName" => if f_mod.is_none() { f_mod = Some(v); },
                _ => {}
            })?;
            let annotation = super::purust_text_ann::decode(ctx, f_ann?)?;
            let name = module_name(f_mod?)?;
            Some(box_import(Import::Import(annotation, name)))
        }

        fn cold(value: Rc<Purs_Data_Either::Either>) -> Option<Value> {
            match value.as_ref() {
                Purs_Data_Either::Either::Right(payload) => Some(payload.clone()),
                Purs_Data_Either::Either::Left(_) => None,
            }
        }

        fn re_exports(input: TC) -> Option<Value> {
            let json = input.materialize()?;
            cold(Purs_PureScript_Backend_Optimizer_CoreFn_Json::PureScript_Backend_Optimizer_CoreFn_Json_decodeReExports(json))
        }

        fn comment(input: TC) -> Option<Value> {
            let json = input.materialize()?;
            cold(Purs_PureScript_Backend_Optimizer_CoreFn_Json::PureScript_Backend_Optimizer_CoreFn_Json_decodeComment(json))
        }

        fn data_decl(table: &Value, input: TC) -> Option<Value> {
            let json = input.materialize()?;
            cold(Purs_PureScript_Backend_Optimizer_CoreFn_Json::PureScript_Backend_Optimizer_CoreFn_Json_decodeDataDecl(table.clone(), json))
        }

        fn class_decl(table: &Value, input: TC) -> Option<Value> {
            let json = input.materialize()?;
            cold(Purs_PureScript_Backend_Optimizer_CoreFn_Json::PureScript_Backend_Optimizer_CoreFn_Json_decodeClassDecl(table.clone(), json))
        }

        fn source_span(path: &str, input: TC) -> Option<Value> {
            let json = input.materialize()?;
            let decoded = Purs_PureScript_Backend_Optimizer_CoreFn_Json::PureScript_Backend_Optimizer_CoreFn_Json_decodeSourceSpan(path.to_owned(), json);
            match decoded.as_ref() {
                Purs_Data_Either::Either::Right(span) => Some(span.clone()),
                Purs_Data_Either::Either::Left(_) => None,
            }
        }

        pub(super) fn decode(root: TC) -> Option<Value> {
            let mut f_mod_name = None;
            let mut f_type_table = None;
            let mut f_mod_path = None;
            let mut f_source_span = None;
            let mut f_imports = None;
            let mut f_exports = None;
            let mut f_re_exports = None;
            let mut f_data_decls = None;
            let mut f_class_decls = None;
            let mut f_decls = None;
            let mut f_foreign = None;
            let mut f_foreign_ann = None;
            let mut f_comments = None;
            root.for_each_field(|k, v| match k {
                "moduleName" => if f_mod_name.is_none() { f_mod_name = Some(v); },
                "typeTable" => if f_type_table.is_none() { f_type_table = Some(v); },
                "modulePath" => if f_mod_path.is_none() { f_mod_path = Some(v); },
                "sourceSpan" => if f_source_span.is_none() { f_source_span = Some(v); },
                "imports" => if f_imports.is_none() { f_imports = Some(v); },
                "exports" => if f_exports.is_none() { f_exports = Some(v); },
                "reExports" => if f_re_exports.is_none() { f_re_exports = Some(v); },
                "dataDecls" => if f_data_decls.is_none() { f_data_decls = Some(v); },
                "classDecls" => if f_class_decls.is_none() { f_class_decls = Some(v); },
                "decls" => if f_decls.is_none() { f_decls = Some(v); },
                "foreign" => if f_foreign.is_none() { f_foreign = Some(v); },
                "foreignAnnotations" => if f_foreign_ann.is_none() { f_foreign_ann = Some(v); },
                "comments" => if f_comments.is_none() { f_comments = Some(v); },
                _ => {}
            })?;
            let name = module_name(f_mod_name?)?;
            let (table_tys, table_vals) = match f_type_table {
                None => (Vec::new(), Vec::new()),
                Some(value) if as_null(value) => (Vec::new(), Vec::new()),
                Some(value) => super::purust_text_table::decode(value)?,
            };
            let ctx = DecodeCtx::new(&name, &table_tys, &table_vals);
            let table_val = mk_array(table_vals);
            let path = as_text(f_mod_path?)?;
            let span = source_span(&path, f_source_span?)?;
            let imports = array_of_ctx(&ctx, f_imports?, |value| import(&ctx, value))?;
            let exports = strings_value(f_exports?)?;
            let re_exports = re_exports(f_re_exports?)?;
            let data_decls = optional_array(&ctx, f_data_decls, |value| data_decl(&table_val, value))?;
            let class_decls = optional_array(&ctx, f_class_decls, |value| class_decl(&table_val, value))?;
            let decls = array_of_ctx(&ctx, f_decls?, |value| boxed_bind(&ctx, value))?;
            let foreign_idents = text_array(f_foreign?)?;
            let foreign_annotations = match f_foreign_ann {
                None => None,
                Some(value) if as_null(value) => None,
                Some(value) => Some(as_object(value)?),
            };
            let mut foreign_list = Vec::with_capacity(foreign_idents.len());
            for ident in foreign_idents {
                let type_value = match foreign_annotations.and_then(|annotations| get_field(annotations, &ident)) {
                    Some(annotation) => super::purust_text_ann::decode_plain(&ctx, annotation)?.get_type_kw(),
                    None => ctx.nothing.clone(),
                };
                foreign_list.push(Value::ClassShared(Rc::new(Purs_Data_Tuple::Tuple::Tuple(
                    Value::String(ident), type_value))));
            }
            let foreign = Purs_Data_Map_Internal::Data_Map_Internal_fromFoldable(
                Purs_Data_Ord::Data_Ord_ordString(),
                Purs_Data_Foldable::Data_Foldable_foldableArray(),
                mk_array(foreign_list),
            );
            let comments = array_of_ctx(&ctx, f_comments?, |value| comment(value))?;
            Some(Value::Record_classDecls_comments_dataDecls_decls_exports_foreign_imports_name_path_reExports_span(
                perceus_ptr::PerceusPtr::new(
                    purust_core::Record_classDecls_comments_dataDecls_decls_exports_foreign_imports_name_path_reExports_span {
                        name: Some(Value::String(name)),
                        path: Some(Value::String(path)),
                        span: Some(span),
                        imports: Some(imports),
                        exports: Some(exports),
                        reExports: Some(re_exports),
                        dataDecls: Some(data_decls),
                        classDecls: Some(class_decls),
                        decls: Some(decls),
                        foreign: Some(Value::ClassShared(foreign)),
                        comments: Some(comments),
                        ..Default::default()
                    })))
        }
    }

    pub(super) fn parse(
        text: &str,
        validate: &Func1<Value, Rc<Purs_Data_Either::Either>>,
        print_error: &Func1<Rc<Purs_Data_Argonaut_Decode_Error::JsonDecodeError>, String>,
    ) -> Option<Rc<Purs_Data_Either::Either>> {
        let document = Purs_Data_Argonaut_Core::PurustJsonDocument::parse(text)?;
        let module = purust_text_module::decode(document.root())?;
        match validate(module.clone()).as_ref() {
            Purs_Data_Either::Either::Left(error) => {
                let error = error.unwrap_class_shared::<Purs_Data_Argonaut_Decode_Error::JsonDecodeError>();
                Some(Rc::new(Purs_Data_Either::Either::Left(Value::String(print_error(error)))))
            }
            Purs_Data_Either::Either::Right(_) => {
                Some(Rc::new(Purs_Data_Either::Either::Right(module)))
            }
        }
    }
}

pub fn PureScript_Backend_Optimizer_CoreFn_Json_Text_parseModuleTextImpl(
    fallback: Func1<String, std::rc::Rc<Purs_Data_Either::Either>>,
    validate: Func1<Value, std::rc::Rc<Purs_Data_Either::Either>>,
    print_error: Func1<std::rc::Rc<Purs_Data_Argonaut_Decode_Error::JsonDecodeError>, String>,
    text: String,
) -> std::rc::Rc<Purs_Data_Either::Either> {
    if let Some(result) = purust_text::parse(&text, &validate, &print_error) {
        return result;
    }
    fallback(text)
}
