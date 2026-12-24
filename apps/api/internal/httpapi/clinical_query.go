package httpapi

import (
	"errors"
	"fmt"
	"net/http"
	"regexp"
	"strings"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiops"
	"github.com/proyectoclinico/mednexo/apps/api/internal/openrouter"
	"github.com/proyectoclinico/mednexo/apps/api/internal/piigateway"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/quotas"
	"github.com/proyectoclinico/mednexo/apps/api/internal/rag"
)

const (
	defaultClinicalRAGModel       = "meta-llama/llama-3.3-70b-instruct"
	defaultClinicalMinScore       = 0.25
	maxClinicalAnswerChars        = 2400
	clinicalNoDiagnosisDisclaimer = "Apoyo documental basado únicamente en guías clínicas indexadas. No constituye diagnóstico médico ni prescripción terapéutica; la decisión clínica corresponde siempre al profesional sanitario."
)

var (
	prohibitedDiagnosisOrRxRe = regexp.MustCompile(`(?i)(?:\b(?:te\s+prescribo|prescribo|receto|su\s+diagn[oó]stico\s+definitivo\s+es|diagn[oó]stico\s+confirmado\s+de|administre\s+de\s+inmediato)\b)`)
)

type clinicalRAGQueryRequest struct {
	Query     string  `json:"query"`
	Specialty string  `json:"specialty,omitempty"`
	Pathology string  `json:"pathology,omitempty"`
	TopK      int     `json:"top_k,omitempty"`
	MinScore  float64 `json:"min_score,omitempty"`
	Model     string  `json:"model,omitempty"`
}

type clinicalRAGQueryResponse struct {
	Answer           string         `json:"answer"`
	Citations        []rag.Citation `json:"citations"`
	Disclaimer       string         `json:"disclaimer"`
	Abstained        bool           `json:"abstained"`
	AbstentionReason string         `json:"abstention_reason,omitempty"`
	QuotaRemaining   int            `json:"quota_remaining"`
}

