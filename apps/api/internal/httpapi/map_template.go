package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiops"
	"github.com/proyectoclinico/mednexo/apps/api/internal/openrouter"
	"github.com/proyectoclinico/mednexo/apps/api/internal/piigateway"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/quotas"
)

const (
	maxMapTemplateBodyBytes = 64 << 10
	maxMapTemplateTextChars = 32000
	maxMapTemplateFields    = 64
	defaultMappingModel     = "qwen/qwen-2.5-72b-instruct"
)

// LLMCompleter desacopla los handlers de IA respecto a openrouter.Client para pruebas.
type LLMCompleter interface {
	Complete(ctx context.Context, req openrouter.ChatRequest) (openrouter.ChatResponse, error)
}

var _ LLMCompleter = (*openrouter.Client)(nil)

type TemplateFieldSpec struct {
	Key           string   `json:"key"`
	Label         string   `json:"label"`
	Type          string   `json:"type"` // text | number | date | enum
	AllowedValues []string `json:"allowed_values,omitempty"`
}

type mapTemplateRequest struct {
	Text            string              `json:"text"`
	Fields          []TemplateFieldSpec `json:"fields"`
	ConsentServerAI bool                `json:"consent_server_ai"`
	Model           string              `json:"model,omitempty"`
}

type SourceSpan struct {
	Start int `json:"start"`
	End   int `json:"end"`
}

type MappedField struct {
	FieldKey   string      `json:"field_key"`
	Value      string      `json:"value"`
	Confidence float64     `json:"confidence"`
	SourceSpan *SourceSpan `json:"source_span"`
}

type rawLLMMappingPayload struct {
	Mappings []struct {
		FieldKey   string      `json:"field_key"`
		Value      string      `json:"value"`
		Confidence float64     `json:"confidence"`
		SourceSpan *SourceSpan `json:"source_span,omitempty"`
	} `json:"mappings"`
}

// VerifyAndFilterMappings garantiza los dos invariantes clínicos de #230:
// 1. Cero valores que no sean substring literal del texto de entrada.
// 2. Cero alteraciones de dígitos en campos numéricos (y validación de tipo/enum).
// Los campos ausentes o descartados se devuelven con value="" y source_span=nil.
func VerifyAndFilterMappings(sourceText string, specs []TemplateFieldSpec, rawJSON string) ([]MappedField, int, error) {
	cleaned := strings.TrimSpace(rawJSON)
	cleaned = strings.TrimPrefix(cleaned, "```json")
	cleaned = strings.TrimPrefix(cleaned, "```")
	cleaned = strings.TrimSuffix(cleaned, "```")
	cleaned = strings.TrimSpace(cleaned)

	var parsed rawLLMMappingPayload
	if err := json.Unmarshal([]byte(cleaned), &parsed); err != nil {
		return nil, 0, fmt.Errorf("JSON de mapeo inválido: %w", err)
	}

	byKey := make(map[string]struct {
		value      string
		confidence float64
		span       *SourceSpan
	}, len(parsed.Mappings))
	for _, m := range parsed.Mappings {
		k := strings.TrimSpace(m.FieldKey)
		if k != "" {
			byKey[k] = struct {
				value      string
				confidence float64
				span       *SourceSpan
			}{value: m.Value, confidence: m.Confidence, span: m.SourceSpan}
		}
	}

	out := make([]MappedField, 0, len(specs))
	discarded := 0

	for _, spec := range specs {
		cand, exists := byKey[spec.Key]
		if !exists || strings.TrimSpace(cand.value) == "" {
			out = append(out, MappedField{FieldKey: spec.Key, Value: "", Confidence: 0, SourceSpan: nil})
			continue
		}

		// Invariante 1: substring literal verificable en `sourceText`.
		span := resolveExactSpan(sourceText, cand.value, cand.span)
		if span == nil {
			discarded++
			out = append(out, MappedField{FieldKey: spec.Key, Value: "", Confidence: 0, SourceSpan: nil})
			continue
		}
		exactVal := sourceText[span.Start:span.End]

		// Invariante 2: validación estricta por tipo y preservación exacta de dígitos.
		if !validateMappedType(spec, exactVal) {
			discarded++
			out = append(out, MappedField{FieldKey: spec.Key, Value: "", Confidence: 0, SourceSpan: nil})
			continue
		}

		conf := cand.confidence
		if conf < 0 {
			conf = 0
		}
		if conf > 1 {
			conf = 1
		}
		out = append(out, MappedField{
			FieldKey:   spec.Key,
			Value:      exactVal,
			Confidence: conf,
			SourceSpan: span,
		})
	}
	return out, discarded, nil
}

