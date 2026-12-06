package httpx

import (
	"bytes"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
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

func TestClientIPPrefersCFConnectingIP(t *testing.T) {
	req := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	req.RemoteAddr = "172.18.0.5:43210"
	req.Header.Set("X-Forwarded-For", "198.51.100.10, 172.18.0.5")
	req.Header.Set("X-Real-IP", "198.51.100.20")
	req.Header.Set("CF-Connecting-IP", "203.0.113.99")

	if got := ClientIP(req); got != "203.0.113.99" {
		t.Fatalf("esperado CF-Connecting-IP 203.0.113.99, got %q", got)
	}
}

func TestSecurityHeadersMiddleware(t *testing.T) {
	h := SecurityHeaders(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/privacy", nil)
	h.ServeHTTP(rec, req)

	if got := rec.Header().Get("X-Content-Type-Options"); got != "nosniff" {
		t.Errorf("X-Content-Type-Options = %q", got)
	}
	if got := rec.Header().Get("X-Frame-Options"); got != "DENY" {
		t.Errorf("X-Frame-Options = %q", got)
	}
	if got := rec.Header().Get("Referrer-Policy"); got != "no-referrer" {
		t.Errorf("Referrer-Policy = %q", got)
	}
}
