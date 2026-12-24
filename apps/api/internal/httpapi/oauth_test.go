package httpapi

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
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

func requestChallenge(t *testing.T, h http.Handler, body map[string]string) (oauthChallengeResponse, []*http.Cookie) {
	t.Helper()
	rec := doJSON(h, http.MethodPost, "/v1/auth/oauth/google/challenge", "", body)
	if rec.Code != http.StatusOK {
		t.Fatalf("challenge esperado 200, got %d (%s)", rec.Code, rec.Body.String())
	}
	var ch oauthChallengeResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &ch); err != nil {
		t.Fatalf("decode challenge: %v", err)
	}
	if ch.State == "" || ch.Nonce == "" || ch.ExpiresIn <= 0 {
		t.Fatalf("challenge incompleto: %+v", ch)
	}
	return ch, rec.Result().Cookies()
}

func TestAuthProvidersReflectsConfiguration(t *testing.T) {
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
	secretToken1 := "fake-google-id-token-super-secret-xyz-1"
	secretToken2 := "fake-google-id-token-super-secret-xyz-2"
	email := "invitado@hospital.edu.ve"
	verifier := &fakeGoogleVerifier{tokens: map[string]authn.OAuthIdentity{}}
	cfg := config.Config{
		GoogleOAuthClientIDs: []string{"web-id.apps.googleusercontent.com"},
		DemoMode:             true,
		DemoAllowedDomains:   map[string]struct{}{"hospital.edu.ve": {}},
	}
	_, fake, logBuf, h := newTestOAuthServer(t, cfg, verifier)

	// 1. Primer login obtiene reto state/nonce y crea usuario OAuth-only.
	ch1, _ := requestChallenge(t, h, map[string]string{"device_id": "dev-android-1"})
	verifier.tokens[secretToken1] = authn.OAuthIdentity{
		Provider: "google", Subject: "google-sub-777", Email: email, EmailVerified: true, Nonce: ch1.Nonce,
	}
	rec1 := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
		"id_token":  secretToken1,
		"nonce":     ch1.Nonce,
		"state":     ch1.State,
		"device_id": "dev-android-1",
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

	// 2. Segundo login con reto nuevo reutiliza exactamente el mismo usuario.
	ch2, _ := requestChallenge(t, h, map[string]string{"device_id": "dev-android-1"})
	verifier.tokens[secretToken2] = authn.OAuthIdentity{
		Provider: "google", Subject: "google-sub-777", Email: email, EmailVerified: true, Nonce: ch2.Nonce,
	}
	rec2 := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
		"id_token":  secretToken2,
		"nonce":     ch2.Nonce,
		"state":     ch2.State,
		"device_id": "dev-android-1",
	})
	if rec2.Code != http.StatusOK {
		t.Fatalf("segundo login Google esperado 200, got %d (%s)", rec2.Code, rec2.Body.String())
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
	for _, sensitive := range []string{secretToken1, secretToken2, email} {
		if strings.Contains(logBuf.String(), sensitive) {
			t.Fatalf("slog filtró secreto o email: %s", logBuf.String())
		}
		for _, ev := range fake.audits {
			raw, _ := json.Marshal(ev.detail)
			if strings.Contains(string(raw), sensitive) {
				t.Fatalf("audit_log filtró secreto o email: %s", string(raw))
			}
		}
	}
}

