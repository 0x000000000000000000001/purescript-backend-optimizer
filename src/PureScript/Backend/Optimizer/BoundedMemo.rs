use std::collections::{HashMap, VecDeque};
use std::hash::{BuildHasherDefault, Hasher};
use std::rc::Rc;

#[derive(Default)]
struct PurustMemoFxHasher(u64);

impl Hasher for PurustMemoFxHasher {
    #[inline]
    fn finish(&self) -> u64 { self.0 }
    #[inline]
    fn write(&mut self, mut bytes: &[u8]) {
        const K: u64 = 0x517cc1b727220a95;
        let mut h = self.0;
        while bytes.len() >= 8 {
            let v = u64::from_ne_bytes(bytes[..8].try_into().unwrap());
            h = (h.rotate_left(5) ^ v).wrapping_mul(K);
            bytes = &bytes[8..];
        }
        if bytes.len() >= 4 {
            let v = u32::from_ne_bytes(bytes[..4].try_into().unwrap()) as u64;
            h = (h.rotate_left(5) ^ v).wrapping_mul(K);
            bytes = &bytes[4..];
        }
        for &b in bytes {
            h = (h.rotate_left(5) ^ (b as u64)).wrapping_mul(K);
        }
        self.0 = h;
    }
    #[inline]
    fn write_usize(&mut self, i: usize) {
        self.0 = (self.0.rotate_left(5) ^ (i as u64)).wrapping_mul(0x517cc1b727220a95);
    }
    #[inline]
    fn write_u8(&mut self, i: u8) {
        self.0 = (self.0.rotate_left(5) ^ (i as u64)).wrapping_mul(0x517cc1b727220a95);
    }
    #[inline]
    fn write_u64(&mut self, i: u64) {
        self.0 = (self.0.rotate_left(5) ^ i).wrapping_mul(0x517cc1b727220a95);
    }
    #[inline]
    fn write_i64(&mut self, i: i64) {
        self.write_u64(i as u64);
    }
}

type PurustMemoMap<K, V> = HashMap<K, V, BuildHasherDefault<PurustMemoFxHasher>>;

#[derive(Clone, PartialEq, Eq, Hash)]
enum PurustMemoKey { Unit, Null, Int(i64), Number(u64), Bool(bool), String(String), Char(char), Pointer(u8, usize) }

#[inline]
fn purust_memo_key(value: &Value) -> Option<PurustMemoKey> {
    use PurustMemoKey as K;
    let resolved = value.resolve();
    if let Some(s) = resolved.as_str() {
        return Some(K::String(s.to_owned()));
    }
    if let Some(tree) = resolved.try_unwrap_class::<Purs_PureScript_Backend_Optimizer_CoreFn::ExprType>() {
        return Some(K::Pointer(3, tree as *const _ as usize));
    }
    if let Some(tree) = resolved.try_unwrap_class::<Purs_PureScript_Backend_Optimizer_Syntax::BackendSyntax>() {
        return Some(K::Pointer(3, tree as *const _ as usize));
    }
    if let Some((tag, ptr)) = resolved.typed_ptr_identity() {
        return Some(K::Pointer(tag, ptr));
    }
    match resolved {
        Value::Unit => Some(K::Unit),
        Value::Null => Some(K::Null),
        Value::Int(v) => Some(K::Int(*v)),
        Value::Number(v) => Some(K::Number(if v.is_nan() { f64::NAN.to_bits() } else if *v == 0.0 { 0 } else { v.to_bits() })),
        Value::Bool(v) => Some(K::Bool(*v)),
        Value::Char(v) => Some(K::Char(*v)),
        _ => None,
    }
}

#[derive(Default)]
struct PurustMemo {
    // Retain both keys' owners while pointer identities are cached.
    entries: PurustMemoMap<(PurustMemoKey, PurustMemoKey), (Value, Value, Value)>,
    fifo: VecDeque<(PurustMemoKey, PurustMemoKey)>,
}

