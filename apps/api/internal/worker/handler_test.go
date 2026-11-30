package worker

import (
	"strings"
	"testing"
)

func TestApplyMappingReplacesOriginals(t *testing.T) {
	mapping := map[string]string{
		"[PACIENTE_1]": "Ana Pérez",
		"[CEDULA_1]":   "V-12.345.678",
	}

	got := applyMapping(mapping, "Paciente Ana Pérez, C.I. V-12.345.678.")
	want := "Paciente [PACIENTE_1], C.I. [CEDULA_1]."

	if got != want {
		t.Fatalf("applyMapping = %q, quiero %q", got, want)
	}
}

func TestApplyMappingIgnoresEmptyValues(t *testing.T) {
	mapping := map[string]string{"[X_1]": ""}
	if got := applyMapping(mapping, "texto"); got != "texto" {
		t.Fatalf("applyMapping = %q", got)
	}
}

func TestPublicErrorIsBounded(t *testing.T) {
	long := strings.Repeat("e", 500)
	got := publicError(errString(long))
	if len(got) > 200 {
		t.Fatalf("publicError devolvió %d caracteres", len(got))
	}
}

type errString string

func (e errString) Error() string { return string(e) }
