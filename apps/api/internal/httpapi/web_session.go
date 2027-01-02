package httpapi

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"net/http"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
)

const (
	webRefreshCookieName = "mednexo_refresh"
	webCSRFCookieName    = "mednexo_csrf"
	webCSRFHeaderName    = "X-CSRF-Token"
	webPlatformHeader    = "X-Client-Platform"
	defaultIdleTimeout   = 30 * time.Minute
)

// webTokenResponse omite refresh_token del cuerpo JSON en modo PWA para que el
// token de refresco nunca sea accesible desde JavaScript (#256).
type webTokenResponse struct {
	AccessToken              string `json:"access_token"`
	TokenType                string `json:"token_type"`
	ExpiresIn                int    `json:"expires_in"`
	SessionMode              string `json:"session_mode"`
	InactivityTimeoutSeconds int    `json:"inactivity_timeout_seconds"`
}

// SessionInfo expone metadatos mínimos de una sesión activa (sin tokens ni IP en claro).
type SessionInfo struct {
	SessionID    string    `json:"session_id"`
	Platform     string    `json:"platform"`
	CreatedAt    time.Time `json:"created_at"`
	LastActiveAt time.Time `json:"last_active_at"`
	ExpiresAt    time.Time `json:"expires_at"`
}

type trackedSession struct {
	info      SessionInfo
	tokenHash string
}

// SessionTracker mantiene un índice en memoria de sesiones activas por usuario
// para listado y auditoría de dispositivos sin exponer hashes ni secretos (#256).
type SessionTracker struct {
	mu       sync.RWMutex
	byUser   map[string]map[string]*trackedSession // userID -> tokenHash -> session
	hashUser map[string]string                     // tokenHash -> userID
}

func NewSessionTracker() *SessionTracker {
	return &SessionTracker{
		byUser:   make(map[string]map[string]*trackedSession),
		hashUser: make(map[string]string),
	}
}

func newSessionID() string {
	buf := make([]byte, 12)
	_, _ = rand.Read(buf)
	return "sess_" + base64.RawURLEncoding.EncodeToString(buf)
}

