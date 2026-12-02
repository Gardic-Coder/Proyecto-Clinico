package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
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
		queue = asynq.NewClient(asynq.RedisClientOpt{Addr: cfg.RedisAddr})
		defer queue.Close()
	}

	st := store.New(pool)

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

func healthcheck() int {
	client := &http.Client{Timeout: 3 * time.Second}
	resp, err := client.Get("http://127.0.0.1:8080/healthz")
	if err != nil {
		return 1
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return 1
	}
	return 0
}
