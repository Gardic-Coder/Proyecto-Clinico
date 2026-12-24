package httpapi

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"net/http"
	"net/mail"
	"strings"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/cryptox"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

const (
	minPasswordLen = 10
	maxPasswordLen = 128
	maxEmailLen    = 254
)

type credentials struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

type tokenPair struct {
	AccessToken  string `json:"access_token"`
	RefreshToken string `json:"refresh_token"`
	TokenType    string `json:"token_type"`
	ExpiresIn    int    `json:"expires_in"`
}

type refreshRequest struct {
	RefreshToken string `json:"refresh_token"`
}

func validateEmail(raw string) (string, bool) {
	email := strings.ToLower(strings.TrimSpace(raw))
	if email == "" || len(email) > maxEmailLen {
		return "", false
	}
	addr, err := mail.ParseAddress(email)
	if err != nil || addr.Address != email {
		return "", false
	}
	at := strings.LastIndex(email, "@")
	if at <= 0 || at >= len(email)-1 {
		return "", false
	}
	domain := email[at+1:]
	if !strings.Contains(domain, ".") || strings.HasPrefix(domain, ".") || strings.HasSuffix(domain, ".") {
		return "", false
	}
	return email, true
}

func validateNewPassword(pw string) (code, msg string, ok bool) {
	if len(pw) < minPasswordLen {
		return "weak_password", "la contraseña debe tener al menos 10 caracteres", false
	}
	if len(pw) > maxPasswordLen {
		return "password_too_long", "la contraseña no puede superar los 128 caracteres", false
	}
	return "", "", true
}

func (s *Server) register(w http.ResponseWriter, r *http.Request) {
	var in credentials
	if err := httpx.DecodeJSON(w, r, &in); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}
	email, ok := validateEmail(in.Email)
	if !ok {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_email", "email inválido")
		return
	}
	if !s.cfg.IsEmailAllowed(email) {
		s.audit(r.Context(), "", "user.register_blocked", "user", r, map[string]any{"reason": "not_invited"})
		httpx.Error(w, r, http.StatusForbidden, "not_invited", "tu correo no está habilitado para la demo cerrada")
		return
	}
	if code, msg, ok := validateNewPassword(in.Password); !ok {
		httpx.Error(w, r, http.StatusBadRequest, code, msg)
		return
	}

	hash, err := authn.Hash(in.Password)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	user, err := s.authStore.CreateUser(r.Context(), email, hash)
	if err != nil {
		if errors.Is(err, store.ErrEmailTaken) {
			httpx.Error(w, r, http.StatusConflict, "email_taken", "el email ya está registrado")
			return
		}
		httpx.Internal(w, r, s.log, err)
		return
	}

	tokens, err := s.issueTokensForRequest(r, user.ID)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	s.audit(r.Context(), user.ID, "user.register", "user", r, map[string]any{"method": "password"})
	s.writeAuthResponse(w, r, http.StatusCreated, user, tokens)
}

