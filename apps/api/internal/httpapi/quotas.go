package httpapi

import (
	"net/http"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/quotas"
)

func (s *Server) ensureQuotas() *quotas.Manager {
	if s.quotas == nil {
		s.quotas = quotas.NewManager(0)
	}
	return s.quotas
}

func (s *Server) getAIQuotas(w http.ResponseWriter, r *http.Request) {
	snap := s.ensureQuotas().Snapshot(userID(r.Context()))
	httpx.JSON(w, http.StatusOK, snap)
}

func (s *Server) consumeAIQuotaOrReject(w http.ResponseWriter, r *http.Request, ep quotas.Endpoint, units int) (quotas.Decision, bool) {
	uid := userID(r.Context())
	platform := quotas.PlatformFromRequest(r)
	dec, err := s.ensureQuotas().Consume(uid, ep, platform, units)
	if err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_quota_units", "unidades de uso inválidas")
		return dec, false
	}
	if !dec.Allowed {
		httpx.SetRetryAfter(w, dec.RetryAfter)
		s.audit(r.Context(), uid, "ai.quota_exceeded", "ai_quota", r, map[string]any{
			"endpoint": string(ep),
			"plan":     string(dec.Plan),
			"platform": dec.Platform,
		})
		httpx.JSON(w, http.StatusTooManyRequests, map[string]any{
			"error": map[string]any{
				"code":                "quota_exceeded",
				"message":             dec.LocalFallbackHint,
				"plan":                dec.Plan,
				"endpoint":            dec.Endpoint,
				"limit":               dec.Limit,
				"used":                dec.Used,
				"remaining":           dec.Remaining,
				"reset_at":            dec.ResetAt,
				"retry_after_seconds": dec.RetryAfterSeconds,
			},
		})
		return dec, false
	}
	return dec, true
}
