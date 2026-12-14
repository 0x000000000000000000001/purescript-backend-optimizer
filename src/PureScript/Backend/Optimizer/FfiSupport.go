package PureScript_Backend_Optimizer_FfiSupport

import (
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"unicode/utf16"
	"unicode/utf8"

	"gopurs/output/gopurs_runtime"
)

// Match JavaScript charCodeAt (UTF-16 code units), reverse traversal and uint32
// overflow exactly: these hashes are also emitted as constructor tags.
func HashString(value string) string {
	hash := uint32(5381)
	for i := len(value) - 1; i >= 0; i-- {
		b := value[i]
		if b >= 0x80 {
			return hashStringSlow(value)
		}
		hash = hash*33 ^ uint32(b)
	}
	return strconv.FormatUint(uint64(hash), 10)
}

func HashStringWithSuffix(value string, suffix string) string {
	hash := uint32(5381)
	for i := len(suffix) - 1; i >= 0; i-- {
		b := suffix[i]
		if b >= 0x80 {
			return hashStringSlow(value + suffix)
		}
		hash = hash*33 ^ uint32(b)
	}
	for i := len(value) - 1; i >= 0; i-- {
		b := value[i]
		if b >= 0x80 {
			return hashStringSlow(value + suffix)
		}
		hash = hash*33 ^ uint32(b)
	}
	return strconv.FormatUint(uint64(hash), 10)
}

func hashBytes(value []byte) string {
	hash := uint32(5381)
	for i := len(value) - 1; i >= 0; i-- {
		b := value[i]
		if b >= 0x80 {
			return hashStringSlow(string(value))
		}
		hash = hash*33 ^ uint32(b)
	}
	return strconv.FormatUint(uint64(hash), 10)
}

func hashBytesWithSuffix(value []byte, suffix string) string {
	hash := uint32(5381)
	for i := len(suffix) - 1; i >= 0; i-- {
		b := suffix[i]
		if b >= 0x80 {
			return hashStringSlow(string(value) + suffix)
		}
		hash = hash*33 ^ uint32(b)
	}
	for i := len(value) - 1; i >= 0; i-- {
		b := value[i]
		if b >= 0x80 {
			return hashStringSlow(string(value) + suffix)
		}
		hash = hash*33 ^ uint32(b)
	}
	return strconv.FormatUint(uint64(hash), 10)
}

// Reusable byte buffer for specialization keys and mangled type names.
// Unlike strings.Builder.Reset (which drops the backing slice), resetting
// buf = buf[:0] preserves capacity across sync.Pool reuses.
type stringBuf struct {
	buf []byte
}

var compactBuilderPool = sync.Pool{
	New: func() any {
		return &stringBuf{buf: make([]byte, 0, 512)}
	},
}

func NewStringBuilderImpl() *stringBuf {
	return &stringBuf{buf: make([]byte, 0, 128)}
}

func NewCompactBuilderImpl() *stringBuf {
	b := compactBuilderPool.Get().(*stringBuf)
	b.buf = b.buf[:0]
	return b
}

func PushStringBuilderImpl(builder *stringBuf, chunk string) *stringBuf {
	builder.buf = append(builder.buf, chunk...)
	return builder
}

func FinishStringBuilderImpl(builder *stringBuf) string {
	return string(builder.buf)
}

// FinishCompactSpecKeyImpl computes compactSpecKey directly from the pooled
// buffer without letting large (>192 UTF-16 code units) buffers escape to the
// heap, then returns the buffer to compactBuilderPool for capacity reuse.
func FinishCompactSpecKeyImpl(builder *stringBuf) string {
	raw := builder.buf
	// Check PureScript String.length (UTF-16 code units): ASCII fast path first.
	isShort := false
	if len(raw) <= 192 {
		isShort = true
	} else {
		// PureScript String.length is UTF-16 code units, which is <= len(raw)
		// for UTF-8 bytes (each non-ASCII rune is 2-4 bytes and 1-2 UTF-16 units).
		units := 0
		for i := 0; i < len(raw); {
			if raw[i] < 0x80 {
				units++
				i++
			} else {
				r, sz := utf8.DecodeRune(raw[i:])
				if sz == 1 && i+3 <= len(raw) && raw[i] == 0xed && raw[i+1] >= 0xa0 && raw[i+1] <= 0xbf && raw[i+2]&0xc0 == 0x80 {
					units++
					i += 3
				} else if r <= 0xffff {
					units++
					i += sz
				} else {
					units += 2
					i += sz
				}
			}
			if units > 192 {
				break
			}
		}
		isShort = units <= 192
	}
	var out string
	if isShort {
		out = string(raw)
	} else {
		out = "#k_" + hashBytes(raw) + "_" + hashBytesWithSuffix(raw, "#2") + "_" + hashBytesWithSuffix(raw, "#3")
	}
	if cap(builder.buf) <= 1048576 {
		builder.buf = builder.buf[:0]
		compactBuilderPool.Put(builder)
	}
	return out
}

