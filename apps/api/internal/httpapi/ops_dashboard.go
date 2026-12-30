package httpapi

import (
	"context"
	"fmt"
	"html"
	"net/http"
	"sort"
	"strings"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiops"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

// OpsMetricsStore desacopla las consultas agregadas del panel mínimo (#35).
type OpsMetricsStore interface {
	OpsDashboardSummary(ctx context.Context, since time.Time) (store.OpsActivitySummary, error)
}

var _ OpsMetricsStore = (*store.Store)(nil)

type opsDashboardResponse struct {
	GeneratedAt time.Time                `json:"generated_at"`
	Activity    store.OpsActivitySummary `json:"activity"`
	AI          aiops.DashboardSnapshot  `json:"ai"`
}

func (s *Server) opsDashboard(w http.ResponseWriter, r *http.Request) {
	if !s.readyzAllowsTopology(r) {
		httpx.Error(w, r, http.StatusForbidden, "forbidden", "se requiere token de operaciones")
		return
	}

	since := time.Now().UTC().Add(-24 * time.Hour)
	activity := store.OpsActivitySummary{
		WindowHours:      24,
		EventsByPlatform: map[string]int{},
		GroupedErrors:    []store.OpsGroupedError{},
	}
	if s.opsStore != nil {
		if sum, err := s.opsStore.OpsDashboardSummary(r.Context(), since); err == nil {
			activity = sum
		}
	}

	aiSnap := s.ensureAIOps().Snapshot(s.isServerAIKilled())
	if activity.ActiveUsers == 0 && aiSnap.ActiveUsersCount > 0 {
		activity.ActiveUsers = aiSnap.ActiveUsersCount
	}

	payload := opsDashboardResponse{
		GeneratedAt: time.Now().UTC(),
		Activity:    activity,
		AI:          aiSnap,
	}

	if strings.EqualFold(strings.TrimSpace(r.URL.Query().Get("format")), "html") {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(renderOpsDashboardHTML(payload)))
		return
	}
	httpx.JSON(w, http.StatusOK, payload)
}

func renderOpsDashboardHTML(d opsDashboardResponse) string {
	var b strings.Builder
	b.WriteString("<!doctype html><html lang=\"es\"><head><meta charset=\"utf-8\"><title>MedNexo Ops</title></head><body>")
	b.WriteString("<h1>MedNexo — Panel Mínimo de Métricas y Errores (PII-free)</h1>")
	fmt.Fprintf(&b, "<p>Usuarios activos (24h): <strong>%d</strong> | Coste IA hoy: <strong>$%.4f / $%.2f</strong> | Kill Switch: <strong>%v</strong> | Sync bytes: <strong>%d</strong></p>",
		d.Activity.ActiveUsers, d.AI.DailyCostUSD, d.AI.DailyBudgetUSD, d.AI.KillSwitchActive, d.AI.TotalSyncBytes)

	b.WriteString("<h2>Eventos por plataforma</h2><ul>")
	platforms := make([]string, 0, len(d.Activity.EventsByPlatform))
	for p := range d.Activity.EventsByPlatform {
		platforms = append(platforms, p)
	}
	sort.Strings(platforms)
	for _, p := range platforms {
		fmt.Fprintf(&b, "<li>%s: %d</li>", html.EscapeString(p), d.Activity.EventsByPlatform[p])
	}
	b.WriteString("</ul><h2>Errores agrupados</h2><ul>")
	for _, e := range d.Activity.GroupedErrors {
		fmt.Fprintf(&b, "<li>[%s] %s (%s) — %d ocurrencias</li>",
			html.EscapeString(e.ErrorCode), html.EscapeString(e.ExceptionType), html.EscapeString(e.ScreenRoute), e.Count)
	}
	b.WriteString("</ul></body></html>")
	return b.String()
}
