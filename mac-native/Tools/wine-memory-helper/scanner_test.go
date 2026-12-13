package main

import (
	"bytes"
	"testing"
)

func TestEncodeAndFormatNumeric(t *testing.T) {
	cases := []struct {
		vt   ValueType
		raw  string
		hex  bool
		want string
	}{
		{TypeI8, "-42", false, "-42"},
		{TypeU8, "250", false, "250"},
		{TypeI16, "-1234", false, "-1234"},
		{TypeU16, "65000", false, "65000"},
		{TypeI32, "999999", false, "999999"},
		{TypeI32, "FF", true, "255"},
		{TypeU32, "3000000000", false, "3000000000"},
		{TypeI64, "-1234567890123", false, "-1234567890123"},
		{TypeF32, "12.5", false, "12.5"},
		{TypeF64, "3.1415926", false, "3.1415926"},
	}
	for _, tc := range cases {
		b, err := encodeValue(tc.raw, tc.vt, tc.hex)
		if err != nil {
			t.Fatalf("encode %s(%s): %v", tc.vt, tc.raw, err)
		}
		got := formatBytes(b, tc.vt)
		if got != tc.want {
			t.Fatalf("format %s(%s): got %q want %q", tc.vt, tc.raw, got, tc.want)
		}
	}
}

func TestEncodeAndFormatTextAndAOB(t *testing.T) {
	b, err := encodeValue("HP999", TypeUTF8, false)
	if err != nil || string(b) != "HP999" {
		t.Fatalf("utf8 encode failed: %v %q", err, string(b))
	}
	b16, err := encodeValue("金币", TypeUTF16, false)
	if err != nil {
		t.Fatalf("utf16 encode failed: %v", err)
	}
	if got := formatBytes(b16, TypeUTF16); got != "金币" {
		t.Fatalf("utf16 roundtrip: got %q", got)
	}

	pat, mask, err := parseAOB("48 8B ?? 01 ? FF")
	if err != nil {
		t.Fatalf("parseAOB: %v", err)
	}
	if len(pat) != 6 || mask[2] || mask[4] || !mask[0] || !mask[5] {
		t.Fatalf("unexpected AOB mask: %v", mask)
	}
	if !matchAOB([]byte{0x48, 0x8B, 0x99, 0x01, 0xAB, 0xFF}, pat, mask) {
		t.Fatalf("expected AOB match")
	}
	if matchAOB([]byte{0x48, 0x8B, 0x99, 0x02, 0xAB, 0xFF}, pat, mask) {
		t.Fatalf("unexpected AOB match")
	}
	if _, err := encodeValue("48 ?? FF", TypeAOB, false); err == nil {
		t.Fatalf("expected error writing wildcard AOB")
	}
	rawAOB, err := encodeValue("48 8B FF", TypeAOB, false)
	if err != nil || !bytes.Equal(rawAOB, []byte{0x48, 0x8B, 0xFF}) {
		t.Fatalf("encode AOB failed: %v %x", err, rawAOB)
	}
}

func TestCompareNumericModes(t *testing.T) {
	prev := NumericValue{I64: 100, U64: 100, F64: 100}
	cur := NumericValue{I64: 125, U64: 125, F64: 125}
	delta := NumericValue{I64: 25, U64: 25, F64: 25}

	if !matchNumericNext(cur, prev, TypeI32, CmpIncreased, NumericValue{}, NumericValue{}) {
		t.Fatal("expected increased")
	}
	if !matchNumericNext(cur, prev, TypeI32, CmpIncreasedBy, delta, NumericValue{}) {
		t.Fatal("expected increasedBy 25")
	}
	if matchNumericNext(cur, prev, TypeI32, CmpDecreased, NumericValue{}, NumericValue{}) {
		t.Fatal("did not expect decreased")
	}
	if !matchNumericFirst(cur, TypeI32, CmpBetween, NumericValue{I64: 100}, NumericValue{I64: 150}) {
		t.Fatal("expected between")
	}
	if !matchNumericNext(NumericValue{F64: 100.0002}, NumericValue{F64: 100.0}, TypeF32, CmpUnchanged, NumericValue{}, NumericValue{}) {
		t.Fatal("expected float32 within tolerance to be unchanged")
	}
}

func TestModuleOffsetResolution(t *testing.T) {
	mods := []ModuleInfo{
		{Name: "Game.exe", Base: 0x140000000, Size: 0x500000},
		{Name: "UnityPlayer.dll", Base: 0x7FF000000000, Size: 0x2000000},
	}
	if got := formatModuleOffset(0x140012340, mods); got != "Game.exe+12340" {
		t.Fatalf("formatModuleOffset got %q", got)
	}
	if got := formatModuleOffset(0x20000000, mods); got != "" {
		t.Fatalf("expected empty moduleOffset, got %q", got)
	}
	addr, err := resolveAddress("", "game.exe+12340", mods)
	if err != nil || addr != 0x140012340 {
		t.Fatalf("resolveAddress moduleOffset: %x %v", addr, err)
	}
	addr2, err := resolveAddress("0x140012340", "", mods)
	if err != nil || addr2 != 0x140012340 {
		t.Fatalf("resolveAddress hex: %x %v", addr2, err)
	}
}
