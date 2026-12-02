package PureScript_Backend_Optimizer_NativeMaps

import (
	"strings"

	"gopurs/output/gopurs_runtime"
)

// QualifiedIdentCompare orders `Qualified Ident` keys exactly like
// `ordQualified (ordIdent)`: the optional module first (Nothing < Just), then
// the identifier as native strings. Keys received from the native B-tree are
// boxed values whose payload is either `Qualified[string]` (decoded CoreFn) or
// `Qualified[Value]` (values built by the optimizer); the first word of V1
// tells the two representations apart.
var QualifiedIdentCompare = func(a, b interface{}) int {
	leftModule, leftHasModule, leftIdent := qualifiedIdentStrings(a)
	rightModule, rightHasModule, rightIdent := qualifiedIdentStrings(b)
	switch {
	case !leftHasModule && rightHasModule:
		return -1
	case leftHasModule && !rightHasModule:
		return 1
	case leftHasModule:
		if c := strings.Compare(leftModule, rightModule); c != 0 {
			return c
		}
	}
	return strings.Compare(leftIdent, rightIdent)
}

// qualifiedIdentStringKey mirrors the `Qualified[string]` instantiation of the
// constructor (same header, identifier stored as a native Go string). It lets
// the comparator read decoded CoreFn keys without importing `unsafe`.
type qualifiedIdentStringKey struct {
	Rc         uint32
	V0         *Constructor_Data_Maybe_Just[string]
	Identifier string
}

func qualifiedIdentStringsVal(boxed gopurs_runtime.Value) (string, bool, string) {
	valueView := (*Constructor_PureScript_Backend_Optimizer_CoreFn_Qualified[gopurs_runtime.Value])(boxed.UnsafePtr)
	module := ""
	hasModule := false
	if valueView.V0 != nil {
		module = valueView.V0.V0
		hasModule = true
	}
	// Valid Value tags are the small runtime constants; a string header starts
	// with its data pointer (nil when empty). Only the first word of V1 is
	// inspected before choosing how to read the identifier, so both
	// instantiations stay in bounds.
	typeTag := valueView.V1.Type
	if typeTag >= gopurs_runtime.TypeFunc && typeTag <= gopurs_runtime.TypeFunctionData {
		return module, hasModule, valueView.V1.StrVal()
	}
	return module, hasModule, (*qualifiedIdentStringKey)(boxed.UnsafePtr).Identifier
}

func qualifiedIdentStrings(v interface{}) (string, bool, string) {
	boxed, ok := v.(gopurs_runtime.Value)
	if !ok {
		panic("Expected a boxed Qualified Ident key")
	}
	return qualifiedIdentStringsVal(boxed)
}

func compareQualifiedIdentVal(a, b gopurs_runtime.Value) int {
	leftModule, leftHasModule, leftIdent := qualifiedIdentStringsVal(a)
	rightModule, rightHasModule, rightIdent := qualifiedIdentStringsVal(b)
	switch {
	case !leftHasModule && rightHasModule:
		return -1
	case leftHasModule && !rightHasModule:
		return 1
	case leftHasModule:
		if c := strings.Compare(leftModule, rightModule); c != 0 {
			return c
		}
	}
	return strings.Compare(leftIdent, rightIdent)
}

// StringCompare orders plain `String` keys (and their newtypes `Ident`,
// `ModuleName`, `ProperName`…) with `strings.Compare` on the unboxed string.
var StringCompare = func(a, b interface{}) int {
	return strings.Compare(unboxStringKey(a), unboxStringKey(b))
}

func unboxStringKey(v interface{}) string {
	if boxed, ok := v.(gopurs_runtime.Value); ok {
		return boxed.StrVal()
	}
	return v.(string)
}

func maybeVal(val gopurs_runtime.Value, ok bool) gopurs_runtime.Value {
	if ok {
		return gopurs_runtime.Apply(Get_Data_Maybe_Just(), val)
	}
	return Get_Data_Maybe_Nothing()
}

// LookupQualifiedIdentImpl routes a `Map (Qualified Ident)` lookup directly to
// OrdMap.LookupCmp with a Value comparator: zero interface{} boxing per node.
func LookupQualifiedIdentImpl(_ gopurs_runtime.Value, k gopurs_runtime.Value, m gopurs_runtime.Value) gopurs_runtime.Value {
	om := gopurs_runtime.AsOrdMap(m)
	if om.Size() == 0 {
		return Get_Data_Maybe_Nothing()
	}
	val, ok := om.LookupCmp(k, compareQualifiedIdentVal)
	return maybeVal(val, ok)
}

// InsertQualifiedIdentImpl is the insertion counterpart.
func InsertQualifiedIdentImpl(_ gopurs_runtime.Value, k gopurs_runtime.Value, v gopurs_runtime.Value, m gopurs_runtime.Value) gopurs_runtime.Value {
	return gopurs_runtime.OrdMapVal(gopurs_runtime.AsOrdMap(m).InsertCmp(k, v, compareQualifiedIdentVal))
}

