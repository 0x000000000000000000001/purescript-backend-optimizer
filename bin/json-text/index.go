package purescript

// Validate syntax and build a call-local index together. Every value, including
// ignored members, is validated before schema decoding starts. Strings become
// owned only when they enter the final result; cursors never escape as Json.
import (
	"encoding/binary"
	"math/bits"
	"strconv"
	"strings"
	"sync"
	"unicode/utf8"
	"unsafe"
)

// Scalars store their source end (plus a string-normalization flag), arrays
// their length, and objects the last key token. Key.next links to the preceding
// key in that object; value.next always skips the complete value subtree.
type directToken struct{ start, end, next uint32 }

var directTokenPool = sync.Pool{}

const (
	directMaxPoolTokens  = 2 << 20
	directStringArenaCap = 16384
)

type directDocument struct {
	text        string
	tokens      []directToken
	pooled      *[]directToken
	stringChunk []byte
}

func (d *directDocument) release() {
	if d == nil || d.pooled == nil {
		return
	}
	buf := d.tokens
	d.tokens = nil
	p := d.pooled
	d.pooled = nil
	if cap(buf) <= directMaxPoolTokens {
		*p = buf[:0]
		directTokenPool.Put(p)
	}
}

func (d *directDocument) cloneBytesOwned(src []byte) string {
	n := len(src)
	if n == 0 {
		return ""
	}
	if cap(d.stringChunk)-len(d.stringChunk) >= n {
		off := len(d.stringChunk)
		d.stringChunk = append(d.stringChunk, src...)
		return unsafe.String(&d.stringChunk[off], n)
	}
	return d.cloneBytesOwnedSlow(src)
}

func (d *directDocument) cloneBytesOwnedSlow(src []byte) string {
	n := len(src)
	if n > directStringArenaCap/2 {
		b := make([]byte, n)
		copy(b, src)
		return unsafe.String(&b[0], n)
	}
	b := make([]byte, n, directStringArenaCap)
	copy(b, src)
	d.stringChunk = b
	return unsafe.String(&b[0], n)
}

func (d *directDocument) cloneOwned(s string) string {
	n := len(s)
	if n == 0 {
		return ""
	}
	if cap(d.stringChunk)-len(d.stringChunk) >= n {
		off := len(d.stringChunk)
		d.stringChunk = append(d.stringChunk, s...)
		return unsafe.String(&d.stringChunk[off], n)
	}
	return d.cloneOwnedSlow(s)
}

func (d *directDocument) cloneOwnedSlow(s string) string {
	n := len(s)
	if n > directStringArenaCap/2 {
		return strings.Clone(s)
	}
	b := make([]byte, n, directStringArenaCap)
	copy(b, s)
	d.stringChunk = b
	return unsafe.String(&b[0], n)
}

type directCursor struct {
	document *directDocument
	index    uint32
}
type directParser struct {
	document directDocument
	pos      int
}

const directNormalize uint32 = 1 << 31

