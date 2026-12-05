package jobopts

import (
	"encoding/json"
	"testing"

	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
)

func TestParseOCRDefaults(t *testing.T) {
	raw, err := Parse(domain.KindOCR, "")
	if err != nil {
		t.Fatalf("Parse: %v", err)
	}
	opts, err := ParseOCR(raw)
	if err != nil {
		t.Fatalf("ParseOCR: %v", err)
	}
	if opts.Lang != "spa+eng" || opts.PSM != 6 || opts.Engine != "" || opts.Preprocess != "auto" {
		t.Fatalf("defaults = %+v", opts)
	}
}

func TestParseOCRValid(t *testing.T) {
	raw, err := Parse(domain.KindOCR, `{"lang":"eng","psm":11,"engine":"tesseract","preprocess":"binary"}`)
	if err != nil {
		t.Fatalf("Parse: %v", err)
	}
	opts, err := ParseOCR(raw)
	if err != nil {
		t.Fatalf("ParseOCR: %v", err)
	}
	if opts.Lang != "eng" || opts.PSM != 11 || opts.Engine != "tesseract" || opts.Preprocess != "binary" {
		t.Fatalf("opts = %+v", opts)
	}
}

func TestParseOCRRejectsInvalid(t *testing.T) {
	cases := []string{
		`{"lang":"fr"}`,
		`{"psm":1}`,
		`{"psm":"6"}`,
		`{"engine":"paddle"}`,
		`{"preprocess":"binary"}`,
		`{"preprocess":"binario","engine":"tesseract"}`,
		`{"extra":true}`,
		`{"lang":"spa"} trailing`,
		`[]`,
		`{"lang":`,
	}
	for _, raw := range cases {
		if _, err := Parse(domain.KindOCR, raw); err == nil {
			t.Fatalf("opciones %q debían fallar", raw)
		}
	}
}

func TestParseOCRRejectsOversized(t *testing.T) {
	raw := `{"lang":"` + string(make([]byte, maxOptionsBytes)) + `"}`
	if _, err := Parse(domain.KindOCR, raw); err == nil {
		t.Fatal("opciones gigantes debían fallar")
	}
}

func TestParseASRRejectsOptions(t *testing.T) {
	if _, err := Parse(domain.KindASR, `{"language":"es"}`); err == nil {
		t.Fatal("ASR no debe aceptar opciones")
	}
	raw, err := Parse(domain.KindASR, "{}")
	if err != nil {
		t.Fatalf("Parse ASR: %v", err)
	}
	if string(raw) != "{}" {
		t.Fatalf("raw = %s", raw)
	}
}

func TestParseOCRCanonicalizes(t *testing.T) {
	raw, err := Parse(domain.KindOCR, `{"engine":"RAPIDOCR","lang":"SPA+ENG","preprocess":"NONE","psm":6}`)
	if err != nil {
		t.Fatalf("Parse: %v", err)
	}
	var got map[string]any
	if err := json.Unmarshal(raw, &got); err != nil {
		t.Fatalf("json: %v", err)
	}
	if got["engine"] != "rapidocr" || got["lang"] != "spa+eng" || got["preprocess"] != "none" {
		t.Fatalf("canonical = %v", got)
	}
}
