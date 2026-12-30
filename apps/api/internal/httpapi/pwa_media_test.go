package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"log/slog"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/media"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
)

type fakeTranscoder struct{ err error }

func (f fakeTranscoder) ToWAV16kMono(_ context.Context, _ string, input []byte) ([]byte, error) {
	if f.err != nil {
		return nil, f.err
	}
	return append([]byte("RIFF\x24\x00\x00\x00WAVE"), input...), nil
}

type fakeASREngine struct{}

func (fakeASREngine) Transcribe(_ context.Context, _ []byte, dur int) (media.ASRResult, error) {
	return media.ASRResult{Text: "transcripcion-sintetica-efimera-99", DurationSeconds: dur}, nil
}

type fakeOCREngine struct{}

func (fakeOCREngine) Extract(_ context.Context, _ []byte, _ string) (media.OCRResult, error) {
	return media.OCRResult{
		Pages: 1,
		Blocks: []media.OCRBlock{
			{Text: "TA 120/80 mmHg", Page: 1, Confidence: 0.98, BBox: media.NormalizedBBox{X: 0.1, Y: 0.2, W: 0.4, H: 0.05}},
		},
	}, nil
}

func doMultipartMedia(h http.Handler, path, token, filename string, payload []byte, fields map[string]string) *httptest.ResponseRecorder {
	var body bytes.Buffer
	w := multipart.NewWriter(&body)
	part, _ := w.CreateFormFile("file", filename)
	_, _ = part.Write(payload)
	for k, v := range fields {
		_ = w.WriteField(k, v)
	}
	_ = w.Close()

	req := httptest.NewRequest(http.MethodPost, path, &body)
	req.Header.Set("Content-Type", w.FormDataContentType())
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("X-Client-Platform", "pwa")
	req.Header.Set("X-CSRF-Token", "csrf-media-test-token-12345")
	req.AddCookie(&http.Cookie{Name: webCSRFCookieName, Value: "csrf-media-test-token-12345"})
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestPWAMediaPipelineSafariMP4ChromeWebMOCRFFmpeg503AndDeleteOnFetch(t *testing.T) {
	secret := []byte("test-pwa-media-secret-at-least-32-bytes!")
	var logBuf bytes.Buffer
	fakeAuth := newFakeAuthStore()
	fakeAuth.seedUser(domain.User{ID: "u-media", Email: "dr@mednexo.local", CreatedAt: time.Now().UTC()})

	srv := New(config.Config{JWTSecret: secret, AccessTTL: 15 * time.Minute}, slog.New(slog.NewJSONHandler(&logBuf, nil)), nil, nil, nil, nil)
	srv.authStore = fakeAuth
	srv.mediaTranscoder = fakeTranscoder{}
	srv.mediaASREngine = fakeASREngine{}
	srv.mediaOCREngine = fakeOCREngine{}
	h := srv.Router()

	tok, _ := authn.Issue(secret, "u-media", 15*time.Minute)

	// 1. Safari MP4/AAC + Chrome WebM/Opus transcriben y se borran al recuperar (sin S3).
	safariMP4 := append([]byte{0x00, 0x00, 0x00, 0x18, 'f', 't', 'y', 'p', 'm', 'p', '4', '2'}, make([]byte, 32)...)
	chromeWebM := append([]byte{0x1a, 0x45, 0xdf, 0xa3}, make([]byte, 32)...)

	for _, tc := range []struct {
		name string
		data []byte
		mime string
	}{
		{"safari.mp4", safariMP4, "audio/mp4"},
		{"chrome.webm", chromeWebM, "audio/webm"},
	} {
		rec := doMultipartMedia(h, "/v1/ai/media/asr", tok, tc.name, tc.data, map[string]string{
			"consent_server_ai": "true",
			"duration_seconds":  "15",
		})
		if rec.Code != http.StatusCreated {
			t.Fatalf("ASR %s esperado 201, got %d (%s)", tc.name, rec.Code, rec.Body.String())
		}
		var created struct {
			JobID string `json:"job_id"`
		}
		_ = json.Unmarshal(rec.Body.Bytes(), &created)

		fetch1 := doJSON(h, http.MethodGet, "/v1/ai/media/jobs/"+created.JobID, tok, nil)
		if fetch1.Code != http.StatusOK {
			t.Fatalf("fetch1 %s esperado 200, got %d", tc.name, fetch1.Code)
		}
		var res media.EphemeralJobResult
		_ = json.Unmarshal(fetch1.Body.Bytes(), &res)
		if res.ASR == nil || res.ASR.Format != tc.mime || res.ASR.SampleRateHz != 16000 {
			t.Fatalf("resultado ASR inesperado para %s: %+v", tc.name, res.ASR)
		}
		// Segunda lectura -> 404 (borrado al recuperar).
		fetch2 := doJSON(h, http.MethodGet, "/v1/ai/media/jobs/"+created.JobID, tok, nil)
		if fetch2.Code != http.StatusNotFound {
			t.Fatalf("segunda lectura de %s debía devolver 404, got %d", tc.name, fetch2.Code)
		}
	}

	// 2. Archivo corrupto -> 400 unsupported_or_corrupt_media.
	corruptRec := doMultipartMedia(h, "/v1/ai/media/asr", tok, "falso.mp4", []byte("corrupto"), map[string]string{
		"consent_server_ai": "true",
	})
	if corruptRec.Code != http.StatusBadRequest || !strings.Contains(corruptRec.Body.String(), "unsupported_or_corrupt_media") {
		t.Fatalf("archivo corrupto debía devolver 400, got %d (%s)", corruptRec.Code, corruptRec.Body.String())
	}

	// 3. Sin ffmpeg -> 503 ffmpeg_unavailable (controlado, nunca 500).
	srv.mediaTranscoder = fakeTranscoder{err: media.ErrFFmpegUnavailable}
	noFFmpeg := doMultipartMedia(h, "/v1/ai/media/asr", tok, "safari.mp4", safariMP4, map[string]string{
		"consent_server_ai": "true",
	})
	if noFFmpeg.Code != http.StatusServiceUnavailable || !strings.Contains(noFFmpeg.Body.String(), "ffmpeg_unavailable") {
		t.Fatalf("sin ffmpeg debía responder 503 ffmpeg_unavailable, got %d (%s)", noFFmpeg.Code, noFFmpeg.Body.String())
	}

	// 4. OCR PNG devuelve bbox normalizado y página.
	pngBytes := append([]byte("\x89PNG\r\n\x1a\n"), make([]byte, 32)...)
	ocrRec := doMultipartMedia(h, "/v1/ai/media/ocr", tok, "lab.png", pngBytes, map[string]string{
		"consent_server_ai": "true",
	})
	if ocrRec.Code != http.StatusCreated {
		t.Fatalf("OCR esperado 201, got %d (%s)", ocrRec.Code, ocrRec.Body.String())
	}
	var ocrCreated struct {
		JobID string `json:"job_id"`
	}
	_ = json.Unmarshal(ocrRec.Body.Bytes(), &ocrCreated)
	ocrFetch := doJSON(h, http.MethodGet, "/v1/ai/media/jobs/"+ocrCreated.JobID, tok, nil)
	var ocrJob media.EphemeralJobResult
	_ = json.Unmarshal(ocrFetch.Body.Bytes(), &ocrJob)
	if ocrJob.OCR == nil || len(ocrJob.OCR.Blocks) != 1 || ocrJob.OCR.Blocks[0].Page != 1 {
		t.Fatalf("resultado OCR inesperado: %+v", ocrJob.OCR)
	}

	// 5. Cero transcripciones ni texto OCR en logs.
	for _, sensitive := range []string{"transcripcion-sintetica-efimera-99", "TA 120/80 mmHg"} {
		if strings.Contains(logBuf.String(), sensitive) {
			t.Fatalf("logs filtraron contenido OCR/ASR (%q): %s", sensitive, logBuf.String())
		}
	}
}
