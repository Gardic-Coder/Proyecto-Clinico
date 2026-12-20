package worker

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/hibiken/asynq"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/jobopts"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/cryptox"
	"github.com/proyectoclinico/mednexo/apps/api/internal/telemetry"
)

// ErrResidualPII indica que algún texto (agregado, bloque o segmento) aún
// contenía PII después de redactar. El job falla sin persistir resultado.
var ErrResidualPII = errors.New("deid: PII residual")

// ErrInvalidDeIDResponse indica que el motor DeID devolvió un lote que no
// corresponde con lo enviado. También se trata como fallo cerrado.
var ErrInvalidDeIDResponse = errors.New("deid: respuesta inválida")

type jobStore interface {
	JobByID(ctx context.Context, id string) (domain.Job, error)
	SetJobStatus(ctx context.Context, id string, status domain.JobStatus, errMsg string) error
	FinishJob(ctx context.Context, id string, result []byte, modelName, modelVersion string, latencyMS int) error
	SaveMapping(ctx context.Context, jobID string, ciphertext []byte, expires time.Time) error
	InsertDeidEvent(ctx context.Context, jobID, mode string, entities []byte, total, latencyMS int) error
}

type blobStore interface {
	Get(ctx context.Context, key string) (io.ReadCloser, error)
	Delete(ctx context.Context, key string) error
}

type Handler struct {
	store      jobStore
	blob       blobStore
	ai         *aiclient.Client
	log        *slog.Logger
	mappingKey []byte
}

func NewHandler(st jobStore, bl blobStore, ai *aiclient.Client, log *slog.Logger, mappingKey []byte) *Handler {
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
		code := publicError(err)
		h.log.Error("job failed",
			"job_id", job.ID,
			"kind", string(job.Kind),
			"error_code", code,
			"correlation_id", job.ID,
			"detail", telemetry.SanitizeForLog(err.Error()),
		)
		_ = h.store.SetJobStatus(ctx, job.ID, domain.StatusFailed, code)
		_ = h.blob.Delete(ctx, job.ObjectKey)
		return nil
	}

	body, err := json.Marshal(result)
	if err != nil {
		h.log.Error("resultado inválido",
			"job_id", job.ID,
			"error_code", domain.JobErrorResultInvalid,
			"correlation_id", job.ID,
			"detail", telemetry.SanitizeForLog(err.Error()),
		)
		_ = h.store.SetJobStatus(ctx, job.ID, domain.StatusFailed, domain.JobErrorResultInvalid)
		return nil
	}
	if err := h.store.FinishJob(ctx, job.ID, body, model, version, int(time.Since(start).Milliseconds())); err != nil {
		h.log.Error("no se pudo guardar el resultado",
			"job_id", job.ID,
			"error_code", domain.JobErrorResultInvalid,
			"correlation_id", job.ID,
			"detail", telemetry.SanitizeForLog(err.Error()),
		)
		return err
	}
	_ = h.blob.Delete(ctx, job.ObjectKey)
	h.log.Info("job done", "job_id", job.ID, "kind", string(job.Kind), "latency_ms", time.Since(start).Milliseconds())
	return nil
}

