package httpapi

import (
	"errors"
	"net/http"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiops"
	"github.com/proyectoclinico/mednexo/apps/api/internal/piigateway"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/quotas"
	"github.com/proyectoclinico/mednexo/apps/api/internal/rag"
)

type ragSearchBody struct {
	Query     string  `json:"query"`
	Specialty string  `json:"specialty,omitempty"`
	Pathology string  `json:"pathology,omitempty"`
	TopK      int     `json:"top_k,omitempty"`
	MinScore  float64 `json:"min_score,omitempty"`
}

func (s *Server) ensureRAGService() *rag.Service {
	if s.ragService != nil {
		return s.ragService
	}
	if s.store != nil {
		s.ragService = rag.NewService(rag.NewPostgresRepository(s.store.Pool()), rag.DefaultCacheTTL)
		return s.ragService
	}
	return nil
}

func (s *Server) ragSearch(w http.ResponseWriter, r *http.Request) {
	if s.isServerAIKilled() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "ai_disabled", "la IA de servidor está temporalmente deshabilitada; usa el modo local")
		return
	}
	svc := s.ensureRAGService()
	if svc == nil {
		httpx.Error(w, r, http.StatusServiceUnavailable, "rag_unavailable", "servicio RAG de servidor no disponible")
		return
	}

	var in ragSearchBody
	if err := httpx.DecodeJSONLimit(w, r, &in, 16<<10); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}

	// Gate PII fail-closed (#229 / #228): solo se admite texto seudonimizado.
	if _, err := s.piiGateway.VerifyPseudonymized(r.Context(), in.Query); err != nil {
		var piiErr *piigateway.ResidualPIIError
		if errors.As(err, &piiErr) {
			s.audit(r.Context(), userID(r.Context()), "rag.pii_blocked", "rag_search", r, map[string]any{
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

	start := time.Now()
	res, err := svc.Search(r.Context(), rag.SearchRequest{
		Query:     in.Query,
		Specialty: in.Specialty,
		Pathology: in.Pathology,
		TopK:      in.TopK,
		MinScore:  in.MinScore,
	})
	if errors.Is(err, rag.ErrEmptyQuery) || errors.Is(err, rag.ErrQueryTooLong) {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_query", err.Error())
		return
	}
	if err != nil {
		s.ensureAIOps().Record(aiops.UsageEvent{
			UserID: userID(r.Context()), Platform: quotas.PlatformFromRequest(r),
			Flow: "rag_search", Plan: string(s.ensureQuotas().UserPlan(userID(r.Context()))),
			LatencyMs: time.Since(start).Milliseconds(), Failed: true,
		})
		httpx.Internal(w, r, s.log, err)
		return
	}

	s.ensureAIOps().Record(aiops.UsageEvent{
		UserID: userID(r.Context()), Platform: quotas.PlatformFromRequest(r),
		Flow: "rag_search", Plan: string(s.ensureQuotas().UserPlan(userID(r.Context()))),
		LatencyMs: res.LatencyMs,
	})
	httpx.JSON(w, http.StatusOK, res)
}
