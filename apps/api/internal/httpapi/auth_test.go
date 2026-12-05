package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/ratelimit"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

type auditRecord struct {
	actorID  string
	action   string
	resource string
	ipHash   string
	detail   map[string]any
}

type fakeRefreshRow struct {
	userID    string
	expiresAt time.Time
	revokedAt *time.Time
}

type fakePasswordResetRow struct {
	userID    string
	expiresAt time.Time
	usedAt    *time.Time
	attempts  int
}

type fakeAuthStore struct {
	mu          sync.Mutex
	nextID      int
	users       map[string]domain.User
	byEmail     map[string]string
	identities  map[string]string // "provider|subject" -> userID
	tokens      map[string]*fakeRefreshRow
	resetTokens map[string]*fakePasswordResetRow
	audits      []auditRecord
}

func newFakeAuthStore() *fakeAuthStore {
	return &fakeAuthStore{
		users:       map[string]domain.User{},
		byEmail:     map[string]string{},
		identities:  map[string]string{},
		tokens:      map[string]*fakeRefreshRow{},
		resetTokens: map[string]*fakePasswordResetRow{},
	}
}

func (f *fakeAuthStore) seedUser(u domain.User) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.users[u.ID] = u
	f.byEmail[strings.ToLower(u.Email)] = u.ID
}

func (f *fakeAuthStore) disableUser(id string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	u := f.users[id]
	now := time.Now().UTC()
	u.DisabledAt = &now
	f.users[id] = u
}

func (f *fakeAuthStore) deleteUserDirect(id string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if u, ok := f.users[id]; ok {
		delete(f.byEmail, strings.ToLower(u.Email))
		delete(f.users, id)
	}
}

func (f *fakeAuthStore) CreateUser(_ context.Context, email, passwordHash string) (domain.User, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	norm := strings.ToLower(email)
	if _, exists := f.byEmail[norm]; exists {
		return domain.User{}, store.ErrEmailTaken
	}
	f.nextID++
	u := domain.User{
		ID:           fmt.Sprintf("00000000-0000-0000-0000-%012d", f.nextID),
		Email:        norm,
		PasswordHash: passwordHash,
		HasPassword:  passwordHash != "",
		CreatedAt:    time.Now().UTC(),
	}
	f.users[u.ID] = u
	f.byEmail[norm] = u.ID
	return u, nil
}

func (f *fakeAuthStore) FindOrCreateOAuthUser(_ context.Context, provider, subject, email string) (domain.User, bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	key := provider + "|" + subject
	if uid, ok := f.identities[key]; ok {
		u := f.users[uid]
		if u.DisabledAt != nil {
			return u, false, store.ErrUserDisabled
		}
		return u, false, nil
	}
	norm := strings.ToLower(email)
	if _, exists := f.byEmail[norm]; exists {
		return domain.User{}, false, store.ErrAccountExists
	}
	f.nextID++
	u := domain.User{
		ID:          fmt.Sprintf("00000000-0000-0000-0000-%012d", f.nextID),
		Email:       norm,
		HasPassword: false,
		CreatedAt:   time.Now().UTC(),
	}
	f.users[u.ID] = u
	f.byEmail[norm] = u.ID
	f.identities[key] = u.ID
	return u, true, nil
}

func (f *fakeAuthStore) UserByEmail(_ context.Context, email string) (domain.User, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	id, ok := f.byEmail[strings.ToLower(email)]
	if !ok {
		return domain.User{}, store.ErrNotFound
	}
	return f.users[id], nil
}

func (f *fakeAuthStore) UserByID(_ context.Context, id string) (domain.User, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	u, ok := f.users[id]
	if !ok {
		return domain.User{}, store.ErrNotFound
	}
	return u, nil
}

func (f *fakeAuthStore) CreateRefresh(_ context.Context, userID, tokenHash string, expires time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.tokens[tokenHash] = &fakeRefreshRow{userID: userID, expiresAt: expires}
	return nil
}

