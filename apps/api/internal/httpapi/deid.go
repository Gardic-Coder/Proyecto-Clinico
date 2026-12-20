package httpapi

import (
	"errors"
	"net/http"
	"strings"

	"github.com/go-chi/chi/v5/middleware"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/telemetry"
)

type deidScanRequest struct {
	Text string `json:"text"`
	Mode string `json:"mode,omitempty"`
}

// deidScan permite validar y anonimizar texto (por ejemplo transcrito localmente
// en el teléfono) sin persistir el texto original en la base de datos.
func (s *Server) deidScan(w http.ResponseWriter, r *http.Request) {
	if !s.ai.HasDeID() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "ai_module_disabled", "el módulo DeID está deshabilitado en el servidor")
		return
	}

	var in deidScanRequest
	if err := httpx.DecodeJSON(w, r, &in); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}
	if strings.TrimSpace(in.Text) == "" {
		httpx.Error(w, r, http.StatusBadRequest, "empty_text", "el texto no puede estar vacío")
		return
	}
	mode := strings.ToLower(strings.TrimSpace(in.Mode))
	if mode == "" {
		mode = "display"
	}
	if mode != "display" && mode != "egress" {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_mode", "mode debe ser display o egress")
		return
	}

	correlationID := middleware.GetReqID(r.Context())
	ctx := aiclient.WithCorrelationID(r.Context(), correlationID)
	res, err := s.ai.DeID(ctx, in.Text, mode, false)
	if err != nil {
		if errors.Is(err, aiclient.ErrResidualPII) {
			s.log.Warn("deid residual pii detected",
				"request_id", middleware.GetReqID(r.Context()),
				"correlation_id", correlationID,
			)
			httpx.Error(w, r, http.StatusBadRequest, "pii_detected", "el texto aún contiene identificadores personales; revise y vuelva a intentar")
			return
		}
		upstreamStatus := 0
		var up *aiclient.UpstreamError
		if errors.As(err, &up) {
			upstreamStatus = up.StatusCode
			if up.CorrelationID != "" {
				correlationID = up.CorrelationID
			}
		}
		s.log.Warn("deid upstream failed",
			"request_id", middleware.GetReqID(r.Context()),
			"correlation_id", correlationID,
			"upstream_status", upstreamStatus,
			"detail", telemetry.SanitizeForLog(err.Error()),
		)
		httpx.Error(w, r, http.StatusBadGateway, "deid_failed", "no se pudo ejecutar la anonimización")
		return
	}
	totalEntities := 0
	for _, e := range res.Entities {
		totalEntities += e.Count
	}
	s.audit(r.Context(), userID(r.Context()), "deid.scan", "deid", r, map[string]any{
		"mode":         mode,
		"entity_count": totalEntities,
	})
	httpx.JSON(w, http.StatusOK, res)
}
