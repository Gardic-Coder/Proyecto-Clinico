package worker

import (
	"context"
	"crypto/tls"
	"log/slog"
	"time"

	"github.com/hibiken/asynq"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/blob"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

// PurgeStore abstrae la purga periódica de jobs/mappings vencidos (#134).
type PurgeStore interface {
	PurgeExpired(ctx context.Context) ([]string, error)
}

// BlobDeleter abstrae el borrado de artefactos temporales expirados.
type BlobDeleter interface {
	Delete(ctx context.Context, key string) error
}

// Run arranca dos servidores asynq con concurrencia separada. La concurrencia es
// lo que realmente consume RAM: ASR siempre 1.
func Run(ctx context.Context, redisAddr string, st *store.Store, bl *blob.Store, ai *aiclient.Client, log *slog.Logger, mappingKey []byte) error {
	return RunWithRedisOptions(ctx, redisAddr, "", nil, st, bl, ai, log, mappingKey)
}

// RunWithRedisOptions arranca el worker con autenticación (`requirepass`) y TLS
// obligatorios fuera de desarrollo (#137 / SEC-16).
func RunWithRedisOptions(ctx context.Context, redisAddr, redisPassword string, tlsCfg *tls.Config, st *store.Store, bl *blob.Store, ai *aiclient.Client, log *slog.Logger, mappingKey []byte) error {
	h := NewHandler(st, bl, ai, log, mappingKey)
	mux := asynq.NewServeMux()
	mux.HandleFunc("job:process", h.Process)

	redisOpt := asynq.RedisClientOpt{
		Addr:      redisAddr,
		Password:  redisPassword,
		TLSConfig: tlsCfg,
	}
	ocrServer := asynq.NewServer(redisOpt, asynq.Config{
		Concurrency: 2,
		Queues:      map[string]int{"ocr": 1},
	})
	asrServer := asynq.NewServer(redisOpt, asynq.Config{
		Concurrency: 1,
		Queues:      map[string]int{"asr": 1},
	})

	errCh := make(chan error, 2)
	go func() { errCh <- ocrServer.Run(mux) }()
	go func() { errCh <- asrServer.Run(mux) }()
	go purgeLoop(ctx, st, bl, log, 10*time.Minute)

	select {
	case <-ctx.Done():
		ocrServer.Shutdown()
		asrServer.Shutdown()
		return nil
	case err := <-errCh:
		return err
	}
}

func purgeLoop(ctx context.Context, st PurgeStore, bl BlobDeleter, log *slog.Logger, interval time.Duration) {
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			runPurgeOnce(ctx, st, bl, log)
		}
	}
}

func runPurgeOnce(ctx context.Context, st PurgeStore, bl BlobDeleter, log *slog.Logger) {
	keys, err := st.PurgeExpired(ctx)
	if err != nil {
		log.Warn("purge falló", "error", err)
		return
	}
	for _, k := range keys {
		if err := bl.Delete(ctx, k); err != nil {
			log.Warn("no se pudo borrar artefacto", "error", err)
		}
	}
	if len(keys) > 0 {
		log.Info("artefactos purgados", "count", len(keys))
	}
}
