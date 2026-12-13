package main

import (
	"bytes"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"math"
	"sort"
	"strconv"
	"strings"
	"unicode/utf16"
)

type ValueType string

const (
	TypeI8    ValueType = "i8"
	TypeU8    ValueType = "u8"
	TypeI16   ValueType = "i16"
	TypeU16   ValueType = "u16"
	TypeI32   ValueType = "i32"
	TypeU32   ValueType = "u32"
	TypeI64   ValueType = "i64"
	TypeU64   ValueType = "u64"
	TypeF32   ValueType = "f32"
	TypeF64   ValueType = "f64"
	TypeUTF8  ValueType = "utf8"
	TypeUTF16 ValueType = "utf16"
	TypeAOB   ValueType = "aob"
)

func (t ValueType) IsNumeric() bool {
	switch t {
	case TypeI8, TypeU8, TypeI16, TypeU16, TypeI32, TypeU32, TypeI64, TypeU64, TypeF32, TypeF64:
		return true
	default:
		return false
	}
}

func (t ValueType) IsFloat() bool {
	return t == TypeF32 || t == TypeF64
}

func (t ValueType) ByteSize() int {
	switch t {
	case TypeI8, TypeU8:
		return 1
	case TypeI16, TypeU16:
		return 2
	case TypeI32, TypeU32, TypeF32:
		return 4
	case TypeI64, TypeU64, TypeF64:
		return 8
	default:
		return 0
	}
}

func (t ValueType) Alignment() int {
	switch t {
	case TypeI8, TypeU8, TypeUTF8, TypeAOB:
		return 1
	case TypeI16, TypeU16, TypeUTF16:
		return 2
	case TypeI32, TypeU32, TypeF32:
		return 4
	case TypeI64, TypeU64, TypeF64:
		return 8
	default:
		return 1
	}
}

type CompareMode string

const (
	CmpExact       CompareMode = "exact"
	CmpGreater     CompareMode = "greater"
	CmpLess        CompareMode = "less"
	CmpBetween     CompareMode = "between"
	CmpUnknown     CompareMode = "unknown"
	CmpIncreased   CompareMode = "increased"
	CmpIncreasedBy CompareMode = "increasedBy"
	CmpDecreased   CompareMode = "decreased"
	CmpDecreasedBy CompareMode = "decreasedBy"
	CmpChanged     CompareMode = "changed"
	CmpUnchanged   CompareMode = "unchanged"
)

type NumericValue struct {
	I64 int64
	U64 uint64
	F64 float64
}

func parseNumeric(raw string, vt ValueType, isHex bool) (NumericValue, error) {
	s := strings.TrimSpace(raw)
	if s == "" {
		return NumericValue{}, fmt.Errorf("请输入有效数值")
	}
	base := 10
	if isHex {
		base = 16
		s = strings.TrimPrefix(strings.TrimPrefix(s, "0x"), "0X")
	} else if strings.HasPrefix(s, "0x") || strings.HasPrefix(s, "0X") {
		base = 16
		s = s[2:]
	}

	switch vt {
	case TypeI8:
		v, err := strconv.ParseInt(s, base, 8)
		return NumericValue{I64: v, U64: uint64(v), F64: float64(v)}, err
	case TypeU8:
		v, err := strconv.ParseUint(s, base, 8)
		return NumericValue{I64: int64(v), U64: v, F64: float64(v)}, err
	case TypeI16:
		v, err := strconv.ParseInt(s, base, 16)
		return NumericValue{I64: v, U64: uint64(v), F64: float64(v)}, err
	case TypeU16:
		v, err := strconv.ParseUint(s, base, 16)
		return NumericValue{I64: int64(v), U64: v, F64: float64(v)}, err
	case TypeI32:
		v, err := strconv.ParseInt(s, base, 32)
		return NumericValue{I64: v, U64: uint64(v), F64: float64(v)}, err
	case TypeU32:
		v, err := strconv.ParseUint(s, base, 32)
		return NumericValue{I64: int64(v), U64: v, F64: float64(v)}, err
	case TypeI64:
		v, err := strconv.ParseInt(s, base, 64)
		return NumericValue{I64: v, U64: uint64(v), F64: float64(v)}, err
	case TypeU64:
		v, err := strconv.ParseUint(s, base, 64)
		return NumericValue{I64: int64(v), U64: v, F64: float64(v)}, err
	case TypeF32:
		v, err := strconv.ParseFloat(s, 32)
		return NumericValue{F64: v}, err
	case TypeF64:
		v, err := strconv.ParseFloat(s, 64)
		return NumericValue{F64: v}, err
	default:
		return NumericValue{}, fmt.Errorf("不支持的数值类型：%s", vt)
	}
}

