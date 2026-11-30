package httpapi

import (
	"net/http"
	"strings"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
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

	res, err := s.ai.DeID(r.Context(), in.Text, mode, false)
	if err != nil {
		httpx.Error(w, r, http.StatusBadGateway, "deid_failed", "no se pudo ejecutar la anonimización")
		return
	}
	httpx.JSON(w, http.StatusOK, res)
}

