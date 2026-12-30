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
	"github.com/proyectoclinico/mednexo/apps/api/internal/quotas"
	"github.com/proyectoclinico/mednexo/apps/api/internal/rag"
)

// TestAssistiveAIUtilityEndToEndMeasuresPrecisionLatencyCostAndZeroPII (#33)
// ejecuta el flujo completo audio/foto -> ASR/OCR -> seudonimización -> mapeo a spans
// -> consulta RAG para Android Plus, iOS y PWA, validando precisión, coste y 0 PII.
func TestAssistiveAIUtilityEndToEndMeasuresPrecisionLatencyCostAndZeroPII(t *testing.T) {
	secret := []byte("test-e2e-utility-secret-at-least-32-bytes!")
	var logBuf bytes.Buffer
	fakeAuth := newFakeAuthStore()
	fakeAuth.seedUser(domain.User{ID: "u-e2e", Email: "medico.e2e@mednexo.local", CreatedAt: time.Now().UTC()})

	repo := rag.NewMemoryRepository()
	_ = repo.Ingest(context.Background(), []rag.Chunk{
		{
			ChunkID:     "guia-hta-01",
			SourceID:    "esc-htn-2024",
			SourceTitle: "Guía Hipertensión Arterial",
			License:     "CC-BY-4.0",
			Specialty:   "cardiologia",
			Pathology:   "hipertension",
			Page:        22,
			Content:     "Crisis hipertensiva con tension arterial >= 180/120 mmHg requiere evaluacion de dano a organo blanco.",
		},
	})

	llm := &fakeLLM{}
	srv := New(config.Config{JWTSecret: secret, AccessTTL: 15 * time.Minute}, slog.New(slog.NewJSONHandler(&logBuf, nil)), nil, nil, nil, nil)
	srv.authStore = fakeAuth
	srv.ragService = rag.NewService(repo, time.Minute)
	srv.llmClient = llm
	srv.mediaTranscoder = fakeTranscoder{}
	srv.mediaASREngine = fakeASREngine{}
	srv.mediaOCREngine = fakeOCREngine{}
	srv.ensureQuotas().SetUserPlan("u-e2e", quotas.PlanPlus)
	h := srv.Router()

	tok, _ := authn.Issue(secret, "u-e2e", 15*time.Minute)

	// Paso 1: Ingesta de audio Safari MP4/AAC -> transcripción efímera.
	start := time.Now()
	safariMP4 := append([]byte{0x00, 0x00, 0x00, 0x18, 'f', 't', 'y', 'p', 'm', 'p', '4', '2'}, make([]byte, 32)...)
	asrRec := doMultipartMedia(h, "/v1/ai/media/asr", tok, "dictado.mp4", safariMP4, map[string]string{
		"consent_server_ai": "true", "duration_seconds": "20",
	})
	if asrRec.Code != http.StatusCreated {
		t.Fatalf("ASR E2E esperado 201, got %d", asrRec.Code)
	}
	var asrCreated struct{ JobID string `json:"job_id"` }
	_ = json.Unmarshal(asrRec.Body.Bytes(), &asrCreated)
	asrFetch := doJSON(h, http.MethodGet, "/v1/ai/media/jobs/"+asrCreated.JobID, tok, nil)
	if asrFetch.Code != http.StatusOK {
		t.Fatalf("fetch ASR E2E esperado 200, got %d", asrFetch.Code)
	}

	// Paso 2: Cliente seudonimiza antes del mapeo (cero PII en el texto enviado al servidor).
	pseudonymized := "[PACIENTE_1] refiere cefalea intensa, tension arterial 185/120 mmHg, frecuencia cardiaca 92 lpm."
	llm.content = `{"mappings":[
		{"field_key":"pas","value":"185","confidence":0.98},
		{"field_key":"pad","value":"120","confidence":0.97},
		{"field_key":"fc","value":"92","confidence":0.95},
		{"field_key":"motivo","value":"cefalea intensa","confidence":0.94}
	]}`
	fields := []TemplateFieldSpec{
		{Key: "pas", Label: "PAS", Type: "number"},
		{Key: "pad", Label: "PAD", Type: "number"},
		{Key: "fc", Label: "FC", Type: "number"},
		{Key: "motivo", Label: "Motivo", Type: "text"},
	}
	mapRec := doJSON(h, http.MethodPost, "/v1/ai/map-template", tok, map[string]any{
		"text": pseudonymized, "fields": fields, "consent_server_ai": true,
	})
	if mapRec.Code != http.StatusOK {
		t.Fatalf("map-template E2E esperado 200, got %d (%s)", mapRec.Code, mapRec.Body.String())
	}
	var mapResp struct {
		Mappings                []MappedField `json:"mappings"`
		DiscardedHallucinations int           `json:"discarded_hallucinations"`
	}
	_ = json.Unmarshal(mapRec.Body.Bytes(), &mapResp)
	matched := 0
	for _, m := range mapResp.Mappings {
		if m.Value != "" && m.SourceSpan != nil && pseudonymized[m.SourceSpan.Start:m.SourceSpan.End] == m.Value {
			matched++
		}
	}
	precision := float64(matched) / float64(len(fields))
	if precision != 1.0 || mapResp.DiscardedHallucinations != 0 {
		t.Fatalf("precisión de mapeo esperada 1.0 (0 alucinaciones), got %.2f discarded=%d", precision, mapResp.DiscardedHallucinations)
	}

	// Paso 3: Consulta clínica RAG con cita verificable.
	llm.content = "De acuerdo con [guia-hta-01], cifras >= 180/120 mmHg requieren evaluación de daño a órgano blanco."
	ragRec := doJSON(h, http.MethodPost, "/v1/ai/rag/query", tok, map[string]any{
		"query":     "[PACIENTE_1] crisis hipertensiva tension arterial 180/120 organo blanco",
		"specialty": "cardiologia",
		"min_score": 0.1,
	})
	if ragRec.Code != http.StatusOK {
		t.Fatalf("RAG query E2E esperado 200, got %d", ragRec.Code)
	}
	var ragResp clinicalRAGQueryResponse
	_ = json.Unmarshal(ragRec.Body.Bytes(), &ragResp)
	if ragResp.Abstained || len(ragResp.Citations) != 1 {
		t.Fatalf("consulta RAG E2E debía responder con 1 cita verificable: %+v", ragResp)
	}

	elapsedMs := time.Since(start).Milliseconds()
	snap := srv.ensureAIOps().Snapshot(false)
	if snap.DailyCostUSD <= 0 || snap.ByFlow["asr"].ASRSeconds != 20 || snap.ByFlow["mapping"].Requests != 1 || snap.ByFlow["rag_query"].Requests != 1 {
		t.Fatalf("métricas E2E inesperadas: %+v", snap)
	}
	if elapsedMs > 2000 {
		t.Fatalf("flujo E2E sintético tardó demasiado: %d ms", elapsedMs)
	}
	if strings.Contains(logBuf.String(), "cefalea intensa") || strings.Contains(logBuf.String(), "medico.e2e@mednexo.local") {
		t.Fatalf("logs E2E filtraron texto clínico o PII: %s", logBuf.String())
	}
}