func TestOAuthGoogleAntiReplayLoginCSRFAndPKCE(t *testing.T) {
	verifier := &fakeGoogleVerifier{tokens: map[string]authn.OAuthIdentity{}}
	cfg := config.Config{
		GoogleOAuthClientIDs: []string{"web-id.apps.googleusercontent.com"},
		DemoMode:             false,
	}
	srv, _, _, h := newTestOAuthServer(t, cfg, verifier)

	// 1. Token sin nonce en el claim -> 401 invalid_nonce.
	chNoNonce, _ := requestChallenge(t, h, nil)
	verifier.tokens["tok-no-nonce"] = authn.OAuthIdentity{
		Provider: "google", Subject: "sub-1", Email: "dr@hospital.org", EmailVerified: true, Nonce: "",
	}
	recNoNonce := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
		"id_token": "tok-no-nonce", "nonce": chNoNonce.Nonce, "state": chNoNonce.State,
	})
	if recNoNonce.Code != http.StatusUnauthorized || !strings.Contains(recNoNonce.Body.String(), "invalid_nonce") {
		t.Fatalf("token sin nonce debía rechazarse con 401 invalid_nonce, got %d (%s)", recNoNonce.Code, recNoNonce.Body.String())
	}

	// 2. Token con nonce distinto al del challenge -> 401 invalid_nonce.
	chForeign, _ := requestChallenge(t, h, nil)
	verifier.tokens["tok-foreign-nonce"] = authn.OAuthIdentity{
		Provider: "google", Subject: "sub-1", Email: "dr@hospital.org", EmailVerified: true, Nonce: "nonce-ajeno-999",
	}
	recForeign := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
		"id_token": "tok-foreign-nonce", "nonce": chForeign.Nonce, "state": chForeign.State,
	})
	if recForeign.Code != http.StatusUnauthorized || !strings.Contains(recForeign.Body.String(), "invalid_nonce") {
		t.Fatalf("token con nonce ajeno debía rechazarse, got %d (%s)", recForeign.Code, recForeign.Body.String())
	}

	// 3. Replay del mismo (state, nonce) tras un uso exitoso -> 401 invalid_nonce.
	chReplay, _ := requestChallenge(t, h, map[string]string{"device_id": "dev-1"})
	verifier.tokens["tok-replay"] = authn.OAuthIdentity{
		Provider: "google", Subject: "sub-replay", Email: "replay@hospital.org", EmailVerified: true, Nonce: chReplay.Nonce,
	}
	first := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
		"id_token": "tok-replay", "nonce": chReplay.Nonce, "state": chReplay.State, "device_id": "dev-1",
	})
	if first.Code != http.StatusOK {
		t.Fatalf("primer uso debía responder 200, got %d (%s)", first.Code, first.Body.String())
	}
	second := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
		"id_token": "tok-replay", "nonce": chReplay.Nonce, "state": chReplay.State, "device_id": "dev-1",
	})
	if second.Code != http.StatusUnauthorized || !strings.Contains(second.Body.String(), "invalid_nonce") {
		t.Fatalf("replay debía rechazarse con 401 invalid_nonce, got %d (%s)", second.Code, second.Body.String())
	}

	// 4. Login CSRF: device_id diferente o cookie mednexo_oauth_state distinta -> 401 invalid_nonce.
	chCSRF, cookies := requestChallenge(t, h, map[string]string{"device_id": "dev-victima"})
	verifier.tokens["tok-csrf"] = authn.OAuthIdentity{
		Provider: "google", Subject: "sub-csrf", Email: "csrf@hospital.org", EmailVerified: true, Nonce: chCSRF.Nonce,
	}
	bodyBytes, _ := json.Marshal(map[string]string{
		"id_token": "tok-csrf", "nonce": chCSRF.Nonce, "state": chCSRF.State, "device_id": "dev-atacante",
	})
	reqCSRF := httptest.NewRequest(http.MethodPost, "/v1/auth/oauth/google", bytes.NewReader(bodyBytes))
	reqCSRF.Header.Set("Content-Type", "application/json")
	for _, c := range cookies {
		reqCSRF.AddCookie(c)
	}
	recCSRF := httptest.NewRecorder()
	h.ServeHTTP(recCSRF, reqCSRF)
	if recCSRF.Code != http.StatusUnauthorized || !strings.Contains(recCSRF.Body.String(), "invalid_nonce") {
		t.Fatalf("login CSRF con device_id ajeno debía rechazarse, got %d (%s)", recCSRF.Code, recCSRF.Body.String())
	}

	// 5. Challenge expirado -> 401 invalid_nonce.
	now := time.Now()
	srv.oauthChallenges.now = func() time.Time { return now }
	chExp, _ := requestChallenge(t, h, nil)
	srv.oauthChallenges.now = func() time.Time { return now.Add(oauthChallengeTTL + time.Minute) }
	verifier.tokens["tok-exp"] = authn.OAuthIdentity{
		Provider: "google", Subject: "sub-exp", Email: "exp@hospital.org", EmailVerified: true, Nonce: chExp.Nonce,
	}
	recExp := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
		"id_token": "tok-exp", "nonce": chExp.Nonce, "state": chExp.State,
	})
	if recExp.Code != http.StatusUnauthorized || !strings.Contains(recExp.Body.String(), "invalid_nonce") {
		t.Fatalf("nonce expirado debía rechazarse, got %d (%s)", recExp.Code, recExp.Body.String())
	}
	srv.oauthChallenges.now = time.Now

	// 6. Flujo Web con PKCE S256: verifier incorrecto falla, verifier correcto pasa.
	verifierStr := strings.Repeat("k9M_", 12) // 48 chars
	pkceHash := sha256.Sum256([]byte(verifierStr))
	pkceChallenge := base64.RawURLEncoding.EncodeToString(pkceHash[:])

	chPKCEBad, _ := requestChallenge(t, h, map[string]string{
		"code_challenge":        pkceChallenge,
		"code_challenge_method": "S256",
	})
	verifier.tokens["tok-pkce-bad"] = authn.OAuthIdentity{
		Provider: "google", Subject: "sub-pkce", Email: "pkce@hospital.org", EmailVerified: true, Nonce: chPKCEBad.Nonce,
	}
	recPKCEBad := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
		"id_token":      "tok-pkce-bad",
		"nonce":         chPKCEBad.Nonce,
		"state":         chPKCEBad.State,
		"code_verifier": strings.Repeat("Z", 48),
	})
	if recPKCEBad.Code != http.StatusUnauthorized || !strings.Contains(recPKCEBad.Body.String(), "invalid_pkce") {
		t.Fatalf("PKCE verifier incorrecto debía responder 401 invalid_pkce, got %d (%s)", recPKCEBad.Code, recPKCEBad.Body.String())
	}

	chPKCEGood, pkceCookies := requestChallenge(t, h, map[string]string{
		"code_challenge":        pkceChallenge,
		"code_challenge_method": "S256",
	})
	verifier.tokens["tok-pkce-good"] = authn.OAuthIdentity{
		Provider: "google", Subject: "sub-pkce", Email: "pkce@hospital.org", EmailVerified: true, Nonce: chPKCEGood.Nonce,
	}
	goodBody, _ := json.Marshal(map[string]string{
		"id_token":      "tok-pkce-good",
		"nonce":         chPKCEGood.Nonce,
		"state":         chPKCEGood.State,
		"code_verifier": verifierStr,
	})
	reqGood := httptest.NewRequest(http.MethodPost, "/v1/auth/oauth/google", bytes.NewReader(goodBody))
	reqGood.Header.Set("Content-Type", "application/json")
	for _, c := range pkceCookies {
		reqGood.AddCookie(c)
	}
	recGood := httptest.NewRecorder()
	h.ServeHTTP(recGood, reqGood)
	if recGood.Code != http.StatusOK {
		t.Fatalf("PKCE + state cookie válido debía responder 200, got %d (%s)", recGood.Code, recGood.Body.String())
	}
}