func resolveExactSpan(sourceText, value string, hint *SourceSpan) *SourceSpan {
	if value == "" {
		return nil
	}
	if hint != nil && hint.Start >= 0 && hint.End > hint.Start && hint.End <= len(sourceText) {
		if sourceText[hint.Start:hint.End] == value {
			return &SourceSpan{Start: hint.Start, End: hint.End}
		}
	}
	idx := strings.Index(sourceText, value)
	if idx < 0 {
		return nil
	}
	return &SourceSpan{Start: idx, End: idx + len(value)}
}

func validateMappedType(spec TemplateFieldSpec, exactVal string) bool {
	switch strings.ToLower(strings.TrimSpace(spec.Type)) {
	case "number":
		trimmed := strings.TrimSpace(exactVal)
		// Debe contener dígitos y ser parseable como número (soporta coma o punto decimal).
		norm := strings.ReplaceAll(trimmed, ",", ".")
		if _, err := strconv.ParseFloat(norm, 64); err != nil {
			return false
		}
		return extractDigits(trimmed) != "" && extractDigits(trimmed) == extractDigits(norm)
	case "enum":
		if len(spec.AllowedValues) == 0 {
			return true
		}
		for _, allowed := range spec.AllowedValues {
			if strings.EqualFold(strings.TrimSpace(allowed), strings.TrimSpace(exactVal)) {
				return true
			}
		}
		return false
	default:
		return true
	}
}

func extractDigits(s string) string {
	var b strings.Builder
	for i := 0; i < len(s); i++ {
		if s[i] >= '0' && s[i] <= '9' {
			b.WriteByte(s[i])
		}
	}
	return b.String()
}

