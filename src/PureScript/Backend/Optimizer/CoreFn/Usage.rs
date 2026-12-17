// Native source-usage validator: the PureScript traversal, lexical scopes,
// global binding ledger and exact first error are reproduced directly on the
// decoder's runtime representation. Unsupported or malformed internal shapes
// delegate to the PureScript implementation passed as `fallback`, and counts,
// proofs and other metadata are never read or recomputed.

use std::collections::HashSet;
use std::rc::Rc;
use Purs_Data_Argonaut_Decode_Error::JsonDecodeError;
use Purs_Data_Either::Either;
use Purs_Data_Maybe::Maybe;
use Purs_PureScript_Backend_Optimizer_CoreFn::{
    Bind, Binder, Binding, CaseAlternative, CaseGuard, Expr, Guard, Import, Literal, Prop,
    Qualified,
};

enum PurustUsageError {
    Malformed,
    Usage(&'static str),
}

// Borrowed source-binding identity: every registered binding must belong to
// the current module, so the ledger only needs the binding_id (fast bitset for
// typical IDs, HashSet fallback for large IDs).
struct PurustUsageLocal<'a> {
    ident: &'a str,
    binding_id: Option<i64>,
}

struct PurustUsageChecker<'a> {
    module_name: &'a str,
    seen_bits: Vec<u64>,
    seen_large: HashSet<i64>,
    scopes: Vec<PurustUsageLocal<'a>>,
}

#[inline]
fn purust_usage_class<T: std::any::Any + 'static>(value: &Value) -> Option<&T> {
    match value.resolve() {
        Value::FastPerceus(payload) => payload.downcast_ref::<T>(),
        Value::FastClass(payload) => payload.downcast_ref::<T>(),
        Value::ClassShared(payload) => payload.downcast_ref::<T>(),
        Value::Class(payload) => payload
            .downcast_ref::<Rc<T>>()
            .map(|node| &**node),
        _ => None,
    }
}

#[inline]
fn purust_usage_node<T: std::any::Any + 'static>(value: &Value) -> Result<&T, PurustUsageError> {
    purust_usage_class::<T>(value).ok_or(PurustUsageError::Malformed)
}

#[inline]
fn purust_usage_maybe(value: &Value) -> Option<Option<&Value>> {
    let maybe = purust_usage_class::<Maybe>(value)?;
    Some(match maybe {
        Maybe::Nothing => None,
        Maybe::Just(item) => Some(item),
    })
}

#[inline]
fn purust_usage_array<'a>(value: &'a Value) -> Result<&'a [Value], PurustUsageError> {
    match value.resolve() {
        Value::Array(items) => Ok(items.as_slice()),
        _ => Err(PurustUsageError::Malformed),
    }
}

// SourceBindingId is a newtype over a record and stays an erased record value.
#[inline]
fn purust_usage_binding_id<'a>(value: &'a Value) -> Result<(&'a str, i64), PurustUsageError> {
    let Some(record) = purust_core::Record_bindingId_moduleName::borrow_from_value(value.resolve()) else {
        return Err(PurustUsageError::Malformed);
    };
    let (Some(module_name), Some(binding_id)) =
        (record.moduleName.as_ref(), record.bindingId.as_ref())
    else {
        return Err(PurustUsageError::Malformed);
    };
    let Some(module_name) = module_name.as_str() else {
        return Err(PurustUsageError::Malformed);
    };
    let Value::Int(binding_id) = binding_id.resolve() else {
        return Err(PurustUsageError::Malformed);
    };
    Ok((module_name, *binding_id))
}

#[inline]
fn purust_usage_binding_usage_identity<'a>(value: &'a Value) -> Result<(&'a str, i64), PurustUsageError> {
    let Some(record) = purust_core::Record_binding_hasEscapingUseContext_maxUses::borrow_from_value(value.resolve()) else {
        return Err(PurustUsageError::Malformed);
    };
    let Some(binding) = record.binding.as_ref() else {
        return Err(PurustUsageError::Malformed);
    };
    purust_usage_binding_id(binding)
}

#[inline]
fn purust_usage_variable_use_identity<'a>(value: &'a Value) -> Result<(&'a str, i64), PurustUsageError> {
    let Some(record) = purust_core::Record_binding_lastLocalUse::borrow_from_value(value.resolve()) else {
        return Err(PurustUsageError::Malformed);
    };
    let Some(binding) = record.binding.as_ref() else {
        return Err(PurustUsageError::Malformed);
    };
    purust_usage_binding_id(binding)
}

