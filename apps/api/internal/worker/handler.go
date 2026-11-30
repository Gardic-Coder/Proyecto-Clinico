package worker

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"strings"
	"time"

	"github.com/hibiken/asynq"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/blob"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/cryptox"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

type Handler struct {
	store      *store.Store
	blob       *blob.Store
	ai         *aiclient.Client
	log        *slog.Logger
	mappingKey []byte
}

func NewHandler(st *store.Store, bl *blob.Store, ai *aiclient.Client, log *slog.Logger, mappingKey []byte) *Handler {
	return &Handler{store: st, blob: bl, ai: ai, log: log, mappingKey: mappingKey}
}

type aiMeta struct {
	Model     string `json:"model"`
	Version   string `json:"version"`
	LatencyMS int    `json:"latency_ms"`
}

func (h *Handler) Process(ctx context.Context, t *asynq.Task) error {
	var payload struct {
		JobID string `json:"job_id"`
	}
	if err := json.Unmarshal(t.Payload(), &payload); err != nil {
		return fmt.Errorf("payload inválido: %w", err)
	}

	job, err := h.store.JobByID(ctx, payload.JobID)
	if err != nil {
		h.log.Warn("job inexistente", "job_id", payload.JobID)
		return nil
	}
	if job.Status != domain.StatusQueued {
		return nil
	}
	_ = h.store.SetJobStatus(ctx, job.ID, domain.StatusProcessing, "")

	start := time.Now()
	result, model, version, err := h.run(ctx, job)
	if err != nil {
		// No reintentamos: ASR es caro y el cliente puede reenviar el archivo.
		h.log.Error("job failed", "job_id", job.ID, "kind", string(job.Kind), "error", err)
		_ = h.store.SetJobStatus(ctx, job.ID, domain.StatusFailed, publicError(err))
		_ = h.blob.Delete(ctx, job.ObjectKey)
		return nil
	}

	body, err := json.Marshal(result)
	if err != nil {
		_ = h.store.SetJobStatus(ctx, job.ID, domain.StatusFailed, "resultado inválido")
		return nil
	}
	if err := h.store.FinishJob(ctx, job.ID, body, model, version, int(time.Since(start).Milliseconds())); err != nil {
		h.log.Error("no se pudo guardar el resultado", "job_id", job.ID, "error", err)
		return err
	}
	_ = h.blob.Delete(ctx, job.ObjectKey)
	h.log.Info("job done", "job_id", job.ID, "kind", string(job.Kind), "latency_ms", time.Since(start).Milliseconds())
	return nil
}

func (h *Handler) run(ctx context.Context, job domain.Job) (map[string]any, string, string, error) {
	rc, err := h.blob.Get(ctx, job.ObjectKey)
	if err != nil {
		return nil, "", "", fmt.Errorf("leer artefacto: %w", err)
	}
	defer rc.Close()

	data, err := io.ReadAll(io.LimitReader(rc, 60<<20))
	if err != nil {
		return nil, "", "", fmt.Errorf("leer artefacto: %w", err)
	}

	filename := "upload." + job.Ext
	result := map[string]any{"kind": string(job.Kind)}

	var (
		text string
		meta aiMeta
	)

	switch job.Kind {
	case domain.KindOCR:
		var opts struct {
			Lang       string `json:"lang"`
			PSM        int    `json:"psm"`
			Engine     string `json:"engine"`
			Preprocess string `json:"preprocess"`
		}
		_ = json.Unmarshal(job.Options, &opts)
		res, err := h.ai.OCR(ctx, filename, job.ContentType, data, opts.Lang, opts.PSM, opts.Engine, opts.Preprocess)
		if err != nil {
			return nil, "", "", fmt.Errorf("ocr: %w", err)
		}
		text = res.Text
		result["blocks"] = res.Blocks
		result["meta"] = json.RawMessage(res.Meta)
		_ = json.Unmarshal(res.Meta, &meta)
	case domain.KindASR:
		res, err := h.ai.ASR(ctx, filename, job.ContentType, data, "es")
		if err != nil {
			return nil, "", "", fmt.Errorf("asr: %w", err)
		}
		text = res.Text
		result["segments"] = res.Segments
		result["language"] = res.Language
		result["duration_s"] = res.DurationS
		result["meta"] = json.RawMessage(res.Meta)
		_ = json.Unmarshal(res.Meta, &meta)
	default:
		return nil, "", "", fmt.Errorf("kind no soportado: %s", job.Kind)
	}

	// Puerta 2: si la redacción falla, el job falla. Nunca se guarda texto crudo.
	deid, err := h.ai.DeID(ctx, text, "display", false)
	if err != nil {
		return nil, "", "", fmt.Errorf("deid: %w", err)
	}
	result["text"] = deid.Text
	result["entities"] = deid.Entities

	// Los bloques y segmentos también se redactan: contienen el mismo texto.
	if blocks, ok := result["blocks"].([]aiclient.Block); ok {
		for i := range blocks {
			blocks[i].Text = applyMapping(deid.Mapping, blocks[i].Text)
		}
		result["blocks"] = blocks
	}
	if segments, ok := result["segments"].([]aiclient.Segment); ok {
		for i := range segments {
			segments[i].Text = applyMapping(deid.Mapping, segments[i].Text)
		}
		result["segments"] = segments
	}

	if len(deid.Mapping) > 0 {
		plain, err := json.Marshal(deid.Mapping)
		if err == nil {
			if sealed, err := cryptox.Seal(h.mappingKey, plain); err == nil {
				_ = h.store.SaveMapping(ctx, job.ID, sealed, time.Now().Add(time.Hour))
			}
		}
	}

	entitiesJSON, _ := json.Marshal(deid.Entities)
	var deidMeta struct {
		LatencyMS int `json:"latency_ms"`
	}
	_ = json.Unmarshal(deid.Meta, &deidMeta)
	total := 0
	for _, e := range deid.Entities {
		total += e.Count
	}
	_ = h.store.InsertDeidEvent(ctx, job.ID, "display", entitiesJSON, total, deidMeta.LatencyMS)

	return result, meta.Model, meta.Version, nil
}

// applyMapping reemplaza los valores originales por sus tokens.
func applyMapping(mapping map[string]string, s string) string {
	for token, original := range mapping {
		if original == "" {
			continue
		}
		s = strings.ReplaceAll(s, original, token)
	}
	return s
}

func publicError(err error) string {
	msg := err.Error()
	if len(msg) > 200 {
		msg = msg[:200]
	}
	return msg
}
