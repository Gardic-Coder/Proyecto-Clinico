package httpapi

import (
	"context"
	"log/slog"
	"net/http"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"
	"github.com/hibiken/asynq"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/blob"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

type Server struct {
	cfg   config.Config
	log   *slog.Logger
	store *store.Store
	blob  *blob.Store
	queue *asynq.Client
	ai    *aiclient.Client
}

func New(cfg config.Config, log *slog.Logger, st *store.Store, bl *blob.Store, q *asynq.Client, ai *aiclient.Client) *Server {
	return &Server{cfg: cfg, log: log, store: st, blob: bl, queue: q, ai: ai}
}

func (s *Server) Router() http.Handler {
	r := chi.NewRouter()
	r.Use(middleware.RequestID)
	r.Use(middleware.RealIP)
	r.Use(httpx.Recover(s.log))
	r.Use(httpx.Log(s.log))
	r.Use(httpx.CORS(nil))
	r.Use(httpx.RateLimit(20, 40))

	r.Get("/healthz", func(w http.ResponseWriter, r *http.Request) {
		httpx.JSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})
	r.Get("/readyz", s.readyz)

	r.Route("/v1", func(r chi.Router) {
		r.Post("/auth/register", s.register)
		r.Post("/auth/login", s.login)
		r.Post("/auth/refresh", s.refresh)
		r.Post("/auth/logout", s.logout)

		r.Group(func(r chi.Router) {
			r.Use(s.authenticate)
			r.Get("/me", s.me)
			r.Get("/capabilities", s.capabilities)
			r.Post("/deid/scan", s.deidScan)
			r.Post("/jobs", s.createJob)
			r.Get("/jobs/{id}", s.getJob)
			r.Delete("/jobs/{id}", s.deleteJob)
		})
	})
	return r
}

func (s *Server) readyz(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	checks := map[string]string{}
	status := http.StatusOK

	if err := s.store.Pool().Ping(ctx); err != nil {
		checks["postgres"] = "down"
		status = http.StatusServiceUnavailable
	} else {
		checks["postgres"] = "ok"
	}
	if err := s.blob.Healthy(ctx); err != nil {
		checks["minio"] = "down"
		status = http.StatusServiceUnavailable
	} else {
		checks["minio"] = "ok"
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

	httpx.JSON(w, status, map[string]any{"status": checks, "ram_budget_mb": 4096})
}

type capabilityState struct {
	Enabled bool `json:"enabled"`
	Healthy bool `json:"healthy"`
}

func (s *Server) capabilities(w http.ResponseWriter, r *http.Request) {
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
	})
}

type ctxKey string

const userIDKey ctxKey = "user_id"

func userID(ctx context.Context) string {
	v, _ := ctx.Value(userIDKey).(string)
	return v
}

func withUser(ctx context.Context, uid string) context.Context {
	return context.WithValue(ctx, userIDKey, uid)
}