// The facts the traversal reads: only the presence of bindingUsage and
// variableUse plus the referenced SourceBindingId matter.
struct PurustUsageFacts<'a> {
    binding_usage: Option<&'a Value>,
    variable_use: Option<&'a Value>,
}

#[inline]
fn purust_usage_facts<'a>(ann: &'a Value) -> Result<PurustUsageFacts<'a>, PurustUsageError> {
    let Some(record) = purust_core::Record_meta_sourceUsage_span_type_kw::borrow_from_value(ann.resolve()) else {
        return Err(PurustUsageError::Malformed);
    };
    let Some(source_usage) = record.sourceUsage.as_ref() else {
        return Err(PurustUsageError::Malformed);
    };
    let usage = match purust_usage_maybe(source_usage) {
        None => return Err(PurustUsageError::Malformed),
        Some(None) => {
            return Ok(PurustUsageFacts { binding_usage: None, variable_use: None });
        }
        Some(Some(usage)) => usage,
    };
    let Some(fields) = purust_core::Record_bindingUsage_variableUse::borrow_from_value(usage.resolve()) else {
        return Err(PurustUsageError::Malformed);
    };
    let binding_usage = match fields.bindingUsage.as_ref() {
        None => return Err(PurustUsageError::Malformed),
        Some(value) => match purust_usage_maybe(value) {
            None => return Err(PurustUsageError::Malformed),
            Some(field) => field,
        },
    };
    let variable_use = match fields.variableUse.as_ref() {
        None => return Err(PurustUsageError::Malformed),
        Some(value) => match purust_usage_maybe(value) {
            None => return Err(PurustUsageError::Malformed),
            Some(field) => field,
        },
    };
    Ok(PurustUsageFacts { binding_usage, variable_use })
}

fn purust_usage_for_each_literal_value<'a>(
    literal: &'a Literal,
    mut visit: impl FnMut(&'a Value) -> Result<(), PurustUsageError>,
) -> Result<(), PurustUsageError> {
    match literal {
        Literal::LitArray(values) => {
            for value in purust_usage_array(values)? {
                visit(value)?;
            }
        }
        Literal::LitRecord(entries) => {
            for entry in purust_usage_array(entries)? {
                let prop = purust_usage_node::<Prop>(entry)?;
                match prop {
                    Prop::Prop(_, value) => visit(value)?,
                }
            }
        }
        _ => {}
    }
    Ok(())
}

impl<'a> PurustUsageChecker<'a> {
    #[inline]
    fn mark_seen(&mut self, id: i64) -> bool {
        if id >= 0 && id < 65536 {
            let idx = (id as usize) >> 6;
            let bit = 1u64 << (id & 63);
            if idx >= self.seen_bits.len() {
                self.seen_bits.resize(idx + 1, 0);
            }
            if (self.seen_bits[idx] & bit) != 0 {
                return false;
            }
            self.seen_bits[idx] |= bit;
            true
        } else {
            self.seen_large.insert(id)
        }
    }

    #[inline]
    fn lookup(&self, ident: &str) -> Option<Option<i64>> {
        self.scopes.iter().rev().find(|local| local.ident == ident).map(|local| local.binding_id)
    }

    #[inline]
    fn plain(&mut self, ann: &'a Value) -> Result<(), PurustUsageError> {
        let facts = purust_usage_facts(ann)?;
        if facts.binding_usage.is_none() && facts.variable_use.is_none() {
            Ok(())
        } else {
            Err(PurustUsageError::Usage("source usage facts on a nonlocal annotation"))
        }
    }

    fn register(&mut self, ann: &'a Value, ident: &'a str) -> Result<(), PurustUsageError> {
        let facts = purust_usage_facts(ann)?;
        if facts.variable_use.is_some() {
            return Err(PurustUsageError::Usage("variableUse on a binding annotation"));
        }
        let binding_id = match facts.binding_usage {
            None => None,
            Some(value) => {
                let (mod_name, id) = purust_usage_binding_usage_identity(value)?;
                if mod_name != self.module_name {
                    return Err(PurustUsageError::Usage("source binding from another module"));
                }
                if !self.mark_seen(id) {
                    return Err(PurustUsageError::Usage("duplicate source bindingId"));
                }
                Some(id)
            }
        };
        self.scopes.push(PurustUsageLocal { ident, binding_id });
        Ok(())
    }