func (f *fakeAuthStore) RotateRefresh(_ context.Context, oldHash, newHash string, expires time.Time) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	row, ok := f.tokens[oldHash]
	if !ok {
		return "", store.ErrTokenInvalid
	}
	u, exists := f.users[row.userID]
	if !exists {
		return "", store.ErrTokenInvalid
	}
	if u.DisabledAt != nil {
		return u.ID, store.ErrUserDisabled
	}
	if row.revokedAt != nil {
		now := time.Now().UTC()
		for _, tok := range f.tokens {
			if tok.userID == row.userID && tok.revokedAt == nil {
				tok.revokedAt = &now
			}
		}
		return u.ID, store.ErrTokenReuse
	}
	if time.Now().After(row.expiresAt) {
		return "", store.ErrTokenInvalid
	}
	now := time.Now().UTC()
	row.revokedAt = &now
	f.tokens[newHash] = &fakeRefreshRow{userID: row.userID, expiresAt: expires}
	return row.userID, nil
}

func (f *fakeAuthStore) RevokeRefresh(_ context.Context, hash string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if row, ok := f.tokens[hash]; ok && row.revokedAt == nil {
		now := time.Now().UTC()
		row.revokedAt = &now
	}
	return nil
}

func (f *fakeAuthStore) RevokeAllForUser(_ context.Context, userID string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	now := time.Now().UTC()
	for _, row := range f.tokens {
		if row.userID == userID && row.revokedAt == nil {
			row.revokedAt = &now
		}
	}
	return nil
}

func (f *fakeAuthStore) UpdatePasswordAndRevokeRefresh(_ context.Context, userID, newPasswordHash, newRefreshHash string, newRefreshExpires time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	u, ok := f.users[userID]
	if !ok {
		return store.ErrNotFound
	}
	if u.DisabledAt != nil {
		return store.ErrUserDisabled
	}
	u.PasswordHash = newPasswordHash
	u.HasPassword = newPasswordHash != ""
	f.users[userID] = u

	now := time.Now().UTC()
	for _, row := range f.tokens {
		if row.userID == userID && row.revokedAt == nil {
			row.revokedAt = &now
		}
	}
	f.tokens[newRefreshHash] = &fakeRefreshRow{userID: userID, expiresAt: newRefreshExpires}
	return nil
}

func (f *fakeAuthStore) CreatePasswordResetToken(_ context.Context, userID, tokenHash string, expires time.Time) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	now := time.Now().UTC()
	for _, row := range f.resetTokens {
		if row.userID == userID && row.usedAt == nil {
			row.usedAt = &now
		}
	}
	f.resetTokens[tokenHash] = &fakePasswordResetRow{userID: userID, expiresAt: expires}
	return nil
}

func (f *fakeAuthStore) ConsumePasswordResetAndUpdatePassword(_ context.Context, email, tokenHash, newPasswordHash string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()

	uid, ok := f.byEmail[strings.ToLower(email)]
	if !ok {
		return "", store.ErrTokenInvalid
	}
	u, ok := f.users[uid]
	if !ok {
		return "", store.ErrTokenInvalid
	}
	if u.DisabledAt != nil {
		return u.ID, store.ErrUserDisabled
	}
	if !u.HasPassword {
		return u.ID, store.ErrTokenInvalid
	}

	// Simula el token activo más reciente del usuario.
	var activeHash string
	var row *fakePasswordResetRow
	for hash, candidate := range f.resetTokens {
		if candidate.userID == u.ID && candidate.usedAt == nil {
			activeHash, row = hash, candidate
			break
		}
	}
	if row == nil {
		return "", store.ErrTokenInvalid
	}
	if row.attempts >= 5 {
		now := time.Now().UTC()
		row.usedAt = &now
		return u.ID, store.ErrResetLocked
	}
	if tokenHash != activeHash || time.Now().After(row.expiresAt) {
		row.attempts++
		if row.attempts >= 5 {
			now := time.Now().UTC()
			row.usedAt = &now
			return u.ID, store.ErrResetLocked
		}
		return u.ID, store.ErrTokenInvalid
	}

	now := time.Now().UTC()
	for _, item := range f.resetTokens {
		if item.userID == u.ID && item.usedAt == nil {
			item.usedAt = &now
		}
	}
	u.PasswordHash = newPasswordHash
	u.HasPassword = newPasswordHash != ""
	f.users[u.ID] = u

	for _, rt := range f.tokens {
		if rt.userID == u.ID && rt.revokedAt == nil {
			rt.revokedAt = &now
		}
	}
	return u.ID, nil
}

