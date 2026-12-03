package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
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

type fakeGoogleVerifier struct {
	tokens map[string]authn.OAuthIdentity
	errs   map[string]error
}

func (f *fakeGoogleVerifier) Verify(_ context.Context, rawIDToken string) (authn.OAuthIdentity, error) {
	if err, ok := f.errs[rawIDToken]; ok {
		return authn.OAuthIdentity{}, err
	}
	if id, ok := f.tokens[rawIDToken]; ok {
		return id, nil
	}
	return authn.OAuthIdentity{}, authn.ErrInvalidOAuthToken
}

func newTestOAuthServer(t *testing.T, cfg config.Config, verifier authn.OAuthVerifier) (*Server, *fakeAuthStore, *bytes.Buffer, http.Handler) {
	t.Helper()
	if len(cfg.JWTSecret) == 0 {
		cfg.JWTSecret = []byte("test-oauth-secret-at-least-32-bytes")
	}
	if cfg.AccessTTL == 0 {
		cfg.AccessTTL = 15 * time.Minute
	}
	if cfg.RefreshTTL == 0 {
		cfg.RefreshTTL = 30 * 24 * time.Hour
	}

	var logBuf bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&logBuf, nil))
	fake := newFakeAuthStore()

	srv := New(cfg, logger, nil, nil, nil, nil)
	srv.authStore = fake
	srv.googleVerifier = verifier
	srv.authRateLimit = nil
	srv.oauthRateLimit = nil
	return srv, fake, &logBuf, srv.Router()
}

func TestAuthProvidersReflectsConfiguration(t *testing.T) {
	// Sin Google OAuth ni DemoMode.
	_, _, _, h1 := newTestOAuthServer(t, config.Config{}, nil)
	rec1 := httptest.NewRecorder()
	h1.ServeHTTP(rec1, httptest.NewRequest(http.MethodGet, "/v1/auth/providers", nil))
	if rec1.Code != http.StatusOK {
		t.Fatalf("esperado 200, got %d", rec1.Code)
	}
	var p1 map[string]bool
	_ = json.Unmarshal(rec1.Body.Bytes(), &p1)
	if !p1["password"] || p1["google"] || p1["demo_mode"] {
		t.Fatalf("providers inesperados sin OAuth: %+v", p1)
	}

	// Con Google OAuth + DemoMode activos.
	cfg2 := config.Config{
		GoogleOAuthClientIDs: []string{"web-id.apps.googleusercontent.com"},
		DemoMode:             true,
		DemoAllowedEmails:    map[string]struct{}{"invitado@mednexo.local": {}},
	}
	_, _, _, h2 := newTestOAuthServer(t, cfg2, &fakeGoogleVerifier{})
	rec2 := httptest.NewRecorder()
	h2.ServeHTTP(rec2, httptest.NewRequest(http.MethodGet, "/v1/auth/providers", nil))
	var p2 map[string]bool
	_ = json.Unmarshal(rec2.Body.Bytes(), &p2)
	if !p2["password"] || !p2["google"] || !p2["demo_mode"] {
		t.Fatalf("providers inesperados con OAuth+Demo: %+v", p2)
	}
}

func TestOAuthGoogleLoginCreateReuseAndDelete(t *testing.T) {
	secretToken := "fake-google-id-token-super-secret-xyz"
	email := "invitado@hospital.edu.ve"
	verifier := &fakeGoogleVerifier{
		tokens: map[string]authn.OAuthIdentity{
			secretToken: {
				Provider:      "google",
				Subject:       "google-sub-777",
				Email:         email,
				EmailVerified: true,
			},
		},
	}
	cfg := config.Config{
		GoogleOAuthClientIDs: []string{"web-id.apps.googleusercontent.com"},
		DemoMode:             true,
		DemoAllowedDomains:   map[string]struct{}{"hospital.edu.ve": {}},
	}
	_, fake, logBuf, h := newTestOAuthServer(t, cfg, verifier)

	// 1. Primer login crea usuario OAuth-only (has_password=false) y devuelve JWT + refresh.
	rec1 := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
		"id_token": secretToken,
	})
	if rec1.Code != http.StatusOK {
		t.Fatalf("primer login Google esperado 200, got %d (%s)", rec1.Code, rec1.Body.String())
	}
	var resp1 struct {
		User   domain.User `json:"user"`
		Tokens tokenPair   `json:"tokens"`
	}
	_ = json.Unmarshal(rec1.Body.Bytes(), &resp1)
	if resp1.User.ID == "" || resp1.User.Email != email || resp1.User.HasPassword {
		t.Fatalf("usuario OAuth inesperado: %+v", resp1.User)
	}
	if resp1.Tokens.AccessToken == "" || resp1.Tokens.RefreshToken == "" {
		t.Fatalf("tokens vacíos: %+v", resp1.Tokens)
	}

	// 2. Segundo login reutiliza exactamente el mismo usuario.
	rec2 := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
		"id_token": secretToken,
	})
	if rec2.Code != http.StatusOK {
		t.Fatalf("segundo login Google esperado 200, got %d", rec2.Code)
	}
	var resp2 struct {
		User domain.User `json:"user"`
	}
	_ = json.Unmarshal(rec2.Body.Bytes(), &resp2)
	if resp2.User.ID != resp1.User.ID {
		t.Fatalf("debía reutilizar usuario %s, creó %s", resp1.User.ID, resp2.User.ID)
	}

	// 3. Cuenta OAuth puede llamar a /v1/me y eliminarse con confirm="DELETE".
	meRec := doJSON(h, http.MethodGet, "/v1/me", resp1.Tokens.AccessToken, nil)
	if meRec.Code != http.StatusOK {
		t.Fatalf("/v1/me esperado 200, got %d", meRec.Code)
	}
	delRec := doJSON(h, http.MethodDelete, "/v1/me", resp1.Tokens.AccessToken, map[string]string{
		"confirm": "DELETE",
	})
	if delRec.Code != http.StatusNoContent {
		t.Fatalf("DELETE /v1/me esperado 204, got %d (%s)", delRec.Code, delRec.Body.String())
	}

	// 4. Auditoría y logs sin token ni email.
	if strings.Contains(logBuf.String(), secretToken) || strings.Contains(logBuf.String(), email) {
		t.Fatalf("slog filtró id_token o email: %s", logBuf.String())
	}
	for _, ev := range fake.audits {
		raw, _ := json.Marshal(ev.detail)
		if strings.Contains(string(raw), secretToken) || strings.Contains(string(raw), email) {
			t.Fatalf("audit_log filtró id_token o email: %s", string(raw))
		}
	}
}

