package httpapi

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"errors"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

const (
	maxOAuthBodyBytes   = 16 << 10 // 16 KiB
	maxIDTokenBytes     = 8 << 10  // 8 KiB
	oauthVerifyTimeout  = 5 * time.Second
	oauthChallengeTTL   = 5 * time.Minute
	oauthStateCookieKey = "mednexo_oauth_state"
	maxOAuthChallenges  = 10000
)

type oauthChallengeRequest struct {
	DeviceID            string `json:"device_id,omitempty"`
	CodeChallenge       string `json:"code_challenge,omitempty"`
	CodeChallengeMethod string `json:"code_challenge_method,omitempty"`
}

type oauthChallengeResponse struct {
	State     string `json:"state"`
	Nonce     string `json:"nonce"`
	ExpiresIn int    `json:"expires_in"`
}

type googleOAuthRequest struct {
	IDToken      string `json:"id_token"`
	Nonce        string `json:"nonce"`
	State        string `json:"state"`
	DeviceID     string `json:"device_id,omitempty"`
	CodeVerifier string `json:"code_verifier,omitempty"`
}

type oauthChallengeEntry struct {
	nonce         string
	deviceID      string
	codeChallenge string
	expiresAt     time.Time
}

// OAuthChallengeStore almacena pares state/nonce de un solo uso ligados a
// dispositivo/sesión y reto PKCE S256 opcional para prevenir replay y login CSRF (#133).
type OAuthChallengeStore struct {
	mu      sync.Mutex
	entries map[string]oauthChallengeEntry
	now     func() time.Time
	ttl     time.Duration
}

func NewOAuthChallengeStore(ttl time.Duration) *OAuthChallengeStore {
	if ttl <= 0 {
		ttl = oauthChallengeTTL
	}
	return &OAuthChallengeStore{
		entries: make(map[string]oauthChallengeEntry),
		now:     time.Now,
		ttl:     ttl,
	}
}

func randomOAuthToken() (string, error) {
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(buf), nil
}

func (c *OAuthChallengeStore) Issue(deviceID, codeChallenge string) (state, nonce string, expiresIn int, err error) {
	state, err = randomOAuthToken()
	if err != nil {
		return "", "", 0, err
	}
	nonce, err = randomOAuthToken()
	if err != nil {
		return "", "", 0, err
	}
	now := c.now()
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(c.entries) >= maxOAuthChallenges {
		for k, v := range c.entries {
			if now.After(v.expiresAt) {
				delete(c.entries, k)
			}
		}
		if len(c.entries) >= maxOAuthChallenges {
			c.entries = make(map[string]oauthChallengeEntry)
		}
	}
	c.entries[state] = oauthChallengeEntry{
		nonce:         nonce,
		deviceID:      strings.TrimSpace(deviceID),
		codeChallenge: strings.TrimSpace(codeChallenge),
		expiresAt:     now.Add(c.ttl),
	}
	return state, nonce, int(c.ttl.Seconds()), nil
}

// Consume valida y elimina atómicamente un reto OAuth de un solo uso.
func (c *OAuthChallengeStore) Consume(state, nonce, deviceID, codeVerifier string) error {
	state = strings.TrimSpace(state)
	nonce = strings.TrimSpace(nonce)
	if state == "" || nonce == "" {
		return authn.ErrInvalidNonce
	}
	now := c.now()
	c.mu.Lock()
	entry, ok := c.entries[state]
	if ok {
		// Un solo uso estricto: se elimina inmediatamente aunque falle la validación
		// posterior para impedir ataques de fuerza bruta o replay.
		delete(c.entries, state)
	}
	c.mu.Unlock()

	if !ok || now.After(entry.expiresAt) {
		return authn.ErrInvalidNonce
	}
	if subtle.ConstantTimeCompare([]byte(entry.nonce), []byte(nonce)) != 1 {
		return authn.ErrInvalidNonce
	}
	if entry.deviceID != "" && subtle.ConstantTimeCompare([]byte(entry.deviceID), []byte(strings.TrimSpace(deviceID))) != 1 {
		return authn.ErrInvalidNonce
	}
	if entry.codeChallenge != "" {
		if err := authn.VerifyPKCE(codeVerifier, entry.codeChallenge); err != nil {
			return err
		}
	}
	return nil
}

