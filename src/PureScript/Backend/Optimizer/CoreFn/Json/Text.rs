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
        table_just_vals: Vec<Option<Value>>,
        table_plain_ann: Vec<Option<Value>>,
        plain_ann_no_type: Value,
        qualified_mod_cache: std::collections::HashMap<&'a [u8], Rc<Maybe>, purust_core::PurustFxBuildHasher>,
        binding_id_cache: Vec<Option<Value>>,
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
        fn new(module_name: &'a str, table_tys: &'a [Rc<ExprType>]) -> Self {
            let maybe_nothing_rc = Rc::new(Maybe::Nothing);
            let nothing = Value::ClassShared(maybe_nothing_rc.clone());
            let just = |v: Value| Value::ClassShared(Rc::new(Maybe::Just(v)));
            let meta = |m: Meta| just(Value::ClassShared(Rc::new(m)));
            let empty_span = Purs_PureScript_Backend_Optimizer_CoreFn::PureScript_Backend_Optimizer_CoreFn_emptySpan();
            let plain_ann_no_type = Value::Record_meta_sourceUsage_span_type_kw(perceus_ptr::PerceusPtr::new(
                purust_core::Record_meta_sourceUsage_span_type_kw {
                    span: Some(empty_span.clone()),
                    meta: Some(nothing.clone()),
                    type_kw: Some(nothing.clone()),
                    sourceUsage: Some(nothing.clone()),
                },
            ));
            let max_uses_just = std::array::from_fn(|i| just(mk_int(i as i64)));
            let n = table_tys.len();
            Self {
                module_name,
                table_tys,
                table_just_vals: vec![None; n],
                table_plain_ann: vec![None; n],
                plain_ann_no_type,
                qualified_mod_cache: std::collections::HashMap::with_capacity_and_hasher(
                    32,
                    purust_core::PurustFxBuildHasher::default(),
                ),
                binding_id_cache: Vec::new(),
                empty_span,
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

        #[inline]
        fn just_type(&mut self, index: usize) -> Value {
            if index >= self.table_tys.len() {
                return self.nothing.clone();
            }
            if let Some(ref cached) = self.table_just_vals[index] {
                return cached.clone();
            }
            let val = Value::ClassShared(Rc::new(Maybe::Just(Value::ClassShared(
                self.table_tys[index].clone(),
            ))));
            self.table_just_vals[index] = Some(val.clone());
            val
        }

        #[inline]
        fn plain_ann_for_type(&mut self, index: usize) -> Value {
            if index >= self.table_tys.len() {
                return self.plain_ann_no_type.clone();
            }
            if let Some(ref cached) = self.table_plain_ann[index] {
                return cached.clone();
            }
            let ty_val = self.just_type(index);
            let ann = Value::Record_meta_sourceUsage_span_type_kw(perceus_ptr::PerceusPtr::new(
                purust_core::Record_meta_sourceUsage_span_type_kw {
                    span: Some(self.empty_span.clone()),
                    meta: Some(self.nothing.clone()),
                    type_kw: Some(ty_val),
                    sourceUsage: Some(self.nothing.clone()),
                },
            ));
            self.table_plain_ann[index] = Some(ann.clone());
            ann
        }

        #[inline]
        fn binding_id(&mut self, binding_id: i64) -> Value {
            if binding_id >= 0 && (binding_id as usize) < 16384 {
                let idx = binding_id as usize;
                if idx < self.binding_id_cache.len() {
                    if let Some(ref cached) = self.binding_id_cache[idx] {
                        return cached.clone();
                    }
                } else {
                    self.binding_id_cache.resize(idx + 1, None);
                }
                let val = Value::Record_bindingId_moduleName(perceus_ptr::PerceusPtr::new(
                    purust_core::Record_bindingId_moduleName {
                        moduleName: Some(Value::String(self.module_name.to_owned())),
                        bindingId: Some(mk_int(binding_id)),
                    },
                ));
                self.binding_id_cache[idx] = Some(val.clone());
                return val;
            }
            Value::Record_bindingId_moduleName(perceus_ptr::PerceusPtr::new(
                purust_core::Record_bindingId_moduleName {
                    moduleName: Some(Value::String(self.module_name.to_owned())),
                    bindingId: Some(mk_int(binding_id)),
                },
            ))
        }

        #[inline]
        fn qualified_module(&mut self, input: TC<'a>) -> Option<Rc<Maybe>> {
            if let Some(raw) = input.raw_flat_array_bytes() {
                if let Some(cached) = self.qualified_mod_cache.get(raw) {
                    return Some(cached.clone());
                }
                let built = Rc::new(Maybe::Just(Value::String(module_name(input)?)));
                self.qualified_mod_cache.insert(raw, built.clone());
                return Some(built);
            }
            Some(Rc::new(Maybe::Just(Value::String(module_name(input)?))))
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
    fn array_of_ctx<'a, F: FnMut(&mut DecodeCtx<'a>, TC<'a>) -> Option<Value>>(ctx: &mut DecodeCtx<'a>, input: TC<'a>, mut decode: F) -> Option<Value> {
        let items = input.array()?;
        let len = items.len();
        if len == 0 {
            return Some(ctx.empty_array.clone());
        }
        let mut decoded = Vec::with_capacity(len);
        for item in items {
            decoded.push(decode(ctx, item)?);
        }
        Some(mk_array(decoded))
    }

    #[inline]
    fn optional_array<'a, F: FnMut(&mut DecodeCtx<'a>, TC<'a>) -> Option<Value>>(
        ctx: &mut DecodeCtx<'a>,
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
            TypeLam(Value, usize),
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
            empty_array: Value,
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
                    empty_array: mk_array(Vec::new()),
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
            input.for_each_field_bytes(|k, v| match k {
                b"type" => if f_type.is_none() { f_type = Some(v); },
                b"TypeVar" => if f_type_var.is_none() { f_type_var = Some(v); },
                b"fqn" => if f_fqn.is_none() { f_fqn = Some(v); },
                b"args" => if f_args.is_none() { f_args = Some(v); },
                b"constructor" => if f_constructor.is_none() { f_constructor = Some(v); },
                b"ret" => if f_ret.is_none() { f_ret = Some(v); },
                b"element" => if f_element.is_none() { f_element = Some(v); },
                b"row" => if f_row.is_none() { f_row = Some(v); },
                b"name" => if f_name.is_none() { f_name = Some(v); },
                b"value" => if f_value.is_none() { f_value = Some(v); },
                b"fields" => if f_fields.is_none() { f_fields = Some(v); },
                b"tail" => if f_tail.is_none() { f_tail = Some(v); },
                b"vars" => if f_vars.is_none() { f_vars = Some(v); },
                b"body" => if f_body.is_none() { f_body = Some(v); },
                b"constraints" => if f_constraints.is_none() { f_constraints = Some(v); },
                _ => {}
            })?;
            let tag_cow = match f_type.and_then(|v| v.as_str_cow()) {
                Some(t) => t,
                None => return Some(Ref::Ready(Rc::new(Ty::TypeVar(as_text(f_type_var?)?.into())))),
            };
            let tag = tag_cow.as_ref();
            if let Some(ty) = scalars.lookup(tag) { return Some(Ref::Ready(ty)); }
            Some(match tag {
                "Adt" => {
                    let items = f_fqn?.array()?;
                    let mut name = String::new();
                    let mut fqn_vals = Vec::with_capacity(items.len());
                    for (i, item) in items.enumerate() {
                        if i > 0 { name.push('.'); }
                        let s = as_text(item)?;
                        name.push_str(&s);
                        fqn_vals.push(Value::String(s));
                    }
                    let fqn = if fqn_vals.is_empty() { scalars.empty_array.clone() } else { mk_array(fqn_vals) };
                    Ref::Adt(name, fqn, index_array(f_args?)?)
                }
                "TypeApp" => Ref::App(as_index(f_constructor?)?, index_array(f_args?)?),
                "Func" => Ref::Func(index_array(f_args?)?, as_index(f_ret?)?),
                "Array" => Ref::Array(as_index(f_element?)?),
                "Record" => Ref::Record(as_index(f_row?)?),
                "TypeVar" => Ref::Ready(Rc::new(Ty::TypeVar(as_text(f_name?)?.into()))),
                "TypeLevelString" => Ref::Ready(Rc::new(Ty::TypeLevelString(as_text(f_value?)?.into()))),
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
                "TypeLam" => Ref::TypeLam(strings_value(f_vars?)?, as_index(f_body?)?),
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

        fn resolve_args(
            indices: &[usize],
            depth: usize,
            scalars: &ScalarTypes,
            refs: &mut [Option<Ref>],
            rows: &mut [Option<Rc<Ty>>],
            state: &mut [u8],
        ) -> Option<Value> {
            if indices.is_empty() {
                return Some(scalars.empty_array.clone());
            }
            let mut out = Vec::with_capacity(indices.len());
            for &i in indices {
                out.push(boxed(resolve_at(i, depth, scalars, refs, rows, state)?));
            }
            Some(mk_array(out))
        }

        fn resolve_at(
            idx: usize,
            depth: usize,
            scalars: &ScalarTypes,
            refs: &mut [Option<Ref>],
            rows: &mut [Option<Rc<Ty>>],
            state: &mut [u8],
        ) -> Option<Rc<Ty>> {
            if idx >= state.len() { return None; }
            match state[idx] {
                2 => return rows[idx].clone(),
                1 => return None, // Cycle detected
                _ => {}
            }
            if depth >= 256 { return None; }
            state[idx] = 1;
            let reference = refs[idx].take()?;
            let next_depth = depth + 1;
            let ty = match reference {
                Ref::Ready(ty) => ty,
                Ref::Adt(name, fqn, indices) => {
                    let resolved_args = resolve_args(&indices, next_depth, scalars, refs, rows, state)?;
                    Rc::new(Ty::ADT(name.into(), fqn, resolved_args))
                }
                Ref::App(constructor, indices) => {
                    let c = resolve_at(constructor, next_depth, scalars, refs, rows, state)?;
                    let a = resolve_args(&indices, next_depth, scalars, refs, rows, state)?;
                    Rc::new(Ty::TypeApp(c, a))
                }
                Ref::Func(indices, ret) => {
                    let a = resolve_args(&indices, next_depth, scalars, refs, rows, state)?;
                    let r = resolve_at(ret, next_depth, scalars, refs, rows, state)?;
                    Rc::new(Ty::Func(a, r))
                }
                Ref::Array(element) => {
                    let el = resolve_at(element, next_depth, scalars, refs, rows, state)?;
                    Rc::new(Ty::Array(el))
                }
                Ref::Record(row) => {
                    let r = resolve_at(row, next_depth, scalars, refs, rows, state)?;
                    Rc::new(Ty::Record(r))
                }
                Ref::Row(fields, tail) => {
                    let out = if fields.is_empty() {
                        scalars.empty_array.clone()
                    } else {
                        let mut v = Vec::with_capacity(fields.len());
                        for (name, i) in fields {
                            let ft = resolve_at(i, next_depth, scalars, refs, rows, state)?;
                            v.push(tuple(Value::String(name), boxed(ft)));
                        }
                        mk_array(v)
                    };
                    let tail = match tail {
                        None => scalars.nothing_rc.clone(),
                        Some(i) => Rc::new(Maybe::Just(boxed(resolve_at(i, next_depth, scalars, refs, rows, state)?))),
                    };
                    Rc::new(Ty::Row(out, tail))
                }
                Ref::ForAll(vars, body) => {
                    let b = resolve_at(body, next_depth, scalars, refs, rows, state)?;
                    Rc::new(Ty::ForAll(vars, b))
                }
                Ref::TypeLam(vars, body) => {
                    let b = resolve_at(body, next_depth, scalars, refs, rows, state)?;
                    Rc::new(Ty::TypeLam(vars, b))
                }
                Ref::Constrained(constraints, body) => {
                    let out = if constraints.is_empty() {
                        scalars.empty_array.clone()
                    } else {
                        let mut v = Vec::with_capacity(constraints.len());
                        for (fqn, indices) in constraints {
                            let a = resolve_args(&indices, next_depth, scalars, refs, rows, state)?;
                            v.push(tuple(fqn, a));
                        }
                        mk_array(v)
                    };
                    let b = resolve_at(body, next_depth, scalars, refs, rows, state)?;
                    Rc::new(Ty::ConstrainedType(out, b))
                }
            };
            rows[idx] = Some(ty.clone());
            state[idx] = 2;
            Some(ty)
        }

        pub(super) fn decode(input: TC) -> Option<Vec<Rc<Ty>>> {
            let scalars = ScalarTypes::new();
            let items = input.array()?;
            let len = items.len();
            let mut refs = Vec::with_capacity(len);
            for item in items {
                refs.push(Some(decode_ref(&scalars, item)?));
            }
            let mut rows: Vec<Option<Rc<Ty>>> = vec![None; len];
            let mut state: Vec<u8> = vec![0; len];
            for i in 0..len {
                if state[i] == 0 {
                    resolve_at(i, 0, &scalars, &mut refs, &mut rows, &mut state)?;
                }
            }
            let mut tys = Vec::with_capacity(len);
            for r in rows {
                tys.push(r.unwrap());
            }
            Some(tys)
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
            input.for_each_field_bytes(|k, v| match k {
                b"metaType" => if f_meta_type.is_none() { f_meta_type = Some(v); },
                b"constructorType" => if f_ctor_type.is_none() { f_ctor_type = Some(v); },
                b"identifiers" => if f_idents.is_none() { f_idents = Some(v); },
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
        fn decode_type(ctx: &mut DecodeCtx, input: TC) -> Option<Value> {
            let index = if let Some(int) = as_integer(input) {
                if int < 0 { return Some(ctx.nothing.clone()); }
                int as usize
            } else {
                let number = as_number(input)?;
                if number == 2147483648.0 { return Some(ctx.nothing.clone()); }
                return None;
            };
            Some(ctx.just_type(index))
        }

        #[inline]
        fn decode_binding_id(ctx: &mut DecodeCtx, input: TC) -> Option<Value> {
            let binding_id = as_integer(input)?;
            if binding_id < 0 { return None; }
            Some(ctx.binding_id(binding_id))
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

        fn decode_binding_usage(ctx: &mut DecodeCtx, input: TC) -> Option<Value> {
            let mut f_bid = None;
            let mut f_max = None;
            let mut f_esc = None;
            input.for_each_field_bytes(|k, v| match k {
                b"bindingId" => if f_bid.is_none() { f_bid = Some(v); },
                b"maxUses" => if f_max.is_none() { f_max = Some(v); },
                b"hasEscapingUseContext" => if f_esc.is_none() { f_esc = Some(v); },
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

        fn decode_variable_use(ctx: &mut DecodeCtx, input: TC) -> Option<Value> {
            let mut f_bid = None;
            let mut f_llu = None;
            input.for_each_field_bytes(|k, v| match k {
                b"bindingId" => if f_bid.is_none() { f_bid = Some(v); },
                b"lastLocalUse" => if f_llu.is_none() { f_llu = Some(v); },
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

        fn decode_inner<'a>(with_usage: bool, ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Value> {
            let mut f_meta = None;
            let mut f_type = None;
            let mut f_bu = None;
            let mut f_vu = None;
            input.for_each_field_bytes(|k, v| match k {
                b"meta" => if f_meta.is_none() { f_meta = Some(v); },
                b"type" => if f_type.is_none() { f_type = Some(v); },
                b"bindingUsage" => if with_usage && f_bu.is_none() { f_bu = Some(v); },
                b"variableUse" => if with_usage && f_vu.is_none() { f_vu = Some(v); },
                _ => {}
            })?;
            let has_meta = matches!(f_meta, Some(v) if !as_null(v));
            let has_bu = with_usage && matches!(f_bu, Some(v) if !as_null(v));
            let has_vu = with_usage && matches!(f_vu, Some(v) if !as_null(v));
            if !has_meta && !has_bu && !has_vu {
                return match f_type {
                    None => Some(ctx.plain_ann_no_type.clone()),
                    Some(v) if as_null(v) => Some(ctx.plain_ann_no_type.clone()),
                    Some(v) => {
                        if let Some(int) = as_integer(v) {
                            if int < 0 {
                                Some(ctx.plain_ann_no_type.clone())
                            } else {
                                Some(ctx.plain_ann_for_type(int as usize))
                            }
                        } else {
                            let number = as_number(v)?;
                            if number == 2147483648.0 {
                                Some(ctx.plain_ann_no_type.clone())
                            } else {
                                None
                            }
                        }
                    }
                };
            }
            let meta = if has_meta {
                decode_meta(ctx, f_meta.unwrap())?
            } else {
                ctx.nothing.clone()
            };
            let type_value = match f_type {
                None => ctx.nothing.clone(),
                Some(v) if as_null(v) => ctx.nothing.clone(),
                Some(v) => decode_type(ctx, v)?,
            };
            let source_usage = if has_bu || has_vu {
                let bu = if has_bu { Some(decode_binding_usage(ctx, f_bu.unwrap())?) } else { None };
                let vu = if has_vu { Some(decode_variable_use(ctx, f_vu.unwrap())?) } else { None };
                ctx.just(Value::Record_bindingUsage_variableUse(
                    perceus_ptr::PerceusPtr::new(purust_core::Record_bindingUsage_variableUse {
                        bindingUsage: Some(match bu { Some(x) => ctx.just(x), None => ctx.nothing.clone() }),
                        variableUse: Some(match vu { Some(x) => ctx.just(x), None => ctx.nothing.clone() }),
                    })))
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
        pub(super) fn decode<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Value> {
            decode_inner(true, ctx, input)
        }

        pub(super) fn decode_plain<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Value> {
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

        fn qualified<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Rc<Qualified>> {
            let mut f_mod = None;
            let mut f_id = None;
            input.for_each_field_bytes(|k, v| match k {
                b"moduleName" => if f_mod.is_none() { f_mod = Some(v); },
                b"identifier" => if f_id.is_none() { f_id = Some(v); },
                _ => {}
            })?;
            let module_rc = match f_mod {
                None => ctx.maybe_nothing_rc.clone(),
                Some(value) if as_null(value) => ctx.maybe_nothing_rc.clone(),
                Some(value) => ctx.qualified_module(value)?,
            };
            let identifier = as_text(f_id?)?;
            Some(Rc::new(Qualified::Qualified(module_rc, Value::String(identifier))))
        }

        fn literal<'a, F: FnMut(&mut DecodeCtx<'a>, TC<'a>) -> Option<Value>>(ctx: &mut DecodeCtx<'a>, input: TC<'a>, decode: F) -> Option<Rc<Literal>> {
            let mut f_tag = None;
            let mut f_val = None;
            input.for_each_field_bytes(|k, v| match k {
                b"literalType" => if f_tag.is_none() { f_tag = Some(v); },
                b"value" => if f_val.is_none() { f_val = Some(v); },
                _ => {}
            })?;
            let tag_cow = f_tag?.as_str_cow()?;
            let val = f_val?;
            let node = match tag_cow.as_ref() {
                "IntLiteral" => Literal::LitInt(as_integer(val)?),
                "NumberLiteral" => Literal::LitNumber(as_number(val)?),
                "StringLiteral" => Literal::LitString(as_text(val)?.into()),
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

        fn record<'a, F: FnMut(&mut DecodeCtx<'a>, TC<'a>) -> Option<Value>>(ctx: &mut DecodeCtx<'a>, input: TC<'a>, mut decode: F) -> Option<Value> {
            let items = input.array()?;
            if items.len() == 0 { return Some(ctx.empty_array.clone()); }
            let mut props = Vec::with_capacity(items.len());
            for item in items {
                let mut pair = item.array()?;
                let key = as_text(pair.next()?)?;
                let value = decode(ctx, pair.next()?)?;
                if pair.next().is_some() { return None; }
                props.push(box_prop(Prop::Prop(key.into(), value)));
            }
            Some(mk_array(props))
        }

        fn binder<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Rc<Binder>> {
            let mut f_ann = None;
            let mut f_tag = None;
            let mut f_ident = None;
            let mut f_lit = None;
            let mut f_type_name = None;
            let mut f_name = None;
            let mut f_ctor_name = None;
            let mut f_binders = None;
            let mut f_binder = None;
            input.for_each_field_bytes(|k, v| match k {
                b"annotation" => if f_ann.is_none() { f_ann = Some(v); },
                b"binderType" => if f_tag.is_none() { f_tag = Some(v); },
                b"identifier" => if f_ident.is_none() { f_ident = Some(v); },
                b"literal" => if f_lit.is_none() { f_lit = Some(v); },
                b"typeName" => if f_type_name.is_none() { f_type_name = Some(v); },
                b"name" => if f_name.is_none() { f_name = Some(v); },
                b"constructorName" => if f_ctor_name.is_none() { f_ctor_name = Some(v); },
                b"binders" => if f_binders.is_none() { f_binders = Some(v); },
                b"binder" => if f_binder.is_none() { f_binder = Some(v); },
                _ => {}
            })?;
            let annotation = super::purust_text_ann::decode(ctx, f_ann?)?;
            let tag_cow = f_tag?.as_str_cow()?;
            let node = match tag_cow.as_ref() {
                "NullBinder" => Binder::BinderNull(annotation),
                "VarBinder" => Binder::BinderVar(annotation, as_text(f_ident?)?.into()),
                "LiteralBinder" => {
                    let literal = literal(ctx, f_lit?, boxed_binder)?;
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
                    let binders = array_of_ctx(ctx, f_binders?, boxed_binder)?;
                    Binder::BinderConstructor(annotation, type_name, constructor, binders)
                }
                "NamedBinder" => {
                    let identifier = as_text(f_ident?)?;
                    let inner = binder(ctx, f_binder?)?;
                    Binder::BinderNamed(annotation, identifier.into(), inner)
                }
                _ => return None,
            };
            Some(Rc::new(node))
        }

        #[inline]
        fn boxed_binder<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Value> {
            Some(box_binder(binder(ctx, input)?))
        }

        fn expr<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Rc<Expr>> {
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
            input.for_each_field_bytes(|k, v| match k {
                b"annotation" => if f_ann.is_none() { f_ann = Some(v); },
                b"type" => if f_type.is_none() { f_type = Some(v); },
                b"value" => if f_value.is_none() { f_value = Some(v); },
                b"abstraction" => if f_abstraction.is_none() { f_abstraction = Some(v); },
                b"argument" => if f_argument.is_none() { f_argument = Some(v); },
                b"expression" => if f_expression.is_none() { f_expression = Some(v); },
                b"fieldName" => if f_field_name.is_none() { f_field_name = Some(v); },
                b"body" => if f_body.is_none() { f_body = Some(v); },
                b"binds" => if f_binds.is_none() { f_binds = Some(v); },
                b"caseExpressions" => if f_case_exprs.is_none() { f_case_exprs = Some(v); },
                b"caseAlternatives" => if f_case_alts.is_none() { f_case_alts = Some(v); },
                b"typeArgument" => if f_type_arg.is_none() { f_type_arg = Some(v); },
                b"typeName" => if f_type_name.is_none() { f_type_name = Some(v); },
                b"name" => if f_name.is_none() { f_name = Some(v); },
                b"constructorName" => if f_ctor_name.is_none() { f_ctor_name = Some(v); },
                b"fields" => if f_fields.is_none() { f_fields = Some(v); },
                b"fieldNames" => if f_field_names.is_none() { f_field_names = Some(v); },
                b"updates" => if f_updates.is_none() { f_updates = Some(v); },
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
                    Expr::ExprAbs(annotation, argument.into(), body)
                }
                "Literal" => {
                    let literal = literal(ctx, f_value?, boxed_expr)?;
                    Expr::ExprLit(annotation, literal)
                }
                "Accessor" => {
                    let expression = expr(ctx, f_expression?)?;
                    let field = as_text(f_field_name?)?;
                    Expr::ExprAccessor(annotation, expression, field.into())
                }
                "Case" => {
                    let expressions = array_of_ctx(ctx, f_case_exprs?, boxed_expr)?;
                    let alternatives = array_of_ctx(ctx, f_case_alts?, boxed_alternative)?;
                    Expr::ExprCase(annotation, expressions, alternatives)
                }
                "Let" => {
                    let binds = array_of_ctx(ctx, f_binds?, boxed_bind)?;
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
                    Expr::ExprConstructor(annotation, type_name.into(), constructor.into(), fields)
                }
                "ObjectUpdate" => {
                    let expression = expr(ctx, f_expression?)?;
                    let updates = record(ctx, f_updates?, boxed_expr)?;
                    Expr::ExprUpdate(annotation, expression, updates)
                }
                _ => return None,
            };
            Some(Rc::new(node))
        }

        #[inline]
        fn boxed_expr<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Value> {
            Some(box_expr(expr(ctx, input)?))
        }

        fn alternative<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Rc<CaseAlternative>> {
            let mut f_binders = None;
            let mut f_guarded = None;
            let mut f_exprs = None;
            let mut f_expr = None;
            input.for_each_field_bytes(|k, v| match k {
                b"binders" => if f_binders.is_none() { f_binders = Some(v); },
                b"isGuarded" => if f_guarded.is_none() { f_guarded = Some(v); },
                b"expressions" => if f_exprs.is_none() { f_exprs = Some(v); },
                b"expression" => if f_expr.is_none() { f_expr = Some(v); },
                _ => {}
            })?;
            let binders = array_of_ctx(ctx, f_binders?, boxed_binder)?;
            let guarded = as_bool(f_guarded?)?;
            let result = if guarded {
                let expressions = array_of_ctx(ctx, f_exprs?, boxed_guard)?;
                CaseGuard::Guarded(expressions)
            } else {
                CaseGuard::Unconditional(expr(ctx, f_expr?)?)
            };
            Some(Rc::new(CaseAlternative::CaseAlternative(binders, Rc::new(result))))
        }

        #[inline]
        fn boxed_alternative<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Value> {
            Some(box_alternative(alternative(ctx, input)?))
        }

        fn guard<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Rc<Guard>> {
            let mut f_guard = None;
            let mut f_expr = None;
            input.for_each_field_bytes(|k, v| match k {
                b"guard" => if f_guard.is_none() { f_guard = Some(v); },
                b"expression" => if f_expr.is_none() { f_expr = Some(v); },
                _ => {}
            })?;
            let condition = expr(ctx, f_guard?)?;
            let result = expr(ctx, f_expr?)?;
            Some(Rc::new(Guard::Guard(condition, result)))
        }

        #[inline]
        fn boxed_guard<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Value> {
            Some(box_guard(guard(ctx, input)?))
        }

        fn bind<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Rc<Bind>> {
            let mut f_tag = None;
            let mut f_binds = None;
            let mut f_ann = None;
            let mut f_ident = None;
            let mut f_expr = None;
            input.for_each_field_bytes(|k, v| match k {
                b"bindType" => if f_tag.is_none() { f_tag = Some(v); },
                b"binds" => if f_binds.is_none() { f_binds = Some(v); },
                b"annotation" => if f_ann.is_none() { f_ann = Some(v); },
                b"identifier" => if f_ident.is_none() { f_ident = Some(v); },
                b"expression" => if f_expr.is_none() { f_expr = Some(v); },
                _ => {}
            })?;
            let tag_cow = f_tag?.as_str_cow()?;
            let node = match tag_cow.as_ref() {
                "NonRec" => {
                    let annotation = super::purust_text_ann::decode(ctx, f_ann?)?;
                    let identifier = as_text(f_ident?)?;
                    let expression = expr(ctx, f_expr?)?;
                    Bind::NonRec(Rc::new(Binding::Binding(annotation, identifier.into(), expression)))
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
        fn boxed_bind<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Value> {
            Some(box_bind(bind(ctx, input)?))
        }

        fn binding<'a>(ctx: &mut DecodeCtx<'a>, obj: TC<'a>) -> Option<Rc<Binding>> {
            let mut f_ann = None;
            let mut f_ident = None;
            let mut f_expr = None;
            obj.for_each_field_bytes(|k, v| match k {
                b"annotation" => if f_ann.is_none() { f_ann = Some(v); },
                b"identifier" => if f_ident.is_none() { f_ident = Some(v); },
                b"expression" => if f_expr.is_none() { f_expr = Some(v); },
                _ => {}
            })?;
            let annotation = super::purust_text_ann::decode(ctx, f_ann?)?;
            let identifier = as_text(f_ident?)?;
            let expression = expr(ctx, f_expr?)?;
            Some(Rc::new(Binding::Binding(annotation, identifier.into(), expression)))
        }

        fn import<'a>(ctx: &mut DecodeCtx<'a>, input: TC<'a>) -> Option<Value> {
            let mut f_ann = None;
            let mut f_mod = None;
            input.for_each_field_bytes(|k, v| match k {
                b"annotation" => if f_ann.is_none() { f_ann = Some(v); },
                b"moduleName" => if f_mod.is_none() { f_mod = Some(v); },
                _ => {}
            })?;
            let annotation = super::purust_text_ann::decode(ctx, f_ann?)?;
            let name = module_name(f_mod?)?;
            Some(box_import(Import::Import(annotation, name.into())))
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
            let decoded = Purs_PureScript_Backend_Optimizer_CoreFn_Json::PureScript_Backend_Optimizer_CoreFn_Json_decodeSourceSpan(purust_core::PursString::from_str_slice(path), json);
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
            root.for_each_field_bytes(|k, v| match k {
                b"moduleName" => if f_mod_name.is_none() { f_mod_name = Some(v); },
                b"typeTable" => if f_type_table.is_none() { f_type_table = Some(v); },
                b"modulePath" => if f_mod_path.is_none() { f_mod_path = Some(v); },
                b"sourceSpan" => if f_source_span.is_none() { f_source_span = Some(v); },
                b"imports" => if f_imports.is_none() { f_imports = Some(v); },
                b"exports" => if f_exports.is_none() { f_exports = Some(v); },
                b"reExports" => if f_re_exports.is_none() { f_re_exports = Some(v); },
                b"dataDecls" => if f_data_decls.is_none() { f_data_decls = Some(v); },
                b"classDecls" => if f_class_decls.is_none() { f_class_decls = Some(v); },
                b"decls" => if f_decls.is_none() { f_decls = Some(v); },
                b"foreign" => if f_foreign.is_none() { f_foreign = Some(v); },
                b"foreignAnnotations" => if f_foreign_ann.is_none() { f_foreign_ann = Some(v); },
                b"comments" => if f_comments.is_none() { f_comments = Some(v); },
                _ => {}
            })?;
            let name = module_name(f_mod_name?)?;
            let table_tys = match f_type_table {
                None => Vec::new(),
                Some(value) if as_null(value) => Vec::new(),
                Some(value) => super::purust_text_table::decode(value)?,
            };
            let mut ctx = DecodeCtx::new(&name, &table_tys);
            let need_table_val = |v: Option<TC>| matches!(v, Some(x) if !as_null(x) && x.array().is_some_and(|a| a.len() > 0));
            let table_val = if need_table_val(f_data_decls) || need_table_val(f_class_decls) {
                mk_array(table_tys.iter().map(|t| Value::ClassShared(t.clone())).collect())
            } else {
                ctx.empty_array.clone()
            };
            let path = as_text(f_mod_path?)?;
            let span = source_span(&path, f_source_span?)?;
            let imports = array_of_ctx(&mut ctx, f_imports?, import)?;
            let exports = strings_value(f_exports?)?;
            let re_exports = re_exports(f_re_exports?)?;
            let data_decls = optional_array(&mut ctx, f_data_decls, |_, value| data_decl(&table_val, value))?;
            let class_decls = optional_array(&mut ctx, f_class_decls, |_, value| class_decl(&table_val, value))?;
            let decls = array_of_ctx(&mut ctx, f_decls?, boxed_bind)?;
            let foreign_idents = text_array(f_foreign?)?;
            let foreign_annotations = match f_foreign_ann {
                None => None,
                Some(value) if as_null(value) => None,
                Some(value) => Some(as_object(value)?),
            };
            let mut foreign_list = Vec::with_capacity(foreign_idents.len());
            for ident in foreign_idents {
                let type_value = match foreign_annotations.and_then(|annotations| get_field(annotations, &ident)) {
                    Some(annotation) => super::purust_text_ann::decode_plain(&mut ctx, annotation)?.get_type_kw(),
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
            let comments = array_of_ctx(&mut ctx, f_comments?, |_, value| comment(value))?;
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
