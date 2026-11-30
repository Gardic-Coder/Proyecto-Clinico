package httpapi

import (
	"context"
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
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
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

func (s *Server) register(w http.ResponseWriter, r *http.Request) {
	var in credentials
	if err := httpx.DecodeJSON(w, r, &in); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}
	in.Email = strings.ToLower(strings.TrimSpace(in.Email))
	if _, err := mail.ParseAddress(in.Email); err != nil || !strings.Contains(in.Email, "@") {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_email", "email inválido")
		return
	}
	if len(in.Password) < 10 {
		httpx.Error(w, r, http.StatusBadRequest, "weak_password", "la contraseña debe tener al menos 10 caracteres")
		return
	}

	hash, err := authn.Hash(in.Password)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	user, err := s.store.CreateUser(r.Context(), in.Email, hash)
	if err != nil {
		if strings.Contains(err.Error(), "duplicate key") {
			httpx.Error(w, r, http.StatusConflict, "email_taken", "el email ya está registrado")
			return
		}
		httpx.Internal(w, r, s.log, err)
		return
	}

	tokens, err := s.issueTokens(r.Context(), user.ID)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	s.store.Audit(r.Context(), user.ID, "user.register", "user", httpx.ClientIP(r))
	httpx.JSON(w, http.StatusCreated, map[string]any{"user": user, "tokens": tokens})
}

func (s *Server) login(w http.ResponseWriter, r *http.Request) {
	var in credentials
	if err := httpx.DecodeJSON(w, r, &in); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido")
		return
	}
	user, err := s.store.UserByEmail(r.Context(), strings.TrimSpace(in.Email))
	if err != nil {
		// Mismo mensaje para usuario inexistente y contraseña incorrecta.
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_credentials", "credenciales inválidas")
		return
	}
	ok, err := authn.Verify(user.PasswordHash, in.Password)
	if err != nil || !ok {
		s.store.Audit(r.Context(), "", "user.login_failed", "user", httpx.ClientIP(r))
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_credentials", "credenciales inválidas")
		return
	}

	tokens, err := s.issueTokens(r.Context(), user.ID)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	s.store.Audit(r.Context(), user.ID, "user.login", "user", httpx.ClientIP(r))
	httpx.JSON(w, http.StatusOK, map[string]any{"user": user, "tokens": tokens})
}

func (s *Server) refresh(w http.ResponseWriter, r *http.Request) {
	var in refreshRequest
	if err := httpx.DecodeJSON(w, r, &in); err != nil || in.RefreshToken == "" {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "refresh_token requerido")
		return
	}
	newToken, newHash, err := newRefreshToken()
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	userID, err := s.store.RotateRefresh(r.Context(), hashToken(in.RefreshToken), newHash, time.Now().Add(s.cfg.RefreshTTL))
	if errors.Is(err, store.ErrTokenInvalid) {
		httpx.Error(w, r, http.StatusUnauthorized, "invalid_refresh", "refresh token inválido")
		return
	}
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	access, err := authn.Issue(s.cfg.JWTSecret, userID, s.cfg.AccessTTL)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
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
	var in refreshRequest
	if err := httpx.DecodeJSON(w, r, &in); err != nil || in.RefreshToken == "" {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "refresh_token requerido")
		return
	}
	_ = s.store.RevokeRefresh(r.Context(), hashToken(in.RefreshToken))
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) me(w http.ResponseWriter, r *http.Request) {
	user, err := s.store.UserByID(r.Context(), userID(r.Context()))
	if err != nil {
		httpx.Error(w, r, http.StatusUnauthorized, "unauthorized", "sesión inválida")
		return
	}
	httpx.JSON(w, http.StatusOK, user)
}

func (s *Server) authenticate(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		header := r.Header.Get("Authorization")
		if !strings.HasPrefix(header, "Bearer ") {
			httpx.Error(w, r, http.StatusUnauthorized, "unauthorized", "falta el token")
			return
		}
		uid, err := authn.Parse(s.cfg.JWTSecret, strings.TrimPrefix(header, "Bearer "))
		if err != nil {
			httpx.Error(w, r, http.StatusUnauthorized, "unauthorized", "token inválido")
			return
		}
		next.ServeHTTP(w, r.WithContext(withUser(r.Context(), uid)))
	})
}

func (s *Server) issueTokens(ctx context.Context, userID string) (tokenPair, error) {
	access, err := authn.Issue(s.cfg.JWTSecret, userID, s.cfg.AccessTTL)
	if err != nil {
		return tokenPair{}, err
	}
	raw, hash, err := newRefreshToken()
	if err != nil {
		return tokenPair{}, err
	}
	if err := s.store.CreateRefresh(ctx, userID, hash, time.Now().Add(s.cfg.RefreshTTL)); err != nil {
		return tokenPair{}, err
	}
	return tokenPair{
		AccessToken:  access,
		RefreshToken: raw,
		TokenType:    "Bearer",
		ExpiresIn:    int(s.cfg.AccessTTL.Seconds()),
	}, nil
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