func (t *SessionTracker) Register(userID, tokenHash, platform string, expiresAt time.Time) {
	if t == nil || userID == "" || tokenHash == "" {
		return
	}
	now := time.Now().UTC()
	if platform == "" {
		platform = "native"
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.byUser[userID] == nil {
		t.byUser[userID] = make(map[string]*trackedSession)
	}
	t.byUser[userID][tokenHash] = &trackedSession{
		tokenHash: tokenHash,
		info: SessionInfo{
			SessionID:    newSessionID(),
			Platform:     platform,
			CreatedAt:    now,
			LastActiveAt: now,
			ExpiresAt:    expiresAt.UTC(),
		},
	}
	t.hashUser[tokenHash] = userID
}

func (t *SessionTracker) Rotate(userID, oldHash, newHash, platform string, expiresAt time.Time) {
	if t == nil || userID == "" || newHash == "" {
		return
	}
	now := time.Now().UTC()
	t.mu.Lock()
	defer t.mu.Unlock()

	var createdAt = now
	var sid = newSessionID()
	if userSessions := t.byUser[userID]; userSessions != nil {
		if prev, ok := userSessions[oldHash]; ok {
			createdAt = prev.info.CreatedAt
			sid = prev.info.SessionID
			if platform == "" {
				platform = prev.info.Platform
			}
			delete(userSessions, oldHash)
		}
	}
	delete(t.hashUser, oldHash)

	if platform == "" {
		platform = "native"
	}
	if t.byUser[userID] == nil {
		t.byUser[userID] = make(map[string]*trackedSession)
	}
	t.byUser[userID][newHash] = &trackedSession{
		tokenHash: newHash,
		info: SessionInfo{
			SessionID:    sid,
			Platform:     platform,
			CreatedAt:    createdAt,
			LastActiveAt: now,
			ExpiresAt:    expiresAt.UTC(),
		},
	}
	t.hashUser[newHash] = userID
}

func (t *SessionTracker) Revoke(tokenHash string) {
	if t == nil || tokenHash == "" {
		return
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	if uid, ok := t.hashUser[tokenHash]; ok {
		delete(t.byUser[uid], tokenHash)
		delete(t.hashUser, tokenHash)
	}
}

func (t *SessionTracker) RevokeAll(userID string) {
	if t == nil || userID == "" {
		return
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	for h := range t.byUser[userID] {
		delete(t.hashUser, h)
	}
	delete(t.byUser, userID)
}

func (t *SessionTracker) List(userID string) []SessionInfo {
	if t == nil || userID == "" {
		return []SessionInfo{}
	}
	now := time.Now().UTC()
	t.mu.RLock()
	defer t.mu.RUnlock()
	userSessions := t.byUser[userID]
	out := make([]SessionInfo, 0, len(userSessions))
	for _, s := range userSessions {
		if now.Before(s.info.ExpiresAt) {
			out = append(out, s.info)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		return out[i].CreatedAt.After(out[j].CreatedAt)
	})
	return out
}

func (s *Server) ensureSessionTracker() *SessionTracker {
	if s.sessions == nil {
		s.sessions = NewSessionTracker()
	}
	return s.sessions
}

func isPWAClient(r *http.Request) bool {
	p := strings.ToLower(strings.TrimSpace(r.Header.Get(webPlatformHeader)))
	if p == "pwa" || p == "web" {
		return true
	}
	if c, err := r.Cookie(webRefreshCookieName); err == nil && strings.TrimSpace(c.Value) != "" {
		return true
	}
	return false
}

func (s *Server) webSameSite() http.SameSite {
	if strings.EqualFold(strings.TrimSpace(s.cfg.WebCookieSameSite), "strict") {
		return http.SameSiteStrictMode
	}
	return http.SameSiteLaxMode
}

func (s *Server) webIdleTimeoutSeconds() int {
	d := s.cfg.WebInactivityTimeout
	if d <= 0 {
		d = defaultIdleTimeout
	}
	return int(d.Seconds())
}

func newCSRFToken() (string, error) {
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(buf), nil
}

// setWebSessionCookies escribe el refresh token en cookie HttpOnly + Secure +
// SameSite y el token CSRF double-submit en cookie legible por la PWA (#256).
func (s *Server) setWebSessionCookies(w http.ResponseWriter, refreshToken string) error {
	csrfTok, err := newCSRFToken()
	if err != nil {
		return err
	}
	maxAge := int(s.cfg.RefreshTTL.Seconds())
	if maxAge <= 0 {
		maxAge = int((30 * 24 * time.Hour).Seconds())
	}
	secure := !s.cfg.IsDev()
	sameSite := s.webSameSite()

	// #nosec G124 -- Secure=!s.cfg.IsDev() en prod; HttpOnly=true; SameSite según política del servidor.
	http.SetCookie(w, &http.Cookie{
		Name:     webRefreshCookieName,
		Value:    refreshToken,
		Path:     "/v1/auth",
		MaxAge:   maxAge,
		HttpOnly: true,
		Secure:   secure,
		SameSite: sameSite,
	})
	// #nosec G124 -- cookie CSRF double-submit legible por JS de forma intencional; Secure=!s.cfg.IsDev() en prod.
	http.SetCookie(w, &http.Cookie{
		Name:     webCSRFCookieName,
		Value:    csrfTok,
		Path:     "/",
		MaxAge:   maxAge,
		HttpOnly: false,
		Secure:   secure,
		SameSite: sameSite,
	})
	return nil
}

func (s *Server) clearWebSessionCookies(w http.ResponseWriter) {
	secure := !s.cfg.IsDev()
	sameSite := s.webSameSite()
	// #nosec G124 -- limpieza de cookie refresh con Secure=!s.cfg.IsDev() en prod y HttpOnly=true.
	http.SetCookie(w, &http.Cookie{
		Name:     webRefreshCookieName,
		Value:    "",
		Path:     "/v1/auth",
		MaxAge:   -1,
		HttpOnly: true,
		Secure:   secure,
		SameSite: sameSite,
	})
	// #nosec G124 -- limpieza de cookie CSRF double-submit con Secure=!s.cfg.IsDev() en prod.
	http.SetCookie(w, &http.Cookie{
		Name:     webCSRFCookieName,
		Value:    "",
		Path:     "/",
		MaxAge:   -1,
		HttpOnly: false,
		Secure:   secure,
		SameSite: sameSite,
	})
}

// verifyCSRFDoubleSubmit exige que la cabecera X-CSRF-Token coincida en tiempo
// constante con la cookie mednexo_csrf (#256).
func verifyCSRFDoubleSubmit(r *http.Request) bool {
	cookie, err := r.Cookie(webCSRFCookieName)
	if err != nil {
		return false
	}
	cookieVal := strings.TrimSpace(cookie.Value)
	headerVal := strings.TrimSpace(r.Header.Get(webCSRFHeaderName))
	if len(cookieVal) < 16 || len(cookieVal) != len(headerVal) {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(cookieVal), []byte(headerVal)) == 1
}

// csrfMiddleware protege las rutas mutantes autenticadas cuando el cliente usa
// sesión web PWA (cookie o X-Client-Platform: pwa).
func (s *Server) csrfMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.Method {
		case http.MethodGet, http.MethodHead, http.MethodOptions:
			next.ServeHTTP(w, r)
			return
		}
		if isPWAClient(r) {
			if !verifyCSRFDoubleSubmit(r) {
				s.audit(r.Context(), userID(r.Context()), "user.csrf_rejected", "session", r, nil)
				httpx.Error(w, r, http.StatusForbidden, "csrf_invalid", "token CSRF ausente o inválido")
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}

func (s *Server) writeAuthResponse(w http.ResponseWriter, r *http.Request, status int, user any, tokens tokenPair) {
	if isPWAClient(r) {
		if err := s.setWebSessionCookies(w, tokens.RefreshToken); err != nil {
			httpx.Internal(w, r, s.log, err)
			return
		}
		httpx.JSON(w, status, map[string]any{
			"user": user,
			"tokens": webTokenResponse{
				AccessToken:              tokens.AccessToken,
				TokenType:                tokens.TokenType,
				ExpiresIn:                tokens.ExpiresIn,
				SessionMode:              "pwa_cookie",
				InactivityTimeoutSeconds: s.webIdleTimeoutSeconds(),
			},
		})
		return
	}
	httpx.JSON(w, status, map[string]any{"user": user, "tokens": tokens})
}

func (s *Server) logoutAll(w http.ResponseWriter, r *http.Request) {
	uid := userID(r.Context())
	if err := s.authStore.RevokeAllForUser(r.Context(), uid); err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	s.ensureSessionTracker().RevokeAll(uid)
	if isPWAClient(r) {
		s.clearWebSessionCookies(w)
	}
	s.audit(r.Context(), uid, "user.logout_all", "session", r, map[string]any{"sessions_revoked": true})
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) listSessions(w http.ResponseWriter, r *http.Request) {
	uid := userID(r.Context())
	sessions := s.ensureSessionTracker().List(uid)
	httpx.JSON(w, http.StatusOK, map[string]any{
		"sessions":                   sessions,
		"inactivity_timeout_seconds": s.webIdleTimeoutSeconds(),
	})
}
