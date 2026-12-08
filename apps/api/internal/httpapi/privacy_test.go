package httpapi

import (
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
)

func TestPrivacyPolicyCoherenceWithServerAIAndZK(t *testing.T) {
	srv := New(config.Config{
		JWTSecret: []byte("test-secret-32-bytes-minimum-len!"),
	}, slog.New(slog.NewTextHandler(io.Discard, nil)), nil, nil, nil, nil)

	req := httptest.NewRequest(http.MethodGet, "/privacy", nil)
	rec := httptest.NewRecorder()
	srv.privacy(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("GET /privacy status = %d, want 200", rec.Code)
	}
	body := rec.Body.String()

	// SEC-15 (#136): no debe afirmar "Cero PII Clínica en Servidor" si existe IA de servidor.
	if strings.Contains(body, "Cero PII Clínica en Servidor") {
		t.Fatal("privacy.html no debe afirmar 'Cero PII Clínica en Servidor'")
	}

	requiredSnippets := []string{
		"Zero-Knowledge",
		"IA de servidor",
		"seudonimiz",
		"Media transitoria",
		"PWA",
		"Safari",
		"anonimización matemática",
		"DELETE /v1/me",
		"TEE",
	}
	for _, snippet := range requiredSnippets {
		if !strings.Contains(body, snippet) {
			t.Errorf("privacy.html omite sección/concepto requerido: %q", snippet)
		}
	}
}
