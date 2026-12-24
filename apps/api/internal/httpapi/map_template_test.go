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
	"github.com/proyectoclinico/mednexo/apps/api/internal/openrouter"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
)

type fakeLLM struct {
	content string
	err     error
	calls   int
}

func (f *fakeLLM) Complete(_ context.Context, req openrouter.ChatRequest) (openrouter.ChatResponse, error) {
	f.calls++
	if f.err != nil {
		return openrouter.ChatResponse{}, f.err
	}
	return openrouter.ChatResponse{
		ID:       "fake-1",
		Model:    req.Model,
		Provider: "phala",
		Content:  f.content,
		Usage:    openrouter.Usage{PromptTokens: 200, CompletionTokens: 80, TotalTokens: 280, EstimatedCostUSD: 0.0002},
	}, nil
}

func TestMapTemplateSpansInvariantsHallucinationRejectionAndQuotas(t *testing.T) {
	secret := []byte("test-map-template-secret-32-bytes-long!")
	var logBuf bytes.Buffer
	fakeAuth := newFakeAuthStore()
	fakeAuth.seedUser(domain.User{ID: "u-map", Email: "dr@mednexo.local", CreatedAt: time.Now().UTC()})

	// El LLM devuelve 1 valor válido literal ("140"), 1 valor con dígito alterado ("88" en lugar de "85"),
	// 1 valor alucinado que no está en el texto ("diabetes tipo 2") y omite un campo ausente ("temperatura").
	llm := &fakeLLM{
		content: `{
			"mappings": [
				{"field_key": "pas", "value": "140", "confidence": 0.96},
				{"field_key": "pad", "value": "88", "confidence": 0.90},
				{"field_key": "antecedentes", "value": "diabetes tipo 2", "confidence": 0.80}
			]
		}`,
	}

	srv := New(config.Config{JWTSecret: secret, AccessTTL: 15 * time.Minute}, slog.New(slog.NewJSONHandler(&logBuf, nil)), nil, nil, nil, nil)
	srv.authStore = fakeAuth
	srv.llmClient = llm
	h := srv.Router()

	tok, _ := authn.Issue(secret, "u-map", 15*time.Minute)
	sourceText := "[PACIENTE_1] acude con tension arterial 140/85 mmHg, afebril, sin disnea."
	fields := []TemplateFieldSpec{
		{Key: "pas", Label: "PAS", Type: "number"},
		{Key: "pad", Label: "PAD", Type: "number"},
		{Key: "antecedentes", Label: "Antecedentes", Type: "text"},
		{Key: "temperatura", Label: "Temperatura", Type: "number"},
	}

	// 1. Sin consentimiento -> 403 consent_required.
	noConsent := doJSON(h, http.MethodPost, "/v1/ai/map-template", tok, map[string]any{
		"text": sourceText, "fields": fields, "consent_server_ai": false,
	})
	if noConsent.Code != http.StatusForbidden {
		t.Fatalf("sin consentimiento debía responder 403, got %d", noConsent.Code)
	}

	// 2. Con PII residual -> 422 pii_detected y 0 llamadas al LLM.
	piiRec := doJSON(h, http.MethodPost, "/v1/ai/map-template", tok, map[string]any{
		"text": "Paciente Maria Lopez tel +584121234567 tension 140/85", "fields": fields, "consent_server_ai": true,
	})
	if piiRec.Code != http.StatusUnprocessableEntity || llm.calls != 0 {
		t.Fatalf("PII residual debía bloquearse antes del LLM: code=%d calls=%d", piiRec.Code, llm.calls)
	}

	// 3. Llamada válida: "140" se acepta con span exacto; "88" (dígito alterado) y "diabetes tipo 2" (alucinación) se descartan!
	okRec := doJSON(h, http.MethodPost, "/v1/ai/map-template", tok, map[string]any{
		"text": sourceText, "fields": fields, "consent_server_ai": true,
	})
	if okRec.Code != http.StatusOK {
		t.Fatalf("mapeo esperado 200, got %d (%s)", okRec.Code, okRec.Body.String())
	}
	var resp struct {
		Mappings                []MappedField `json:"mappings"`
		DiscardedHallucinations int           `json:"discarded_hallucinations"`
	}
	_ = json.Unmarshal(okRec.Body.Bytes(), &resp)
	if resp.DiscardedHallucinations != 2 {
		t.Fatalf("esperadas 2 alucinaciones/alteraciones descartadas, got %d (%+v)", resp.DiscardedHallucinations, resp.Mappings)
	}
	byKey := map[string]MappedField{}
	for _, m := range resp.Mappings {
		byKey[m.FieldKey] = m
	}
	pas := byKey["pas"]
	if pas.Value != "140" || pas.SourceSpan == nil || sourceText[pas.SourceSpan.Start:pas.SourceSpan.End] != "140" {
		t.Fatalf("campo 'pas' debía mapear exactamente '140' con span verificable: %+v", pas)
	}
	for _, emptyKey := range []string{"pad", "antecedentes", "temperatura"} {
		if byKey[emptyKey].Value != "" || byKey[emptyKey].SourceSpan != nil {
			t.Fatalf("campo %q debía quedar vacío (alucinación/dígito alterado/ausente): %+v", emptyKey, byKey[emptyKey])
		}
	}

	// 4. Agotamiento de cuota diaria Base (límite 10; ya usamos 1 -> 9 más OK, la 11ª devuelve 429).
	for i := 0; i < 9; i++ {
		r := doJSON(h, http.MethodPost, "/v1/ai/map-template", tok, map[string]any{
			"text": sourceText, "fields": fields, "consent_server_ai": true,
		})
		if r.Code != http.StatusOK {
			t.Fatalf("llamada %d debía pasar cuota, got %d", i+2, r.Code)
		}
	}
	over := doJSON(h, http.MethodPost, "/v1/ai/map-template", tok, map[string]any{
		"text": sourceText, "fields": fields, "consent_server_ai": true,
	})
	if over.Code != http.StatusTooManyRequests || !strings.Contains(over.Body.String(), "quota_exceeded") {
		t.Fatalf("11ª llamada Base debía devolver 429 quota_exceeded, got %d (%s)", over.Code, over.Body.String())
	}

	// 5. Cero texto clínico en logs.
	if strings.Contains(logBuf.String(), "140/85") || strings.Contains(logBuf.String(), "Maria Lopez") {
		t.Fatalf("logs filtraron texto clínico o PII: %s", logBuf.String())
	}
}