    #[inline]
    fn expression_value(&mut self, value: &'a Value) -> Result<(), PurustUsageError> {
        let node = purust_usage_node::<Expr>(value)?;
        self.expression(node)
    }

    fn expression(&mut self, expr: &'a Expr) -> Result<(), PurustUsageError> {
        match expr {
            Expr::ExprVar(ann, qualified) => {
                let facts = purust_usage_facts(ann)?;
                if facts.binding_usage.is_some() {
                    return Err(PurustUsageError::Usage(
                        "bindingUsage on a variable occurrence",
                    ));
                }
                let Some(used) = facts.variable_use else { return Ok(()) };
                let (used_mod, used_id) = purust_usage_variable_use_identity(used)?;
                let target = match qualified.as_ref() {
                    Qualified::Qualified(module, ident) => match module.as_ref() {
                        Maybe::Just(_) => None,
                        Maybe::Nothing => {
                            let Some(ident) = ident.as_str() else {
                                return Err(PurustUsageError::Malformed);
                            };
                            self.lookup(ident).and_then(|binding| binding)
                        }
                    },
                };
                if used_mod != self.module_name || target != Some(used_id) {
                    return Err(PurustUsageError::Usage(
                        "variableUse outside its lexical binding",
                    ));
                }
                Ok(())
            }
            Expr::ExprLit(ann, literal) => {
                self.plain(ann)?;
                purust_usage_for_each_literal_value(literal, |value| {
                    self.expression_value(value)
                })
            }
            Expr::ExprConstructor(ann, _, _, _) => self.plain(ann),
            Expr::ExprAccessor(ann, expression, _) => {
                self.plain(ann)?;
                self.expression(expression)
            }
            Expr::ExprUpdate(ann, expression, fields) => {
                self.plain(ann)?;
                self.expression(expression)?;
                for field in purust_usage_array(fields)? {
                    let prop = purust_usage_node::<Prop>(field)?;
                    match prop {
                        Prop::Prop(_, value) => self.expression_value(value)?,
                    }
                }
                Ok(())
            }
            Expr::ExprAbs(ann, ident, body) => {
                let mark = self.scopes.len();
                self.register(ann, ident.as_str())?;
                self.expression(body)?;
                self.scopes.truncate(mark);
                Ok(())
            }
            Expr::ExprApp(ann, abstraction, argument) => {
                self.plain(ann)?;
                self.expression(abstraction)?;
                self.expression(argument)
            }
            Expr::ExprCase(ann, values, alternatives) => {
                self.plain(ann)?;
                for value in purust_usage_array(values)? {
                    self.expression_value(value)?;
                }
                for alternative in purust_usage_array(alternatives)? {
                    let mark = self.scopes.len();
                    self.alternative(alternative)?;
                    self.scopes.truncate(mark);
                }
                Ok(())
            }
            Expr::ExprLet(ann, group, body) => {
                self.plain(ann)?;
                let mark = self.scopes.len();
                self.bindings(group)?;
                self.expression(body)?;
                self.scopes.truncate(mark);
                Ok(())
            }
            Expr::ExprTypeApp(ann, expression, _) => {
                self.plain(ann)?;
                self.expression(expression)
            }
        }
    }

    fn bindings(&mut self, group: &'a Value) -> Result<(), PurustUsageError> {
        for item in purust_usage_array(group)? {
            let node = purust_usage_node::<Bind>(item)?;
            match node {
                Bind::NonRec(binding) => {
                    let (ann, ident, expression) = match binding.as_ref() {
                        Binding::Binding(ann, ident, expression) => (ann, ident, expression),
                    };
                    self.expression(expression)?;
                    self.register(ann, ident.as_str())?;
                }
                Bind::Rec(recursive) => {
                    let items = purust_usage_array(recursive)?;
                    for binding in items {
                        let node = purust_usage_node::<Binding>(binding)?;
                        let (ann, ident) = match node {
                            Binding::Binding(ann, ident, _) => (ann, ident),
                        };
                        self.register(ann, ident.as_str())?;
                    }
                    for binding in items {
                        let node = purust_usage_node::<Binding>(binding)?;
                        let expression = match node {
                            Binding::Binding(_, _, expression) => expression,
                        };
                        self.expression(expression)?;
                    }
                }
            }
        }
        Ok(())
    }

