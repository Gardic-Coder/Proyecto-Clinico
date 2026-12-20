package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/ratelimit"
)

type sentResetMail struct {
	to        string
	code      string
	expiresIn time.Duration
}

type fakeMailer struct {
	mu       sync.Mutex
	provider string
	sent     []sentResetMail
	failErr  error
}

func (f *fakeMailer) ProviderName() string {
	if f.provider != "" {
		return f.provider
	}
	return "fake"
}

func (f *fakeMailer) SendPasswordReset(_ context.Context, toEmail, code string, expiresIn time.Duration) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.failErr != nil {
		return f.failErr
	}
	f.sent = append(f.sent, sentResetMail{to: toEmail, code: code, expiresIn: expiresIn})
	return nil
}

func newPasswordResetTestServer(m *fakeMailer) (*Server, *fakeAuthStore, *bytes.Buffer) {
	st := newFakeAuthStore()
	var logBuf bytes.Buffer
	log := slog.New(slog.NewJSONHandler(&logBuf, nil))
	cfg := config.Config{
		JWTSecret:  []byte("0123456789abcdef0123456789abcdef"),
		AccessTTL:  15 * time.Minute,
		RefreshTTL: 24 * time.Hour,
		Mail: config.Mail{
			ResetTTL: 30 * time.Minute,
		},
	}
	srv := &Server{
		cfg:       cfg,
		log:       log,
		authStore: st,
	}
	if m != nil {
		srv.mailer = m
	}
	return srv, st, &logBuf
}

func TestPasswordResetEndToEndNoEnumerationAndRevokesSessions(t *testing.T) {
	fm := &fakeMailer{provider: "resend"}
	srv, st, logBuf := newPasswordResetTestServer(fm)
	router := srv.Router()

	// 1. /v1/auth/providers expone password_reset=true cuando hay mailer.
	provRec := httptest.NewRecorder()
	router.ServeHTTP(provRec, httptest.NewRequest(http.MethodGet, "/v1/auth/providers", nil))
	if provRec.Code != http.StatusOK {
		t.Fatalf("providers status=%d", provRec.Code)
	}
	var prov map[string]bool
	_ = json.Unmarshal(provRec.Body.Bytes(), &prov)
	if !prov["password_reset"] {
		t.Fatalf("se esperaba password_reset=true, obtuvo %v", prov)
	}

	// 2. Registrar usuario con contraseña y capturar su refresh token inicial.
	regRec := doJSON(router, http.MethodPost, "/v1/auth/register", "", map[string]string{
		"email":    "doctora@mednexo.local",
		"password": "clave-inicial-123",
	})
	if regRec.Code != http.StatusCreated {
		t.Fatalf("register status=%d body=%s", regRec.Code, regRec.Body.String())
	}
	var regResp struct {
		Tokens tokenPair `json:"tokens"`
	}
	_ = json.Unmarshal(regRec.Body.Bytes(), &regResp)

	// 3. Solicitar reset para correo inexistente devuelve 202 y NO envía correo.
	unknownRec := doJSON(router, http.MethodPost, "/v1/auth/password-reset/request", "", map[string]string{
		"email": "noexiste@mednexo.local",
	})
	if unknownRec.Code != http.StatusAccepted {
		t.Fatalf("unknown email status=%d body=%s", unknownRec.Code, unknownRec.Body.String())
	}
	if len(fm.sent) != 0 {
		t.Fatalf("no debía enviar correo a usuario inexistente, envió %d", len(fm.sent))
	}

	// 4. Solicitar reset para cuenta existente envía un token de 256 bits.
	reqRec := doJSON(router, http.MethodPost, "/v1/auth/password-reset/request", "", map[string]string{
		"email": "doctora@mednexo.local",
	})
	if reqRec.Code != http.StatusAccepted {
		t.Fatalf("request status=%d body=%s", reqRec.Code, reqRec.Body.String())
	}
	if len(fm.sent) != 1 {
		t.Fatalf("se esperaba 1 correo enviado, obtuvo %d", len(fm.sent))
	}
	code := fm.sent[0].code
	if len(code) != 43 {
		t.Fatalf("token debe tener 43 caracteres base64url (256 bits), obtuvo %q", code)
	}

	// 5. Confirmar con código incorrecto falla con 400 invalid_or_expired_token.
	badConfirm := doJSON(router, http.MethodPost, "/v1/auth/password-reset/confirm", "", map[string]string{
		"email":        "doctora@mednexo.local",
		"token":        "00000000",
		"new_password": "clave-nueva-segura-99",
	})
	if badConfirm.Code != http.StatusBadRequest || !strings.Contains(badConfirm.Body.String(), "invalid_or_expired_token") {
		t.Fatalf("badConfirm status=%d body=%s", badConfirm.Code, badConfirm.Body.String())
	}

	// 6. Confirmar con código válido actualiza clave y revoca refresh tokens previos.
	okConfirm := doJSON(router, http.MethodPost, "/v1/auth/password-reset/confirm", "", map[string]string{
		"email":        "doctora@mednexo.local",
		"token":        code,
		"new_password": "clave-nueva-segura-99",
	})
	if okConfirm.Code != http.StatusOK || !strings.Contains(okConfirm.Body.String(), `"reset":true`) {
		t.Fatalf("okConfirm status=%d body=%s", okConfirm.Code, okConfirm.Body.String())
	}

	// 7. Reutilizar el mismo código falla (un solo uso).
	reuseConfirm := doJSON(router, http.MethodPost, "/v1/auth/password-reset/confirm", "", map[string]string{
		"email":        "doctora@mednexo.local",
		"token":        code,
		"new_password": "otra-clave-segura-11",
	})
	if reuseConfirm.Code != http.StatusBadRequest {
		t.Fatalf("reuso debía fallar con 400, obtuvo %d", reuseConfirm.Code)
	}

	// 8. Refresh token previo fue revocado y login funciona solo con la nueva contraseña.
	refreshRec := doJSON(router, http.MethodPost, "/v1/auth/refresh", "", map[string]string{
		"refresh_token": regResp.Tokens.RefreshToken,
	})
	if refreshRec.Code != http.StatusUnauthorized {
		t.Fatalf("refresh previo debía estar revocado, obtuvo %d", refreshRec.Code)
	}

	loginNew := doJSON(router, http.MethodPost, "/v1/auth/login", "", map[string]string{
		"email":    "doctora@mednexo.local",
		"password": "clave-nueva-segura-99",
	})
	if loginNew.Code != http.StatusOK {
		t.Fatalf("login con nueva clave status=%d body=%s", loginNew.Code, loginNew.Body.String())
	}

	// 9. Auditoría de cero fugas: ni el email ni el código aparecen en slog ni audit_log.
	logs := logBuf.String()
	if strings.Contains(logs, "doctora@mednexo.local") || strings.Contains(logs, code) {
		t.Fatalf("fuga de PII/código detectada en logs: %s", logs)
	}
	for _, a := range st.audits {
		raw, _ := json.Marshal(a.detail)
		if strings.Contains(string(raw), "doctora@mednexo.local") || strings.Contains(string(raw), code) {
			t.Fatalf("fuga de PII/código detectada en audit_log: %s", string(raw))
		}
	}
}