func (s *Server) login(w http.ResponseWriter, r *http.Request) {
	var in credentials
	if err := httpx.DecodeJSON(w, r, &in); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	if email == "" || in.Password == "" || len(in.Password) > maxPasswordLen {
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_credentials", "credenciales inválidas")
		return
	}
	ip := httpx.ClientIPWithProxies(r, s.cfg.TrustedProxies)
	accountIPKey := email + "|" + ip
	if retryAfter, ok := s.loginAccountIP.Allow(r.Context(), accountIPKey); !ok {
		httpx.SetRetryAfter(w, retryAfter)
		httpx.Error(w, r, http.StatusTooManyRequests, "rate_limited", "demasiados intentos; inténtalo más tarde")
		return
	}
	if retryAfter, ok := s.loginAccount.Allow(r.Context(), email); !ok {
		httpx.SetRetryAfter(w, retryAfter)
		httpx.Error(w, r, http.StatusTooManyRequests, "rate_limited", "demasiados intentos; inténtalo más tarde")
		return
	}

	user, err := s.authStore.UserByEmail(r.Context(), email)
	if err != nil {
		if !errors.Is(err, store.ErrNotFound) {
			httpx.Internal(w, r, s.log, err)
			return
		}
		// Mismo mensaje para usuario inexistente y contraseña incorrecta.
		s.loginAccountIP.Fail(r.Context(), accountIPKey)
		s.loginAccount.Fail(r.Context(), email)
		s.audit(r.Context(), "", "user.login_failed", "user", r, map[string]any{"reason": "invalid_credentials"})
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_credentials", "credenciales inválidas")
		return
	}
	if user.IsDisabled() {
		s.audit(r.Context(), user.ID, "user.login_blocked", "user", r, map[string]any{"reason": "disabled"})
		httpx.Error(w, r, http.StatusForbidden, "account_disabled", "la cuenta está deshabilitada")
		return
	}
	if !user.HasPassword || user.PasswordHash == "" {
		// Cuenta OAuth-only (#53): no revelar el método de autenticación en login por contraseña.
		s.loginAccountIP.Fail(r.Context(), accountIPKey)
		s.loginAccount.Fail(r.Context(), email)
		s.audit(r.Context(), user.ID, "user.login_failed", "user", r, map[string]any{"reason": "invalid_credentials"})
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_credentials", "credenciales inválidas")
		return
	}

	ok, err := authn.Verify(user.PasswordHash, in.Password)
	if err != nil || !ok {
		s.loginAccountIP.Fail(r.Context(), accountIPKey)
		s.loginAccount.Fail(r.Context(), email)
		s.audit(r.Context(), user.ID, "user.login_failed", "user", r, map[string]any{"reason": "invalid_credentials"})
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_credentials", "credenciales inválidas")
		return
	}
	s.loginAccountIP.Reset(r.Context(), accountIPKey)
	s.loginAccount.Reset(r.Context(), email)

	tokens, err := s.issueTokensForRequest(r, user.ID)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	s.audit(r.Context(), user.ID, "user.login", "user", r, map[string]any{"method": "password"})
	s.writeAuthResponse(w, r, http.StatusOK, user, tokens)
}

func (s *Server) refresh(w http.ResponseWriter, r *http.Request) {
	pwaMode := isPWAClient(r)
	var oldRefresh string

	if pwaMode {
		if !verifyCSRFDoubleSubmit(r) {
			s.audit(r.Context(), "", "user.csrf_rejected", "session", r, map[string]any{"endpoint": "refresh"})
			httpx.Error(w, r, http.StatusForbidden, "csrf_invalid", "token CSRF ausente o inválido")
			return
		}
		cookie, err := r.Cookie(webRefreshCookieName)
		if err != nil || strings.TrimSpace(cookie.Value) == "" {
			httpx.Error(w, r, http.StatusUnauthorized, "invalid_refresh", "cookie de sesión ausente")
			return
		}
		oldRefresh = strings.TrimSpace(cookie.Value)
	} else {
		var in refreshRequest
		if err := httpx.DecodeJSON(w, r, &in); err != nil || strings.TrimSpace(in.RefreshToken) == "" {
			httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "refresh_token requerido")
			return
		}
		oldRefresh = strings.TrimSpace(in.RefreshToken)
	}

	newToken, newHash, err := newRefreshToken()
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	oldHash := hashToken(oldRefresh)
	expiresAt := time.Now().Add(s.cfg.RefreshTTL)
	userID, err := s.authStore.RotateRefresh(r.Context(), oldHash, newHash, expiresAt)
	if errors.Is(err, store.ErrUserDisabled) {
		if pwaMode {
			s.clearWebSessionCookies(w)
		}
		s.audit(r.Context(), userID, "user.refresh_blocked", "session", r, map[string]any{"reason": "disabled"})
		httpx.Error(w, r, http.StatusForbidden, "account_disabled", "la cuenta está deshabilitada")
		return
	}
	if errors.Is(err, store.ErrTokenReuse) {
		s.ensureSessionTracker().RevokeAll(userID)
		if pwaMode {
			s.clearWebSessionCookies(w)
		}
		s.audit(r.Context(), userID, "user.refresh_reuse_detected", "session", r, map[string]any{"sessions_revoked": true})
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_refresh", "refresh token inválido")
		return
	}
	if errors.Is(err, store.ErrTokenInvalid) {
		if pwaMode {
			s.clearWebSessionCookies(w)
		}
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_refresh", "refresh token inválido")
		return
	}
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	access, err := s.issueAccessToken(userID)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	platform := "native"
	if pwaMode {
		platform = "pwa"
	}
	s.ensureSessionTracker().Rotate(userID, oldHash, newHash, platform, expiresAt)
	s.audit(r.Context(), userID, "user.refresh", "session", r, nil)
	if pwaMode {
		if err := s.setWebSessionCookies(w, newToken); err != nil {
			httpx.Internal(w, r, s.log, err)
			return
		}
		httpx.JSON(w, http.StatusOK, webTokenResponse{
			AccessToken:              access,
			TokenType:                "Bearer",
			ExpiresIn:                int(s.cfg.AccessTTL.Seconds()),
			SessionMode:              "pwa_cookie",
			InactivityTimeoutSeconds: s.webIdleTimeoutSeconds(),
		})
		return
	}
	httpx.JSON(w, http.StatusOK, tokenPair{
		AccessToken:  access,
		RefreshToken: newToken,
		TokenType:    "Bearer",
		ExpiresIn:    int(s.cfg.AccessTTL.Seconds()),
	})
}

