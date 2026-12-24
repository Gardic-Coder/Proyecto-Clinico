package httpapi

import (
	"net/http"
	"strings"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiops"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
)

type killSwitchRequest struct {
	Enabled bool   `json:"enabled"`
	Reason  string `json:"reason,omitempty"`
}

func (s *Server) ensureAIOps() *aiops.Tracker {
	if s.aiOps == nil {
		s.aiOps = aiops.NewTracker(aiops.Config{
			AutoKillOnBudgetExceeded: true,
			OnKillSwitch: func(active bool, reason string) {
				s.SetServerAIKillSwitch(active)
				if s.log != nil {
					s.log.Warn("server_ai_kill_switch_changed", "active", active, "reason", reason)
				}
			},
		})
	}
	return s.aiOps
}

func (s *Server) opsAIMetrics(w http.ResponseWriter, r *http.Request) {
	if !s.readyzAllowsTopology(r) {
		httpx.Error(w, r, http.StatusForbidden, "forbidden", "se requiere token de operaciones")
		return
	}
	snap := s.ensureAIOps().Snapshot(s.isServerAIKilled())
	httpx.JSON(w, http.StatusOK, snap)
}

func (s *Server) opsSetKillSwitch(w http.ResponseWriter, r *http.Request) {
	if !s.readyzAllowsTopology(r) {
		httpx.Error(w, r, http.StatusForbidden, "forbidden", "se requiere token de operaciones")
		return
	}
	var in killSwitchRequest
	if err := httpx.DecodeJSONLimit(w, r, &in, 4<<10); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}
	s.SetServerAIKillSwitch(in.Enabled)
	reason := strings.TrimSpace(in.Reason)
	if reason == "" {
		reason = "manual_ops_toggle"
	}
	s.audit(r.Context(), "ops", "ai.kill_switch_toggled", "server_ai", r, map[string]any{
		"enabled": in.Enabled,
		"reason":  reason,
	})
	httpx.JSON(w, http.StatusOK, map[string]any{
		"kill_switch_active": s.isServerAIKilled(),
		"reason":             reason,
	})
}