pub fn PureScript_Backend_Optimizer_BoundedMemo_createBoundedMemo(capacity: i64, f: Value) -> Value {
    Value::Func1(Func1::Shared(Rc::new(move |_| {
        let cap = if capacity > 0 { capacity as usize } else { 0 };
        let cache = Rc::new(std::sync::RwLock::new(PurustMemo {
            entries: PurustMemoMap::with_capacity_and_hasher(cap.min(64), Default::default()),
            fifo: VecDeque::with_capacity(cap.min(64)),
        }));
        let f = f.clone();
        Value::Func2(Func2::Shared(Rc::new(move |a, b| {
            let key = if cap > 0 { purust_memo_key(&a).zip(purust_memo_key(&b)) } else { None };
            if let Some(key) = &key {
                if let Some((_, _, result)) = cache.read().unwrap().entries.get(key) {
                    return result.clone();
                }
            }
            // Reentrant callbacks must never run under the cache lock.
            let result = f.unwrap_func2()(a.clone(), b.clone());
            if let Some(key) = key {
                let mut cache = cache.write().unwrap();
                if let Some((_, _, previous)) = cache.entries.get(&key) {
                    return previous.clone();
                }
                if cache.entries.len() >= cap {
                    if let Some(oldest) = cache.fifo.pop_front() {
                        cache.entries.remove(&oldest);
                    }
                }
                cache.fifo.push_back(key.clone());
                cache.entries.insert(key, (a, b, result.clone()));
            }
            result
        })))
    })))
}

#[derive(Default)]
struct PurustStringMemo {
    entries: PurustMemoMap<String, Value>,
    fifo: VecDeque<String>,
}

pub fn PureScript_Backend_Optimizer_BoundedMemo_createStringMemo(capacity: i64, f: Value) -> Value {
    Value::Func1(Func1::Shared(Rc::new(move |_| {
        let cap = if capacity > 0 { capacity as usize } else { 0 };
        let cache = Rc::new(std::sync::RwLock::new(PurustStringMemo {
            entries: PurustMemoMap::with_capacity_and_hasher(cap.min(64), Default::default()),
            fifo: VecDeque::with_capacity(cap.min(64)),
        }));
        let f = f.clone();
        Value::Func2(Func2::Shared(Rc::new(move |a, b| {
            if cap == 0 {
                return f.unwrap_func2()(a, b);
            }
            let key = match (a.resolve().as_str(), b.resolve().as_str()) {
                (Some(sa), Some(sb)) => {
                    let mut k = String::with_capacity(sa.len() + sb.len() + 1);
                    k.push_str(sa);
                    k.push('\0');
                    k.push_str(sb);
                    Some(k)
                }
                _ => None,
            };
            if let Some(k) = &key {
                if let Some(result) = cache.read().unwrap().entries.get(k) {
                    return result.clone();
                }
            }
            let result = f.unwrap_func2()(a, b);
            if let Some(k) = key {
                let mut cache = cache.write().unwrap();
                if let Some(previous) = cache.entries.get(&k) {
                    return previous.clone();
                }
                if cache.entries.len() >= cap {
                    if let Some(oldest) = cache.fifo.pop_front() {
                        cache.entries.remove(&oldest);
                    }
                }
                cache.fifo.push_back(k.clone());
                cache.entries.insert(k, result.clone());
            }
            result
        })))
    })))
}

#[derive(Default)]
struct PurustUnaryMemo {
    entries: Option<PurustMemoMap<PurustMemoKey, (Value, Value)>>,
    fifo: VecDeque<PurustMemoKey>,
}

pub fn PureScript_Backend_Optimizer_BoundedMemo_createUnaryMemo(capacity: i64, f: Func1<Value, Value>) -> Value {
    Value::Func1(Func1::Shared(Rc::new(move |_| {
        let cap = if capacity > 0 { capacity as usize } else { 0 };
        let cache = Rc::new(std::sync::RwLock::new(PurustUnaryMemo::default()));
        let f = f.clone();
        Value::Func1(Func1::Shared(Rc::new(move |a| {
            let key = if cap > 0 { purust_memo_key(&a) } else { None };
            if let Some(key) = &key {
                if let Some(entries) = &cache.read().unwrap().entries {
                    if let Some((_, result)) = entries.get(key) {
                        return result.clone();
                    }
                }
            }
            let result = f(a.clone());
            if let Some(key) = key {
                let mut cache = cache.write().unwrap();
                let cap_init = cap.min(64);
                if cache.entries.is_none() {
                    cache.entries = Some(PurustMemoMap::with_capacity_and_hasher(cap_init, Default::default()));
                    cache.fifo = VecDeque::with_capacity(cap_init);
                }
                if let Some((_, previous)) = cache.entries.as_ref().unwrap().get(&key) {
                    return previous.clone();
                }
                if cache.entries.as_ref().unwrap().len() >= cap {
                    if let Some(oldest) = cache.fifo.pop_front() {
                        cache.entries.as_mut().unwrap().remove(&oldest);
                    }
                }
                cache.fifo.push_back(key.clone());
                cache.entries.as_mut().unwrap().insert(key, (a, result.clone()));
            }
            result
        })))
    })))
}
