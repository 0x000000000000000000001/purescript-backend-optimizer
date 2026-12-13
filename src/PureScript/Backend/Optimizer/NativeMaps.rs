use std::rc::Rc;
use std::cmp::Ordering as KeyOrdering;
use Purs_Data_Map_Internal::{
    Map,
    __purust_map_insert_by,
    __purust_map_insert_with_by,
    __purust_map_lookup_by,
    __purust_map_member_by,
    __purust_map_union_by,
    __purust_map_union_with_by,
};
use Purs_Data_Maybe::Maybe;
use Purs_PureScript_Backend_Optimizer_CoreFn::Qualified;

// Native operations delegating to Purs_Data_Map_Internal's persistent
// multi-representation intrinsics (AVL, IntWin, IntTree, PairTree, FlatStr*).
fn purust_key_string(value: &Value) -> &str {
    value.as_str().expect("Expected a String map key")
}
fn purust_compare_string(a: &Value, b: &Value) -> KeyOrdering {
    // The runtime's encoding preserves UTF-16 code-unit order.
    purust_key_string(a).cmp(purust_key_string(b))
}
fn purust_compare_int(a: &Value, b: &Value) -> KeyOrdering {
    a.unwrap_int().cmp(&b.unwrap_int())
}
// Keys arrive either as a legacy nested Class(Rc<Qualified>) or as a shared
// owner erased unsized by the generator. Keep the borrow: comparisons must not
// touch a refcount.
enum PurustQualifiedRef<'a> {
    Nested(&'a Rc<Qualified>),
    Shared(&'a Qualified),
}
impl PurustQualifiedRef<'_> {
    fn as_ref(&self) -> &Qualified {
        match self {
            PurustQualifiedRef::Nested(value) => value.as_ref(),
            PurustQualifiedRef::Shared(value) => value,
        }
    }
}
fn purust_qualified_ref(value: &Value) -> PurustQualifiedRef<'_> {
    match value.resolve() {
        Value::Class(payload) => PurustQualifiedRef::Nested(
            payload.downcast_ref::<Rc<Qualified>>().expect("Expected a Qualified map key")),
        Value::FastClass(payload) => PurustQualifiedRef::Shared(
            payload.downcast_ref::<Qualified>().expect("Expected a Qualified map key")),
        Value::ClassShared(payload) => PurustQualifiedRef::Shared(
            payload.downcast_ref::<Qualified>().expect("Expected a Qualified map key")),
        _ => panic!("Expected a Qualified map key"),
    }
}
fn purust_compare_qualified(a: &Value, b: &Value) -> KeyOrdering {
    let a = purust_qualified_ref(a);
    let b = purust_qualified_ref(b);
    let Qualified::Qualified(am, ai) = a.as_ref();
    let Qualified::Qualified(bm, bi) = b.as_ref();
    let module = match (am.as_ref(), bm.as_ref()) {
        (Maybe::Nothing, Maybe::Nothing) => KeyOrdering::Equal,
        (Maybe::Nothing, _) => KeyOrdering::Less,
        (_, Maybe::Nothing) => KeyOrdering::Greater,
        (Maybe::Just(a), Maybe::Just(b)) => purust_compare_string(a, b),
    };
    module.then_with(|| purust_compare_string(ai, bi))
}
fn purust_compare_callback(compare: &Func2<Value, Value, Purs_Data_Ordering::Ordering>, a: &Value, b: &Value) -> KeyOrdering {
    match compare(a.clone(), b.clone()) {
        Purs_Data_Ordering::Ordering::LT => KeyOrdering::Less,
        Purs_Data_Ordering::Ordering::EQ => KeyOrdering::Equal,
        Purs_Data_Ordering::Ordering::GT => KeyOrdering::Greater,
    }
}

pub fn PureScript_Backend_Optimizer_NativeMaps_qualifiedIdentCompare() -> Value { Value::Unit }
pub fn PureScript_Backend_Optimizer_NativeMaps_stringCompare() -> Value { Value::Unit }
pub fn PureScript_Backend_Optimizer_NativeMaps_intCompare() -> Value { Value::Unit }
pub fn PureScript_Backend_Optimizer_NativeMaps_evalRefCompare() -> Value { Value::Unit }
pub fn PureScript_Backend_Optimizer_NativeMaps_tcoRefCompare() -> Value { Value::Unit }

