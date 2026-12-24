package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"log/slog"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
	"github.com/proyectoclinico/mednexo/apps/api/internal/rag"
)

func TestRAGSearchEndpointCitationsAndPIIGate(t *testing.T) {
	secret := []byte("test-rag-secret-at-least-32-bytes-long!")
	var logBuf bytes.Buffer
	fakeAuth := newFakeAuthStore()
	fakeAuth.seedUser(domain.User{ID: "u-rag", Email: "dr@mednexo.local", CreatedAt: time.Now().UTC()})

	repo := rag.NewMemoryRepository()
	_ = repo.Ingest(context.Background(), []rag.Chunk{
		{
			ChunkID:     "chk-sca-1",
			SourceID:    "esc-2023",
			SourceTitle: "Guía ESC SCA",
			License:     "CC-BY-4.0",
			Specialty:   "cardiologia",
			Pathology:   "sca",
			Page:        19,
			Content:     "Electrocardiograma en menos de 10 minutos ante dolor toracico agudo y troponina seriada.",
		},
	})

	srv := New(config.Config{JWTSecret: secret, AccessTTL: 15 * time.Minute}, slog.New(slog.NewJSONHandler(&logBuf, nil)), nil, nil, nil, nil)
	srv.authStore = fakeAuth
	srv.ragService = rag.NewService(repo, time.Minute)
	h := srv.Router()

	tok, _ := authn.Issue(secret, "u-rag", 15*time.Minute)

	// 1. Consulta con PII residual -> 422 pii_detected.
	piiRec := doJSON(h, http.MethodPost, "/v1/ai/rag/search", tok, map[string]any{
		"query": "Paciente Carlos Mendez correo carlos@ejemplo.com presenta dolor toracico",
	})
	if piiRec.Code != http.StatusUnprocessableEntity || !strings.Contains(piiRec.Body.String(), "pii_detected") {
		t.Fatalf("consulta con PII debía rechazarse 422, got %d (%s)", piiRec.Code, piiRec.Body.String())
	}

	// 2. Consulta seudonimizada -> 200 OK con cita verificable y Cache-Control: no-store.
	okRec := doJSON(h, http.MethodPost, "/v1/ai/rag/search", tok, map[string]any{
		"query":     "[PACIENTE_1] dolor toracico agudo electrocardiograma troponina",
		"specialty": "cardiologia",
		"top_k":     3,
		"min_score": 0.1,
	})
	if okRec.Code != http.StatusOK {
		t.Fatalf("consulta RAG válida esperada 200, got %d (%s)", okRec.Code, okRec.Body.String())
	}
	if !strings.Contains(okRec.Header().Get("Cache-Control"), "no-store") {
		t.Fatal("faltó Cache-Control: no-store en respuesta RAG")
	}
	var res rag.SearchResult
	_ = json.Unmarshal(okRec.Body.Bytes(), &res)
	if len(res.Citations) != 1 || res.Citations[0].ChunkID != "chk-sca-1" || res.Citations[0].Page != 19 {
		t.Fatalf("citas inesperadas: %+v", res.Citations)
	}

	// 3. Cero texto de consulta ni PII en logs.
	for _, sensitive := range []string{"Carlos Mendez", "carlos@ejemplo.com", "dolor toracico agudo"} {
		if strings.Contains(logBuf.String(), sensitive) {
			t.Fatalf("slog filtró consulta o PII (%q): %s", sensitive, logBuf.String())
		}
	}
}
