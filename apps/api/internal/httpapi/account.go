package httpapi

import (
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

const maxOAuthDeleteTokenAge = 15 * time.Minute

type changePasswordRequest struct {
	CurrentPassword string `json:"current_password"`
	NewPassword     string `json:"new_password"`
}

type deleteAccountRequest struct {
	Password string `json:"password,omitempty"`
	Confirm  string `json:"confirm,omitempty"`
}

func (s *Server) changePassword(w http.ResponseWriter, r *http.Request) {
	user := authUser(r.Context())
	if !user.HasPassword || user.PasswordHash == "" {
		httpx.Error(w, r, http.StatusConflict, "password_not_set", "esta cuenta inicia sesión con un proveedor externo y no tiene contraseña local")
		return
	}

	var in changePasswordRequest
	if err := httpx.DecodeJSON(w, r, &in); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}
	if in.CurrentPassword == "" || len(in.CurrentPassword) > maxPasswordLen {
		s.audit(r.Context(), user.ID, "user.password_change_failed", "user", r, map[string]any{"reason": "invalid_credentials"})
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_credentials", "la contraseña actual es incorrecta")
		return
	}

	ok, err := authn.Verify(user.PasswordHash, in.CurrentPassword)
	if err != nil || !ok {
		s.audit(r.Context(), user.ID, "user.password_change_failed", "user", r, map[string]any{"reason": "invalid_credentials"})
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_credentials", "la contraseña actual es incorrecta")
		return
	}

	if code, msg, valid := validateNewPassword(in.NewPassword); !valid {
		httpx.Error(w, r, http.StatusBadRequest, code, msg)
		return
	}
	if in.NewPassword == in.CurrentPassword {
		httpx.Error(w, r, http.StatusBadRequest, "same_password", "la nueva contraseña debe ser diferente a la actual")
		return
	}

	newHash, err := authn.Hash(in.NewPassword)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	rawRefresh, refreshHash, err := newRefreshToken()
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	err = s.authStore.UpdatePasswordAndRevokeRefresh(
		r.Context(),
		user.ID,
		newHash,
		refreshHash,
		time.Now().Add(s.cfg.RefreshTTL),
	)
	if errors.Is(err, store.ErrNotFound) {
		httpx.Error(w, r, http.StatusUnauthorized, "unauthorized", "sesión inválida")
		return
	}
	if errors.Is(err, store.ErrUserDisabled) {
		httpx.Error(w, r, http.StatusForbidden, "account_disabled", "la cuenta está deshabilitada")
		return
	}
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	access, err := authn.Issue(s.cfg.JWTSecret, user.ID, s.cfg.AccessTTL)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	s.audit(r.Context(), user.ID, "user.password_changed", "user", r, map[string]any{"sessions_revoked": true})
	httpx.JSON(w, http.StatusOK, map[string]any{
		"tokens": tokenPair{
			AccessToken:  access,
			RefreshToken: rawRefresh,
			TokenType:    "Bearer",
			ExpiresIn:    int(s.cfg.AccessTTL.Seconds()),
		},
	})
}

func (s *Server) deleteAccount(w http.ResponseWriter, r *http.Request) {
	user := authUser(r.Context())
	claims := authClaims(r.Context())

	var in deleteAccountRequest
	if err := httpx.DecodeJSON(w, r, &in); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}

	authType := "password"
	if user.HasPassword && user.PasswordHash != "" {
		if in.Password == "" || len(in.Password) > maxPasswordLen {
			s.audit(r.Context(), user.ID, "user.account_delete_failed", "user", r, map[string]any{"reason": "invalid_credentials"})
			httpx.Error(w, r, http.StatusUnauthorized, "invalid_credentials", "contraseña incorrecta")
			return
		}
		ok, err := authn.Verify(user.PasswordHash, in.Password)
		if err != nil || !ok {
			s.audit(r.Context(), user.ID, "user.account_delete_failed", "user", r, map[string]any{"reason": "invalid_credentials"})
			httpx.Error(w, r, http.StatusUnauthorized, "invalid_credentials", "contraseña incorrecta")
			return
		}
	} else {
		// Cuenta OAuth-only (#53): requiere confirmación explícita y sesión recién emitida.
		authType = "oauth"
		if strings.TrimSpace(in.Confirm) != "DELETE" {
			httpx.Error(w, r, http.StatusBadRequest, "confirmation_required", "debe confirmar con confirm=DELETE")
			return
		}
		if claims.IssuedAt == nil || time.Since(claims.IssuedAt.Time) > maxOAuthDeleteTokenAge {
			httpx.Error(w, r, http.StatusUnauthorized, "reauth_required", "vuelva a iniciar sesión antes de eliminar la cuenta")
			return
		}
	}

	ipHash := hashAuditIP(s.cfg.JWTSecret, httpx.ClientIPWithProxies(r, s.cfg.TrustedProxies))
	keys, err := s.authStore.DeleteUser(r.Context(), user.ID, ipHash, authType, s.serverAIActive())
	if errors.Is(err, store.ErrNotFound) {
		httpx.Error(w, r, http.StatusUnauthorized, "unauthorized", "sesión inválida")
		return
	}
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	if s.serverAIActive() {
		for _, key := range keys {
			_ = s.blob.Delete(r.Context(), key)
		}
	}

	w.WriteHeader(http.StatusNoContent)
}
