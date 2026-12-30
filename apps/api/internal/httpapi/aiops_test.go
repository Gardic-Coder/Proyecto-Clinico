package httpapi

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiops"
)

func TestOpsKillSwitchAndMetricsDashboard(t *testing.T) {
	srv, _ := newTestMVPServer(t)
	srv.cfg.ReadyzToken = "ops-secret-token-2026"
	srv.ensureAIOps().Record(aiops.UsageEvent{
		UserID: "user-123", Platform: "pwa", Flow: "mapping", Plan: "base",
		PromptTokens: 500, CompletionTokens: 150, CostUSD: 0.0005, LatencyMs: 420,
	})
	h := srv.Router()

	// Sin X-Readyz-Token desde IP pública -> 403.
	unauthReq := httptest.NewRequest(http.MethodGet, "/v1/ops/ai/metrics", nil)
	unauthReq.RemoteAddr = "203.0.113.10:1234"
	unauthRec := httptest.NewRecorder()
	h.ServeHTTP(unauthRec, unauthReq)
	if unauthRec.Code != http.StatusForbidden {
		t.Fatalf("ops metrics público sin token debía responder 403, got %d", unauthRec.Code)
	}

	// Activar kill switch con token de operaciones -> 200 y kill_switch_active=true.
	body, _ := json.Marshal(map[string]any{"enabled": true, "reason": "incidente_coste"})
	ksReq := httptest.NewRequest(http.MethodPost, "/v1/ops/ai/kill-switch", bytes.NewReader(body))
	ksReq.RemoteAddr = "203.0.113.10:1234"
	ksReq.Header.Set("Content-Type", "application/json")
	ksReq.Header.Set("X-Readyz-Token", "ops-secret-token-2026")
	ksRec := httptest.NewRecorder()
	h.ServeHTTP(ksRec, ksReq)
	if ksRec.Code != http.StatusOK || !srv.isServerAIKilled() {
		t.Fatalf("kill switch remoto falló: code=%d killed=%v body=%s", ksRec.Code, srv.isServerAIKilled(), ksRec.Body.String())
	}

	// Consultar métricas con token de operaciones -> muestra coste y kill_switch_active=true.
	mReq := httptest.NewRequest(http.MethodGet, "/v1/ops/ai/metrics", nil)
	mReq.RemoteAddr = "203.0.113.10:1234"
	mReq.Header.Set("X-Readyz-Token", "ops-secret-token-2026")
	mRec := httptest.NewRecorder()
	h.ServeHTTP(mRec, mReq)
	if mRec.Code != http.StatusOK {
		t.Fatalf("ops metrics esperado 200, got %d", mRec.Code)
	}
	var snap aiops.DashboardSnapshot
	_ = json.Unmarshal(mRec.Body.Bytes(), &snap)
	if !snap.KillSwitchActive || snap.ByPlatform["pwa"].Requests != 1 || snap.ByFlow["mapping"].PromptTokens != 500 {
		t.Fatalf("snapshot dashboard inesperado: %+v", snap)
	}
}