func decodeNumeric(b []byte, vt ValueType) (NumericValue, bool) {
	if len(b) < vt.ByteSize() {
		return NumericValue{}, false
	}
	switch vt {
	case TypeI8:
		v := int64(int8(b[0]))
		return NumericValue{I64: v, U64: uint64(v), F64: float64(v)}, true
	case TypeU8:
		v := uint64(b[0])
		return NumericValue{I64: int64(v), U64: v, F64: float64(v)}, true
	case TypeI16:
		v := int64(int16(binary.LittleEndian.Uint16(b)))
		return NumericValue{I64: v, U64: uint64(v), F64: float64(v)}, true
	case TypeU16:
		v := uint64(binary.LittleEndian.Uint16(b))
		return NumericValue{I64: int64(v), U64: v, F64: float64(v)}, true
	case TypeI32:
		v := int64(int32(binary.LittleEndian.Uint32(b)))
		return NumericValue{I64: v, U64: uint64(v), F64: float64(v)}, true
	case TypeU32:
		v := uint64(binary.LittleEndian.Uint32(b))
		return NumericValue{I64: int64(v), U64: v, F64: float64(v)}, true
	case TypeI64:
		v := int64(binary.LittleEndian.Uint64(b))
		return NumericValue{I64: v, U64: uint64(v), F64: float64(v)}, true
	case TypeU64:
		v := binary.LittleEndian.Uint64(b)
		return NumericValue{I64: int64(v), U64: v, F64: float64(v)}, true
	case TypeF32:
		f := float64(math.Float32frombits(binary.LittleEndian.Uint32(b)))
		if math.IsNaN(f) || math.IsInf(f, 0) {
			return NumericValue{}, false
		}
		return NumericValue{F64: f}, true
	case TypeF64:
		f := math.Float64frombits(binary.LittleEndian.Uint64(b))
		if math.IsNaN(f) || math.IsInf(f, 0) {
			return NumericValue{}, false
		}
		return NumericValue{F64: f}, true
	default:
		return NumericValue{}, false
	}
}

func encodeValue(raw string, vt ValueType, isHex bool) ([]byte, error) {
	switch vt {
	case TypeUTF8:
		if raw == "" {
			return nil, fmt.Errorf("请输入文本内容")
		}
		return []byte(raw), nil
	case TypeUTF16:
		if raw == "" {
			return nil, fmt.Errorf("请输入文本内容")
		}
		units := utf16.Encode([]rune(raw))
		out := make([]byte, len(units)*2)
		for i, u := range units {
			binary.LittleEndian.PutUint16(out[i*2:], u)
		}
		return out, nil
	case TypeAOB:
		pattern, mask, err := parseAOB(raw)
		if err != nil {
			return nil, err
		}
		for _, m := range mask {
			if !m {
				return nil, fmt.Errorf("写入字节数组时不能包含通配符 ??")
			}
		}
		return pattern, nil
	default:
		nv, err := parseNumeric(raw, vt, isHex)
		if err != nil {
			return nil, err
		}
		out := make([]byte, vt.ByteSize())
		switch vt {
		case TypeI8:
			out[0] = byte(int8(nv.I64))
		case TypeU8:
			out[0] = byte(nv.U64)
		case TypeI16:
			binary.LittleEndian.PutUint16(out, uint16(int16(nv.I64)))
		case TypeU16:
			binary.LittleEndian.PutUint16(out, uint16(nv.U64))
		case TypeI32:
			binary.LittleEndian.PutUint32(out, uint32(int32(nv.I64)))
		case TypeU32:
			binary.LittleEndian.PutUint32(out, uint32(nv.U64))
		case TypeI64:
			binary.LittleEndian.PutUint64(out, uint64(nv.I64))
		case TypeU64:
			binary.LittleEndian.PutUint64(out, nv.U64)
		case TypeF32:
			binary.LittleEndian.PutUint32(out, math.Float32bits(float32(nv.F64)))
		case TypeF64:
			binary.LittleEndian.PutUint64(out, math.Float64bits(nv.F64))
		}
		return out, nil
	}
}

