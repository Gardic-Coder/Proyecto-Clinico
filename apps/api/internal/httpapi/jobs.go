package httpapi

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"path/filepath"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"github.com/hibiken/asynq"

	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/jobopts"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/cryptox"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
	"github.com/proyectoclinico/mednexo/apps/api/internal/uploads"
)

type jobResponse struct {
	domain.Job
	Mapping map[string]string `json:"mapping,omitempty"`
}

func (s *Server) createJob(w http.ResponseWriter, r *http.Request) {
	// +2 MB de margen para los campos del formulario.
	const multipartOverhead = 2 << 20
	if r.ContentLength >= 0 && r.ContentLength > s.cfg.MaxUploadBytes+multipartOverhead {
		httpx.Error(w, r, http.StatusRequestEntityTooLarge, "too_large", "archivo demasiado grande")
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, s.cfg.MaxUploadBytes+multipartOverhead)
	// #nosec G120 -- MaxBytesReader acota el cuerpo antes de parsear.
	if err := r.ParseMultipartForm(1 << 20); err != nil {
		httpx.Error(w, r, http.StatusRequestEntityTooLarge, "invalid_upload", "archivo demasiado grande o formulario inválido")
		return
	}
	defer func() { _ = r.MultipartForm.RemoveAll() }()

	kind := domain.JobKind(strings.ToLower(strings.TrimSpace(r.FormValue("kind"))))
	if !kind.Valid() {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_kind", "kind debe ser ocr o asr")
		return
	}
	if kind == domain.KindOCR && !s.ai.HasOCR() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "ai_module_disabled", "el módulo OCR está deshabilitado en el servidor")
		return
	}
	if kind == domain.KindASR && !s.ai.HasASR() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "ai_module_disabled", "el módulo ASR está deshabilitado en el servidor; activa ASR local en la app o levanta el servidor con ASR")
		return
	}
	if !s.ai.HasDeID() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "ai_module_disabled", "el módulo DeID está deshabilitado en el servidor")
		return
	}

	file, header, err := r.FormFile("file")
	if err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "missing_file", "falta el campo file")
		return
	}
	defer file.Close()

	ext := strings.ToLower(strings.TrimPrefix(filepath.Ext(header.Filename), "."))
	if !uploads.ExtensionAllowed(kind, ext) {
		httpx.Error(w, r, http.StatusUnsupportedMediaType, "invalid_extension", "extensión no permitida para este tipo")
		return
	}
	if header.Size <= 0 {
		httpx.Error(w, r, http.StatusBadRequest, "empty_file", "el archivo está vacío")
		return
	}
	if header.Size > s.cfg.MaxUploadBytes {
		httpx.Error(w, r, http.StatusRequestEntityTooLarge, "too_large", "archivo demasiado grande")
		return
	}

	buffered := bufio.NewReader(file)
	prefix, _ := buffered.Peek(512)
	detected, err := uploads.Detect(kind, ext, prefix)
	if err != nil {
		code := "invalid_content_type"
		message := "el contenido del archivo no es un formato permitido"
		if errors.Is(err, uploads.ErrMismatch) {
			code = "content_type_mismatch"
			message = "la extensión no coincide con el contenido del archivo"
		}
		httpx.Error(w, r, http.StatusUnsupportedMediaType, code, message)
		return
	}

	options, err := jobopts.Parse(kind, r.FormValue("options"))
	if err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_options", "opciones inválidas para este tipo de trabajo")
		return
	}

	uid := userID(r.Context())
	jobID := uuid.NewString()
	// La clave no usa el nombre original: puede contener el nombre del paciente.
	objectKey := fmt.Sprintf("%s/%s.%s", uid, jobID, detected.Ext)

	if err := s.blob.Put(r.Context(), objectKey, buffered, header.Size, detected.MIME); err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	job := domain.Job{
		ID:          jobID,
		UserID:      uid,
		Kind:        kind,
		Status:      domain.StatusQueued,
		Ext:         detected.Ext,
		ContentType: detected.MIME,
		SizeBytes:   header.Size,
		ObjectKey:   objectKey,
		Options:     options,
		CreatedAt:   time.Now(),
		UpdatedAt:   time.Now(),
		ExpiresAt:   time.Now().Add(time.Hour),
	}
	if err := s.store.CreateJob(r.Context(), job); err != nil {
		_ = s.blob.Delete(r.Context(), objectKey)
		httpx.Internal(w, r, s.log, err)
		return
	}

	payload, _ := json.Marshal(map[string]string{"job_id": jobID})
	task := asynq.NewTask("job:process", payload)
	if _, err := s.queue.Enqueue(task,
		asynq.Queue(string(kind)),
		asynq.MaxRetry(1),
		asynq.Timeout(taskTimeout(kind)),
	); err != nil {
		_ = s.store.SetJobStatus(r.Context(), jobID, domain.StatusFailed, domain.JobErrorQueueUnavailable)
		httpx.Error(w, r, http.StatusServiceUnavailable, "queue_unavailable", "cola no disponible")
		return
	}

	s.audit(r.Context(), uid, "job.create", string(kind), r, nil)
	httpx.JSON(w, http.StatusAccepted, job)
}

func (s *Server) getJob(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	uid := userID(r.Context())
	job, err := s.jobStore.JobByIDForUser(r.Context(), id, uid)
	if err != nil {
		httpx.Error(w, r, http.StatusNotFound, "not_found", "job no encontrado")
		return
	}

	resp := jobResponse{Job: job}
	// Defensa en lectura: una fila antigua pudo guardar un mensaje crudo. La API
	// solo expone códigos públicos, nunca texto clínico, rutas ni hosts.
	resp.Error = domain.PublicJobError(job.Error)
	if ct, err := s.jobStore.Mapping(r.Context(), job.ID); err == nil {
		aad := cryptox.MappingAAD(job.ID, cryptox.MappingKeyVersion)
		if plain, err := cryptox.OpenVersioned(s.cfg.MappingKey, cryptox.MappingKeyVersion, ct, aad); err == nil {
			var mapping map[string]string
			if json.Unmarshal(plain, &mapping) == nil && len(mapping) > 0 {
				resp.Mapping = mapping
				s.audit(r.Context(), uid, "job.mapping_read", "job_mapping", r, map[string]any{
					"job_id":      job.ID,
					"token_count": len(mapping),
				})
			}
		} else {
			// Nunca exponer el ciphertext ni detalles de PII en logs o respuestas.
			s.audit(r.Context(), uid, "job.mapping_decrypt_failed", "job_mapping", r, map[string]any{
				"job_id": job.ID,
			})
		}
	}
	httpx.JSON(w, http.StatusOK, resp)
}

func (s *Server) deleteJob(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	key, err := s.store.DeleteJob(r.Context(), id, userID(r.Context()))
	if err != nil {
		if err == store.ErrNotFound {
			httpx.Error(w, r, http.StatusNotFound, "not_found", "job no encontrado")
			return
		}
		httpx.Internal(w, r, s.log, err)
		return
	}
	if key != "" {
		_ = s.blob.Delete(r.Context(), key)
	}
	w.WriteHeader(http.StatusNoContent)
}

func taskTimeout(kind domain.JobKind) time.Duration {
	if kind == domain.KindASR {
		return 20 * time.Minute
	}
	return 3 * time.Minute
}