func TestOAuthGoogleRejectionsAndNoAutoLink(t *testing.T) {
	verifier := &fakeGoogleVerifier{
		tokens: map[string]authn.OAuthIdentity{
			"tok-not-invited": {
				Provider: "google", Subject: "sub-out", Email: "ajeno@gmail.com", EmailVerified: true,
			},
			"tok-existing-pw": {
				Provider: "google", Subject: "sub-pw", Email: "pwuser@hospital.edu.ve", EmailVerified: true,
			},
			"tok-disabled": {
				Provider: "google", Subject: "sub-dis", Email: "bloqueado@hospital.edu.ve", EmailVerified: true,
			},
		},
		errs: map[string]error{
			"tok-invalid":    authn.ErrInvalidOAuthToken,
			"tok-unverified": authn.ErrEmailNotVerified,
		},
	}
	cfg := config.Config{
		GoogleOAuthClientIDs: []string{"web-id.apps.googleusercontent.com"},
		DemoMode:             true,
		DemoAllowedDomains:   map[string]struct{}{"hospital.edu.ve": {}},
	}
	_, fake, logBuf, h := newTestOAuthServer(t, cfg, verifier)

	// Sembrar cuenta previa con contraseña (NO debe hacerse auto-link).
	pwHash, _ := authn.Hash("clave-segura-1234")
	_, _ = fake.CreateUser(context.Background(), "pwuser@hospital.edu.ve", pwHash)

	// Sembrar cuenta OAuth deshabilitada.
	disUser, _, _ := fake.FindOrCreateOAuthUser(context.Background(), "google", "sub-dis", "bloqueado@hospital.edu.ve")
	fake.disableUser(disUser.ID)

	cases := []struct {
		name   string
		token  string
		status int
		code   string
	}{
		{"token inválido", "tok-invalid", http.StatusUnauthorized, "invalid_token"},
		{"email no verificado", "tok-unverified", http.StatusUnauthorized, "email_not_verified"},
		{"fuera de allowlist", "tok-not-invited", http.StatusForbidden, "not_invited"},
		{"email existente con contraseña", "tok-existing-pw", http.StatusConflict, "account_exists"},
		{"usuario deshabilitado", "tok-disabled", http.StatusForbidden, "account_disabled"},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			rec := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
				"id_token": tc.token,
			})
			if rec.Code != tc.status || !strings.Contains(rec.Body.String(), tc.code) {
				t.Fatalf("esperado %d (%s), got %d (%s)", tc.status, tc.code, rec.Code, rec.Body.String())
			}
		})
	}

	// Confirmar que NO se creó identidad para pwuser@hospital.edu.ve.
	if _, linked := fake.identities["google|sub-pw"]; linked {
		t.Fatal("no debía crearse auth_identity sobre cuenta existente con contraseña")
	}

	// Confirmar que POST /v1/auth/register también aplica DEMO_MODE allowlist.
	regOut := doJSON(h, http.MethodPost, "/v1/auth/register", "", map[string]string{
		"email":    "ajeno@gmail.com",
		"password": "clave-segura-1234",
	})
	if regOut.Code != http.StatusForbidden || !strings.Contains(regOut.Body.String(), "not_invited") {
		t.Fatalf("register fuera de allowlist debía devolver 403 not_invited, got %d (%s)", regOut.Code, regOut.Body.String())
	}

	// Ningún token ni email filtrado en logs ni auditoría.
	for _, sensitive := range []string{"tok-invalid", "tok-not-invited", "ajeno@gmail.com", "pwuser@hospital.edu.ve"} {
		if strings.Contains(logBuf.String(), sensitive) {
			t.Errorf("slog filtró %q: %s", sensitive, logBuf.String())
		}
		for _, ev := range fake.audits {
			raw, _ := json.Marshal(ev.detail)
			if strings.Contains(string(raw), sensitive) {
				t.Errorf("audit_log filtró %q: %s", sensitive, string(raw))
			}
		}
	}
}

func TestOAuthGoogleWhenDisabledReturns503(t *testing.T) {
	_, _, _, h := newTestOAuthServer(t, config.Config{}, nil)
	rec := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
		"id_token": "anything",
	})
	if rec.Code != http.StatusServiceUnavailable || !strings.Contains(rec.Body.String(), "oauth_disabled") {
		t.Fatalf("esperado 503 oauth_disabled, got %d (%s)", rec.Code, rec.Body.String())
	}
}
