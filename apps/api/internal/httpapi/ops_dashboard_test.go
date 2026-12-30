package httpapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiops"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
	"github.com/proyectoclinico/mednexo/apps/api/internal/telemetry"
)

type fakeOpsStore struct {
	summary store.OpsActivitySummary
}

func (f fakeOpsStore) OpsDashboardSummary(_ context.Context, _ time.Time) (store.OpsActivitySummary, error) {
	return f.summary, nil
}

func TestOpsDashboardJSONHTMLWebTelemetryAndNoPII(t *testing.T) {
	// 1. Telemetría acepta platform="web" (PWA).
	ev, err := telemetry.ValidateEvent(telemetry.EventInput{
		EventID:     "11111111-1111-4111-8111-111111111111",
		EventName:   "app_opened",
		OccurredAt:  time.Now().UTC().Format(time.RFC3339),
		AppVersion:  "1.2.0",
		BuildNumber: 42,
		Platform:    "web",
		OSMajor:     "18",
		RAMBucket:   "4_6gb",
	}, time.Now().UTC())
	if err != nil || ev.Platform != "web" {
		t.Fatalf("platform=web debía aceptarse en telemetría: ev=%+v err=%v", ev, err)
	}

	// 2. Panel mínimo ops devuelve actividad + errores agrupados + costes IA + storage ZK sin PII.
	srv, _ := newTestMVPServer(t)
	srv.cfg.ReadyzToken = "ops-dash-secret-2026"
	srv.opsStore = fakeOpsStore{
		summary: store.OpsActivitySummary{
			WindowHours:      24,
			ActiveUsers:      17,
			EventsByPlatform: map[string]int{"android": 80, "ios": 25, "web": 40},
			GroupedErrors: []store.OpsGroupedError{
				{Fingerprint: "fp-1", ErrorCode: "sync_conflict", ExceptionType: "SyncConflictException", ScreenRoute: "/notes/editor", Count: 3, LastSeenAt: time.Now().UTC()},
			},
		},
	}
	srv.ensureAIOps().Record(aiops.UsageEvent{
		UserID: "dr.privado@hospital.org", Platform: "pwa", Flow: "rag_query", Plan: "plus",
		PromptTokens: 1500, CompletionTokens: 350, SyncBytes: 4096, CostUSD: 0.0014, LatencyMs: 850,
	})
	h := srv.Router()

	// Sin token desde red pública -> 403.
	denyReq := httptest.NewRequest(http.MethodGet, "/v1/ops/dashboard", nil)
	denyReq.RemoteAddr = "203.0.113.20:9999"
	denyRec := httptest.NewRecorder()
	h.ServeHTTP(denyRec, denyReq)
	if denyRec.Code != http.StatusForbidden {
		t.Fatalf("dashboard público sin token debía responder 403, got %d", denyRec.Code)
	}

	// Con token de operaciones (JSON).
	req := httptest.NewRequest(http.MethodGet, "/v1/ops/dashboard", nil)
	req.RemoteAddr = "203.0.113.20:9999"
	req.Header.Set("X-Readyz-Token", "ops-dash-secret-2026")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("dashboard ops esperado 200, got %d (%s)", rec.Code, rec.Body.String())
	}
	if strings.Contains(rec.Body.String(), "dr.privado@hospital.org") {
		t.Fatalf("dashboard filtró PII: %s", rec.Body.String())
	}
	var dash opsDashboardResponse
	_ = json.Unmarshal(rec.Body.Bytes(), &dash)
	if dash.Activity.ActiveUsers != 17 || dash.Activity.EventsByPlatform["web"] != 40 || len(dash.Activity.GroupedErrors) != 1 || dash.AI.TotalSyncBytes != 4096 {
		t.Fatalf("dashboard inesperado: %+v", dash)
	}

	// Con ?format=html -> vista HTML legible sin PII.
	htmlReq := httptest.NewRequest(http.MethodGet, "/v1/ops/dashboard?format=html", nil)
	htmlReq.RemoteAddr = "203.0.113.20:9999"
	htmlReq.Header.Set("X-Readyz-Token", "ops-dash-secret-2026")
	htmlRec := httptest.NewRecorder()
	h.ServeHTTP(htmlRec, htmlReq)
	if htmlRec.Code != http.StatusOK || !strings.Contains(htmlRec.Body.String(), "sync_conflict") {
		t.Fatalf("vista HTML del dashboard inesperada: %d", htmlRec.Code)
	}
}
