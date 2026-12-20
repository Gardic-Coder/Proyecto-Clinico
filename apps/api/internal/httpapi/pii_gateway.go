package httpapi

import (
	"errors"
	"net/http"
	"strings"

	"github.com/proyectoclinico/mednexo/apps/api/internal/piigateway"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
)

type piiGatewayVerifyRequest struct {
	Text string `json:"text"`
}

type piiGatewayVerifyResponse struct {
	OK         bool `json:"ok"`
	TokenCount int  `json:"token_count"`
}

// enforcePIIGateway verifica que un payload entrante de IA de servidor esté
// seudonimizado y falla cerrado ante PII residual o error del verificador (#229).
// Nunca incluye el texto original ni ningún mapping en logs, auditoría o respuestas.
func (s *Server) enforcePIIGateway(w http.ResponseWriter, r *http.Request, text string) (piigateway.VerificationResult, bool) {
	gw := s.piiGateway
	if gw == nil {
		gw = piigateway.New(nil)
	}
	res, err := gw.VerifyPseudonymized(r.Context(), text)
	if err != nil {
		var piiErr *piigateway.ResidualPIIError
		if errors.As(err, &piiErr) {
			total := 0
			categories := make([]string, 0, len(piiErr.Entities))
			for _, e := range piiErr.Entities {
				total += e.Count
				categories = append(categories, e.Type)
			}
			s.audit(r.Context(), userID(r.Context()), "pii_gateway.rejected", "pii_gateway", r, map[string]any{
				"categories": categories,
				"total":      total,
			})
			httpx.Error(w, r, http.StatusBadRequest, "pii_detected", "el texto contiene PII sin seudonimizar")
			return piigateway.VerificationResult{}, false
		}
		s.audit(r.Context(), userID(r.Context()), "pii_gateway.fail_closed", "pii_gateway", r, nil)
		httpx.Error(w, r, http.StatusServiceUnavailable, "pii_verification_unavailable", "no se pudo verificar la seudonimización")
		return piigateway.VerificationResult{}, false
	}

	s.audit(r.Context(), userID(r.Context()), "pii_gateway.accepted", "pii_gateway", r, map[string]any{
		"token_count": res.TokenCount,
	})
	return res, true
}

// piiGatewayVerify expone la verificación explícita del gateway (`POST /v1/ai/gateway/verify`).
func (s *Server) piiGatewayVerify(w http.ResponseWriter, r *http.Request) {
	var in piiGatewayVerifyRequest
	if err := httpx.DecodeJSON(w, r, &in); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}
	if strings.TrimSpace(in.Text) == "" {
		httpx.Error(w, r, http.StatusBadRequest, "empty_text", "el texto no puede estar vacío")
		return
	}
	res, ok := s.enforcePIIGateway(w, r, in.Text)
	if !ok {
		return
	}
	httpx.JSON(w, http.StatusOK, piiGatewayVerifyResponse{
		OK:         true,
		TokenCount: res.TokenCount,
	})
}