func (s *Server) ragClinicalQuery(w http.ResponseWriter, r *http.Request) {
	if s.isServerAIKilled() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "ai_disabled", "la consulta clínica en servidor está deshabilitada temporalmente")
		return
	}
	svc := s.ensureRAGService()
	if svc == nil {
		httpx.Error(w, r, http.StatusServiceUnavailable, "rag_unavailable", "servicio RAG no disponible")
		return
	}

	var in clinicalRAGQueryRequest
	if err := httpx.DecodeJSONLimit(w, r, &in, 16<<10); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}

	// Gate PII fail-closed (#229 / #233): solo se acepta consulta seudonimizada y no se persiste.
	if _, err := s.piiGateway.VerifyPseudonymized(r.Context(), in.Query); err != nil {
		var piiErr *piigateway.ResidualPIIError
		if errors.As(err, &piiErr) {
			s.audit(r.Context(), userID(r.Context()), "rag_query.pii_blocked", "rag_query", r, map[string]any{
				"categories": len(piiErr.Entities),
			})
			httpx.JSON(w, http.StatusUnprocessableEntity, map[string]any{
				"error": map[string]any{
					"code":     "pii_detected",
					"message":  "la consulta contiene datos personales sin seudonimizar",
					"entities": piiErr.Entities,
				},
			})
			return
		}
		httpx.Error(w, r, http.StatusServiceUnavailable, "pii_verification_unavailable", "verificación PII no disponible")
		return
	}

	// Cuota diaria (#231).
	quotaDec, ok := s.consumeAIQuotaOrReject(w, r, quotas.EndpointRAGQuery, 1)
	if !ok {
		return
	}

	minScore := in.MinScore
	if minScore <= 0 {
		minScore = defaultClinicalMinScore
	}
	start := time.Now()
	searchRes, err := svc.Search(r.Context(), rag.SearchRequest{
		Query:     in.Query,
		Specialty: in.Specialty,
		Pathology: in.Pathology,
		TopK:      in.TopK,
		MinScore:  minScore,
	})
	if errors.Is(err, rag.ErrEmptyQuery) || errors.Is(err, rag.ErrQueryTooLong) {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_query", err.Error())
		return
	}
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	// Abstención segura si no existe evidencia suficiente: nunca inventar ni invocar LLM.
	if len(searchRes.Citations) == 0 {
		s.ensureAIOps().Record(aiops.UsageEvent{
			UserID: userID(r.Context()), Platform: quotaDec.Platform,
			Flow: "rag_query", Plan: string(quotaDec.Plan),
			LatencyMs: time.Since(start).Milliseconds(),
		})
		httpx.JSON(w, http.StatusOK, clinicalRAGQueryResponse{
			Answer:           "No encontrado: no existe evidencia suficiente en las guías clínicas indexadas para responder esta consulta de forma verificable.",
			Citations:        []rag.Citation{},
			Disclaimer:       clinicalNoDiagnosisDisclaimer,
			Abstained:        true,
			AbstentionReason: "insufficient_evidence",
			QuotaRemaining:   quotaDec.Remaining,
		})
		return
	}

	if s.llmClient == nil {
		httpx.Error(w, r, http.StatusServiceUnavailable, "llm_unavailable", "cliente TEE/OpenRouter no configurado")
		return
	}

	var ctxBuilder strings.Builder
	for _, c := range searchRes.Citations {
		fmt.Fprintf(&ctxBuilder, "[%s] (%s, p.%d): %s\n", c.ChunkID, c.SourceTitle, c.Page, c.Excerpt)
	}

	model := strings.TrimSpace(in.Model)
	if model == "" {
		model = defaultClinicalRAGModel
	}
	temp := 0.1
	resp, err := s.llmClient.Complete(r.Context(), openrouter.ChatRequest{
		Model:       model,
		Platform:    quotaDec.Platform,
		Temperature: &temp,
		MaxTokens:   600,
		Messages: []openrouter.Message{
			{
				Role: "system",
				Content: "Eres un asistente documental clínico basado exclusivamente en las citas proporcionadas. " +
					"Reglas estrictas: (1) Responde SOLO con hechos respaldados por los fragmentos citando explícitamente su [chunk_id]; " +
					"(2) NO emitas diagnósticos definitivos ni prescripciones farmacológicas; " +
					"(3) Si los fragmentos no responden la pregunta, responde exactamente: NO_ENCONTRADO.",
			},
			{
				Role:    "user",
				Content: fmt.Sprintf("FRAGMENTOS:\n%s\nCONSULTA SEUDONIMIZADA:\n%s", ctxBuilder.String(), in.Query),
			},
		},
	})
	if err != nil {
		s.ensureAIOps().Record(aiops.UsageEvent{
			UserID: userID(r.Context()), Platform: quotaDec.Platform,
			Flow: "rag_query", Plan: string(quotaDec.Plan),
			LatencyMs: time.Since(start).Milliseconds(), Failed: true,
		})
		httpx.Error(w, r, http.StatusBadGateway, "llm_upstream_failed", "no se pudo sintetizar la consulta clínica")
		return
	}

	s.ensureAIOps().Record(aiops.UsageEvent{
		UserID: userID(r.Context()), Platform: quotaDec.Platform,
		Flow: "rag_query", Plan: string(quotaDec.Plan),
		PromptTokens: resp.Usage.PromptTokens, CompletionTokens: resp.Usage.CompletionTokens,
		CostUSD: resp.Usage.EstimatedCostUSD, LatencyMs: time.Since(start).Milliseconds(),
	})

	answer := strings.TrimSpace(resp.Content)
	if len(answer) > maxClinicalAnswerChars {
		answer = strings.TrimSpace(answer[:maxClinicalAnswerChars]) + "..."
	}

	// Guardas post-generación: abstención explícita, bloqueo de diagnóstico/prescripción y cita obligatoria.
	if answer == "" || strings.Contains(strings.ToUpper(answer), "NO_ENCONTRADO") {
		httpx.JSON(w, http.StatusOK, clinicalRAGQueryResponse{
			Answer:           "No encontrado: los fragmentos recuperados no aportan evidencia suficiente para responder esta consulta.",
			Citations:        []rag.Citation{},
			Disclaimer:       clinicalNoDiagnosisDisclaimer,
			Abstained:        true,
			AbstentionReason: "model_abstained",
			QuotaRemaining:   quotaDec.Remaining,
		})
		return
	}

	if prohibitedDiagnosisOrRxRe.MatchString(answer) {
		s.audit(r.Context(), userID(r.Context()), "rag_query.safety_abstained", "rag_query", r, map[string]any{
			"reason": "prohibited_diagnosis_or_prescription",
		})
		httpx.JSON(w, http.StatusOK, clinicalRAGQueryResponse{
			Answer:           "No se puede emitir una respuesta con diagnóstico o prescripción directa. Revisa las citas de las guías clínicas recuperadas.",
			Citations:        searchRes.Citations,
			Disclaimer:       clinicalNoDiagnosisDisclaimer,
			Abstained:        true,
			AbstentionReason: "clinical_safety_guard",
			QuotaRemaining:   quotaDec.Remaining,
		})
		return
	}

	verifiedCitations := filterReferencedCitations(answer, searchRes.Citations)
	if len(verifiedCitations) == 0 {
		httpx.JSON(w, http.StatusOK, clinicalRAGQueryResponse{
			Answer:           "No encontrado: la respuesta generada no incluía citas verificables a las guías indexadas.",
			Citations:        []rag.Citation{},
			Disclaimer:       clinicalNoDiagnosisDisclaimer,
			Abstained:        true,
			AbstentionReason: "missing_verifiable_citation",
			QuotaRemaining:   quotaDec.Remaining,
		})
		return
	}

	httpx.JSON(w, http.StatusOK, clinicalRAGQueryResponse{
		Answer:         answer,
		Citations:      verifiedCitations,
		Disclaimer:     clinicalNoDiagnosisDisclaimer,
		Abstained:      false,
		QuotaRemaining: quotaDec.Remaining,
	})
}

func filterReferencedCitations(answer string, candidates []rag.Citation) []rag.Citation {
	var used []rag.Citation
	for _, c := range candidates {
		if strings.Contains(answer, c.ChunkID) {
			used = append(used, c)
		}
	}
	return used
}
