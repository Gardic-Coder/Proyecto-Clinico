package worker

import (
	"context"
	"log/slog"
	"time"

	"github.com/hibiken/asynq"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/blob"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

// Run arranca dos servidores asynq con concurrencia separada. La concurrencia es
// lo que realmente consume RAM: ASR siempre 1.
func Run(ctx context.Context, redisAddr string, st *store.Store, bl *blob.Store, ai *aiclient.Client, log *slog.Logger, mappingKey []byte) error {
	h := NewHandler(st, bl, ai, log, mappingKey)
	mux := asynq.NewServeMux()
	mux.HandleFunc("job:process", h.Process)

	ocrServer := asynq.NewServer(asynq.RedisClientOpt{Addr: redisAddr}, asynq.Config{
		Concurrency: 2,
		Queues:      map[string]int{"ocr": 1},
	})
	asrServer := asynq.NewServer(asynq.RedisClientOpt{Addr: redisAddr}, asynq.Config{
		Concurrency: 1,
		Queues:      map[string]int{"asr": 1},
	})

	errCh := make(chan error, 2)
	go func() { errCh <- ocrServer.Run(mux) }()
	go func() { errCh <- asrServer.Run(mux) }()
	go purgeLoop(ctx, st, bl, log)

	select {
	case <-ctx.Done():
		ocrServer.Shutdown()
		asrServer.Shutdown()
		return nil
	case err := <-errCh:
		return err
	}
}

func purgeLoop(ctx context.Context, st *store.Store, bl *blob.Store, log *slog.Logger) {
	ticker := time.NewTicker(10 * time.Minute)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			keys, err := st.PurgeExpired(ctx)
			if err != nil {
				log.Warn("purge falló", "error", err)
				continue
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
	}
}
