package httpapi

import (
	"errors"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiops"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/media"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/quotas"
)

func (s *Server) ensureMediaStore() *media.EphemeralStore {
	if s.mediaJobs == nil {
		s.mediaJobs = media.NewEphemeralStore(media.DefaultJobTTL)
	}
	return s.mediaJobs
}

func (s *Server) pwaMediaASR(w http.ResponseWriter, r *http.Request) {
	if s.isServerAIKilled() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "ai_disabled", "el dictado en servidor está deshabilitado temporalmente")
		return
	}
	if s.mediaASREngine == nil {
		httpx.Error(w, r, http.StatusServiceUnavailable, "asr_unavailable", "motor ASR de servidor no configurado")
		return
	}

	r.Body = http.MaxBytesReader(w, r.Body, media.MaxAudioBytes+(1<<20))
	// #nosec G120 -- r.Body está acotado por http.MaxBytesReader en la línea anterior.
	if err := r.ParseMultipartForm(4 << 20); err != nil {
		httpx.Error(w, r, http.StatusRequestEntityTooLarge, "file_too_large", "archivo de audio demasiado grande")
		return
	}
	if !strings.EqualFold(strings.TrimSpace(r.FormValue("consent_server_ai")), "true") {
		httpx.Error(w, r, http.StatusForbidden, "consent_required", "se requiere consentimiento explícito para procesar audio en servidor")
		return
	}
	durationSec, _ := strconv.Atoi(strings.TrimSpace(r.FormValue("duration_seconds")))
	if durationSec <= 0 {
		durationSec = 10
	}
	if durationSec > media.MaxAudioSeconds {
		httpx.Error(w, r, http.StatusBadRequest, "duration_too_long", "la duración del audio supera el máximo permitido")
		return
	}

	file, header, err := r.FormFile("file")
	if err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "missing_file", "se requiere el campo multipart 'file'")
		return
	}
	defer file.Close()

	rawBytes, err := io.ReadAll(io.LimitReader(file, media.MaxAudioBytes+1))
	if err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_file", "no se pudo leer el archivo")
		return
	}

	det, err := media.ValidateMediaBytes(domain.KindASR, header.Filename, rawBytes)
	if errors.Is(err, media.ErrFileTooLarge) {
		httpx.Error(w, r, http.StatusRequestEntityTooLarge, "file_too_large", "el archivo de audio supera los 25 MiB permitidos")
		return
	}
	if err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "unsupported_or_corrupt_media", "archivo corrupto o formato de audio no válido")
		return
	}

	quotaDec, ok := s.consumeAIQuotaOrReject(w, r, quotas.EndpointASRSeconds, durationSec)
	if !ok {
		return
	}

	transcoder := s.mediaTranscoder
	if transcoder == nil {
		transcoder = media.FFmpegTranscoder{}
	}
	start := time.Now()
	wavBytes, err := transcoder.ToWAV16kMono(r.Context(), det.Ext, rawBytes)
	if errors.Is(err, media.ErrFFmpegUnavailable) {
		httpx.Error(w, r, http.StatusServiceUnavailable, "ffmpeg_unavailable", "transcodificación de audio no disponible temporalmente")
		return
	}
	if err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "unsupported_or_corrupt_media", "el archivo de audio está corrupto o no pudo transcodificarse")
		return
	}

	asrRes, err := s.mediaASREngine.Transcribe(r.Context(), wavBytes, durationSec)
	if err != nil {
		s.ensureAIOps().Record(aiops.UsageEvent{
			UserID: userID(r.Context()), Platform: quotaDec.Platform, Flow: "asr",
			Plan: string(quotaDec.Plan), ASRSeconds: durationSec, LatencyMs: time.Since(start).Milliseconds(), Failed: true,
		})
		httpx.Error(w, r, http.StatusBadGateway, "asr_failed", "no se pudo transcribir el audio")
		return
	}
	asrRes.Format = det.MIME
	asrRes.SampleRateHz = 16000
	asrRes.Channels = 1
	if asrRes.DurationSeconds <= 0 {
		asrRes.DurationSeconds = durationSec
	}

	job := s.ensureMediaStore().Put(userID(r.Context()), media.EphemeralJobResult{
		Kind: "asr",
		ASR:  &asrRes,
	})
	s.ensureAIOps().Record(aiops.UsageEvent{
		UserID: userID(r.Context()), Platform: quotaDec.Platform, Flow: "asr",
		Plan: string(quotaDec.Plan), ASRSeconds: asrRes.DurationSeconds, LatencyMs: time.Since(start).Milliseconds(),
	})
	httpx.JSON(w, http.StatusCreated, map[string]any{
		"job_id":             job.JobID,
		"status":             "ready",
		"expires_in_seconds": int(time.Until(job.ExpiresAt).Seconds()),
		"quota_remaining":    quotaDec.Remaining,
	})
}

