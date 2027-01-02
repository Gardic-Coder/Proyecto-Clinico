package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/hibiken/asynq"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/httpapi"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/blob"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/db"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/logx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
	"github.com/proyectoclinico/mednexo/apps/api/migrations"
)

func main() {
	if len(os.Args) > 1 && os.Args[1] == "-healthcheck" {
		os.Exit(healthcheck())
	}
	if err := run(); err != nil {
		slog.Error("fatal", "error", err)
		os.Exit(1)
	}
}

func run() error {
	cfg, err := config.Load()
	if err != nil {
		return err
	}
	log := logx.New("api")

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	pool, err := db.Open(ctx, cfg.DatabaseURL)
	if err != nil {
		return err
	}
	defer pool.Close()

	if err := db.Migrate(ctx, pool, migrations.CoreFS()); err != nil {
		return fmt.Errorf("migraciones core: %w", err)
	}

	var (
		bl    *blob.Store
		ai    *aiclient.Client
		queue *asynq.Client
	)
	if cfg.ServerAIEnabled {
		if err := db.Migrate(ctx, pool, migrations.ServerAIFS()); err != nil {
			return fmt.Errorf("migraciones server_ai: %w", err)
		}
		bl, err = blob.New(cfg.MinIO.Endpoint, cfg.MinIO.AccessKey, cfg.MinIO.SecretKey, cfg.MinIO.Bucket, cfg.MinIO.UseSSL)
		if err != nil {
			return err
		}
		if err := bl.Ensure(ctx); err != nil {
			return err
		}
		ai = aiclient.New(cfg.AI.OCRURL, cfg.AI.ASRURL, cfg.AI.DeIDURL, cfg.AI.Token)
		queue = asynq.NewClient(asynq.RedisClientOpt{
			Addr:      cfg.RedisAddr,
			Password:  cfg.RedisPassword,
			TLSConfig: cfg.RedisTLSConfig(),
		})
		defer queue.Close()
	}

	st := store.New(pool)

	// Purga periódica de telemetría conforme a ADR 0007 (90 d eventos, 60 d errores).
	go runTelemetryPurge(ctx, log, st)

	srv := &http.Server{
		Addr:              cfg.Addr,
		Handler:           httpapi.New(cfg, log, st, bl, queue, ai).Router(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       5 * time.Minute,
		WriteTimeout:      5 * time.Minute,
		IdleTimeout:       90 * time.Second,
	}

	mode := "mvp"
	if cfg.ServerAIEnabled {
		mode = "server-ai"
	}

	errCh := make(chan error, 1)
	go func() {
		log.Info("api escuchando", "addr", cfg.Addr, "mode", mode, "server_ai", cfg.ServerAIEnabled)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
	}()

	select {
	case <-ctx.Done():
		log.Info("apagando")
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		return srv.Shutdown(shutdownCtx)
	case err := <-errCh:
		return err
	}
}

func runTelemetryPurge(ctx context.Context, log *slog.Logger, st *store.Store) {
	const (
		eventsRetention = 90 * 24 * time.Hour
		errorsRetention = 60 * 24 * time.Hour
		purgeInterval   = 6 * time.Hour
	)
	purgeOnce := func() {
		pCtx, cancel := context.WithTimeout(ctx, 30*time.Second)
		defer cancel()
		ev, er, err := st.PurgeExpiredTelemetry(pCtx, eventsRetention, errorsRetention)
		if err != nil {
			if ctx.Err() == nil {
				log.Warn("telemetry purge failed", "error", err)
			}
			return
		}
		if ev > 0 || er > 0 {
			log.Info("telemetry purged", "events_deleted", ev, "errors_deleted", er)
		}
	}
	purgeOnce()
	ticker := time.NewTicker(purgeInterval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			purgeOnce()
		}
	}
}

func healthcheck() int {
	addr := strings.TrimSpace(os.Getenv("API_ADDR"))
	if addr == "" {
		addr = ":8080"
	}
	host, port, err := net.SplitHostPort(addr)
	if err != nil || port == "" {
		port = "8080"
	}
	if host == "" || host == "0.0.0.0" || host == "::" {
		host = "127.0.0.1"
	}
	client := &http.Client{Timeout: 3 * time.Second}
	// #nosec G704 -- healthcheck local contra el propio puerto de escucha del servidor.
	resp, err := client.Get("http://" + net.JoinHostPort(host, port) + "/healthz")
	if err != nil {
		return 1
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return 1
	}
	return 0
}