func (f *fakeAuthStore) DeleteUser(_ context.Context, userID, ipHash, authType string, _ bool) ([]string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	u, ok := f.users[userID]
	if !ok {
		return nil, store.ErrNotFound
	}
	for i := range f.audits {
		if f.audits[i].actorID == userID {
			f.audits[i].actorID = ""
		}
	}
	for h, row := range f.tokens {
		if row.userID == userID {
			delete(f.tokens, h)
		}
	}
	for k, uid := range f.identities {
		if uid == userID {
			delete(f.identities, k)
		}
	}
	delete(f.byEmail, strings.ToLower(u.Email))
	delete(f.users, userID)

	f.audits = append(f.audits, auditRecord{
		actorID:  "",
		action:   "user.account_deleted",
		resource: "user",
		ipHash:   ipHash,
		detail:   map[string]any{"auth_type": authType},
	})
	return nil, nil
}

func (f *fakeAuthStore) Audit(_ context.Context, actorID, action, resource, ipHash string, detail map[string]any) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.audits = append(f.audits, auditRecord{
		actorID:  actorID,
		action:   action,
		resource: resource,
		ipHash:   ipHash,
		detail:   detail,
	})
}

func (f *fakeAuthStore) activeTokenCount(userID string) int {
	f.mu.Lock()
	defer f.mu.Unlock()
	n := 0
	for _, tok := range f.tokens {
		if tok.userID == userID && tok.revokedAt == nil {
			n++
		}
	}
	return n
}

func newTestAuthServer(t *testing.T) (*Server, *fakeAuthStore, http.Handler) {
	t.Helper()
	cfg := config.Config{
		ServerAIEnabled: false,
		JWTSecret:       []byte("test-secret-with-at-least-32-bytes!"),
		AccessTTL:       15 * time.Minute,
		RefreshTTL:      30 * 24 * time.Hour,
	}
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	fake := newFakeAuthStore()
	srv := New(cfg, log, nil, nil, nil, nil)
	srv.authStore = fake
	srv.authRateLimit = nil
	return srv, fake, srv.Router()
}