func directIndex(text string) (directCursor, bool) {
	if uint64(len(text)) >= uint64(directNormalize) {
		return directCursor{}, false
	}
	wantCap := len(text)/6 + 8
	var pooled *[]directToken
	var tokens []directToken
	if v := directTokenPool.Get(); v != nil {
		pooled = v.(*[]directToken)
		tokens = (*pooled)[:0]
	}
	if cap(tokens) < wantCap {
		tokens = make([]directToken, 0, wantCap)
		pooled = &tokens
	}
	p := directParser{document: directDocument{text: text, tokens: tokens, pooled: pooled}}
	if !p.value(0) {
		p.document.release()
		return directCursor{}, false
	}
	p.space()
	if p.pos != len(text) {
		p.document.release()
		return directCursor{}, false
	}
	return directCursor{&p.document, 0}, true
}
func (p *directParser) space() {
	if p.pos < len(p.document.text) && p.document.text[p.pos] > ' ' {
		return
	}
	p.spaceSlow()
}
func (p *directParser) spaceSlow() {
	pos := p.pos
	text := p.document.text
	n := len(text)
	for pos < n {
		switch text[pos] {
		case ' ', '\t', '\n', '\r':
			pos++
		default:
			p.pos = pos
			return
		}
	}
	p.pos = pos
}
func (p *directParser) take(c byte) bool {
	if p.pos < len(p.document.text) && p.document.text[p.pos] == c {
		p.pos++
		return true
	}
	return false
}
func (p *directParser) value(depth int) bool {
	p.space()
	text := p.document.text
	if p.pos == len(text) {
		return false
	}
	index := len(p.document.tokens)
	start := p.pos
	switch text[start] {
	case '{', '[':
		if depth >= 10000 {
			return false
		}
		object := text[start] == '{'
		end := byte(']')
		if object {
			end = '}'
		}
		p.pos++
		p.document.tokens = append(p.document.tokens, directToken{start: uint32(start)})
		p.space()
		var count, lastKey uint32
		if !p.take(end) {
			for {
				if object {
					key := uint32(len(p.document.tokens))
					if !p.string() {
						return false
					}
					p.document.tokens[key].next = lastKey
					lastKey = key
					p.space()
					if !p.take(':') {
						return false
					}
				}
				if !p.value(depth + 1) {
					return false
				}
				count++
				p.space()
				if p.take(end) {
					break
				}
				if !p.take(',') {
					return false
				}
				p.space()
			}
		}
		if object {
			count = lastKey
		}
		p.document.tokens[index].end = count
		p.document.tokens[index].next = uint32(len(p.document.tokens))
		return true
	case '"':
		return p.string()
	case 't':
		if !strings.HasPrefix(text[start:], "true") {
			return false
		}
		p.pos += 4
	case 'f':
		if !strings.HasPrefix(text[start:], "false") {
			return false
		}
		p.pos += 5
	case 'n':
		if !strings.HasPrefix(text[start:], "null") {
			return false
		}
		p.pos += 4
	default:
		if !p.number() {
			return false
		}
	}
	p.document.tokens = append(p.document.tokens, directToken{uint32(start), uint32(p.pos), uint32(index + 1)})
	return true
}
func (p *directParser) string() bool {
	text := p.document.text
	start := p.pos
	if !p.take('"') {
		return false
	}
	pos := p.pos
	n := len(text)
	rawBytes := unsafe.Slice(unsafe.StringData(text), n)
	escaped, nonASCII := false, false
	for pos < n {
		for pos+8 <= n {
			w := binary.LittleEndian.Uint64(rawBytes[pos:])
			ctrlOrHi := ((w - 0x2020202020202020) | w) & 0x8080808080808080
			q := w ^ 0x2222222222222222
			isQuote := (q - 0x0101010101010101) & ^q & 0x8080808080808080
			s := w ^ 0x5c5c5c5c5c5c5c5c
			isSlash := (s - 0x0101010101010101) & ^s & 0x8080808080808080
			if mask := ctrlOrHi | isQuote | isSlash; mask != 0 {
				pos += bits.TrailingZeros64(mask) >> 3
				goto special
			}
			pos += 8
		}
		for pos < n {
			c := text[pos]
			if c >= 0x20 && c != '"' && c != '\\' && c < utf8.RuneSelf {
				pos++
				continue
			}
			goto special
		}
		p.pos = pos
		return false
	special:
		c := text[pos]
		pos++
		if c == '"' {
			end := uint32(pos)
			if escaped || (nonASCII && !utf8.ValidString(text[start+1:pos-1])) {
				end |= directNormalize
			}
			p.pos = pos
			p.document.tokens = append(p.document.tokens, directToken{uint32(start), end, uint32(len(p.document.tokens) + 1)})
			return true
		}
		if c < 0x20 {
			p.pos = pos
			return false
		}
		if c >= utf8.RuneSelf {
			nonASCII = true
			for pos < n && text[pos] >= utf8.RuneSelf {
				pos++
			}
			continue
		}
		escaped = true
		if pos == n {
			p.pos = pos
			return false
		}
		escape := text[pos]
		pos++
		switch escape {
		case '"', '\\', '/', 'b', 'f', 'n', 'r', 't':
		case 'u':
			if _, ok := argonautJSONHex4(text, pos); !ok {
				p.pos = pos
				return false
			}
			pos += 4
		default:
			p.pos = pos
			return false
		}
	}
	p.pos = pos
	return false
}
func (p *directParser) number() bool {
	text := p.document.text
	n := len(text)
	start := p.pos
	pos := start
	if pos < n && text[pos] == '-' {
		pos++
	}
	if pos == n {
		p.pos = pos
		return false
	}
	if text[pos] == '0' {
		pos++
	} else {
		if text[pos] < '1' || text[pos] > '9' {
			p.pos = pos
			return false
		}
		pos++
		for pos < n && text[pos] >= '0' && text[pos] <= '9' {
			pos++
		}
	}
	integer := true
	if pos < n && text[pos] == '.' {
		integer = false
		pos++
		digits := pos
		for pos < n && text[pos] >= '0' && text[pos] <= '9' {
			pos++
		}
		if digits == pos {
			p.pos = pos
			return false
		}
	}
	if pos < n && (text[pos] == 'e' || text[pos] == 'E') {
		integer = false
		pos++
		if pos < n && (text[pos] == '+' || text[pos] == '-') {
			pos++
		}
		digits := pos
		for pos < n && text[pos] >= '0' && text[pos] <= '9' {
			pos++
		}
		if digits == pos {
			p.pos = pos
			return false
		}
	}
	p.pos = pos
	// Short integers are finite by construction. Overflow in every other
	// number must fail even if the schema never reads that member.
	if !integer || pos-start > 15 {
		if _, err := strconv.ParseFloat(text[start:pos], 64); err != nil {
			return false
		}
	}
	return true
}
func (cursor directCursor) kind() byte {
	return cursor.document.text[cursor.document.tokens[cursor.index].start]
}
func (cursor directCursor) string(owned bool) string {
	token := cursor.document.tokens[cursor.index]
	text := cursor.document.text[token.start+1 : (token.end&^directNormalize)-1]
	if token.end&directNormalize != 0 {
		value, ok := argonautUnquoteJSON(text)
		if !ok {
			panic("validated string")
		}
		return value
	}
	if owned {
		d := cursor.document
		n := len(text)
		if n == 0 {
			return ""
		}
		if cap(d.stringChunk)-len(d.stringChunk) >= n {
			off := len(d.stringChunk)
			d.stringChunk = append(d.stringChunk, text...)
			return unsafe.String(&d.stringChunk[off], n)
		}
		return d.cloneOwnedSlow(text)
	}
	return text
}
func (cursor directCursor) native() any {
	token := cursor.document.tokens[cursor.index]
	switch cursor.kind() {
	case '{':
		return cursor
	case '[':
		items := make([]any, token.end)
		i := 0
		for at := cursor.index + 1; at < token.next; at = cursor.document.tokens[at].next {
			items[i] = directCursor{cursor.document, at}
			i++
		}
		return items
	case '"':
		return cursor.string(true)
	case 't':
		return true
	case 'f':
		return false
	case 'n':
		return nil
	default:
		value, err := strconv.ParseFloat(cursor.document.text[token.start:token.end], 64)
		if err != nil {
			panic(err)
		}
		return value
	}
}
func (cursor directCursor) JSONLookup(key string) (any, bool) {
	value, ok := tcCursor(cursor).Lookup(key)
	if !ok {
		return nil, false
	}
	return directCursor(value), true
}
func (cursor directCursor) keys() []string {
	keys := []string{}
	for at := cursor.index + 1; at < cursor.document.tokens[cursor.index].next; {
		name := (directCursor{cursor.document, at}).string(true)
		exists := false
		for _, key := range keys {
			if key == name {
				exists = true
				break
			}
		}
		if !exists {
			keys = append(keys, name)
		}
		at = cursor.document.tokens[at+1].next
	}
	return keys
}

// Only the existing cold source-span boundary materializes a public Json.
func directMaterialize(raw any) any {
	cursor, ok := raw.(directCursor)
	if !ok {
		return ntNative(raw)
	}
	if cursor.kind() == '{' {
		object := make(map[string]any)
		for _, key := range cursor.keys() {
			value, _ := cursor.JSONLookup(key)
			object[key] = directMaterialize(value)
		}
		return object
	}
	value := cursor.native()
	if array, ok := value.([]any); ok {
		for i, item := range array {
			array[i] = directMaterialize(item)
		}
	}
	return value
}