pub fn PureScript_Backend_Optimizer_NativeMaps_lookupQualifiedIdentImpl(_: Value, key: Value, map: Rc<Map>) -> Rc<Maybe> {
    __purust_map_lookup_by(purust_compare_qualified, &key, map.as_ref())
}
pub fn PureScript_Backend_Optimizer_NativeMaps_insertQualifiedIdentImpl(_: Value, key: Value, value: Value, map: Rc<Map>) -> Rc<Map> {
    __purust_map_insert_by(&purust_compare_qualified, key, value, map)
}
pub fn PureScript_Backend_Optimizer_NativeMaps_lookupStringImpl(_: Value, key: Value, map: Rc<Map>) -> Rc<Maybe> {
    __purust_map_lookup_by(purust_compare_string, &key, map.as_ref())
}
pub fn PureScript_Backend_Optimizer_NativeMaps_insertStringImpl(_: Value, key: Value, value: Value, map: Rc<Map>) -> Rc<Map> {
    __purust_map_insert_by(&purust_compare_string, key, value, map)
}
pub fn PureScript_Backend_Optimizer_NativeMaps_insertWithStringImpl(_: Value, combine: Func2<Value, Value, Value>, key: Value, value: Value, map: Rc<Map>) -> Rc<Map> {
    __purust_map_insert_with_by(&purust_compare_string, &|old, new| combine(old, new), key, value, map)
}
pub fn PureScript_Backend_Optimizer_NativeMaps_unionStringImpl(_: Value, a: Rc<Map>, b: Rc<Map>) -> Rc<Map> {
    __purust_map_union_by(&purust_compare_string, true, a, b)
}
pub fn PureScript_Backend_Optimizer_NativeMaps_unionWithStringImpl(_: Value, combine: Func2<Value, Value, Value>, a: Rc<Map>, b: Rc<Map>) -> Rc<Map> {
    __purust_map_union_with_by(&purust_compare_string, &|a, b| combine(a, b), true, a, b)
}
pub fn PureScript_Backend_Optimizer_NativeMaps_lookupIntImpl(_: Value, key: Value, map: Rc<Map>) -> Rc<Maybe> {
    __purust_map_lookup_by(purust_compare_int, &key, map.as_ref())
}
pub fn PureScript_Backend_Optimizer_NativeMaps_insertIntImpl(_: Value, key: Value, value: Value, map: Rc<Map>) -> Rc<Map> {
    __purust_map_insert_by(&purust_compare_int, key, value, map)
}
pub fn PureScript_Backend_Optimizer_NativeMaps_unionWithIntImpl(_: Value, combine: Func2<Value, Value, Value>, a: Rc<Map>, b: Rc<Map>) -> Rc<Map> {
    __purust_map_union_with_by(&purust_compare_int, &|a, b| combine(a, b), true, a, b)
}
// EvalRef/TcoRef live in modules depending on NativeMaps. Keep their supplied
// comparator to avoid a Rust crate cycle, but eliminate per-operation Ord/Eq
// allocation and generic traversal wrappers.
pub fn PureScript_Backend_Optimizer_NativeMaps_lookupEvalRefImpl(_: Value, compare: Func2<Value, Value, Purs_Data_Ordering::Ordering>, key: Value, map: Rc<Map>) -> Rc<Maybe> {
    __purust_map_lookup_by(|a, b| purust_compare_callback(&compare, a, b), &key, map.as_ref())
}
pub fn PureScript_Backend_Optimizer_NativeMaps_insertEvalRefImpl(_: Value, compare: Func2<Value, Value, Purs_Data_Ordering::Ordering>, key: Value, value: Value, map: Rc<Map>) -> Rc<Map> {
    __purust_map_insert_by(&|a, b| purust_compare_callback(&compare, a, b), key, value, map)
}
pub fn PureScript_Backend_Optimizer_NativeMaps_memberEvalRefImpl(_: Value, compare: Func2<Value, Value, Purs_Data_Ordering::Ordering>, key: Value, map: Rc<Map>) -> bool {
    __purust_map_member_by(|a, b| purust_compare_callback(&compare, a, b), &key, map.as_ref())
}
pub fn PureScript_Backend_Optimizer_NativeMaps_unionWithTcoRefImpl(_: Value, compare: Func2<Value, Value, Purs_Data_Ordering::Ordering>, combine: Func2<Value, Value, Value>, a: Rc<Map>, b: Rc<Map>) -> Rc<Map> {
    __purust_map_union_with_by(&|a, b| purust_compare_callback(&compare, a, b), &|a, b| combine(a, b), true, a, b)
}
