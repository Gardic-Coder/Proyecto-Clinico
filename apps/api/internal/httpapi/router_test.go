package httpapi

import (
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
)

func newTestMVPServer(t *testing.T) (*Server, string) {
	t.Helper()
	secret := []byte("test-secret-with-at-least-16-bytes")
	cfg := config.Config{
		ServerAIEnabled: false,
		JWTSecret:       secret,
		AccessTTL:       15 * time.Minute,
		RefreshTTL:      30 * 24 * time.Hour,
	}
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	fake := newFakeAuthStore()
	fake.seedUser(domain.User{
		ID:          "user-123",
		Email:       "tester@mednexo.local",
		HasPassword: true,
		CreatedAt:   time.Now().UTC(),
	})
	token, err := authn.Issue(secret, "user-123", 15*time.Minute)
	if err != nil {
		t.Fatalf("emitir token de prueba: %v", err)
	}
	srv := New(cfg, log, nil, nil, nil, nil)
	srv.authStore = fake
	srv.authRateLimit = nil
	return srv, token
}

func TestMVPRouterHealthz(t *testing.T) {
	srv, _ := newTestMVPServer(t)
	req := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	rec := httptest.NewRecorder()

	srv.Router().ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("esperado 200, got %d", rec.Code)
	}
}

func TestMVPRouterPrivacyPolicyPublic(t *testing.T) {
	srv, _ := newTestMVPServer(t)
	req := httptest.NewRequest(http.MethodGet, "/privacy", nil)
	rec := httptest.NewRecorder()

	srv.Router().ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("esperado 200 en /privacy sin auth, got %d", rec.Code)
	}
	if ct := rec.Header().Get("Content-Type"); !strings.Contains(ct, "text/html") {
		t.Fatalf("Content-Type esperado text/html, got %q", ct)
	}
	if got := rec.Header().Get("X-Frame-Options"); got != "DENY" {
		t.Fatalf("X-Frame-Options esperado DENY, got %q", got)
	}
	if !strings.Contains(rec.Body.String(), "Política de Privacidad de MedNexo") {
		t.Fatalf("body inesperado en /privacy")
	}
}

func TestMVPRouterDisablesClinicalRoutes(t *testing.T) {
	srv, token := newTestMVPServer(t)
	handler := srv.Router()

	cases := []struct {
		method string
		path   string
		body   string
	}{
		{http.MethodPost, "/v1/jobs", ""},
		{http.MethodGet, "/v1/jobs/00000000-0000-0000-0000-000000000001", ""},
		{http.MethodDelete, "/v1/jobs/00000000-0000-0000-0000-000000000001", ""},
		{http.MethodPost, "/v1/deid/scan", `{"text":"Paciente Juan Perez"}`},
	}

	for _, tc := range cases {
		req := httptest.NewRequest(tc.method, tc.path, strings.NewReader(tc.body))
		req.Header.Set("Authorization", "Bearer "+token)
		rec := httptest.NewRecorder()

		handler.ServeHTTP(rec, req)

		if rec.Code != http.StatusNotFound {
			t.Errorf("%s %s debía devolver 404 en modo MVP, got %d (%s)", tc.method, tc.path, rec.Code, rec.Body.String())
		}
	}
}

func TestMVPRouterCapabilitiesReturnsAllDisabled(t *testing.T) {
	srv, token := newTestMVPServer(t)
	handler := srv.Router()

	// Sin autenticación debe devolver 401.
	unauth := httptest.NewRequest(http.MethodGet, "/v1/capabilities", nil)
	recUnauth := httptest.NewRecorder()
	handler.ServeHTTP(recUnauth, unauth)
	if recUnauth.Code != http.StatusUnauthorized {
		t.Fatalf("esperado 401 sin token, got %d", recUnauth.Code)
	}

	// Autenticado debe devolver todos los módulos deshabilitados.
	req := httptest.NewRequest(http.MethodGet, "/v1/capabilities", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("esperado 200, got %d (%s)", rec.Code, rec.Body.String())
	}
	var body map[string]capabilityState
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode capabilities: %v", err)
	}
	for _, key := range []string{"ocr", "asr", "deid"} {
		state, ok := body[key]
		if !ok {
			t.Fatalf("falta módulo %q en /v1/capabilities", key)
		}
		if state.Enabled || state.Healthy {
			t.Errorf("módulo %q debe estar deshabilitado en MVP, got %+v", key, state)
		}
	}
	if cc := rec.Header().Get("Cache-Control"); !strings.Contains(cc, "no-store") {
		t.Errorf("/v1/capabilities debe llevar Cache-Control: no-store, got %q", cc)
	}
}

func TestReadyzPublicHidesInternalTopology(t *testing.T) {
	srv, _ := newTestMVPServer(t)
	req := httptest.NewRequest(http.MethodGet, "/readyz", nil)
	req.RemoteAddr = "203.0.113.55:12345"
	rec := httptest.NewRecorder()

	srv.Router().ServeHTTP(rec, req)

	body := rec.Body.String()
	for _, secret := range []string{"postgres", "ram_budget_mb", "server_ai", "minio", "ai_ocr"} {
		if strings.Contains(body, secret) {
			t.Fatalf("/readyz público no debe exponer topología interna (%q): %s", secret, body)
		}
	}
	if !strings.Contains(body, `"status":"down"`) {
		t.Fatalf("esperado status down sin store, got %s", body)
	}
}

func TestServerAIKillSwitchDegradesGracefullyToLocalMode(t *testing.T) {
	srv, token := newTestMVPServer(t)
	srv.cfg.ServerAIEnabled = true
	srv.SetServerAIKillSwitch(true)
	h := srv.Router()

	req := httptest.NewRequest(http.MethodGet, "/v1/capabilities", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("capabilities con kill switch debía responder 200, got %d", rec.Code)
	}
	var caps map[string]capabilityState
	_ = json.Unmarshal(rec.Body.Bytes(), &caps)
	if caps["ocr"].Enabled || caps["asr"].Enabled || caps["deid"].Enabled {
		t.Fatalf("kill switch debía deshabilitar OCR/ASR/DeID, got %+v", caps)
	}

	readyReq := httptest.NewRequest(http.MethodGet, "/readyz", nil)
	readyReq.RemoteAddr = "127.0.0.1:44321"
	readyRec := httptest.NewRecorder()
	h.ServeHTTP(readyRec, readyReq)
	if !strings.Contains(readyRec.Body.String(), `"mode":"mvp"`) {
		t.Fatalf("/readyz con kill switch debía reportar mode=mvp, got %s", readyRec.Body.String())
	}
}