func formatBytes(b []byte, vt ValueType) string {
	switch vt {
	case TypeUTF8:
		if idx := bytes.IndexByte(b, 0); idx >= 0 {
			b = b[:idx]
		}
		return string(b)
	case TypeUTF16:
		n := len(b) / 2
		units := make([]uint16, 0, n)
		for i := 0; i < n; i++ {
			u := binary.LittleEndian.Uint16(b[i*2:])
			if u == 0 {
				break
			}
			units = append(units, u)
		}
		return string(utf16.Decode(units))
	case TypeAOB:
		parts := make([]string, len(b))
		for i, v := range b {
			parts[i] = fmt.Sprintf("%02X", v)
		}
		return strings.Join(parts, " ")
	default:
		nv, ok := decodeNumeric(b, vt)
		if !ok {
			return "NaN"
		}
		switch vt {
		case TypeI8, TypeI16, TypeI32, TypeI64:
			return strconv.FormatInt(nv.I64, 10)
		case TypeU8, TypeU16, TypeU32, TypeU64:
			return strconv.FormatUint(nv.U64, 10)
		case TypeF32:
			return strconv.FormatFloat(nv.F64, 'g', 7, 32)
		case TypeF64:
			return strconv.FormatFloat(nv.F64, 'g', 12, 64)
		default:
			return ""
		}
	}
}

func parseAOB(raw string) ([]byte, []bool, error) {
	tokens := strings.Fields(strings.TrimSpace(raw))
	if len(tokens) == 0 {
		return nil, nil, fmt.Errorf("请输入至少一个十六进制字节")
	}
	pattern := make([]byte, len(tokens))
	mask := make([]bool, len(tokens))
	for i, tok := range tokens {
		if tok == "?" || tok == "??" || tok == "*" || tok == "**" {
			mask[i] = false
			continue
		}
		tok = strings.TrimPrefix(strings.TrimPrefix(tok, "0x"), "0X")
		if len(tok) != 2 {
			return nil, nil, fmt.Errorf("无效字节：%s（请使用两位十六进制或 ??）", tok)
		}
		decoded, err := hex.DecodeString(tok)
		if err != nil || len(decoded) != 1 {
			return nil, nil, fmt.Errorf("无效字节：%s", tok)
		}
		pattern[i] = decoded[0]
		mask[i] = true
	}
	return pattern, mask, nil
}

func matchAOB(buf []byte, pattern []byte, mask []bool) bool {
	if len(buf) < len(pattern) {
		return false
	}
	for i := range pattern {
		if mask[i] && buf[i] != pattern[i] {
			return false
		}
	}
	return true
}

func floatTolerance(vt ValueType) float64 {
	if vt == TypeF32 {
		return 1e-3
	}
	return 1e-6
}

func matchNumericFirst(cur NumericValue, vt ValueType, mode CompareMode, v1, v2 NumericValue) bool {
	switch mode {
	case CmpExact:
		return equalNumeric(cur, v1, vt)
	case CmpGreater:
		return compareNumeric(cur, v1, vt) > 0
	case CmpLess:
		return compareNumeric(cur, v1, vt) < 0
	case CmpBetween:
		lo, hi := v1, v2
		if compareNumeric(lo, hi, vt) > 0 {
			lo, hi = hi, lo
		}
		return compareNumeric(cur, lo, vt) >= 0 && compareNumeric(cur, hi, vt) <= 0
	default:
		return false
	}
}

func matchNumericNext(cur, prev NumericValue, vt ValueType, mode CompareMode, v1, v2 NumericValue) bool {
	switch mode {
	case CmpExact, CmpGreater, CmpLess, CmpBetween:
		return matchNumericFirst(cur, vt, mode, v1, v2)
	case CmpIncreased:
		return compareNumeric(cur, prev, vt) > 0
	case CmpDecreased:
		return compareNumeric(cur, prev, vt) < 0
	case CmpChanged:
		return !equalNumeric(cur, prev, vt)
	case CmpUnchanged:
		return equalNumeric(cur, prev, vt)
	case CmpIncreasedBy:
		return deltaEquals(cur, prev, v1, vt, true)
	case CmpDecreasedBy:
		return deltaEquals(cur, prev, v1, vt, false)
	default:
		return false
	}
}