func (h *Handler) run(ctx context.Context, job domain.Job) (map[string]any, string, string, error) {
	ctx = aiclient.WithCorrelationID(ctx, job.ID)

	rc, err := h.blob.Get(ctx, job.ObjectKey)
	if err != nil {
		return nil, "", "", jobErr(domain.JobErrorArtifactUnavailable, fmt.Errorf("leer artefacto: %w", err))
	}
	defer rc.Close()

	file := aiclient.File{
		Name:        "upload." + job.Ext,
		ContentType: job.ContentType,
		Size:        job.SizeBytes,
		Reader:      rc,
	}
	result := map[string]any{"kind": string(job.Kind)}

	var (
		text string
		meta aiMeta
	)

	switch job.Kind {
	case domain.KindOCR:
		opts, err := jobopts.ParseOCR(job.Options)
		if err != nil {
			return nil, "", "", jobErr(domain.JobErrorInvalidOptions, err)
		}
		res, err := h.ai.OCR(ctx, file, opts.Lang, opts.PSM, opts.Engine, opts.Preprocess)
		if err != nil {
			return nil, "", "", jobErr(domain.JobErrorOCRFailed, err)
		}
		text = res.Text
		result["blocks"] = res.Blocks
		result["meta"] = json.RawMessage(res.Meta)
		_ = json.Unmarshal(res.Meta, &meta)
	case domain.KindASR:
		if _, err := jobopts.Parse(domain.KindASR, string(job.Options)); err != nil {
			return nil, "", "", jobErr(domain.JobErrorInvalidOptions, err)
		}
		res, err := h.ai.ASR(ctx, file, "es")
		if err != nil {
			return nil, "", "", jobErr(domain.JobErrorASRFailed, err)
		}
		text = res.Text
		result["segments"] = res.Segments
		result["language"] = res.Language
		result["duration_s"] = res.DurationS
		result["meta"] = json.RawMessage(res.Meta)
		_ = json.Unmarshal(res.Meta, &meta)
	default:
		return nil, "", "", jobErr(domain.JobErrorUnsupportedKind, fmt.Errorf("kind no soportado: %s", job.Kind))
	}

	// Puerta 2: si la redacción falla, el job falla. Nunca se guarda texto crudo.
	// Se envía el texto agregado y cada bloque/segmento en un único lote para
	// que el motor escanee todos y comparta tokens.
	blocks, _ := result["blocks"].([]aiclient.Block)
	segments, _ := result["segments"].([]aiclient.Segment)

	texts := make([]string, 0, 1+len(blocks)+len(segments))
	texts = append(texts, text)
	for _, block := range blocks {
		texts = append(texts, block.Text)
	}
	for _, segment := range segments {
		texts = append(texts, segment.Text)
	}

	deid, err := h.ai.DeIDBatch(ctx, texts, "display")
	if err != nil {
		if errors.Is(err, aiclient.ErrResidualPII) {
			return nil, "", "", jobErr(domain.JobErrorDeIDResidualPII, err)
		}
		return nil, "", "", jobErr(domain.JobErrorDeIDFailed, err)
	}
	if len(deid.Texts) != len(texts) {
		return nil, "", "", jobErr(domain.JobErrorDeIDInvalidResponse, ErrInvalidDeIDResponse)
	}
	// Defensa en profundidad: aunque el motor no detecte una variante, ningún
	// original del mapping puede sobrevivir en ningún texto redactado.
	if err := verifyNoResidual(deid.Texts, deid.Mapping); err != nil {
		return nil, "", "", jobErr(domain.JobErrorDeIDResidualPII, err)
	}

	result["text"] = deid.Texts[0]
	next := 1
	for i := range blocks {
		blocks[i].Text = deid.Texts[next]
		next++
	}
	if blocks != nil {
		result["blocks"] = blocks
	}
	for i := range segments {
		segments[i].Text = deid.Texts[next]
		next++
	}
	if segments != nil {
		result["segments"] = segments
	}
	result["entities"] = deid.Entities

	if len(deid.Mapping) > 0 {
		plain, err := json.Marshal(deid.Mapping)
		if err == nil {
			aad := cryptox.MappingAAD(job.ID, cryptox.MappingKeyVersion)
			if sealed, err := cryptox.SealVersioned(h.mappingKey, cryptox.MappingKeyVersion, plain, aad); err == nil {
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

// verifyNoResidual comprueba que ningún valor original del mapping sobreviva
// en los textos redactados, comparando sin distinguir mayúsculas y con los
// espacios colapsados. Se aplica a texto, bloques y segmentos.
func verifyNoResidual(texts []string, mapping map[string]string) error {
	normalized := make([]string, len(texts))
	for i, text := range texts {
		normalized[i] = normalizeForScan(text)
	}
	for _, original := range mapping {
		needle := normalizeForScan(original)
		if utf8.RuneCountInString(needle) < 4 {
			continue
		}
		for _, text := range normalized {
			if strings.Contains(text, needle) {
				return ErrResidualPII
			}
		}
	}
	return nil
}

func normalizeForScan(s string) string {
	return strings.ToLower(strings.Join(strings.Fields(s), " "))
}

type jobError struct {
	code string
	err  error
}

func (e *jobError) Error() string {
	if e.err == nil {
		return e.code
	}
	return e.code + ": " + e.err.Error()
}

func (e *jobError) Unwrap() error { return e.err }

func jobErr(code string, err error) error {
	return &jobError{code: code, err: err}
}

// publicError devuelve exclusivamente un código estable. Nunca usa el texto
// del error: el detalle técnico solo va al log con el scrubber de PII.
func publicError(err error) string {
	if err == nil {
		return ""
	}
	if errors.Is(err, ErrResidualPII) || errors.Is(err, aiclient.ErrResidualPII) {
		return domain.JobErrorDeIDResidualPII
	}
	if errors.Is(err, ErrInvalidDeIDResponse) {
		return domain.JobErrorDeIDInvalidResponse
	}

	var je *jobError
	if errors.As(err, &je) {
		return domain.PublicJobError(je.code)
	}

	var up *aiclient.UpstreamError
	if errors.As(err, &up) {
		switch up.Service {
		case aiclient.ServiceOCR:
			return domain.JobErrorOCRFailed
		case aiclient.ServiceASR:
			return domain.JobErrorASRFailed
		case aiclient.ServiceDeID:
			return domain.JobErrorDeIDFailed
		}
	}

	return domain.JobErrorGeneric
}
