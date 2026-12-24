package httpx

import (
	"bytes"
	"encoding/json"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/ratelimit"
)

type payload struct {
	Email string `json:"email"`
}

func TestDecodeJSONStrict(t *testing.T) {
	cases := []struct {
		name string
		body string
		ok   bool
	}{
		{"válido", `{"email":"a@b.co"}`, true},
		{"campo desconocido", `{"email":"a@b.co","patient_name":"Ana"}`, false},
		{"json roto", `{"email":`, false},
		{"dos objetos", `{"email":"a@b.co"}{"email":"c@d.co"}`, false},
		{"vacío", ``, false},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			rec := httptest.NewRecorder()
			req := httptest.NewRequest("POST", "/", strings.NewReader(tc.body))

			var in payload
			err := DecodeJSON(rec, req, &in)
			if tc.ok && err != nil {
				t.Fatalf("se esperaba éxito, error: %v", err)
			}
			if !tc.ok && err == nil {
				t.Fatal("se esperaba error")
			}
		})
	}
}

func TestDecodeJSONRejectsHugeBody(t *testing.T) {
	rec := httptest.NewRecorder()
	body := `{"email":"` + strings.Repeat("a", 2<<20) + `"}`
	req := httptest.NewRequest("POST", "/", strings.NewReader(body))

	var in payload
	if err := DecodeJSON(rec, req, &in); err == nil {
		t.Fatal("se esperaba error por cuerpo demasiado grande")
	}
}

func TestErrorShape(t *testing.T) {
	rec := httptest.NewRecorder()
	req := httptest.NewRequest("POST", "/v1/jobs", nil)
	req.Header.Set("X-Request-Id", "req-1")

	Error(rec, req, 400, "invalid_kind", "kind debe ser ocr o asr")

	if rec.Code != 400 {
		t.Fatalf("status = %d", rec.Code)
	}
	body := rec.Body.String()
	for _, want := range []string{`"code":"invalid_kind"`, `"message":"kind debe ser ocr o asr"`} {
		if !strings.Contains(body, want) {
			t.Fatalf("respuesta sin %s: %s", want, body)
		}
	}
}

func TestDecodeJSONLimitEnforcesCap(t *testing.T) {
	rec := httptest.NewRecorder()
	body := `{"email":"` + strings.Repeat("a", 500) + `"}`
	req := httptest.NewRequest(http.MethodPost, "/", strings.NewReader(body))

	var in payload
	if err := DecodeJSONLimit(rec, req, &in, 128); err == nil {
		t.Fatal("se esperaba error por superar maxBytes=128")
	}
}

func TestLogHashesIPAndRotatesDaily(t *testing.T) {
	var buf bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&buf, nil))
	secret := []byte("super-secret-jwt-key-for-test")

	h := LogWithIPSecret(logger, secret)(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))

	req := httptest.NewRequest(http.MethodPost, "/v1/telemetry/events?debug=secret", nil)
	req.Header.Set("X-Real-IP", "203.0.113.42")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)

	logged := buf.String()
	if strings.Contains(logged, "203.0.113.42") {
		t.Fatalf("el log HTTP no debe registrar IP en claro: %s", logged)
	}
	if strings.Contains(logged, "debug=secret") {
		t.Fatalf("el log HTTP no debe registrar query strings: %s", logged)
	}
	if !strings.Contains(logged, `"ip_hash":"`) {
		t.Fatalf("se esperaba ip_hash en log HTTP: %s", logged)
	}

	day1 := HashDailyIP(secret, time.Date(2026, 3, 1, 12, 0, 0, 0, time.UTC), "203.0.113.42")
	day2 := HashDailyIP(secret, time.Date(2026, 3, 2, 12, 0, 0, 0, time.UTC), "203.0.113.42")
	if day1 == "" || day2 == "" || day1 == day2 {
		t.Fatalf("ip_hash debe rotar diariamente: day1=%q day2=%q", day1, day2)
	}
}

