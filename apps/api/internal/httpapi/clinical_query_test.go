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

func TestClinicalRAGQueryCitationsSafeRefusalAndSafetyGuard(t *testing.T) {
	secret := []byte("test-clinical-rag-secret-32-bytes-long!")
	var logBuf bytes.Buffer
	fakeAuth := newFakeAuthStore()
	fakeAuth.seedUser(domain.User{ID: "u-clin", Email: "dr@mednexo.local", CreatedAt: time.Now().UTC()})

	repo := rag.NewMemoryRepository()
	_ = repo.Ingest(context.Background(), []rag.Chunk{
		{
			ChunkID:     "esc-sca-14",
			SourceID:    "esc-acs-2023",
			SourceTitle: "Guía ESC Síndrome Coronario Agudo",
			License:     "CC-BY-4.0",
			Specialty:   "cardiologia",
			Pathology:   "sca",
			Page:        14,
			Content:     "Ante dolor toracico sugestivo de sindrome coronario agudo se recomienda electrocardiograma de 12 derivaciones en menos de 10 minutos y troponina de alta sensibilidad.",
		},
	})

	llm := &fakeLLM{
		content: "Según la guía indexada [esc-sca-14], ante dolor torácico sugestivo de SCA se recomienda realizar ECG de 12 derivaciones en <10 minutos y troponina de alta sensibilidad.",
	}

	srv := New(config.Config{JWTSecret: secret, AccessTTL: 15 * time.Minute}, slog.New(slog.NewJSONHandler(&logBuf, nil)), nil, nil, nil, nil)
	srv.authStore = fakeAuth
	srv.ragService = rag.NewService(repo, time.Minute)
	srv.llmClient = llm
	h := srv.Router()

	tok, _ := authn.Issue(secret, "u-clin", 15*time.Minute)

	// 1. Consulta respaldada por guía -> respuesta con >=1 cita verificable + disclaimer.
	okRec := doJSON(h, http.MethodPost, "/v1/ai/rag/query", tok, map[string]any{
		"query":     "[PACIENTE_1] dolor toracico agudo electrocardiograma troponina sindrome coronario",
		"specialty": "cardiologia",
		"min_score": 0.15,
	})
	if okRec.Code != http.StatusOK {
		t.Fatalf("consulta clínica esperada 200, got %d (%s)", okRec.Code, okRec.Body.String())
	}
	var res1 clinicalRAGQueryResponse
	_ = json.Unmarshal(okRec.Body.Bytes(), &res1)
	if res1.Abstained || len(res1.Citations) != 1 || res1.Citations[0].ChunkID != "esc-sca-14" {
		t.Fatalf("respuesta con cita inesperada: %+v", res1)
	}
	if !strings.Contains(res1.Disclaimer, "No constituye diagnóstico") {
		t.Fatalf("faltó disclaimer obligatorio de no diagnóstico: %q", res1.Disclaimer)
	}

	// 2. Sin evidencia en el corpus -> abstención segura ("No encontrado") sin llamar al LLM.
	callsBefore := llm.calls
	noEvRec := doJSON(h, http.MethodPost, "/v1/ai/rag/query", tok, map[string]any{
		"query":     "protocolo de trasplante corneal pediatrico en oftalmologia",
		"specialty": "oftalmologia",
		"min_score": 0.25,
	})
	if noEvRec.Code != http.StatusOK {
		t.Fatalf("abstención esperada 200, got %d", noEvRec.Code)
	}
	var res2 clinicalRAGQueryResponse
	_ = json.Unmarshal(noEvRec.Body.Bytes(), &res2)
	if !res2.Abstained || res2.AbstentionReason != "insufficient_evidence" || len(res2.Citations) != 0 || llm.calls != callsBefore {
		t.Fatalf("debía abstenerse sin invocar LLM: res=%+v llmCallsBefore=%d after=%d", res2, callsBefore, llm.calls)
	}

	// 3. Si el modelo intenta emitir diagnóstico o prescripción directa -> guarda clínica bloquea y abstiene.
	llm.content = "Su diagnóstico definitivo es infarto agudo y te prescribo 300 mg ahora [esc-sca-14]."
	unsafeRec := doJSON(h, http.MethodPost, "/v1/ai/rag/query", tok, map[string]any{
		"query":     "[PACIENTE_1] dolor toracico agudo electrocardiograma troponina",
		"specialty": "cardiologia",
		"min_score": 0.15,
	})
	var res3 clinicalRAGQueryResponse
	_ = json.Unmarshal(unsafeRec.Body.Bytes(), &res3)
	if !res3.Abstained || res3.AbstentionReason != "clinical_safety_guard" {
		t.Fatalf("guarda de seguridad clínica debía bloquear diagnóstico/prescripción: %+v", res3)
	}

	// 4. Consulta con PII residual -> 422 pii_detected y cero filtración en logs.
	piiRec := doJSON(h, http.MethodPost, "/v1/ai/rag/query", tok, map[string]any{
		"query": "Paciente Ana Torres CI V-12345678 consulta sobre dolor toracico",
	})
	if piiRec.Code != http.StatusUnprocessableEntity {
		t.Fatalf("PII residual debía devolver 422, got %d", piiRec.Code)
	}
	if strings.Contains(logBuf.String(), "Ana Torres") || strings.Contains(logBuf.String(), "V-12345678") {
		t.Fatalf("logs filtraron PII: %s", logBuf.String())
	}
}
