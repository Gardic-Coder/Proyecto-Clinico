package telemetry

import (
	"strings"
	"testing"
)

func TestSanitizeForLogRemovesSensitiveData(t *testing.T) {
	raw := "falló Paciente Ana Pérez, C.I. V-12345678, correo ana@example.com, " +
		"tel +58 412 123 4567 en /tmp/nota.png y http://ai-ocr:8000/v1/ocr " +
		"dial tcp 172.18.0.5:8000: connection refused\nsegunda línea"

	got := SanitizeForLog(raw)

	for _, forbidden := range []string{
		"Ana Pérez",
		"V-12345678",
		"ana@example.com",
		"412 123 4567",
		"/tmp/nota.png",
		"ai-ocr",
		"172.18.0.5",
	} {
		if strings.Contains(got, forbidden) {
			t.Errorf("SanitizeForLog dejó %q en %q", forbidden, got)
		}
	}
	if !strings.Contains(got, "[REDACTED:") {
		t.Errorf("SanitizeForLog no reemplazó patrones: %q", got)
	}
	if strings.ContainsAny(got, "\r\n") {
		t.Errorf("SanitizeForLog dejó saltos de línea: %q", got)
	}
}

func TestSanitizeForLogBoundsLength(t *testing.T) {
	got := SanitizeForLog(strings.Repeat("x", 2000))
	if len([]rune(got)) > maxLogDetailRunes+1 {
		t.Fatalf("SanitizeForLog devolvió %d runas", len([]rune(got)))
	}
}

func TestSanitizeForLogEmpty(t *testing.T) {
	if got := SanitizeForLog(""); got != "" {
		t.Fatalf("SanitizeForLog(\"\") = %q", got)
	}
}
