package httpapi

import (
	"context"
	"crypto/subtle"
	"log/slog"
	"net"
	"net/http"
	"strings"
	"sync/atomic"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"
	"github.com/hibiken/asynq"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/aiops"
	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/media"
	"github.com/proyectoclinico/mednexo/apps/api/internal/piigateway"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/blob"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/mailer"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/ratelimit"
	"github.com/proyectoclinico/mednexo/apps/api/internal/quotas"
	"github.com/proyectoclinico/mednexo/apps/api/internal/rag"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

// AuthStore desacopla los handlers de autenticación y ciclo de vida de cuenta
// respecto a Postgres, facilitando pruebas unitarias y la futura integración OAuth (#53).
type AuthStore interface {
	CreateUser(ctx context.Context, email, passwordHash string) (domain.User, error)
	FindOrCreateOAuthUser(ctx context.Context, provider, subject, email string) (domain.User, bool, error)
	UserByEmail(ctx context.Context, email string) (domain.User, error)
	UserByID(ctx context.Context, id string) (domain.User, error)
	CreateRefresh(ctx context.Context, userID, tokenHash string, expires time.Time) error
	RotateRefresh(ctx context.Context, oldHash, newHash string, expires time.Time) (string, error)
	RevokeRefresh(ctx context.Context, hash string) error
	RevokeAllForUser(ctx context.Context, userID string) error
	UpdatePasswordAndRevokeRefresh(ctx context.Context, userID, newPasswordHash, newRefreshHash string, newRefreshExpires time.Time) error
	CreatePasswordResetToken(ctx context.Context, userID, tokenHash string, expires time.Time) error
	ConsumePasswordResetAndUpdatePassword(ctx context.Context, email, tokenHash, newPasswordHash string) (string, error)
	DeleteUser(ctx context.Context, userID, ipHash, authType string, collectJobObjects bool) ([]string, error)
	Audit(ctx context.Context, actorID, action, resource, ipHash string, detail map[string]any)
}

var _ AuthStore = (*store.Store)(nil)

// JobStore desacopla los handlers de jobs respecto a Postgres para pruebas unitarias (#134).
type JobStore interface {
	CreateJob(ctx context.Context, j domain.Job) error
	SetJobStatus(ctx context.Context, id string, status domain.JobStatus, errMsg string) error
	JobByIDForUser(ctx context.Context, id, userID string) (domain.Job, error)
	DeleteJob(ctx context.Context, id, userID string) (string, error)
	Mapping(ctx context.Context, jobID string) ([]byte, error)
}

var _ JobStore = (*store.Store)(nil)

type Server struct {
	cfg                    config.Config
	log                    *slog.Logger
	store                  *store.Store
	authStore              AuthStore
	jobStore               JobStore
	telemetryStore         TelemetryStore
	syncStore              SyncStore
	opsStore               OpsMetricsStore
	syncMaxBytes           int64
	syncMaxEntities        int
	jwtKeys                *authn.JWTKeyRing
	googleVerifier         authn.OAuthVerifier
	oauthChallenges        *OAuthChallengeStore
	sessions               *SessionTracker
	mailer                 mailer.Mailer
	blob                   *blob.Store
	queue                  *asynq.Client
	ai                     *aiclient.Client
	piiGateway             *piigateway.Gateway
	quotas                 *quotas.Manager
	aiOps                  *aiops.Tracker
	ragService             *rag.Service
	llmClient              LLMCompleter
	mediaJobs              *media.EphemeralStore
	mediaTranscoder        media.AudioTranscoder
	mediaASREngine         media.ASREngine
	mediaOCREngine         media.OCREngine
	aiKillSwitch           atomic.Bool
	authRateLimit          func(http.Handler) http.Handler
	oauthRateLimit         func(http.Handler) http.Handler
	passwordResetRateLimit func(http.Handler) http.Handler
	telemetryRateLimit     func(http.Handler) http.Handler
	syncRateLimit          func(http.Handler) http.Handler
	loginAccountIP         *ratelimit.Limiter
	loginAccount           *ratelimit.Limiter
	resetRequestAttempts   *ratelimit.Limiter
	resetConfirmAttempts   *ratelimit.Limiter
}

// Límites de autenticación (#123). Los contadores viven en Postgres para que
// todas las réplicas compartan el mismo estado; Redis se evalúa en el ADR 0013.
const (
	authIPLimit          = 30
	authIPWindow         = time.Minute
	oauthIPLimit         = 20
	oauthIPWindow        = time.Minute
	resetIPLimit         = 20
	resetIPWindow        = 15 * time.Minute
	telemetryIPLimit     = 60
	telemetryIPWindow    = time.Minute
	syncIPLimit          = 120
	syncIPWindow         = time.Minute
	loginAccountIPLimit  = 5
	loginAccountIPWindow = 15 * time.Minute
	// Tope amplio por cuenta: frena un ataque distribuido sin permitir que un
	// solo atacante bloquee la cuenta de un usuario legítimo.
	loginAccountLimit         = 50
	loginAccountWindow        = 15 * time.Minute
	resetRequestAccountLimit  = 5
	resetRequestAccountWindow = 15 * time.Minute
	// Tope por cuenta para confirmaciones fallidas: complementa el contador
	// atómico por token (>5 fallos invalidan el token) cuando se piden tokens
	// nuevos para seguir probando.
	resetConfirmAccountLimit  = 10
	resetConfirmAccountWindow = 15 * time.Minute
)

func New(cfg config.Config, log *slog.Logger, st *store.Store, bl *blob.Store, q *asynq.Client, ai *aiclient.Client) *Server {
	var (
		authSt      AuthStore
		jobSt       JobStore
		telemetrySt TelemetryStore
		syncSt      SyncStore
		opsSt       OpsMetricsStore
		googleVer   authn.OAuthVerifier
	)
	if st != nil {
		authSt = st
		jobSt = st
		telemetrySt = st
		syncSt = st
		opsSt = st
	}
	if cfg.GoogleOAuthEnabled() {
		googleVer = authn.NewGoogleVerifier(cfg.GoogleOAuthClientIDs)
	}
	// Postgres es el backend compartido del rate limiting en el MVP. En pruebas
	// unitarias sin store se usa un contador en memoria con la misma semántica.
	var counter ratelimit.Counter = ratelimit.NewMemoryCounter(cfg.JWTSecret)
	if st != nil {
		counter = ratelimit.NewPostgresCounter(st.Pool(), cfg.JWTSecret)
	}
	var jwtKeys *authn.JWTKeyRing
	if len(cfg.JWTSecret) > 0 {
		var prev map[string][]byte
		if len(cfg.JWTSecretPrevious) > 0 {
			pkid := cfg.JWTPreviousKeyID
			if pkid == "" {
				pkid = "v0"
			}
			prev = map[string][]byte{pkid: cfg.JWTSecretPrevious}
		}
		if kr, err := authn.NewJWTKeyRing(cfg.JWTKeyID, cfg.JWTSecret, prev); err == nil {
			jwtKeys = kr
		}
	}
	srv := &Server{
		cfg:                    cfg,
		log:                    log,
		store:                  st,
		authStore:              authSt,
		jobStore:               jobSt,
		telemetryStore:         telemetrySt,
		syncStore:              syncSt,
		opsStore:               opsSt,
		jwtKeys:                jwtKeys,
		googleVerifier:         googleVer,
		oauthChallenges:        NewOAuthChallengeStore(oauthChallengeTTL),
		sessions:               NewSessionTracker(),
		mailer:                 mailer.NewFromConfig(cfg.Mail),
		blob:                   bl,
		queue:                  q,
		ai:                     ai,
		piiGateway:             piigateway.New(nil),
		quotas:                 quotas.NewManager(0),
		authRateLimit:          httpx.SharedRateLimit(counter, "auth-ip", authIPLimit, authIPWindow, cfg.TrustedProxies),
		oauthRateLimit:         httpx.SharedRateLimit(counter, "oauth-ip", oauthIPLimit, oauthIPWindow, cfg.TrustedProxies),
		passwordResetRateLimit: httpx.SharedRateLimit(counter, "reset-ip", resetIPLimit, resetIPWindow, cfg.TrustedProxies),
		telemetryRateLimit:     httpx.SharedRateLimit(counter, "telemetry-ip", telemetryIPLimit, telemetryIPWindow, cfg.TrustedProxies),
		syncRateLimit:          httpx.SharedRateLimit(counter, "sync-ip", syncIPLimit, syncIPWindow, cfg.TrustedProxies),
		loginAccountIP:         ratelimit.NewLimiter(counter, "login-account-ip", loginAccountIPLimit, loginAccountIPWindow),
		loginAccount:           ratelimit.NewLimiter(counter, "login-account", loginAccountLimit, loginAccountWindow),
		resetRequestAttempts:   ratelimit.NewLimiter(counter, "reset-request-account", resetRequestAccountLimit, resetRequestAccountWindow),
		resetConfirmAttempts:   ratelimit.NewLimiter(counter, "reset-confirm-account", resetConfirmAccountLimit, resetConfirmAccountWindow),
	}
	srv.aiKillSwitch.Store(cfg.ServerAIKillSwitch)
	return srv
}

// SetServerAIKillSwitch activa o desactiva el kill switch remoto de IA de servidor (#142 / #232).
func (s *Server) SetServerAIKillSwitch(active bool) {
	s.aiKillSwitch.Store(active)
}

func (s *Server) isServerAIKilled() bool {
	return s.aiKillSwitch.Load()
}

func (s *Server) serverAIActive() bool {
	return s.cfg.ServerAIEnabled && !s.aiKillSwitch.Load() && s.blob != nil && s.queue != nil && s.ai != nil
}

func (s *Server) Router() http.Handler {
	r := chi.NewRouter()
	r.Use(middleware.RequestID)
	// No usamos middleware.RealIP: reescribe RemoteAddr con cabeceras que el
	// cliente puede falsificar. La IP se resuelve en httpx.ClientIPWithProxies
	// solo si la conexión inmediata pertenece a TRUSTED_PROXIES.
	r.Use(httpx.Recover(s.log))
	r.Use(httpx.SecurityHeaders)
	r.Use(httpx.LogWithIPSecretWithProxies(s.log, s.cfg.JWTSecret, s.cfg.TrustedProxies))
	r.Use(httpx.CORS(s.cfg.CORSAllowedOrigins))
	r.Use(httpx.RateLimitWithProxies(20, 40, s.cfg.TrustedProxies))

	r.Get("/healthz", func(w http.ResponseWriter, r *http.Request) {
		httpx.JSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})
	r.Get("/readyz", s.readyz)
	r.Get("/privacy", s.privacy)

	r.Route("/v1", func(r chi.Router) {
		r.Use(httpx.NoStore)
		r.Get("/auth/providers", s.authProviders)
		r.Group(func(r chi.Router) {
			if s.authRateLimit != nil {
				r.Use(s.authRateLimit)
			}
			r.Post("/auth/register", s.register)
			r.Post("/auth/login", s.login)
			r.Post("/auth/refresh", s.refresh)
		})
		r.Group(func(r chi.Router) {
			if s.oauthRateLimit != nil {
				r.Use(s.oauthRateLimit)
			}
			r.Post("/auth/oauth/google/challenge", s.oauthGoogleChallenge)
			r.Post("/auth/oauth/google", s.oauthGoogle)
		})
		r.Group(func(r chi.Router) {
			if s.passwordResetRateLimit != nil {
				r.Use(s.passwordResetRateLimit)
			}
			r.Post("/auth/password-reset/request", s.requestPasswordReset)
			r.Post("/auth/password-reset/confirm", s.confirmPasswordReset)
		})
		r.Post("/auth/logout", s.logout)
		r.Get("/ops/dashboard", s.opsDashboard)
		r.Get("/ops/ai/metrics", s.opsAIMetrics)
		r.Post("/ops/ai/kill-switch", s.opsSetKillSwitch)

		r.Group(func(r chi.Router) {
			r.Use(s.authenticate)
			r.Use(s.csrfMiddleware)
			r.Get("/me", s.me)
			r.Delete("/me", s.deleteAccount)
			r.Post("/auth/change-password", s.changePassword)
			r.Post("/auth/logout-all", s.logoutAll)
			r.Get("/auth/sessions", s.listSessions)
			r.Get("/capabilities", s.capabilities)
			r.Get("/dlc/catalog", s.dlcCatalog)
			r.Get("/dlc/{version}/files/{artifactId}", s.dlcDownloadArtifact)
			r.Get("/ai/quotas", s.getAIQuotas)
			r.Post("/ai/gateway/verify", s.piiGatewayVerify)
			r.Post("/ai/rag/search", s.ragSearch)
			r.Post("/ai/rag/query", s.ragClinicalQuery)
			r.Post("/ai/map-template", s.mapTemplateToSpans)
			r.Post("/ai/media/asr", s.pwaMediaASR)
			r.Post("/ai/media/ocr", s.pwaMediaOCR)
			r.Get("/ai/media/jobs/{id}", s.pwaMediaFetchJob)
			r.Group(func(r chi.Router) {
				if s.syncRateLimit != nil {
					r.Use(s.syncRateLimit)
				}
				r.Get("/sync/entities", s.listSyncEntities)
				r.Put("/sync/entities/{type}/{id}", s.putSyncEntity)
				r.Get("/sync/entities/{type}/{id}", s.getSyncEntity)
				r.Delete("/sync/entities/{type}/{id}", s.deleteSyncEntity)
			})
			r.Group(func(r chi.Router) {
				if s.telemetryRateLimit != nil {
					r.Use(s.telemetryRateLimit)
				}
				r.Post("/telemetry/events", s.ingestTelemetryEvents)
				r.Post("/telemetry/errors", s.ingestTelemetryError)
			})
			// En MVP (SERVER_AI_ENABLED=false) las rutas de IA de servidor permanecen apagadas.
			if s.serverAIActive() {
				r.Post("/deid/scan", s.deidScan)
				r.Post("/jobs", s.createJob)
				r.Get("/jobs/{id}", s.getJob)
				r.Delete("/jobs/{id}", s.deleteJob)
			}
		})
	})
	return r
}

func (s *Server) readyzAllowsTopology(r *http.Request) bool {
	if s.cfg.ReadyzToken != "" {
		provided := strings.TrimSpace(r.Header.Get("X-Readyz-Token"))
		if len(provided) == len(s.cfg.ReadyzToken) &&
			subtle.ConstantTimeCompare([]byte(provided), []byte(s.cfg.ReadyzToken)) == 1 {
			return true
		}
	}
	// Permite detalle únicamente en loopback local (smoke checks de deploy.sh),
	// nunca desde tráfico externo sin X-Readyz-Token (#131 / SEC-10).
	ip := net.ParseIP(httpx.ClientIPWithProxies(r, s.cfg.TrustedProxies))
	return ip != nil && ip.IsLoopback()
}

func (s *Server) readyz(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	checks := map[string]string{}
	status := http.StatusOK

	if s.store == nil || s.store.Pool().Ping(ctx) != nil {
		checks["postgres"] = "down"
		status = http.StatusServiceUnavailable
	} else {
		checks["postgres"] = "ok"
	}

	if !s.readyzAllowsTopology(r) {
		state := "ok"
		if status != http.StatusOK {
			state = "down"
		}
		httpx.JSON(w, status, map[string]string{"status": state})
		return
	}

	if !s.serverAIActive() {
		checks["server_ai"] = "disabled"
		httpx.JSON(w, status, map[string]any{
			"mode":          "mvp",
			"status":        checks,
			"ram_budget_mb": 640,
		})
		return
	}

	if err := s.blob.Healthy(ctx); err != nil {
		checks["s3"] = "down"
		status = http.StatusServiceUnavailable
	} else {
		checks["s3"] = "ok"
	}
	if s.cfg.AI.OCRURL == "" {
		checks["ai_ocr"] = "disabled"
	} else if err := s.ai.Healthy(ctx, s.cfg.AI.OCRURL); err != nil {
		checks["ai_ocr"] = "down"
	} else {
		checks["ai_ocr"] = "ok"
	}
	if s.cfg.AI.ASRURL == "" {
		checks["ai_asr"] = "disabled"
	} else if err := s.ai.Healthy(ctx, s.cfg.AI.ASRURL); err != nil {
		checks["ai_asr"] = "down"
	} else {
		checks["ai_asr"] = "ok"
	}
	if s.cfg.AI.DeIDURL == "" {
		checks["ai_deid"] = "disabled"
	} else if err := s.ai.Healthy(ctx, s.cfg.AI.DeIDURL); err != nil {
		checks["ai_deid"] = "down"
	} else {
		checks["ai_deid"] = "ok"
	}

	httpx.JSON(w, status, map[string]any{
		"mode":          "server-ai",
		"status":        checks,
		"ram_budget_mb": 4096,
	})
}

type capabilityState struct {
	Enabled bool `json:"enabled"`
	Healthy bool `json:"healthy"`
}

func (s *Server) capabilities(w http.ResponseWriter, r *http.Request) {
	dlcState := capabilityState{Enabled: s.dlcAvailable(), Healthy: s.dlcAvailable()}
	if !s.serverAIActive() {
		disabled := capabilityState{Enabled: false, Healthy: false}
		httpx.JSON(w, http.StatusOK, map[string]capabilityState{
			"ocr":  disabled,
			"asr":  disabled,
			"deid": disabled,
			"dlc":  dlcState,
		})
		return
	}
	ctx := r.Context()
	check := func(url string) capabilityState {
		if url == "" {
			return capabilityState{Enabled: false, Healthy: false}
		}
		return capabilityState{Enabled: true, Healthy: s.ai.Healthy(ctx, url) == nil}
	}
	httpx.JSON(w, http.StatusOK, map[string]capabilityState{
		"ocr":  check(s.cfg.AI.OCRURL),
		"asr":  check(s.cfg.AI.ASRURL),
		"deid": check(s.cfg.AI.DeIDURL),
		"dlc":  dlcState,
	})
}

type ctxKey string

const (
	authUserKey   ctxKey = "auth_user"
	authClaimsKey ctxKey = "auth_claims"
)

func authUser(ctx context.Context) domain.User {
	v, _ := ctx.Value(authUserKey).(domain.User)
	return v
}

func authClaims(ctx context.Context) authn.Claims {
	v, _ := ctx.Value(authClaimsKey).(authn.Claims)
	return v
}

func userID(ctx context.Context) string {
	return authUser(ctx).ID
}

func withAuth(ctx context.Context, user domain.User, claims authn.Claims) context.Context {
	ctx = context.WithValue(ctx, authUserKey, user)
	return context.WithValue(ctx, authClaimsKey, claims)
}