func (s *Server) logout(w http.ResponseWriter, r *http.Request) {
	pwaMode := isPWAClient(r)
	var rawRefresh string
	if pwaMode {
		if !verifyCSRFDoubleSubmit(r) {
			s.audit(r.Context(), "", "user.csrf_rejected", "session", r, map[string]any{"endpoint": "logout"})
			httpx.Error(w, r, http.StatusForbidden, "csrf_invalid", "token CSRF ausente o inválido")
			return
		}
		if cookie, err := r.Cookie(webRefreshCookieName); err == nil {
			rawRefresh = strings.TrimSpace(cookie.Value)
		}
		s.clearWebSessionCookies(w)
	} else {
		var in refreshRequest
		if err := httpx.DecodeJSON(w, r, &in); err != nil || strings.TrimSpace(in.RefreshToken) == "" {
			httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "refresh_token requerido")
			return
		}
		rawRefresh = strings.TrimSpace(in.RefreshToken)
	}
	if rawRefresh != "" {
		h := hashToken(rawRefresh)
		_ = s.authStore.RevokeRefresh(r.Context(), h)
		s.ensureSessionTracker().Revoke(h)
	}
	s.audit(r.Context(), "", "user.logout", "session", r, nil)
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) me(w http.ResponseWriter, r *http.Request) {
	httpx.JSON(w, http.StatusOK, authUser(r.Context()))
}

func (s *Server) authenticate(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		header := r.Header.Get("Authorization")
		if !strings.HasPrefix(header, "Bearer ") {
			httpx.Error(w, r, http.StatusUnauthorized, "unauthorized", "falta el token")
			return
		}
		claims, err := s.parseAccessToken(strings.TrimPrefix(header, "Bearer "))
		if err != nil {
			httpx.Error(w, r, http.StatusUnauthorized, "unauthorized", "token inválido")
			return
		}
		user, err := s.authStore.UserByID(r.Context(), claims.Subject)
		if err != nil {
			if errors.Is(err, store.ErrNotFound) {
				httpx.Error(w, r, http.StatusUnauthorized, "unauthorized", "sesión inválida")
				return
			}
			httpx.Internal(w, r, s.log, err)
			return
		}
		if user.IsDisabled() {
			httpx.Error(w, r, http.StatusForbidden, "account_disabled", "la cuenta está deshabilitada")
			return
		}
		next.ServeHTTP(w, r.WithContext(withAuth(r.Context(), user, claims)))
	})
}

