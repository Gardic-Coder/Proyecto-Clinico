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
	"strings"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/cryptox"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

const (
	maxPasswordResetBodyBytes = 4 << 10 // 4 KiB
	defaultPasswordResetTTL   = 30 * time.Minute
	passwordResetSendTimeout  = 8 * time.Second
)

type passwordResetRequestBody struct {
	Email string `json:"email"`
}

type passwordResetConfirmBody struct {
	Email       string `json:"email"`
	Token       string `json:"token"`
	NewPassword string `json:"new_password"`
}

func (s *Server) passwordResetReady() bool {
	return s.mailer != nil
}

func (s *Server) passwordResetTTL() time.Duration {
	if s.cfg.Mail.ResetTTL >= 5*time.Minute && s.cfg.Mail.ResetTTL <= time.Hour {
		return s.cfg.Mail.ResetTTL
	}
	return defaultPasswordResetTTL
}

func (s *Server) requestPasswordReset(w http.ResponseWriter, r *http.Request) {
	if !s.passwordResetReady() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "service_unavailable", "la recuperación de contraseña por correo no está habilitada en este servidor")
		return
	}

	var in passwordResetRequestBody
	if err := httpx.DecodeJSONLimit(w, r, &in, maxPasswordResetBodyBytes); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}
	email, ok := validateEmail(in.Email)
	if !ok {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_email", "email inválido")
		return
	}
	if retryAfter, ok := s.resetRequestAttempts.Allow(r.Context(), email); !ok {
		httpx.SetRetryAfter(w, retryAfter)
		httpx.Error(w, r, http.StatusTooManyRequests, "rate_limited", "demasiadas solicitudes; inténtalo más tarde")
		return
	}
	// Cuenta también los correos inexistentes para que el límite no permita
	// enumerar cuentas ni usar el endpoint como amplificador de correo.
	s.resetRequestAttempts.Fail(r.Context(), email)

	ttl := s.passwordResetTTL()
	genericResp := map[string]any{
		"accepted":           true,
		"expires_in_seconds": int(ttl.Seconds()),
		"message":            "Si el correo está registrado con contraseña, recibirás instrucciones en breve.",
	}

	user, err := s.authStore.UserByEmail(r.Context(), email)
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			// Respuesta idéntica 202 para evitar enumeración de usuarios.
			s.audit(r.Context(), "", "user.password_reset_requested", "user", r, map[string]any{"eligible": false})
			httpx.JSON(w, http.StatusAccepted, genericResp)
			return
		}
		httpx.Internal(w, r, s.log, err)
		return
	}

	if user.IsDisabled() || !user.HasPassword || user.PasswordHash == "" {
		// Cuenta deshabilitada o OAuth-only: 202 genérico sin revelar estado.
		s.audit(r.Context(), user.ID, "user.password_reset_requested", "user", r, map[string]any{"eligible": false})
		httpx.JSON(w, http.StatusAccepted, genericResp)
		return
	}

	code, err := generateResetToken()
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	codeHash := hashPasswordResetCode(s.cfg.JWTSecret, email, code)
	if err := s.authStore.CreatePasswordResetToken(r.Context(), user.ID, codeHash, time.Now().Add(ttl)); err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	sendCtx, cancel := context.WithTimeout(r.Context(), passwordResetSendTimeout)
	defer cancel()

	if err := s.mailer.SendPasswordReset(sendCtx, email, code, ttl); err != nil {
		// Nunca logueamos el correo ni el código; solo el nombre del proveedor.
		s.log.Error("password_reset_mail_failed", "provider", s.mailer.ProviderName())
		s.audit(r.Context(), user.ID, "user.password_reset_failed", "user", r, map[string]any{
			"reason":   "mail_delivery_failed",
			"provider": s.mailer.ProviderName(),
		})
		httpx.Error(w, r, http.StatusServiceUnavailable, "service_unavailable", "no se pudo enviar el correo de recuperación; inténtalo más tarde")
		return
	}

	s.audit(r.Context(), user.ID, "user.password_reset_requested", "user", r, map[string]any{
		"eligible": true,
		"provider": s.mailer.ProviderName(),
	})
	httpx.JSON(w, http.StatusAccepted, genericResp)
}