func equalNumeric(a, b NumericValue, vt ValueType) bool {
	switch vt {
	case TypeI8, TypeI16, TypeI32, TypeI64:
		return a.I64 == b.I64
	case TypeU8, TypeU16, TypeU32, TypeU64:
		return a.U64 == b.U64
	case TypeF32, TypeF64:
		return math.Abs(a.F64-b.F64) <= floatTolerance(vt)
	default:
		return false
	}
}

func compareNumeric(a, b NumericValue, vt ValueType) int {
	switch vt {
	case TypeI8, TypeI16, TypeI32, TypeI64:
		if a.I64 < b.I64 {
			return -1
		}
		if a.I64 > b.I64 {
			return 1
		}
		return 0
	case TypeU8, TypeU16, TypeU32, TypeU64:
		if a.U64 < b.U64 {
			return -1
		}
		if a.U64 > b.U64 {
			return 1
		}
		return 0
	case TypeF32, TypeF64:
		tol := floatTolerance(vt)
		diff := a.F64 - b.F64
		if math.Abs(diff) <= tol {
			return 0
		}
		if diff < 0 {
			return -1
		}
		return 1
	default:
		return 0
	}
}

func deltaEquals(cur, prev, delta NumericValue, vt ValueType, inc bool) bool {
	switch vt {
	case TypeI8, TypeI16, TypeI32, TypeI64:
		if inc {
			return cur.I64-prev.I64 == delta.I64
		}
		return prev.I64-cur.I64 == delta.I64
	case TypeU8, TypeU16, TypeU32, TypeU64:
		if inc {
			return cur.U64 >= prev.U64 && cur.U64-prev.U64 == delta.U64
		}
		return prev.U64 >= cur.U64 && prev.U64-cur.U64 == delta.U64
	case TypeF32, TypeF64:
		diff := cur.F64 - prev.F64
		if !inc {
			diff = prev.F64 - cur.F64
		}
		return math.Abs(diff-delta.F64) <= floatTolerance(vt)
	default:
		return false
	}
}

func formatModuleOffset(addr uint64, modules []ModuleInfo) string {
	idx := sort.Search(len(modules), func(i int) bool {
		return modules[i].Base+modules[i].Size > addr
	})
	if idx < len(modules) {
		m := modules[idx]
		if addr >= m.Base && addr < m.Base+m.Size {
			return fmt.Sprintf("%s+%X", m.Name, addr-m.Base)
		}
	}
	return ""
}

func resolveAddress(addrStr, moduleOffset string, modules []ModuleInfo) (uint64, error) {
	if strings.TrimSpace(moduleOffset) != "" {
		if resolved, ok := parseModuleOffset(moduleOffset, modules); ok {
			return resolved, nil
		}
	}
	s := strings.TrimSpace(addrStr)
	if s == "" {
		return 0, fmt.Errorf("无效地址")
	}
	if strings.Contains(s, "+") {
		if resolved, ok := parseModuleOffset(s, modules); ok {
			return resolved, nil
		}
		return 0, fmt.Errorf("未找到对应模块：%s", s)
	}
	s = strings.TrimPrefix(strings.TrimPrefix(s, "0x"), "0X")
	v, err := strconv.ParseUint(s, 16, 64)
	if err != nil {
		return 0, fmt.Errorf("无效十六进制地址：%s", addrStr)
	}
	return v, nil
}

func parseModuleOffset(spec string, modules []ModuleInfo) (uint64, bool) {
	parts := strings.SplitN(strings.TrimSpace(spec), "+", 2)
	if len(parts) != 2 {
		return 0, false
	}
	modName := strings.TrimSpace(parts[0])
	offStr := strings.TrimSpace(parts[1])
	offStr = strings.TrimPrefix(strings.TrimPrefix(offStr, "0x"), "0X")
	off, err := strconv.ParseUint(offStr, 16, 64)
	if err != nil {
		return 0, false
	}
	for _, m := range modules {
		if strings.EqualFold(m.Name, modName) {
			return m.Base + off, true
		}
	}
	return 0, false
}

type Candidate struct {
	Address uint64
	Raw     [8]byte
	Len     uint8
}

type RegionDump struct {
	Base uint64
	Data []byte
}

type ScanSnapshot struct {
	ValueType       ValueType
	Aligned         bool
	WritableOnly    bool
	ByteLen         int
	Candidates      []Candidate
	RegionSnapshots []RegionDump
	Step            int
	TotalCount      int
}