func (s *Server) jwtKeyRing() (*authn.JWTKeyRing, error) {
	if s.jwtKeys != nil {
		return s.jwtKeys, nil
	}
	var prev map[string][]byte
	if len(s.cfg.JWTSecretPrevious) > 0 {
		pkid := s.cfg.JWTPreviousKeyID
		if pkid == "" {
			pkid = "v0"
		}
		prev = map[string][]byte{pkid: s.cfg.JWTSecretPrevious}
	}
	return authn.NewJWTKeyRing(s.cfg.JWTKeyID, s.cfg.JWTSecret, prev)
}

func (s *Server) issueAccessToken(userID string) (string, error) {
	kr, err := s.jwtKeyRing()
	if err != nil {
		return "", err
	}
	return kr.Issue(userID, s.cfg.AccessTTL)
}

func (s *Server) parseAccessToken(raw string) (authn.Claims, error) {
	kr, err := s.jwtKeyRing()
	if err != nil {
		return authn.Claims{}, err
	}
	return kr.ParseClaims(raw)
}

func (s *Server) issueTokensForRequest(r *http.Request, userID string) (tokenPair, error) {
	platform := "native"
	if isPWAClient(r) {
		platform = "pwa"
	}
	return s.issueTokensWithPlatform(r.Context(), userID, platform)
}

func (s *Server) issueTokens(ctx context.Context, userID string) (tokenPair, error) {
	return s.issueTokensWithPlatform(ctx, userID, "native")
}

func (s *Server) issueTokensWithPlatform(ctx context.Context, userID, platform string) (tokenPair, error) {
	access, err := s.issueAccessToken(userID)
	if err != nil {
		return tokenPair{}, err
	}
	raw, hash, err := newRefreshToken()
	if err != nil {
		return tokenPair{}, err
	}
	expiresAt := time.Now().Add(s.cfg.RefreshTTL)
	if err := s.authStore.CreateRefresh(ctx, userID, hash, expiresAt); err != nil {
		return tokenPair{}, err
	}
	s.ensureSessionTracker().Register(userID, hash, platform, expiresAt)
	return tokenPair{
		AccessToken:  access,
		RefreshToken: raw,
		TokenType:    "Bearer",
		ExpiresIn:    int(s.cfg.AccessTTL.Seconds()),
	}, nil
}

// audit registra un evento mínimo sin PII aplicando HMAC-SHA256 sobre la IP.
func (s *Server) audit(ctx context.Context, actorID, action, resource string, r *http.Request, detail map[string]any) {
	if s.authStore == nil {
		return
	}
	s.authStore.Audit(ctx, actorID, action, resource, hashAuditIP(s.cfg.JWTSecret, httpx.ClientIPWithProxies(r, s.cfg.TrustedProxies)), detail)
}

func hashAuditIP(secret []byte, ip string) string {
	ip = strings.TrimSpace(ip)
	if ip == "" {
		return ""
	}
	key, err := cryptox.DeriveDomainKey(secret, cryptox.DomainAuditIP, 32)
	if err != nil {
		sum := sha256.Sum256(append(append([]byte(nil), secret...), "|audit-ip"...))
		key = sum[:]
	}
	mac := hmac.New(sha256.New, key)
	_, _ = mac.Write([]byte(ip))
	return hex.EncodeToString(mac.Sum(nil))
}

func newRefreshToken() (raw, hash string, err error) {
	buf := make([]byte, 32)
	if _, err = rand.Read(buf); err != nil {
		return "", "", err
	}
	raw = base64.RawURLEncoding.EncodeToString(buf)
	return raw, hashToken(raw), nil
}

func hashToken(raw string) string {
	sum := sha256.Sum256([]byte(raw))
	return hex.EncodeToString(sum[:])
}