    fn alternative(&mut self, alternative: &'a Value) -> Result<(), PurustUsageError> {
        let node = purust_usage_node::<CaseAlternative>(alternative)?;
        let (patterns, result) = match node {
            CaseAlternative::CaseAlternative(patterns, result) => (patterns, result),
        };
        for pattern in purust_usage_array(patterns)? {
            self.binder_value(pattern)?;
        }
        match result.as_ref() {
            CaseGuard::Unconditional(expression) => self.expression(expression),
            CaseGuard::Guarded(guards) => {
                for guard in purust_usage_array(guards)? {
                    let node = purust_usage_node::<Guard>(guard)?;
                    let (condition, expression) = match node {
                        Guard::Guard(condition, expression) => (condition, expression),
                    };
                    self.expression(condition)?;
                    self.expression(expression)?;
                }
                Ok(())
            }
        }
    }

    #[inline]
    fn binder_value(&mut self, value: &'a Value) -> Result<(), PurustUsageError> {
        let node = purust_usage_node::<Binder>(value)?;
        self.binder(node)
    }

    fn binder(&mut self, binder: &'a Binder) -> Result<(), PurustUsageError> {
        match binder {
            Binder::BinderNull(ann) => self.plain(ann),
            Binder::BinderVar(ann, ident) => self.register(ann, ident.as_str()),
            Binder::BinderNamed(ann, ident, inner) => {
                self.register(ann, ident.as_str())?;
                self.binder(inner)
            }
            Binder::BinderConstructor(ann, _, _, patterns) => {
                self.plain(ann)?;
                for pattern in purust_usage_array(patterns)? {
                    self.binder_value(pattern)?;
                }
                Ok(())
            }
            Binder::BinderLit(ann, literal) => {
                self.plain(ann)?;
                purust_usage_for_each_literal_value(literal, |value| self.binder_value(value))
            }
        }
    }

    fn top(&mut self, bind: &'a Bind) -> Result<(), PurustUsageError> {
        match bind {
            Bind::NonRec(binding) => self.top_binding(binding),
            Bind::Rec(group) => {
                for binding in purust_usage_array(group)? {
                    let node = purust_usage_node::<Binding>(binding)?;
                    self.top_binding(node)?;
                }
                Ok(())
            }
        }
    }

    fn top_binding(&mut self, binding: &'a Binding) -> Result<(), PurustUsageError> {
        let (ann, expression) = match binding {
            Binding::Binding(ann, _, expression) => (ann, expression),
        };
        self.plain(ann)?;
        let mark = self.scopes.len();
        self.expression(expression)?;
        self.scopes.truncate(mark);
        Ok(())
    }

    fn module(&mut self, module: &'a Value) -> Result<(), PurustUsageError> {
        let Some(record) = purust_core::Record_classDecls_comments_dataDecls_decls_exports_foreign_imports_name_path_reExports_span::borrow_from_value(
            module.resolve(),
        ) else {
            return Err(PurustUsageError::Malformed);
        };
        let (Some(name), Some(imports), Some(decls)) =
            (record.name.as_ref(), record.imports.as_ref(), record.decls.as_ref())
        else {
            return Err(PurustUsageError::Malformed);
        };
        let Some(name) = name.as_str() else {
            return Err(PurustUsageError::Malformed);
        };
        self.module_name = name;
        for import in purust_usage_array(imports)? {
            let node = purust_usage_node::<Import>(import)?;
            match node {
                Import::Import(ann, _) => self.plain(ann)?,
            }
        }
        for bind in purust_usage_array(decls)? {
            let node = purust_usage_node::<Bind>(bind)?;
            self.top(node)?;
        }
        Ok(())
    }
}

pub fn PureScript_Backend_Optimizer_CoreFn_Usage_validateSourceUsageModuleImpl(
    fallback: Func1<Value, std::rc::Rc<Purs_Data_Either::Either>>,
    module: Value,
) -> std::rc::Rc<Purs_Data_Either::Either> {
    let result = {
        let mut checker = PurustUsageChecker {
            module_name: "",
            seen_bits: Vec::with_capacity(64),
            seen_large: HashSet::new(),
            scopes: Vec::with_capacity(32),
        };
        checker.module(&module)
    };
    match result {
        Ok(()) => Rc::new(Either::Right(mk_unit(()))),
        Err(PurustUsageError::Usage(message)) => {
            Rc::new(Either::Left(Value::box_shared(Rc::new(
                JsonDecodeError::TypeMismatch(purust_core::PursString::from_str_slice(message)),
            ))))
        }
        Err(PurustUsageError::Malformed) => fallback(module),
    }
}