func (s *Server) ensureOAuthChallenges() *OAuthChallengeStore {
	if s.oauthChallenges == nil {
		s.oauthChallenges = NewOAuthChallengeStore(oauthChallengeTTL)
	}
	return s.oauthChallenges
}

func (s *Server) googleOAuthReady() bool {
	return s.cfg.GoogleOAuthEnabled() && s.googleVerifier != nil
}

func (s *Server) authProviders(w http.ResponseWriter, r *http.Request) {
	httpx.JSON(w, http.StatusOK, map[string]bool{
		"password":       true,
		"google":         s.googleOAuthReady(),
		"demo_mode":      s.cfg.DemoMode,
		"password_reset": s.passwordResetReady(),
	})
}

func (s *Server) oauthGoogleChallenge(w http.ResponseWriter, r *http.Request) {
	if !s.googleOAuthReady() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "oauth_disabled", "el inicio de sesión con Google no está habilitado en este servidor")
		return
	}
	var in oauthChallengeRequest
	if r.Body != nil && r.ContentLength != 0 {
		if err := httpx.DecodeJSONLimit(w, r, &in, maxOAuthBodyBytes); err != nil {
			httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
			return
		}
	}
	challenge := strings.TrimSpace(in.CodeChallenge)
	method := strings.TrimSpace(in.CodeChallengeMethod)
	if challenge != "" {
		if method != "" && method != "S256" {
			httpx.Error(w, r, http.StatusBadRequest, "invalid_pkce", "solo se admite code_challenge_method=S256")
			return
		}
		if len(challenge) < 32 || len(challenge) > 128 {
			httpx.Error(w, r, http.StatusBadRequest, "invalid_pkce", "code_challenge inválido")
			return
		}
	}

	state, nonce, expiresIn, err := s.ensureOAuthChallenges().Issue(in.DeviceID, challenge)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	// #nosec G124 -- Secure=!s.cfg.IsDev() en prod; HttpOnly=true; SameSite=Lax.
	http.SetCookie(w, &http.Cookie{
		Name:     oauthStateCookieKey,
		Value:    state,
		Path:     "/v1/auth/oauth/google",
		MaxAge:   expiresIn,
		HttpOnly: true,
		Secure:   !s.cfg.IsDev(),
		SameSite: http.SameSiteLaxMode,
	})
	httpx.JSON(w, http.StatusOK, oauthChallengeResponse{
		State:     state,
		Nonce:     nonce,
		ExpiresIn: expiresIn,
	})
}