func (s *Server) pwaMediaOCR(w http.ResponseWriter, r *http.Request) {
	if s.isServerAIKilled() {
		httpx.Error(w, r, http.StatusServiceUnavailable, "ai_disabled", "el OCR en servidor está deshabilitado temporalmente")
		return
	}
	if s.mediaOCREngine == nil {
		httpx.Error(w, r, http.StatusServiceUnavailable, "ocr_unavailable", "motor OCR de servidor no configurado")
		return
	}

	r.Body = http.MaxBytesReader(w, r.Body, media.MaxImageBytes+(1<<20))
	// #nosec G120 -- r.Body está acotado por http.MaxBytesReader en la línea anterior.
	if err := r.ParseMultipartForm(4 << 20); err != nil {
		httpx.Error(w, r, http.StatusRequestEntityTooLarge, "file_too_large", "imagen demasiado grande")
		return
	}
	if !strings.EqualFold(strings.TrimSpace(r.FormValue("consent_server_ai")), "true") {
		httpx.Error(w, r, http.StatusForbidden, "consent_required", "se requiere consentimiento explícito para procesar imágenes en servidor")
		return
	}

	file, header, err := r.FormFile("file")
	if err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "missing_file", "se requiere el campo multipart 'file'")
		return
	}
	defer file.Close()

	rawBytes, err := io.ReadAll(io.LimitReader(file, media.MaxImageBytes+1))
	if err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_file", "no se pudo leer el archivo")
		return
	}

	det, err := media.ValidateMediaBytes(domain.KindOCR, header.Filename, rawBytes)
	if errors.Is(err, media.ErrFileTooLarge) {
		httpx.Error(w, r, http.StatusRequestEntityTooLarge, "file_too_large", "la imagen supera los 15 MiB permitidos")
		return
	}
	if err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "unsupported_or_corrupt_media", "archivo corrupto o formato de imagen no válido")
		return
	}

	quotaDec, ok := s.consumeAIQuotaOrReject(w, r, quotas.EndpointOCRPages, 1)
	if !ok {
		return
	}

	start := time.Now()
	ocrRes, err := s.mediaOCREngine.Extract(r.Context(), rawBytes, det.MIME)
	if err != nil {
		s.ensureAIOps().Record(aiops.UsageEvent{
			UserID: userID(r.Context()), Platform: quotaDec.Platform, Flow: "ocr",
			Plan: string(quotaDec.Plan), OCRPages: 1, LatencyMs: time.Since(start).Milliseconds(), Failed: true,
		})
		httpx.Error(w, r, http.StatusBadGateway, "ocr_failed", "no se pudo extraer texto de la imagen")
		return
	}
	for i := range ocrRes.Blocks {
		if ocrRes.Blocks[i].Page < 1 {
			ocrRes.Blocks[i].Page = 1
		}
		b := ocrRes.Blocks[i].BBox
		ocrRes.Blocks[i].BBox = media.NormalizeBBox(b.X, b.Y, b.W, b.H)
	}
	if ocrRes.Pages < 1 {
		ocrRes.Pages = 1
	}

	job := s.ensureMediaStore().Put(userID(r.Context()), media.EphemeralJobResult{
		Kind: "ocr",
		OCR:  &ocrRes,
	})
	s.ensureAIOps().Record(aiops.UsageEvent{
		UserID: userID(r.Context()), Platform: quotaDec.Platform, Flow: "ocr",
		Plan: string(quotaDec.Plan), OCRPages: ocrRes.Pages, LatencyMs: time.Since(start).Milliseconds(),
	})
	httpx.JSON(w, http.StatusCreated, map[string]any{
		"job_id":             job.JobID,
		"status":             "ready",
		"expires_in_seconds": int(time.Until(job.ExpiresAt).Seconds()),
		"quota_remaining":    quotaDec.Remaining,
	})
}

func (s *Server) pwaMediaFetchJob(w http.ResponseWriter, r *http.Request) {
	jobID := strings.TrimSpace(chi.URLParam(r, "id"))
	res, err := s.ensureMediaStore().FetchAndDelete(userID(r.Context()), jobID)
	if errors.Is(err, media.ErrJobNotFound) {
		httpx.Error(w, r, http.StatusNotFound, "not_found", "resultado efímero no encontrado, expirado o ya recuperado")
		return
	}
	httpx.JSON(w, http.StatusOK, res)
}
