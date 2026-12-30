package main

import (
	"context"
	"fmt"
	"log/slog"
	"os"
	"os/signal"
	"syscall"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/blob"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/db"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/logx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
	"github.com/proyectoclinico/mednexo/apps/api/internal/worker"
)

func main() {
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
	if !cfg.ServerAIEnabled {
		return fmt.Errorf("worker requiere SERVER_AI_ENABLED=true (ver docs/adr/0008-recorte-backend-mvp.md)")
	}
	log := logx.New("worker")

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	pool, err := db.Open(ctx, cfg.DatabaseURL)
	if err != nil {
		return err
	}
	defer pool.Close()

	bl, err := blob.New(cfg.MinIO.Endpoint, cfg.MinIO.AccessKey, cfg.MinIO.SecretKey, cfg.MinIO.Bucket, cfg.MinIO.UseSSL)
	if err != nil {
		return err
	}
	if err := bl.Ensure(ctx); err != nil {
		return err
	}

	ai := aiclient.New(cfg.AI.OCRURL, cfg.AI.ASRURL, cfg.AI.DeIDURL, cfg.AI.Token)
	log.Info("worker iniciado", "redis", cfg.RedisAddr, "redis_tls", cfg.RedisTLS)
	if err := worker.RunWithRedisOptions(ctx, cfg.RedisAddr, cfg.RedisPassword, cfg.RedisTLSConfig(), store.New(pool), bl, ai, log, cfg.MappingKey); err != nil {
		return fmt.Errorf("worker: %w", err)
	}
	return nil
}
