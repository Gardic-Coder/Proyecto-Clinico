package httpapi

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

const (
	maxOAuthBodyBytes  = 16 << 10 // 16 KiB
	maxIDTokenBytes    = 8 << 10  // 8 KiB
	oauthVerifyTimeout = 5 * time.Second
)

type googleOAuthRequest struct {
	IDToken string `json:"id_token"`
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

	tokens, err := s.issueTokens(r.Context(), user.ID)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	s.audit(r.Context(), user.ID, "user.oauth_login", "user", r, map[string]any{
		"provider": "google",
		"created":  created,
	})
	httpx.JSON(w, http.StatusOK, map[string]any{"user": user, "tokens": tokens})
}