func (s *Server) confirmPasswordReset(w http.ResponseWriter, r *http.Request) {
	if !s.passwordResetReady() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "service_unavailable", "la recuperación de contraseña por correo no está habilitada en este servidor")
		return
	}

	var in passwordResetConfirmBody
	if err := httpx.DecodeJSONLimit(w, r, &in, maxPasswordResetBodyBytes); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}
	email, ok := validateEmail(in.Email)
	if !ok {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_email", "email inválido")
		return
	}
	token := strings.TrimSpace(in.Token)
	if len(token) < 6 || len(token) > 128 {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_or_expired_token", "el código es incorrecto o ha caducado")
		return
	}
	if code, msg, valid := validateNewPassword(in.NewPassword); !valid {
		httpx.Error(w, r, http.StatusBadRequest, code, msg)
		return
	}
	if retryAfter, ok := s.resetConfirmAttempts.Allow(r.Context(), email); !ok {
		httpx.SetRetryAfter(w, retryAfter)
		httpx.Error(w, r, http.StatusTooManyRequests, "rate_limited", "demasiados intentos; inténtalo más tarde")
		return
	}

	newHash, err := authn.Hash(in.NewPassword)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	tokenHash := hashPasswordResetCode(s.cfg.JWTSecret, email, token)
	uid, err := s.authStore.ConsumePasswordResetAndUpdatePassword(r.Context(), email, tokenHash, newHash)
	if errors.Is(err, store.ErrResetLocked) {
		// Respuesta genérica: no revelamos que el token existía ni que quedó
		// bloqueado. El evento de auditoría conserva la evidencia para el SOC.
		s.resetConfirmAttempts.Fail(r.Context(), email)
		s.audit(r.Context(), uid, "user.password_reset_locked", "user", r, map[string]any{"reason": "too_many_attempts"})
		httpx.Error(w, r, http.StatusBadRequest, "invalid_or_expired_token", "el código es incorrecto o ha caducado")
		return
	}
	if errors.Is(err, store.ErrTokenInvalid) {
		s.resetConfirmAttempts.Fail(r.Context(), email)
		s.audit(r.Context(), uid, "user.password_reset_failed", "user", r, map[string]any{"reason": "invalid_or_expired_token"})
		httpx.Error(w, r, http.StatusBadRequest, "invalid_or_expired_token", "el código es incorrecto o ha caducado")
		return
	}
	if errors.Is(err, store.ErrUserDisabled) {
		s.audit(r.Context(), uid, "user.password_reset_failed", "user", r, map[string]any{"reason": "disabled"})
		httpx.Error(w, r, http.StatusForbidden, "account_disabled", "la cuenta está deshabilitada")
		return
	}
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	s.audit(r.Context(), uid, "user.password_reset_completed", "user", r, map[string]any{"sessions_revoked": true})
	s.resetConfirmAttempts.Reset(r.Context(), email)
	httpx.JSON(w, http.StatusOK, map[string]bool{"reset": true})
}

// generateResetToken devuelve 256 bits de entropía en base64url (43 chars).
// El token en claro solo viaja por correo; en BD se guarda únicamente su HMAC.
func generateResetToken() (string, error) {
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(buf), nil
}

func hashPasswordResetCode(secret []byte, normalizedEmail, code string) string {
	key, err := cryptox.DeriveDomainKey(secret, cryptox.DomainResetCode, 32)
	if err != nil {
		sum := sha256.Sum256(append(append([]byte(nil), secret...), "|password-reset"...))
		key = sum[:]
	}
	mac := hmac.New(sha256.New, key)
	_, _ = mac.Write([]byte(strings.ToLower(strings.TrimSpace(normalizedEmail))))
	_, _ = mac.Write([]byte("|"))
	_, _ = mac.Write([]byte(strings.TrimSpace(code)))
	return hex.EncodeToString(mac.Sum(nil))
}