func TestClientIPPrefersCFConnectingIPFromTrustedProxy(t *testing.T) {
	trusted := mustCIDRs(t, "172.18.0.0/16")
	req := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	req.RemoteAddr = "172.18.0.5:43210"
	req.Header.Set("X-Forwarded-For", "198.51.100.10, 172.18.0.5")
	req.Header.Set("X-Real-IP", "198.51.100.20")
	req.Header.Set("CF-Connecting-IP", "203.0.113.99")

	if got := ClientIPWithProxies(req, trusted); got != "203.0.113.99" {
		t.Fatalf("esperado CF-Connecting-IP 203.0.113.99, got %q", got)
	}
}

func TestClientIPIgnoresSpoofedHeadersFromUntrustedPeer(t *testing.T) {
	req := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	req.RemoteAddr = "203.0.113.7:43210"
	req.Header.Set("X-Forwarded-For", "198.51.100.10")
	req.Header.Set("X-Real-IP", "198.51.100.20")
	req.Header.Set("CF-Connecting-IP", "203.0.113.99")

	for _, got := range []string{
		ClientIP(req),
		ClientIPWithProxies(req, mustCIDRs(t, "172.18.0.0/16")),
	} {
		if got != "203.0.113.7" {
			t.Fatalf("esperado RemoteAddr 203.0.113.7, got %q", got)
		}
	}
}

func TestClientIPUsesRightmostUntrustedForwardedFor(t *testing.T) {
	trusted := mustCIDRs(t, "172.18.0.0/16")
	req := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	req.RemoteAddr = "172.18.0.5:43210"
	// El cliente intenta inyectar 198.51.100.10; el proxy añade la IP real al final.
	req.Header.Set("X-Forwarded-For", "198.51.100.10, 203.0.113.50")

	if got := ClientIPWithProxies(req, trusted); got != "203.0.113.50" {
		t.Fatalf("esperado 203.0.113.50, got %q", got)
	}
}

func TestSharedRateLimitIgnoresRotatedForwardedFor(t *testing.T) {
	counter := ratelimit.NewMemoryCounter([]byte("test-secret"))
	h := SharedRateLimit(counter, "test-ip", 3, time.Minute, mustCIDRs(t, "172.18.0.0/16"))(
		http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(http.StatusNoContent)
		}),
	)

	limited := 0
	for i := 0; i < 10; i++ {
		req := httptest.NewRequest(http.MethodPost, "/v1/auth/login", nil)
		req.RemoteAddr = "203.0.113.42:54321"
		req.Header.Set("X-Forwarded-For", fmt.Sprintf("198.51.100.%d", i))
		req.Header.Set("X-Real-IP", fmt.Sprintf("192.0.2.%d", i))
		req.Header.Set("CF-Connecting-IP", fmt.Sprintf("203.0.113.%d", i))
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code == http.StatusTooManyRequests {
			limited++
			if rec.Header().Get("Retry-After") == "" {
				t.Fatalf("petición %d: 429 sin Retry-After", i+1)
			}
		}
	}
	if limited != 7 {
		t.Fatalf("con límite 3 y 10 peticiones se esperaban 7 bloqueos, got %d", limited)
	}
}

func TestLogIPHashStableWithSpoofedHeaders(t *testing.T) {
	var buf bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&buf, nil))
	h := LogWithIPSecretWithProxies(logger, []byte("secret"), nil)(
		http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(http.StatusNoContent)
		}),
	)

	for i := 0; i < 3; i++ {
		req := httptest.NewRequest(http.MethodGet, "/healthz", nil)
		req.RemoteAddr = "203.0.113.42:54321"
		req.Header.Set("X-Forwarded-For", fmt.Sprintf("198.51.100.%d", i))
		req.Header.Set("X-Real-IP", fmt.Sprintf("192.0.2.%d", i))
		req.Header.Set("CF-Connecting-IP", fmt.Sprintf("203.0.113.%d", i))
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
	}

	lines := strings.Split(strings.TrimSpace(buf.String()), "\n")
	if len(lines) != 3 {
		t.Fatalf("se esperaban 3 líneas de log, got %d", len(lines))
	}
	var first string
	for _, line := range lines {
		var entry map[string]any
		if err := json.Unmarshal([]byte(line), &entry); err != nil {
			t.Fatalf("log inválido: %v", err)
		}
		hash, _ := entry["ip_hash"].(string)
		if hash == "" {
			t.Fatalf("log sin ip_hash: %s", line)
		}
		if first == "" {
			first = hash
		} else if hash != first {
			t.Fatalf("ip_hash cambió con cabeceras falsas: %q != %q", hash, first)
		}
	}
}