// LookupStringImpl/InsertStringImpl use the unboxed string OrdMap fast path.
func LookupStringImpl(_ gopurs_runtime.Value, k gopurs_runtime.Value, m gopurs_runtime.Value) gopurs_runtime.Value {
	val, ok := gopurs_runtime.OrdMapLookupStr(k.StrVal(), m)
	return maybeVal(val, ok)
}

func InsertStringImpl(_ gopurs_runtime.Value, k gopurs_runtime.Value, v gopurs_runtime.Value, m gopurs_runtime.Value) gopurs_runtime.Value {
	return gopurs_runtime.OrdMapInsertStr(k.StrVal(), v, m)
}

func InsertWithStringImpl(_ gopurs_runtime.Value, f gopurs_runtime.Value, k gopurs_runtime.Value, v gopurs_runtime.Value, m gopurs_runtime.Value) gopurs_runtime.Value {
	ks := k.StrVal()
	if existing, ok := gopurs_runtime.OrdMapLookupStr(ks, m); ok {
		return gopurs_runtime.OrdMapInsertStr(ks, gopurs_runtime.Apply2(f, existing, v), m)
	}
	return gopurs_runtime.OrdMapInsertStr(ks, v, m)
}

// UnionStringImpl/UnionWithStringImpl use the unboxed string OrdMap merge path.
func UnionStringImpl(_ gopurs_runtime.Value, m1 gopurs_runtime.Value, m2 gopurs_runtime.Value) gopurs_runtime.Value {
	return gopurs_runtime.OrdMapUnionStr(m1, m2)
}

func UnionWithStringImpl(_ gopurs_runtime.Value, f gopurs_runtime.Value, m1 gopurs_runtime.Value, m2 gopurs_runtime.Value) gopurs_runtime.Value {
	return gopurs_runtime.OrdMapUnionWithStr(m1, m2, func(a, b gopurs_runtime.Value) gopurs_runtime.Value {
		return gopurs_runtime.Apply2(f, a, b)
	})
}

// IntCompare orders `Int` keys (and newtypes such as `Level`) numerically.
var IntCompare = func(a, b interface{}) int {
	left := unboxIntKey(a)
	right := unboxIntKey(b)
	switch {
	case left < right:
		return -1
	case left > right:
		return 1
	default:
		return 0
	}
}

func unboxIntKey(v interface{}) int64 {
	if boxed, ok := v.(gopurs_runtime.Value); ok {
		return boxed.IntVal
	}
	switch n := v.(type) {
	case int64:
		return n
	case int:
		return int64(n)
	}
	panic("Expected a boxed Int key")
}

func LookupIntImpl(_ gopurs_runtime.Value, k gopurs_runtime.Value, m gopurs_runtime.Value) gopurs_runtime.Value {
	val, ok := gopurs_runtime.OrdMapLookupInt(k.IntVal, m)
	return maybeVal(val, ok)
}

func InsertIntImpl(_ gopurs_runtime.Value, k gopurs_runtime.Value, v gopurs_runtime.Value, m gopurs_runtime.Value) gopurs_runtime.Value {
	return gopurs_runtime.OrdMapInsertInt(k.IntVal, v, m)
}

func UnionWithIntImpl(_ gopurs_runtime.Value, f gopurs_runtime.Value, m1 gopurs_runtime.Value, m2 gopurs_runtime.Value) gopurs_runtime.Value {
	return gopurs_runtime.OrdMapUnionWithInt(m1, m2, func(a, b gopurs_runtime.Value) gopurs_runtime.Value {
		return gopurs_runtime.Apply2(f, a, b)
	})
}

// Generated constructor tags (hashString) for the reference-like key types
// below. They are compiled into the same binary as these comparators; any
// drift breaks parity, which the corpus comparison checks exhaustively.
const (
	evalExternTag  = int64(4213482863)
	evalLocalTag   = int64(3190081234)
	tcoTopLevelTag = int64(2834237787)
	tcoLocalTag    = int64(3812431755)
)

type refLikeKey struct {
	externOrTop bool
	module      string
	hasModule   bool
	ident       string
	hasIdent    bool
	level       int64
}

// EvalRefCompare orders `EvalRef` keys like `ordEvalRef`: `EvalExtern` first,
// then `EvalLocal` (Maybe Ident then Level). The boxed payloads are
// `Qualified[string]` / `Maybe[string]` + native level.
var EvalRefCompare = func(a, b interface{}) int {
	return compareRefLikeKeys(evalRefKeyOf(a), evalRefKeyOf(b))
}

func evalRefKeyOfVal(boxed gopurs_runtime.Value) refLikeKey {
	switch boxed.IntVal {
	case evalExternTag:
		e := (*Constructor_PureScript_Backend_Optimizer_Semantics_EvalExtern)(boxed.UnsafePtr)
		key := refLikeKey{externOrTop: true}
		if e.V0 != nil {
			key.ident, key.hasIdent = e.V0.V1, true
			if e.V0.V0 != nil {
				key.module, key.hasModule = e.V0.V0.V0, true
			}
		}
		return key
	case evalLocalTag:
		e := (*Constructor_PureScript_Backend_Optimizer_Semantics_EvalLocal)(boxed.UnsafePtr)
		key := refLikeKey{level: e.V1}
		if e.V0 != nil {
			key.ident, key.hasIdent = e.V0.V0, true
		}
		return key
	}
	panic("Expected a boxed EvalRef key")
}