func (s *Server) mapTemplateToSpans(w http.ResponseWriter, r *http.Request) {
	if s.isServerAIKilled() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "ai_disabled", "la IA de servidor está deshabilitada; usa el mapeo heurístico local")
		return
	}
	if s.llmClient == nil {
		httpx.Error(w, r, http.StatusServiceUnavailable, "llm_unavailable", "cliente TEE/OpenRouter no configurado")
		return
	}

	var in mapTemplateRequest
	if err := httpx.DecodeJSONLimit(w, r, &in, maxMapTemplateBodyBytes); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}
	if !in.ConsentServerAI {
		httpx.Error(w, r, http.StatusForbidden, "consent_required", "se requiere consentimiento explícito para enviar texto seudonimizado a IA de servidor")
		return
	}
	if strings.TrimSpace(in.Text) == "" || len(in.Text) > maxMapTemplateTextChars {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_text", "texto vacío o demasiado largo")
		return
	}
	if len(in.Fields) == 0 || len(in.Fields) > maxMapTemplateFields {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_fields", "se requiere entre 1 y 64 campos de plantilla")
		return
	}

	// Gate PII fail-closed: nunca se acepta texto sin seudonimizar ni se guarda mapping en servidor.
	if _, err := s.piiGateway.VerifyPseudonymized(r.Context(), in.Text); err != nil {
		var piiErr *piigateway.ResidualPIIError
		if errors.As(err, &piiErr) {
			s.audit(r.Context(), userID(r.Context()), "mapping.pii_blocked", "ai_mapping", r, map[string]any{
				"categories": len(piiErr.Entities),
			})
			httpx.JSON(w, http.StatusUnprocessableEntity, map[string]any{
				"error": map[string]any{
					"code":     "pii_detected",
					"message":  "el texto contiene datos personales sin seudonimizar",
					"entities": piiErr.Entities,
				},
			})
			return
		}
		httpx.Error(w, r, http.StatusServiceUnavailable, "pii_verification_unavailable", "verificación PII no disponible")
		return
	}

	// Cuota diaria (#231).
	quotaDec, ok := s.consumeAIQuotaOrReject(w, r, quotas.EndpointMapping, 1)
	if !ok {
		return
	}

	model := strings.TrimSpace(in.Model)
	if model == "" {
		model = defaultMappingModel
	}
	fieldsJSON, _ := json.Marshal(in.Fields)
	temp := 0.0
	start := time.Now()
	resp, err := s.llmClient.Complete(r.Context(), openrouter.ChatRequest{
		Model:       model,
		Platform:    quotaDec.Platform,
		Temperature: &temp,
		MaxTokens:   1024,
		Messages: []openrouter.Message{
			{
				Role: "system",
				Content: "Extrae únicamente valores LITERALES (substrings exactos) del texto clínico seudonimizado para cada campo del esquema. " +
					"Nunca inventes datos, nunca cambies dígitos ni unidades, y omite campos ausentes. " +
					`Responde solo JSON: {"mappings":[{"field_key":"...","value":"...","confidence":0.95,"source_span":{"start":0,"end":4}}]}`,
			},
			{
				Role:    "user",
				Content: fmt.Sprintf("ESQUEMA:\n%s\n\nTEXTO:\n%s", string(fieldsJSON), in.Text),
			},
		},
	})
	if err != nil {
		s.ensureAIOps().Record(aiops.UsageEvent{
			UserID: userID(r.Context()), Platform: quotaDec.Platform,
			Flow: "mapping", Plan: string(quotaDec.Plan),
			LatencyMs: time.Since(start).Milliseconds(), Failed: true,
		})
		httpx.Error(w, r, http.StatusBadGateway, "llm_upstream_failed", "no se pudo completar el mapeo asistido; continúa en modo local")
		return
	}

	mappings, discarded, err := VerifyAndFilterMappings(in.Text, in.Fields, resp.Content)
	if err != nil {
		s.ensureAIOps().Record(aiops.UsageEvent{
			UserID: userID(r.Context()), Platform: quotaDec.Platform,
			Flow: "mapping", Plan: string(quotaDec.Plan),
			PromptTokens: resp.Usage.PromptTokens, CompletionTokens: resp.Usage.CompletionTokens,
			CostUSD: resp.Usage.EstimatedCostUSD, LatencyMs: resp.DurationMs, Failed: true,
		})
		httpx.Error(w, r, http.StatusBadGateway, "invalid_llm_output", "la salida del modelo no cumplió el contrato de spans")
		return
	}

	s.ensureAIOps().Record(aiops.UsageEvent{
		UserID: userID(r.Context()), Platform: quotaDec.Platform,
		Flow: "mapping", Plan: string(quotaDec.Plan),
		PromptTokens: resp.Usage.PromptTokens, CompletionTokens: resp.Usage.CompletionTokens,
		CostUSD: resp.Usage.EstimatedCostUSD, LatencyMs: resp.DurationMs,
	})
	s.audit(r.Context(), userID(r.Context()), "ai.map_template", "ai_mapping", r, map[string]any{
		"fields_requested": len(in.Fields),
		"discarded":        discarded,
		"platform":         quotaDec.Platform,
	})

	httpx.JSON(w, http.StatusOK, map[string]any{
		"mappings":                 mappings,
		"discarded_hallucinations": discarded,
		"quota_remaining":          quotaDec.Remaining,
	})
}