func TestPasswordResetLocksAfterFiveFailedAttempts(t *testing.T) {
	fm := &fakeMailer{provider: "resend"}
	srv, st, _ := newPasswordResetTestServer(fm)
	router := srv.Router()

	_ = doJSON(router, http.MethodPost, "/v1/auth/register", "", map[string]string{
		"email":    "bloqueo@mednexo.local",
		"password": "clave-inicial-123",
	})
	_ = doJSON(router, http.MethodPost, "/v1/auth/password-reset/request", "", map[string]string{
		"email": "bloqueo@mednexo.local",
	})
	if len(fm.sent) != 1 {
		t.Fatalf("se esperaba 1 correo, got %d", len(fm.sent))
	}

	for i := 0; i < 5; i++ {
		rec := doJSON(router, http.MethodPost, "/v1/auth/password-reset/confirm", "", map[string]string{
			"email":        "bloqueo@mednexo.local",
			"token":        strings.Repeat("A", 43),
			"new_password": "clave-nueva-segura-99",
		})
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("intento %d: esperado 400 genérico, got %d (%s)", i+1, rec.Code, rec.Body.String())
		}
		if !strings.Contains(rec.Body.String(), "invalid_or_expired_token") {
			t.Fatalf("intento %d: se esperaba invalid_or_expired_token, got %s", i+1, rec.Body.String())
		}
		if rec.Header().Get("Retry-After") != "" {
			t.Fatalf("intento %d: el bloqueo no debe revelar Retry-After", i+1)
		}
	}

	locked := false
	for _, ev := range st.audits {
		if ev.action == "user.password_reset_locked" {
			locked = true
			break
		}
	}
	if !locked {
		t.Fatal("se esperaba evento de auditoría user.password_reset_locked")
	}

	// El token válido ya fue invalidado por los 5 fallos.
	after := doJSON(router, http.MethodPost, "/v1/auth/password-reset/confirm", "", map[string]string{
		"email":        "bloqueo@mednexo.local",
		"token":        fm.sent[0].code,
		"new_password": "otra-clave-segura-11",
	})
	if after.Code != http.StatusBadRequest {
		t.Fatalf("el token debía quedar invalidado, got %d (%s)", after.Code, after.Body.String())
	}
}