func evalRefKeyOf(v interface{}) refLikeKey {
	return evalRefKeyOfVal(v.(gopurs_runtime.Value))
}

func compareEvalRefVal(a, b gopurs_runtime.Value) int {
	return compareRefLikeKeys(evalRefKeyOfVal(a), evalRefKeyOfVal(b))
}

// TcoRefCompare is the same ordering for `TcoRef` (`TcoTopLevel` first).
var TcoRefCompare = func(a, b interface{}) int {
	return compareRefLikeKeys(tcoRefKeyOf(a), tcoRefKeyOf(b))
}

func tcoRefKeyOfVal(boxed gopurs_runtime.Value) refLikeKey {
	switch boxed.IntVal {
	case tcoTopLevelTag:
		e := (*Constructor_PureScript_Backend_Optimizer_Codegen_Tco_TcoTopLevel)(boxed.UnsafePtr)
		key := refLikeKey{externOrTop: true}
		if e.V0 != nil {
			key.ident, key.hasIdent = e.V0.V1, true
			if e.V0.V0 != nil {
				key.module, key.hasModule = e.V0.V0.V0, true
			}
		}
		return key
	case tcoLocalTag:
		e := (*Constructor_PureScript_Backend_Optimizer_Codegen_Tco_TcoLocal)(boxed.UnsafePtr)
		key := refLikeKey{level: e.V1}
		if e.V0 != nil {
			key.ident, key.hasIdent = e.V0.V0, true
		}
		return key
	}
	panic("Expected a boxed TcoRef key")
}

func tcoRefKeyOf(v interface{}) refLikeKey {
	return tcoRefKeyOfVal(v.(gopurs_runtime.Value))
}

func compareTcoRefVal(a, b gopurs_runtime.Value) int {
	return compareRefLikeKeys(tcoRefKeyOfVal(a), tcoRefKeyOfVal(b))
}

func compareRefLikeKeys(a, b refLikeKey) int {
	switch {
	case a.externOrTop && !b.externOrTop:
		return -1
	case !a.externOrTop && b.externOrTop:
		return 1
	case a.externOrTop:
		switch {
		case !a.hasModule && b.hasModule:
			return -1
		case a.hasModule && !b.hasModule:
			return 1
		case a.hasModule:
			if c := strings.Compare(a.module, b.module); c != 0 {
				return c
			}
		}
		return strings.Compare(a.ident, b.ident)
	default:
		switch {
		case !a.hasIdent && b.hasIdent:
			return -1
		case a.hasIdent && !b.hasIdent:
			return 1
		case a.hasIdent:
			if c := strings.Compare(a.ident, b.ident); c != 0 {
				return c
			}
		}
		switch {
		case a.level < b.level:
			return -1
		case a.level > b.level:
			return 1
		default:
			return 0
		}
	}
}

func LookupEvalRefImpl(_ gopurs_runtime.Value, _ gopurs_runtime.Value, k gopurs_runtime.Value, m gopurs_runtime.Value) gopurs_runtime.Value {
	om := gopurs_runtime.AsOrdMap(m)
	if om.Size() == 0 {
		return Get_Data_Maybe_Nothing()
	}
	val, ok := om.LookupCmp(k, compareEvalRefVal)
	return maybeVal(val, ok)
}

func InsertEvalRefImpl(_ gopurs_runtime.Value, _ gopurs_runtime.Value, k gopurs_runtime.Value, v gopurs_runtime.Value, m gopurs_runtime.Value) gopurs_runtime.Value {
	return gopurs_runtime.OrdMapVal(gopurs_runtime.AsOrdMap(m).InsertCmp(k, v, compareEvalRefVal))
}

func MemberEvalRefImpl(_ gopurs_runtime.Value, _ gopurs_runtime.Value, k gopurs_runtime.Value, m gopurs_runtime.Value) bool {
	om := gopurs_runtime.AsOrdMap(m)
	if om.Size() == 0 {
		return false
	}
	_, ok := om.LookupCmp(k, compareEvalRefVal)
	return ok
}

func UnionWithTcoRefImpl(_ gopurs_runtime.Value, _ gopurs_runtime.Value, f gopurs_runtime.Value, m1 gopurs_runtime.Value, m2 gopurs_runtime.Value) gopurs_runtime.Value {
	om1, om2 := gopurs_runtime.AsOrdMap(m1), gopurs_runtime.AsOrdMap(m2)
	if om1.Size() == 0 {
		return m2
	}
	if om2.Size() == 0 {
		return m1
	}
	nr := om1.UnionWithCmp(om2, compareTcoRefVal, func(a, b gopurs_runtime.Value) gopurs_runtime.Value {
		return gopurs_runtime.Apply2(f, a, b)
	}, true)
	return gopurs_runtime.OrdMapVal(nr)
}