func doJSON(h http.Handler, method, path, bearer string, body any) *httptest.ResponseRecorder {
	var r io.Reader
	if body != nil {
		raw, _ := json.Marshal(body)
		r = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, r)
	req.RemoteAddr = "203.0.113.42:54321"
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if bearer != "" {
		req.Header.Set("Authorization", "Bearer "+bearer)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestRegisterValidationAndAuditPIIFree(t *testing.T) {
	_, fake, h := newTestAuthServer(t)

	badCases := []struct {
		name string
		body map[string]string
		code string
	}{
		{"display name rechazado", map[string]string{"email": "Dr. Uno <a@mednexo.local>", "password": "password-valida-123"}, "invalid_email"},
		{"sin dominio con punto", map[string]string{"email": "medico@localhost", "password": "password-valida-123"}, "invalid_email"},
		{"password corta", map[string]string{"email": "ok@mednexo.local", "password": "corta"}, "weak_password"},
		{"password excesiva", map[string]string{"email": "ok@mednexo.local", "password": strings.Repeat("a", 129)}, "password_too_long"},
	}
	for _, tc := range badCases {
		t.Run(tc.name, func(t *testing.T) {
			rec := doJSON(h, http.MethodPost, "/v1/auth/register", "", tc.body)
			if rec.Code != http.StatusBadRequest {
				t.Fatalf("esperado 400, got %d (%s)", rec.Code, rec.Body.String())
			}
			if !strings.Contains(rec.Body.String(), tc.code) {
				t.Fatalf("esperado código %q en %s", tc.code, rec.Body.String())
			}
		})
	}

	// Registro válido.
	rec := doJSON(h, http.MethodPost, "/v1/auth/register", "", map[string]string{
		"email":    "  Medico@MedNexo.local ",
		"password": "clave-segura-1234",
	})
	if rec.Code != http.StatusCreated {
		t.Fatalf("esperado 201, got %d (%s)", rec.Code, rec.Body.String())
	}

	var resp struct {
		User   domain.User `json:"user"`
		Tokens tokenPair   `json:"tokens"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("decode register: %v", err)
	}
	if resp.User.Email != "medico@mednexo.local" || !resp.User.HasPassword {
		t.Fatalf("user inesperado: %+v", resp.User)
	}
	if resp.Tokens.AccessToken == "" || resp.Tokens.RefreshToken == "" {
		t.Fatalf("tokens vacíos: %+v", resp.Tokens)
	}

	// Email duplicado -> 409 email_taken.
	dup := doJSON(h, http.MethodPost, "/v1/auth/register", "", map[string]string{
		"email":    "medico@mednexo.local",
		"password": "otra-clave-segura-99",
	})
	if dup.Code != http.StatusConflict {
		t.Fatalf("esperado 409, got %d", dup.Code)
	}

	// Auditoría debe usar HMAC en ip_hash y cero PII.
	if len(fake.audits) != 1 {
		t.Fatalf("esperado 1 evento de auditoría, got %d", len(fake.audits))
	}
	ev := fake.audits[0]
	if ev.action != "user.register" {
		t.Fatalf("action = %q", ev.action)
	}
	if ev.ipHash == "" || ev.ipHash == "203.0.113.42" || strings.Contains(ev.ipHash, "203.0.113") {
		t.Fatalf("ip_hash expuso IP cruda o está vacío: %q", ev.ipHash)
	}
	rawDetail, _ := json.Marshal(ev.detail)
	if strings.Contains(string(rawDetail), "mednexo.local") || strings.Contains(string(rawDetail), "clave-segura") {
		t.Fatalf("detail de auditoría filtró PII: %s", string(rawDetail))
	}
}

func TestLoginPerAccountAndIPLockoutWithRotatedForwardedFor(t *testing.T) {
	srv, _, h := newTestAuthServer(t)
	srv.authRateLimit = nil
	// Aísla el límite estricto cuenta+IP del tope amplio por cuenta.
	srv.loginAccount = nil
	h = srv.Router()

	login := func(ip string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPost, "/v1/auth/login", strings.NewReader(
			`{"email":"victima@mednexo.local","password":"clave-incorrecta-123"}`,
		))
		req.RemoteAddr = ip + ":43210"
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-Forwarded-For", "198.51.100.77")
		req.Header.Set("X-Real-IP", "198.51.100.88")
		req.Header.Set("CF-Connecting-IP", "198.51.100.99")
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		return rec
	}

	for i := 0; i < 5; i++ {
		rec := login("203.0.113.10")
		if rec.Code != http.StatusUnauthorized {
			t.Fatalf("intento %d: esperado 401, got %d (%s)", i+1, rec.Code, rec.Body.String())
		}
	}

	// Las cabeceras falsas no cambian la IP: el 6.º intento desde la misma
	// conexión sigue bloqueado.
	blocked := login("203.0.113.10")
	if blocked.Code != http.StatusTooManyRequests {
		t.Fatalf("el 6.º intento debía bloquearse por cuenta+IP, got %d (%s)", blocked.Code, blocked.Body.String())
	}
	if blocked.Header().Get("Retry-After") == "" {
		t.Fatal("429 debía incluir Retry-After")
	}
}

func TestLoginBroadPerAccountCapWithRotatedIPs(t *testing.T) {
	srv, _, h := newTestAuthServer(t)
	srv.authRateLimit = nil
	// Aísla el tope amplio por cuenta del límite estricto cuenta+IP.
	srv.loginAccountIP = nil
	srv.loginAccount = ratelimit.NewLimiter(
		ratelimit.NewMemoryCounter(srv.cfg.JWTSecret), "test-login-account", 5, 15*time.Minute,
	)
	h = srv.Router()

	login := func(ip string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPost, "/v1/auth/login", strings.NewReader(
			`{"email":"victima@mednexo.local","password":"clave-incorrecta-123"}`,
		))
		req.RemoteAddr = ip + ":43210"
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		return rec
	}

	for i := 0; i < 5; i++ {
		rec := login(fmt.Sprintf("203.0.113.%d", i+10))
		if rec.Code != http.StatusUnauthorized {
			t.Fatalf("intento %d: esperado 401, got %d (%s)", i+1, rec.Code, rec.Body.String())
		}
	}

	blocked := login("203.0.113.200")
	if blocked.Code != http.StatusTooManyRequests {
		t.Fatalf("el 6.º intento desde otra IP debía topar por cuenta, got %d (%s)", blocked.Code, blocked.Body.String())
	}
	if blocked.Header().Get("Retry-After") == "" {
		t.Fatal("429 debía incluir Retry-After")
	}
}

func TestAuditIPHashIgnoresSpoofedForwardedHeaders(t *testing.T) {
	srv, fake, h := newTestAuthServer(t)
	srv.authRateLimit = nil
	srv.loginAccountIP = nil
	srv.loginAccount = nil
	h = srv.Router()

	for i := 0; i < 10; i++ {
		req := httptest.NewRequest(http.MethodPost, "/v1/auth/login", strings.NewReader(
			`{"email":"nadie@mednexo.local","password":"clave-incorrecta-123"}`,
		))
		req.RemoteAddr = "203.0.113.42:54321"
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-Forwarded-For", fmt.Sprintf("198.51.100.%d", i))
		req.Header.Set("X-Real-IP", fmt.Sprintf("192.0.2.%d", i))
		req.Header.Set("CF-Connecting-IP", fmt.Sprintf("203.0.113.%d", i))
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
	}

	want := hashAuditIP(srv.cfg.JWTSecret, "203.0.113.42")
	if want == "" {
		t.Fatal("hash esperado vacío")
	}
	if len(fake.audits) != 10 {
		t.Fatalf("esperados 10 eventos de auditoría, got %d", len(fake.audits))
	}
	for i, ev := range fake.audits {
		if ev.ipHash != want {
			t.Fatalf("evento %d: ip_hash cambió con cabeceras falsas: got %q want %q", i, ev.ipHash, want)
		}
	}
}

func TestRateLimitWithRotatedForwardedForUsesPeerIP(t *testing.T) {
	srv, _, _ := newTestAuthServer(t)
	srv.loginAccountIP = nil
	srv.loginAccount = nil
	srv.authRateLimit = httpx.RateLimit(1, 3)
	h := srv.Router()

	limited := 0
	for i := 0; i < 10; i++ {
		req := httptest.NewRequest(http.MethodPost, "/v1/auth/login", strings.NewReader(
			`{"email":"nadie@mednexo.local","password":"clave-incorrecta-123"}`,
		))
		req.RemoteAddr = "203.0.113.42:54321"
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-Forwarded-For", fmt.Sprintf("198.51.100.%d", i))
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code == http.StatusTooManyRequests {
			limited++
			if rec.Header().Get("Retry-After") == "" {
				t.Fatalf("petición %d: 429 sin Retry-After", i+1)
			}
		}
	}

	if limited < 7 {
		t.Fatalf("con 10 peticiones y burst 3 se esperaban >=7 bloqueos, got %d", limited)
	}
}

func TestLoginOAuthOnlyAndDisabledAccount(t *testing.T) {
	_, fake, h := newTestAuthServer(t)

	// Usuario OAuth-only (sin password_hash, futuro #53).
	fake.seedUser(domain.User{
		ID:          "00000000-0000-0000-0000-000000000099",
		Email:       "oauth@mednexo.local",
		HasPassword: false,
		CreatedAt:   time.Now().UTC(),
	})

	recOAuth := doJSON(h, http.MethodPost, "/v1/auth/login", "", map[string]string{
		"email":    "oauth@mednexo.local",
		"password": "cualquier-clave-1234",
	})
	if recOAuth.Code != http.StatusUnauthorized || !strings.Contains(recOAuth.Body.String(), "invalid_credentials") {
		t.Fatalf("cuenta OAuth-only debía devolver 401 invalid_credentials, got %d (%s)", recOAuth.Code, recOAuth.Body.String())
	}

	// Usuario con contraseña deshabilitado -> 403 account_disabled.
	hash, _ := authn.Hash("clave-segura-1234")
	disabledAt := time.Now().UTC()
	fake.seedUser(domain.User{
		ID:           "00000000-0000-0000-0000-000000000098",
		Email:        "bloqueado@mednexo.local",
		PasswordHash: hash,
		HasPassword:  true,
		CreatedAt:    time.Now().UTC(),
		DisabledAt:   &disabledAt,
	})

	recDisabled := doJSON(h, http.MethodPost, "/v1/auth/login", "", map[string]string{
		"email":    "bloqueado@mednexo.local",
		"password": "clave-segura-1234",
	})
	if recDisabled.Code != http.StatusForbidden || !strings.Contains(recDisabled.Body.String(), "account_disabled") {
		t.Fatalf("cuenta deshabilitada debía devolver 403 account_disabled, got %d (%s)", recDisabled.Code, recDisabled.Body.String())
	}
}

func TestRefreshRotationAndReuseDetection(t *testing.T) {
	_, fake, h := newTestAuthServer(t)

	reg := doJSON(h, http.MethodPost, "/v1/auth/register", "", map[string]string{
		"email":    "rotacion@mednexo.local",
		"password": "clave-segura-1234",
	})
	var first struct {
		User   domain.User `json:"user"`
		Tokens tokenPair   `json:"tokens"`
	}
	_ = json.Unmarshal(reg.Body.Bytes(), &first)

	// Rotación legítima.
	rot := doJSON(h, http.MethodPost, "/v1/auth/refresh", "", map[string]string{
		"refresh_token": first.Tokens.RefreshToken,
	})
	if rot.Code != http.StatusOK {
		t.Fatalf("refresh legítimo debía devolver 200, got %d (%s)", rot.Code, rot.Body.String())
	}
	var second tokenPair
	_ = json.Unmarshal(rot.Body.Bytes(), &second)
	if second.RefreshToken == "" || second.RefreshToken == first.Tokens.RefreshToken {
		t.Fatalf("refresh token no rotó: %+v", second)
	}

	// Reuso del refresh token viejo -> 401 y revocación de TODAS las sesiones activas.
	reuse := doJSON(h, http.MethodPost, "/v1/auth/refresh", "", map[string]string{
		"refresh_token": first.Tokens.RefreshToken,
	})
	if reuse.Code != http.StatusUnauthorized {
		t.Fatalf("reuso debía devolver 401, got %d", reuse.Code)
	}
	if active := fake.activeTokenCount(first.User.ID); active != 0 {
		t.Fatalf("reuso debía revocar todas las sesiones activas, quedaron %d", active)
	}

	// Incluso el segundo refresh token legítimo ya no debe servir tras la revocación global.
	afterReuse := doJSON(h, http.MethodPost, "/v1/auth/refresh", "", map[string]string{
		"refresh_token": second.RefreshToken,
	})
	if afterReuse.Code != http.StatusUnauthorized {
		t.Fatalf("token posterior al reuso debía estar revocado (401), got %d", afterReuse.Code)
	}

	foundReuseAudit := false
	for _, ev := range fake.audits {
		if ev.action == "user.refresh_reuse_detected" && ev.actorID == first.User.ID {
			foundReuseAudit = true
			break
		}
	}
	if !foundReuseAudit {
		t.Fatal("se esperaba evento de auditoría user.refresh_reuse_detected")
	}
}

func TestAuthenticateRejectsDisabledAndDeletedUsersImmediately(t *testing.T) {
	_, fake, h := newTestAuthServer(t)

	reg := doJSON(h, http.MethodPost, "/v1/auth/register", "", map[string]string{
		"email":    "activo@mednexo.local",
		"password": "clave-segura-1234",
	})
	var created struct {
		User   domain.User `json:"user"`
		Tokens tokenPair   `json:"tokens"`
	}
	_ = json.Unmarshal(reg.Body.Bytes(), &created)

	// /v1/me activo -> 200 con has_password=true.
	okMe := doJSON(h, http.MethodGet, "/v1/me", created.Tokens.AccessToken, nil)
	if okMe.Code != http.StatusOK {
		t.Fatalf("esperado 200 en /v1/me, got %d", okMe.Code)
	}
	var meBody map[string]any
	_ = json.Unmarshal(okMe.Body.Bytes(), &meBody)
	if meBody["has_password"] != true {
		t.Fatalf("esperado has_password=true en /v1/me, got %+v", meBody)
	}

	// Usuario deshabilitado -> 403 inmediato en /v1/me y /v1/auth/refresh.
	fake.disableUser(created.User.ID)
	disMe := doJSON(h, http.MethodGet, "/v1/me", created.Tokens.AccessToken, nil)
	if disMe.Code != http.StatusForbidden {
		t.Fatalf("esperado 403 tras deshabilitar cuenta, got %d", disMe.Code)
	}
	disRef := doJSON(h, http.MethodPost, "/v1/auth/refresh", "", map[string]string{
		"refresh_token": created.Tokens.RefreshToken,
	})
	if disRef.Code != http.StatusForbidden {
		t.Fatalf("esperado 403 en refresh tras deshabilitar cuenta, got %d", disRef.Code)
	}

	// Usuario eliminado -> 401 inmediato.
	fake.deleteUserDirect(created.User.ID)
	delMe := doJSON(h, http.MethodGet, "/v1/me", created.Tokens.AccessToken, nil)
	if delMe.Code != http.StatusUnauthorized {
		t.Fatalf("esperado 401 tras borrar cuenta, got %d", delMe.Code)
	}
}
