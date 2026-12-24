package httpapi

import (
	"bytes"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
)

func newTestPWAServer(t *testing.T) (*Server, *fakeAuthStore, http.Handler) {
	t.Helper()
	cfg := config.Config{
		Environment:          config.EnvProduction,
		JWTSecret:            []byte("test-pwa-secret-at-least-32-bytes-long!"),
		AccessTTL:            15 * time.Minute,
		RefreshTTL:           7 * 24 * time.Hour,
		WebInactivityTimeout: 20 * time.Minute,
		WebCookieSameSite:    "strict",
		CORSAllowedOrigins:   []string{"https://app.mednexo.local"},
	}
	logger := slog.New(slog.NewJSONHandler(io.Discard, nil))
	fake := newFakeAuthStore()
	srv := New(cfg, logger, nil, nil, nil, nil)
	srv.authStore = fake
	srv.authRateLimit = nil
	srv.oauthRateLimit = nil
	return srv, fake, srv.Router()
}

func findCookie(cookies []*http.Cookie, name string) *http.Cookie {
	for _, c := range cookies {
		if c.Name == name {
			return c
		}
	}
	return nil
}

func TestPWAWebSessionCookiesCSRFRotationReuseAndLogoutAll(t *testing.T) {
	_, _, h := newTestPWAServer(t)

	// 1. Preflight CORS con credenciales desde origen PWA permitido -> 204 + Allow-Credentials: true.
	preReq := httptest.NewRequest(http.MethodOptions, "/v1/auth/login", nil)
	preReq.Header.Set("Origin", "https://app.mednexo.local")
	preRec := httptest.NewRecorder()
	h.ServeHTTP(preRec, preReq)
	if preRec.Code != http.StatusNoContent {
		t.Fatalf("preflight PWA esperado 204, got %d", preRec.Code)
	}
	if preRec.Header().Get("Access-Control-Allow-Credentials") != "true" {
		t.Fatalf("faltó Access-Control-Allow-Credentials: true")
	}
	if preRec.Header().Get("Access-Control-Allow-Origin") != "https://app.mednexo.local" {
		t.Fatalf("Allow-Origin inesperado: %q", preRec.Header().Get("Access-Control-Allow-Origin"))
	}
	if !strings.Contains(preRec.Header().Get("Access-Control-Allow-Headers"), "X-CSRF-Token") {
		t.Fatalf("Allow-Headers debe permitir X-CSRF-Token")
	}

	// Preflight desde origen malicioso -> 403.
	badPre := httptest.NewRequest(http.MethodOptions, "/v1/auth/login", nil)
	badPre.Header.Set("Origin", "https://evil.example.com")
	badPreRec := httptest.NewRecorder()
	h.ServeHTTP(badPreRec, badPre)
	if badPreRec.Code != http.StatusForbidden {
		t.Fatalf("origen no autorizado debía responder 403, got %d", badPreRec.Code)
	}

	// 2. Registro en modo PWA: refresh token va SOLO en cookie HttpOnly; Secure; SameSite=Strict, NO en JSON.
	regBody, _ := json.Marshal(map[string]string{
		"email":    "pwa-medico@mednexo.local",
		"password": "clave-segura-pwa-2026",
	})
	regReq := httptest.NewRequest(http.MethodPost, "/v1/auth/register", bytes.NewReader(regBody))
	regReq.Header.Set("Content-Type", "application/json")
	regReq.Header.Set("X-Client-Platform", "pwa")
	regReq.Header.Set("Origin", "https://app.mednexo.local")
	regRec := httptest.NewRecorder()
	h.ServeHTTP(regRec, regReq)
	if regRec.Code != http.StatusCreated {
		t.Fatalf("registro PWA esperado 201, got %d (%s)", regRec.Code, regRec.Body.String())
	}
	if strings.Contains(regRec.Body.String(), "refresh_token") {
		t.Fatalf("refresh_token NO debe exponerse en el cuerpo JSON de PWA: %s", regRec.Body.String())
	}
	var regResp struct {
		Tokens webTokenResponse `json:"tokens"`
	}
	_ = json.Unmarshal(regRec.Body.Bytes(), &regResp)
	if regResp.Tokens.AccessToken == "" || regResp.Tokens.SessionMode != "pwa_cookie" || regResp.Tokens.InactivityTimeoutSeconds != 1200 {
		t.Fatalf("respuesta PWA inesperada: %+v", regResp.Tokens)
	}

	cookies := regRec.Result().Cookies()
	refreshCookie := findCookie(cookies, webRefreshCookieName)
	csrfCookie := findCookie(cookies, webCSRFCookieName)
	if refreshCookie == nil || !refreshCookie.HttpOnly || !refreshCookie.Secure || refreshCookie.SameSite != http.SameSiteStrictMode {
		t.Fatalf("cookie refresh sin banderas HttpOnly/Secure/SameSite=Strict: %+v", refreshCookie)
	}
	if csrfCookie == nil || csrfCookie.HttpOnly || !csrfCookie.Secure || csrfCookie.Value == "" {
		t.Fatalf("cookie CSRF inválida: %+v", csrfCookie)
	}

	// 3. Intento CSRF en /v1/auth/refresh sin cabecera X-CSRF-Token -> 403 csrf_invalid.
	csrfFailReq := httptest.NewRequest(http.MethodPost, "/v1/auth/refresh", nil)
	csrfFailReq.Header.Set("X-Client-Platform", "pwa")
	csrfFailReq.AddCookie(refreshCookie)
	csrfFailReq.AddCookie(csrfCookie)
	csrfFailRec := httptest.NewRecorder()
	h.ServeHTTP(csrfFailRec, csrfFailReq)
	if csrfFailRec.Code != http.StatusForbidden || !strings.Contains(csrfFailRec.Body.String(), "csrf_invalid") {
		t.Fatalf("refresh sin X-CSRF-Token debía fallar 403 csrf_invalid, got %d (%s)", csrfFailRec.Code, csrfFailRec.Body.String())
	}

	// 4. Refresh válido con cookie + X-CSRF-Token rota el refresh token y devuelve solo access_token.
	refReq := httptest.NewRequest(http.MethodPost, "/v1/auth/refresh", nil)
	refReq.Header.Set("X-Client-Platform", "pwa")
	refReq.Header.Set("X-CSRF-Token", csrfCookie.Value)
	refReq.AddCookie(refreshCookie)
	refReq.AddCookie(csrfCookie)
	refRec := httptest.NewRecorder()
	h.ServeHTTP(refRec, refReq)
	if refRec.Code != http.StatusOK {
		t.Fatalf("refresh PWA válido esperado 200, got %d (%s)", refRec.Code, refRec.Body.String())
	}
	if strings.Contains(refRec.Body.String(), "refresh_token") {
		t.Fatalf("refresh PWA no debe devolver refresh_token en JSON")
	}
	newCookies := refRec.Result().Cookies()
	newRefreshCookie := findCookie(newCookies, webRefreshCookieName)
	newCSRFCookie := findCookie(newCookies, webCSRFCookieName)
	if newRefreshCookie == nil || newRefreshCookie.Value == refreshCookie.Value {
		t.Fatalf("refresh PWA debía rotar la cookie de refresh")
	}
	var refResp webTokenResponse
	_ = json.Unmarshal(refRec.Body.Bytes(), &refResp)

	// 5. GET /v1/auth/sessions lista la sesión activa sin filtrar el token.
	sessReq := httptest.NewRequest(http.MethodGet, "/v1/auth/sessions", nil)
	sessReq.Header.Set("Authorization", "Bearer "+refResp.AccessToken)
	sessRec := httptest.NewRecorder()
	h.ServeHTTP(sessRec, sessReq)
	if sessRec.Code != http.StatusOK {
		t.Fatalf("GET /v1/auth/sessions esperado 200, got %d (%s)", sessRec.Code, sessRec.Body.String())
	}
	if strings.Contains(sessRec.Body.String(), newRefreshCookie.Value) {
		t.Fatal("el listado de sesiones no debe filtrar valores de tokens")
	}
	var sessResp struct {
		Sessions []SessionInfo `json:"sessions"`
	}
	_ = json.Unmarshal(sessRec.Body.Bytes(), &sessResp)
	if len(sessResp.Sessions) != 1 || sessResp.Sessions[0].Platform != "pwa" {
		t.Fatalf("sesiones esperadas [pwa], got %+v", sessResp.Sessions)
	}

	// 6. Detección de reuso: presentar la cookie de refresh antigua revoca TODAS las sesiones del usuario.
	reuseReq := httptest.NewRequest(http.MethodPost, "/v1/auth/refresh", nil)
	reuseReq.Header.Set("X-Client-Platform", "pwa")
	reuseReq.Header.Set("X-CSRF-Token", newCSRFCookie.Value)
	reuseReq.AddCookie(refreshCookie) // token antiguo ya rotado
	reuseReq.AddCookie(newCSRFCookie)
	reuseRec := httptest.NewRecorder()
	h.ServeHTTP(reuseRec, reuseReq)
	if reuseRec.Code != http.StatusUnauthorized {
		t.Fatalf("reuso de refresh debía responder 401, got %d (%s)", reuseRec.Code, reuseRec.Body.String())
	}
	// La cookie nueva también debe quedar revocada tras detección de reuso.
	afterReuseReq := httptest.NewRequest(http.MethodPost, "/v1/auth/refresh", nil)
	afterReuseReq.Header.Set("X-Client-Platform", "pwa")
	afterReuseReq.Header.Set("X-CSRF-Token", newCSRFCookie.Value)
	afterReuseReq.AddCookie(newRefreshCookie)
	afterReuseReq.AddCookie(newCSRFCookie)
	afterReuseRec := httptest.NewRecorder()
	h.ServeHTTP(afterReuseRec, afterReuseReq)
	if afterReuseRec.Code != http.StatusUnauthorized {
		t.Fatalf("sesión nueva debía quedar revocada tras detección de reuso, got %d", afterReuseRec.Code)
	}

	// 7. Nuevo login + POST /v1/auth/logout-all (requiere CSRF en modo PWA) revoca todo y limpia cookies.
	loginReq := httptest.NewRequest(http.MethodPost, "/v1/auth/login", bytes.NewReader(regBody))
	loginReq.Header.Set("Content-Type", "application/json")
	loginReq.Header.Set("X-Client-Platform", "pwa")
	loginRec := httptest.NewRecorder()
	h.ServeHTTP(loginRec, loginReq)
	if loginRec.Code != http.StatusOK {
		t.Fatalf("login PWA esperado 200, got %d", loginRec.Code)
	}
	var loginResp struct {
		Tokens webTokenResponse `json:"tokens"`
	}
	_ = json.Unmarshal(loginRec.Body.Bytes(), &loginResp)
	loginCookies := loginRec.Result().Cookies()
	lRefresh := findCookie(loginCookies, webRefreshCookieName)
	lCSRF := findCookie(loginCookies, webCSRFCookieName)

	// Sin CSRF header -> 403.
	logoutAllNoCSRF := httptest.NewRequest(http.MethodPost, "/v1/auth/logout-all", nil)
	logoutAllNoCSRF.Header.Set("Authorization", "Bearer "+loginResp.Tokens.AccessToken)
	logoutAllNoCSRF.Header.Set("X-Client-Platform", "pwa")
	logoutAllNoCSRF.AddCookie(lRefresh)
	logoutAllNoCSRF.AddCookie(lCSRF)
	recNoCSRF := httptest.NewRecorder()
	h.ServeHTTP(recNoCSRF, logoutAllNoCSRF)
	if recNoCSRF.Code != http.StatusForbidden {
		t.Fatalf("logout-all PWA sin CSRF debía responder 403, got %d", recNoCSRF.Code)
	}

	// Con CSRF header -> 204 y borra cookies.
	logoutAllReq := httptest.NewRequest(http.MethodPost, "/v1/auth/logout-all", nil)
	logoutAllReq.Header.Set("Authorization", "Bearer "+loginResp.Tokens.AccessToken)
	logoutAllReq.Header.Set("X-Client-Platform", "pwa")
	logoutAllReq.Header.Set("X-CSRF-Token", lCSRF.Value)
	logoutAllReq.AddCookie(lRefresh)
	logoutAllReq.AddCookie(lCSRF)
	recLogoutAll := httptest.NewRecorder()
	h.ServeHTTP(recLogoutAll, logoutAllReq)
	if recLogoutAll.Code != http.StatusNoContent {
		t.Fatalf("logout-all PWA con CSRF esperado 204, got %d (%s)", recLogoutAll.Code, recLogoutAll.Body.String())
	}
	cleared := findCookie(recLogoutAll.Result().Cookies(), webRefreshCookieName)
	if cleared == nil || cleared.MaxAge >= 0 {
		t.Fatalf("logout-all debía expirar cookie refresh (MaxAge < 0), got %+v", cleared)
	}
}
