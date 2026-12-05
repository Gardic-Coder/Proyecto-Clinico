package httpapi

import (
	"encoding/json"
	"fmt"
	"mime"
	"net/http"
	"path/filepath"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"github.com/hibiken/asynq"

	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/cryptox"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

type jobResponse struct {
	domain.Job
	Mapping map[string]string `json:"mapping,omitempty"`
}

var allowedExt = map[domain.JobKind]map[string]bool{
	domain.KindOCR: {
		"jpg": true, "jpeg": true, "png": true, "webp": true,
		"bmp": true, "tif": true, "tiff": true,
	},
	domain.KindASR: {
		"wav": true, "mp3": true, "m4a": true, "mp4": true, "ogg": true,
		"oga": true, "opus": true, "webm": true, "flac": true, "aac": true,
	},
}

func (s *Server) createJob(w http.ResponseWriter, r *http.Request) {
	// +2 MB de margen para los campos del formulario.
	r.Body = http.MaxBytesReader(w, r.Body, s.cfg.MaxUploadBytes+(2<<20))
	if err := r.ParseMultipartForm(8 << 20); err != nil {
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
	if !allowedExt[kind][ext] {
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

	contentType := header.Header.Get("Content-Type")
	if contentType == "" || contentType == "application/octet-stream" {
		if byExt := mime.TypeByExtension("." + ext); byExt != "" {
			contentType = byExt
		} else {
			contentType = "application/octet-stream"
		}
	}

	uid := userID(r.Context())
	jobID := uuid.NewString()
	// La clave no usa el nombre original: puede contener el nombre del paciente.
	objectKey := fmt.Sprintf("%s/%s.%s", uid, jobID, ext)

	if err := s.blob.Put(r.Context(), objectKey, file, header.Size, contentType); err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	options := r.FormValue("options")
	if options == "" || !json.Valid([]byte(options)) {
		options = "{}"
	}

	job := domain.Job{
		ID:          jobID,
		UserID:      uid,
		Kind:        kind,
		Status:      domain.StatusQueued,
		Ext:         ext,
		ContentType: contentType,
		SizeBytes:   header.Size,
		ObjectKey:   objectKey,
		Options:     json.RawMessage(options),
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
	job, err := s.store.JobByIDForUser(r.Context(), id, userID(r.Context()))
	if err != nil {
		httpx.Error(w, r, http.StatusNotFound, "not_found", "job no encontrado")
		return
	}

	resp := jobResponse{Job: job}
	// Defensa en lectura: una fila antigua pudo guardar un mensaje crudo. La API
	// solo expone códigos públicos, nunca texto clínico, rutas ni hosts.
	resp.Error = domain.PublicJobError(job.Error)
	if ct, err := s.store.Mapping(r.Context(), job.ID); err == nil {
		if plain, err := cryptox.Open(s.cfg.MappingKey, ct); err == nil {
			var mapping map[string]string
			if json.Unmarshal(plain, &mapping) == nil {
				resp.Mapping = mapping
			}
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