func mustCIDRs(t *testing.T, values ...string) []*net.IPNet {
	t.Helper()
	var networks []*net.IPNet
	for _, value := range values {
		_, network, err := net.ParseCIDR(value)
		if err != nil {
			t.Fatalf("CIDR inválido %q: %v", value, err)
		}
		networks = append(networks, network)
	}
	return networks
}

func TestSecurityHeadersMiddleware(t *testing.T) {
	h := SecurityHeaders(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/v1/me", nil)
	h.ServeHTTP(rec, req)

	want := map[string]string{
		"X-Content-Type-Options":       "nosniff",
		"X-Frame-Options":              "DENY",
		"Referrer-Policy":              "no-referrer",
		"Strict-Transport-Security":    "max-age=63072000; includeSubDomains; preload",
		"Cross-Origin-Resource-Policy": "same-origin",
	}
	for k, v := range want {
		if got := rec.Header().Get(k); got != v {
			t.Errorf("%s = %q, want %q", k, got, v)
		}
	}
	if !strings.Contains(rec.Header().Get("Content-Security-Policy"), "frame-ancestors 'none'") {
		t.Errorf("CSP inesperado: %q", rec.Header().Get("Content-Security-Policy"))
	}
	if !strings.Contains(rec.Header().Get("Permissions-Policy"), "geolocation=()") {
		t.Errorf("Permissions-Policy inesperado: %q", rec.Header().Get("Permissions-Policy"))
	}
}

func TestCORSStrictAllowlistAndCredentials(t *testing.T) {
	next := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	})
	// Wildcard "*" debe ignorarse; solo el origen PWA explícito es aceptado.
	h := CORS([]string{"*", "https://app.mednexo.gardic-coder.dev"})(next)

	// 1. Preflight desde origen no permitido -> 403 y sin ACAO
	badReq := httptest.NewRequest(http.MethodOptions, "/v1/me", nil)
	badReq.Header.Set("Origin", "https://evil.example.com")
	badRec := httptest.NewRecorder()
	h.ServeHTTP(badRec, badReq)
	if badRec.Code != http.StatusForbidden {
		t.Fatalf("preflight origen prohibido: got %d, want 403", badRec.Code)
	}
	if got := badRec.Header().Get("Access-Control-Allow-Origin"); got != "" {
		t.Fatalf("no debía emitir ACAO para origen prohibido, got %q", got)
	}

	// 2. Preflight desde origen PWA permitido -> 204 con ACAO exacto y Credentials: true
	okReq := httptest.NewRequest(http.MethodOptions, "/v1/me", nil)
	okReq.Header.Set("Origin", "https://app.mednexo.gardic-coder.dev")
	okRec := httptest.NewRecorder()
	h.ServeHTTP(okRec, okReq)
	if okRec.Code != http.StatusNoContent {
		t.Fatalf("preflight origen permitido: got %d, want 204", okRec.Code)
	}
	if got := okRec.Header().Get("Access-Control-Allow-Origin"); got != "https://app.mednexo.gardic-coder.dev" {
		t.Fatalf("ACAO inesperado: %q", got)
	}
	if got := okRec.Header().Get("Access-Control-Allow-Credentials"); got != "true" {
		t.Fatalf("ACAC esperado true, got %q", got)
	}
	if !strings.Contains(okRec.Header().Get("Access-Control-Allow-Headers"), "X-CSRF-Token") {
		t.Fatalf("ACAH debe permitir X-CSRF-Token: %q", okRec.Header().Get("Access-Control-Allow-Headers"))
	}
}

func TestNoStoreMiddleware(t *testing.T) {
	h := NoStore(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/me", nil))
	if !strings.Contains(rec.Header().Get("Cache-Control"), "no-store") {
		t.Fatalf("Cache-Control esperado no-store, got %q", rec.Header().Get("Cache-Control"))
	}
}