func TestPasswordResetRequestPerEmailLimit(t *testing.T) {
	srv, _, _ := newPasswordResetTestServer(&fakeMailer{provider: "resend"})
	srv.resetRequestAttempts = ratelimit.NewLimiter(
		ratelimit.NewMemoryCounter(srv.cfg.JWTSecret), "test-reset-request", 3, time.Hour,
	)
	router := srv.Router()

	for i := 0; i < 3; i++ {
		rec := doJSON(router, http.MethodPost, "/v1/auth/password-reset/request", "", map[string]string{
			"email": "limite@mednexo.local",
		})
		if rec.Code != http.StatusAccepted {
			t.Fatalf("solicitud %d: esperado 202, got %d (%s)", i+1, rec.Code, rec.Body.String())
		}
	}
	blocked := doJSON(router, http.MethodPost, "/v1/auth/password-reset/request", "", map[string]string{
		"email": "limite@mednexo.local",
	})
	if blocked.Code != http.StatusTooManyRequests {
		t.Fatalf("4.ª solicitud: esperado 429, got %d (%s)", blocked.Code, blocked.Body.String())
	}
	if blocked.Header().Get("Retry-After") == "" {
		t.Fatal("429 debía incluir Retry-After")
	}
}

func TestPasswordResetConfirmPerAccountLimit(t *testing.T) {
	srv, _, _ := newPasswordResetTestServer(&fakeMailer{provider: "resend"})
	srv.resetConfirmAttempts = ratelimit.NewLimiter(
		ratelimit.NewMemoryCounter(srv.cfg.JWTSecret), "test-reset-confirm", 2, 15*time.Minute,
	)
	router := srv.Router()

	for i := 0; i < 2; i++ {
		rec := doJSON(router, http.MethodPost, "/v1/auth/password-reset/confirm", "", map[string]string{
			"email":        "confirm@mednexo.local",
			"token":        strings.Repeat("A", 43),
			"new_password": "clave-nueva-segura-99",
		})
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("intento %d: esperado 400, got %d (%s)", i+1, rec.Code, rec.Body.String())
		}
	}

	blocked := doJSON(router, http.MethodPost, "/v1/auth/password-reset/confirm", "", map[string]string{
		"email":        "confirm@mednexo.local",
		"token":        strings.Repeat("A", 43),
		"new_password": "clave-nueva-segura-99",
	})
	if blocked.Code != http.StatusTooManyRequests {
		t.Fatalf("3.er intento: esperado 429, got %d (%s)", blocked.Code, blocked.Body.String())
	}
	if blocked.Header().Get("Retry-After") == "" {
		t.Fatal("429 debía incluir Retry-After")
	}
}

func TestPasswordResetDisabledReturns503AndDeliveryFailureIsClean(t *testing.T) {
	srvDisabled, _, _ := newPasswordResetTestServer(nil)
	rDisabled := srvDisabled.Router()

	provRec := httptest.NewRecorder()
	rDisabled.ServeHTTP(provRec, httptest.NewRequest(http.MethodGet, "/v1/auth/providers", nil))
	var prov map[string]bool
	_ = json.Unmarshal(provRec.Body.Bytes(), &prov)
	if prov["password_reset"] {
		t.Fatalf("sin mailer password_reset debe ser false")
	}

	reqRec := doJSON(rDisabled, http.MethodPost, "/v1/auth/password-reset/request", "", map[string]string{
		"email": "doc@mednexo.local",
	})
	if reqRec.Code != http.StatusServiceUnavailable {
		t.Fatalf("esperaba 503 cuando está deshabilitado, obtuvo %d", reqRec.Code)
	}

	// Fallo del proveedor de correo responde 503 sin filtrar correo.
	fm := &fakeMailer{provider: "smtp", failErr: errors.New("smtp down")}
	srvFail, _, logBuf := newPasswordResetTestServer(fm)
	rFail := srvFail.Router()
	_ = doJSON(rFail, http.MethodPost, "/v1/auth/register", "", map[string]string{
		"email":    "fallo@mednexo.local",
		"password": "clave-segura-123",
	})
	failRec := doJSON(rFail, http.MethodPost, "/v1/auth/password-reset/request", "", map[string]string{
		"email": "fallo@mednexo.local",
	})
	if failRec.Code != http.StatusServiceUnavailable {
		t.Fatalf("esperaba 503 ante fallo de envío, obtuvo %d", failRec.Code)
	}
	if strings.Contains(logBuf.String(), "fallo@mednexo.local") {
		t.Fatalf("fuga de email en log ante fallo de envío")
	}
}