func (s *Server) oauthGoogle(w http.ResponseWriter, r *http.Request) {
	if !s.googleOAuthReady() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "oauth_disabled", "el inicio de sesión con Google no está habilitado en este servidor")
		return
	}

	var in googleOAuthRequest
	if err := httpx.DecodeJSONLimit(w, r, &in, maxOAuthBodyBytes); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}
	rawToken := strings.TrimSpace(in.IDToken)
	if rawToken == "" || len(rawToken) > maxIDTokenBytes {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "id_token requerido")
		return
	}
	rawNonce := strings.TrimSpace(in.Nonce)
	rawState := strings.TrimSpace(in.State)
	if rawNonce == "" || rawState == "" {
		s.audit(r.Context(), "", "user.oauth_login_failed", "user", r, map[string]any{
			"provider": "google",
			"reason":   "missing_nonce_or_state",
		})
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_nonce", "nonce y state de un solo uso son obligatorios")
		return
	}

	// Si el navegador presenta la cookie de state OAuth, debe coincidir con el
	// state enviado en el body (defensa contra login CSRF en flujo web).
	if cookie, err := r.Cookie(oauthStateCookieKey); err == nil && strings.TrimSpace(cookie.Value) != "" {
		// #nosec G124 -- limpieza de cookie state OAuth con Secure=!s.cfg.IsDev() en prod; HttpOnly=true; SameSite=Lax.
		http.SetCookie(w, &http.Cookie{
			Name:     oauthStateCookieKey,
			Value:    "",
			Path:     "/v1/auth/oauth/google",
			MaxAge:   -1,
			HttpOnly: true,
			Secure:   !s.cfg.IsDev(),
			SameSite: http.SameSiteLaxMode,
		})
		if subtle.ConstantTimeCompare([]byte(strings.TrimSpace(cookie.Value)), []byte(rawState)) != 1 {
			s.audit(r.Context(), "", "user.oauth_login_failed", "user", r, map[string]any{
				"provider": "google",
				"reason":   "state_cookie_mismatch",
			})
			httpx.Error(w, r, http.StatusUnauthorized, "invalid_nonce", "estado OAuth inválido")
			return
		}
	}

	if err := s.ensureOAuthChallenges().Consume(rawState, rawNonce, in.DeviceID, in.CodeVerifier); err != nil {
		code := "invalid_nonce"
		reason := "nonce_invalid_or_replayed"
		msg := "nonce OAuth inválido, expirado o reutilizado"
		if errors.Is(err, authn.ErrInvalidPKCE) {
			code = "invalid_pkce"
			reason = "invalid_pkce"
			msg = "verificador PKCE inválido"
		}
		s.audit(r.Context(), "", "user.oauth_login_failed", "user", r, map[string]any{
			"provider": "google",
			"reason":   reason,
		})
		httpx.Error(w, r, http.StatusUnauthorized, code, msg)
		return
	}

	verifyCtx, cancel := context.WithTimeout(r.Context(), oauthVerifyTimeout)
	defer cancel()

	identity, err := s.googleVerifier.Verify(verifyCtx, rawToken)
	if err != nil {
		if errors.Is(err, authn.ErrEmailNotVerified) {
			s.audit(r.Context(), "", "user.oauth_login_failed", "user", r, map[string]any{
				"provider": "google",
				"reason":   "email_not_verified",
			})
			httpx.Error(w, r, http.StatusUnauthorized, "email_not_verified", "el correo de Google no está verificado")
			return
		}
		s.audit(r.Context(), "", "user.oauth_login_failed", "user", r, map[string]any{
			"provider": "google",
			"reason":   "invalid_token",
		})
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_token", "token de Google inválido o expirado")
		return
	}

	if err := authn.VerifyNonce(identity.Nonce, rawNonce); err != nil {
		s.audit(r.Context(), "", "user.oauth_login_failed", "user", r, map[string]any{
			"provider": "google",
			"reason":   "token_nonce_mismatch",
		})
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_nonce", "el nonce del token de Google no coincide")
		return
	}

	email, ok := validateEmail(identity.Email)
	if !ok || strings.TrimSpace(identity.Subject) == "" {
		s.audit(r.Context(), "", "user.oauth_login_failed", "user", r, map[string]any{
			"provider": "google",
			"reason":   "invalid_token",
		})
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_token", "token de Google inválido")
		return
	}
	if !identity.EmailVerified {
		s.audit(r.Context(), "", "user.oauth_login_failed", "user", r, map[string]any{
			"provider": "google",
			"reason":   "email_not_verified",
		})
		httpx.Error(w, r, http.StatusUnauthorized, "email_not_verified", "el correo de Google no está verificado")
		return
	}

	if !s.cfg.IsEmailAllowed(email) {
		s.audit(r.Context(), "", "user.oauth_login_failed", "user", r, map[string]any{
			"provider": "google",
			"reason":   "not_invited",
		})
		httpx.Error(w, r, http.StatusForbidden, "not_invited", "tu cuenta no está invitada a la demo cerrada")
		return
	}

	user, created, err := s.authStore.FindOrCreateOAuthUser(r.Context(), "google", identity.Subject, email)
	if errors.Is(err, store.ErrAccountExists) {
		s.audit(r.Context(), "", "user.oauth_login_failed", "user", r, map[string]any{
			"provider": "google",
			"reason":   "account_exists",
		})
		httpx.Error(w, r, http.StatusConflict, "account_exists", "este correo ya está registrado con contraseña; inicia sesión con tu contraseña")
		return
	}
	if errors.Is(err, store.ErrUserDisabled) {
		s.audit(r.Context(), user.ID, "user.oauth_login_failed", "user", r, map[string]any{
			"provider": "google",
			"reason":   "disabled",
		})
		httpx.Error(w, r, http.StatusForbidden, "account_disabled", "la cuenta está deshabilitada")
		return
	}
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	tokens, err := s.issueTokensForRequest(r, user.ID)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	s.audit(r.Context(), user.ID, "user.oauth_login", "user", r, map[string]any{
		"provider": "google",
		"created":  created,
	})
	s.writeAuthResponse(w, r, http.StatusOK, user, tokens)
}