func TestOAuthGoogleRejectionsAndNoAutoLink(t *testing.T) {
	verifier := &fakeGoogleVerifier{
		tokens: map[string]authn.OAuthIdentity{},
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

	pwHash, _ := authn.Hash("clave-segura-1234")
	_, _ = fake.CreateUser(context.Background(), "pwuser@hospital.edu.ve", pwHash)

	disUser, _, _ := fake.FindOrCreateOAuthUser(context.Background(), "google", "sub-dis", "bloqueado@hospital.edu.ve")
	fake.disableUser(disUser.ID)

	cases := []struct {
		name     string
		token    string
		identity *authn.OAuthIdentity
		status   int
		code     string
	}{
		{"token inválido", "tok-invalid", nil, http.StatusUnauthorized, "invalid_token"},
		{"email no verificado", "tok-unverified", nil, http.StatusUnauthorized, "email_not_verified"},
		{
			"fuera de allowlist", "tok-not-invited",
			&authn.OAuthIdentity{Provider: "google", Subject: "sub-out", Email: "ajeno@gmail.com", EmailVerified: true},
			http.StatusForbidden, "not_invited",
		},
		{
			"email existente con contraseña", "tok-existing-pw",
			&authn.OAuthIdentity{Provider: "google", Subject: "sub-pw", Email: "pwuser@hospital.edu.ve", EmailVerified: true},
			http.StatusConflict, "account_exists",
		},
		{
			"usuario deshabilitado", "tok-disabled",
			&authn.OAuthIdentity{Provider: "google", Subject: "sub-dis", Email: "bloqueado@hospital.edu.ve", EmailVerified: true},
			http.StatusForbidden, "account_disabled",
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			ch, _ := requestChallenge(t, h, nil)
			if tc.identity != nil {
				id := *tc.identity
				id.Nonce = ch.Nonce
				verifier.tokens[tc.token] = id
			}
			rec := doJSON(h, http.MethodPost, "/v1/auth/oauth/google", "", map[string]string{
				"id_token": tc.token,
				"nonce":    ch.Nonce,
				"state":    ch.State,
			})
			if rec.Code != tc.status || !strings.Contains(rec.Body.String(), tc.code) {
				t.Fatalf("esperado %d (%s), got %d (%s)", tc.status, tc.code, rec.Code, rec.Body.String())
			}
		})
	}

	if _, linked := fake.identities["google|sub-pw"]; linked {
		t.Fatal("no debía crearse auth_identity sobre cuenta existente con contraseña")
	}

	regOut := doJSON(h, http.MethodPost, "/v1/auth/register", "", map[string]string{
		"email":    "ajeno@gmail.com",
		"password": "clave-segura-1234",
	})
	if regOut.Code != http.StatusForbidden || !strings.Contains(regOut.Body.String(), "not_invited") {
		t.Fatalf("register fuera de allowlist debía devolver 403 not_invited, got %d (%s)", regOut.Code, regOut.Body.String())
	}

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