func hashStringSlow(value string) string {
	units := make([]uint16, 0, len(value))
	for len(value) > 0 {
		codepoint, size := utf8.DecodeRuneInString(value)
		// Native PureScript strings preserve isolated UTF-16 surrogates as WTF-8.
		if size == 1 && len(value) >= 3 && value[0] == 0xed && value[1] >= 0xa0 && value[1] <= 0xbf && value[2]&0xc0 == 0x80 {
			codepoint = rune(value[0]&0x0f)<<12 | rune(value[1]&0x3f)<<6 | rune(value[2]&0x3f)
			size = 3
		}
		if codepoint <= 0xffff {
			units = append(units, uint16(codepoint))
		} else {
			high, low := utf16.EncodeRune(codepoint)
			units = append(units, uint16(high), uint16(low))
		}
		value = value[size:]
	}
	hash := uint32(5381)
	for i := len(units) - 1; i >= 0; i-- {
		hash = hash*33 ^ uint32(units[i])
	}
	return strconv.FormatUint(uint64(hash), 10)
}

func nullablePath(value gopurs_runtime.Value) string {
	if value.UnsafePtr == nil {
		return ""
	}
	if value.Type == gopurs_runtime.TypeString {
		return value.StrVal()
	}
	if value.Type == gopurs_runtime.TypeAny {
		if value.AnyVal() == nil {
			return ""
		}
		if text, ok := value.AnyVal().(string); ok {
			return text
		}
	}
	panic("Expected Nullable String for FFI lookup")
}

func ffiPathExists(name string) bool {
	_, err := os.Stat(name)
	return err == nil
}

func ffiScanDirs(root string, ffiDir string, extra []string) []string {
	spagoDirs := []string{filepath.Join(root, ".spago"), filepath.Join(root, "spago.d")}
	for _, dir := range extra {
		spagoDirs = append(spagoDirs, filepath.Join(root, dir))
	}
	var dirs []string
	for _, dir := range spagoDirs {
		entries, err := os.ReadDir(dir)
		if err != nil {
			if os.IsNotExist(err) {
				continue
			}
			if info, statErr := os.Stat(dir); statErr == nil && !info.IsDir() {
				continue
			}
			panic(err)
		}
		for _, entry := range entries {
			pkgDir := filepath.Join(dir, entry.Name())
			info, err := os.Stat(pkgDir)
			if err != nil {
				panic(err)
			}
			if !info.IsDir() {
				continue
			}
			versions, err := os.ReadDir(pkgDir)
			if err != nil {
				panic(err)
			}
			foundVersion := false
			for _, version := range versions {
				if !strings.HasPrefix(version.Name(), "v") {
					continue
				}
				versionDir := filepath.Join(pkgDir, version.Name())
				info, err := os.Stat(versionDir)
				if err != nil {
					panic(err)
				}
				if info.IsDir() {
					dirs = append(dirs, versionDir)
					foundVersion = true
				}
			}
			if !foundVersion {
				dirs = append(dirs, pkgDir)
			}
		}
	}
	if ffiDir != "" {
		if filepath.IsAbs(ffiDir) {
			dirs = append(dirs, ffiDir)
		} else {
			dirs = append(dirs, filepath.Join(root, ffiDir))
		}
	}
	return append(dirs, root)
}

func FindFfiFileImpl(extension string, extraSpagoDirs []string, ffiDir gopurs_runtime.Value, moduleName string, modulePath gopurs_runtime.Value, _ gopurs_runtime.Value) gopurs_runtime.Value {
	if source := nullablePath(modulePath); source != "" {
		candidate := strings.TrimSuffix(source, ".purs")
		if strings.HasSuffix(source, ".purs") {
			candidate += extension
		}
		if ffiPathExists(candidate) {
			return gopurs_runtime.Str(candidate)
		}
	}
	root, err := os.Getwd()
	if err != nil {
		panic(err)
	}
	for _, dir := range ffiScanDirs(root, nullablePath(ffiDir), extraSpagoDirs) {
		for _, candidate := range []string{
			filepath.Join(dir, "src", filepath.FromSlash(strings.ReplaceAll(moduleName, ".", "/"))) + extension,
			filepath.Join(dir, filepath.FromSlash(strings.ReplaceAll(moduleName, ".", "/"))) + extension,
			filepath.Join(dir, "src", moduleName) + extension,
			filepath.Join(dir, moduleName) + extension,
		} {
			if ffiPathExists(candidate) {
				return gopurs_runtime.Str(candidate)
			}
		}
	}
	return gopurs_runtime.Any(nil)
}

// CompareStringImpl compares native strings and returns one of the three
// orderings; same order as Data.Ord's OrdStringImpl, without the Value
// boundary (the generic T keeps the caller's representation).
func CompareStringImpl[T any](lt T, eq T, gt T, x string, y string) T {
	if x < y {
		return lt
	}
	if x == y {
		return eq
	}
	return gt
}

// CompareIntImpl is the same for Int (native int64) arguments.
func CompareIntImpl[T any](lt T, eq T, gt T, x int64, y int64) T {
	if x < y {
		return lt
	}
	if x == y {
		return eq
	}
	return gt
}
