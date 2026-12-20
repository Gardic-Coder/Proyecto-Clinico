package httpapi

import (
	"bytes"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
)

func newUploadTestServer() *Server {
	return &Server{
		cfg: config.Config{MaxUploadBytes: 1 << 20},
		ai:  aiclient.New("http://ocr", "http://asr", "http://deid", "token"),
	}
}

func multipartUpload(t *testing.T, kind, filename string, data []byte, options string) (*bytes.Buffer, string) {
	t.Helper()
	var body bytes.Buffer
	mw := multipart.NewWriter(&body)
	if err := mw.WriteField("kind", kind); err != nil {
		t.Fatalf("kind: %v", err)
	}
	if options != "" {
		if err := mw.WriteField("options", options); err != nil {
			t.Fatalf("options: %v", err)
		}
	}
	part, err := mw.CreateFormFile("file", filename)
	if err != nil {
		t.Fatalf("file: %v", err)
	}
	if _, err := part.Write(data); err != nil {
		t.Fatalf("write file: %v", err)
	}
	if err := mw.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}
	return &body, mw.FormDataContentType()
}

func uploadRequest(t *testing.T, kind, filename string, data []byte, options string) *http.Request {
	t.Helper()
	body, contentType := multipartUpload(t, kind, filename, data, options)
	req := httptest.NewRequest(http.MethodPost, "/v1/jobs", body)
	req.Header.Set("Content-Type", contentType)
	return req
}

func errorCode(t *testing.T, rec *httptest.ResponseRecorder) string {
	t.Helper()
	var body struct {
		Error struct {
			Code string `json:"code"`
		} `json:"error"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode error: %v (%s)", err, rec.Body.String())
	}
	return body.Error.Code
}

func TestCreateJobRejectsMagicMismatch(t *testing.T) {
	srv := newUploadTestServer()
	req := uploadRequest(t, "ocr", "foto.jpg", []byte("\x89PNG\r\n\x1a\npayload"), "")
	rec := httptest.NewRecorder()

	srv.createJob(rec, req)

	if rec.Code != http.StatusUnsupportedMediaType {
		t.Fatalf("status = %d, quiero 415: %s", rec.Code, rec.Body.String())
	}
	if code := errorCode(t, rec); code != "content_type_mismatch" {
		t.Fatalf("code = %q", code)
	}
}

func TestCreateJobRejectsUnknownMagic(t *testing.T) {
	srv := newUploadTestServer()
	req := uploadRequest(t, "ocr", "foto.png", []byte("PK\x03\x04payload"), "")
	rec := httptest.NewRecorder()

	srv.createJob(rec, req)

	if rec.Code != http.StatusUnsupportedMediaType {
		t.Fatalf("status = %d, quiero 415: %s", rec.Code, rec.Body.String())
	}
	if code := errorCode(t, rec); code != "invalid_content_type" {
		t.Fatalf("code = %q", code)
	}
}

func TestCreateJobRejectsInvalidOptions(t *testing.T) {
	srv := newUploadTestServer()
	req := uploadRequest(t, "ocr", "foto.png", []byte("\x89PNG\r\n\x1a\npayload"), `{"engine":"paddle"}`)
	rec := httptest.NewRecorder()

	srv.createJob(rec, req)

	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, quiero 400: %s", rec.Code, rec.Body.String())
	}
	if code := errorCode(t, rec); code != "invalid_options" {
		t.Fatalf("code = %q", code)
	}
}

func TestCreateJobRejectsASROptions(t *testing.T) {
	srv := newUploadTestServer()
	req := uploadRequest(t, "asr", "audio.wav", []byte("RIFF0000WAVEpayload"), `{"language":"es"}`)
	rec := httptest.NewRecorder()

	srv.createJob(rec, req)

	if rec.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, quiero 400: %s", rec.Code, rec.Body.String())
	}
	if code := errorCode(t, rec); code != "invalid_options" {
		t.Fatalf("code = %q", code)
	}
}

func TestCreateJobRejectsOversizedContentLength(t *testing.T) {
	srv := newUploadTestServer()
	req := httptest.NewRequest(http.MethodPost, "/v1/jobs", strings.NewReader("x"))
	req.ContentLength = srv.cfg.MaxUploadBytes + (2 << 20) + 1
	rec := httptest.NewRecorder()

	srv.createJob(rec, req)

	if rec.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("status = %d, quiero 413: %s", rec.Code, rec.Body.String())
	}
}
