package aiclient

import (
	"bytes"
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestUpstreamErrorsDoNotLeakResponseBody(t *testing.T) {
	const body = "Paciente Ana Pérez C.I. V-12345678 /tmp/nota.png http://ai-ocr:8000"

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Correlation-ID", "corr-from-ai")
		w.WriteHeader(http.StatusInternalServerError)
		_, _ = io.WriteString(w, body)
	}))
	defer srv.Close()

	c := New(srv.URL, srv.URL, srv.URL, "test-token")
	ctx := WithCorrelationID(context.Background(), "corr-1")

	cases := []struct {
		name    string
		service string
		call    func() error
	}{
		{
			name:    "ocr",
			service: ServiceOCR,
			call: func() error {
				_, err := c.OCR(ctx, testFile("foto.png", "image/png", "x"), "", 0, "", "")
				return err
			},
		},
		{
			name:    "asr",
			service: ServiceASR,
			call: func() error {
				_, err := c.ASR(ctx, testFile("audio.wav", "audio/wav", "x"), "es")
				return err
			},
		},
		{
			name:    "deid",
			service: ServiceDeID,
			call: func() error {
				_, err := c.DeID(ctx, "texto", "display", false)
				return err
			},
		},
		{
			name:    "deid batch",
			service: ServiceDeID,
			call: func() error {
				_, err := c.DeIDBatch(ctx, []string{"texto"}, "display")
				return err
			},
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			err := tc.call()
			if err == nil {
				t.Fatal("se esperaba error")
			}
			var up *UpstreamError
			if !errors.As(err, &up) {
				t.Fatalf("error = %T, quiero *UpstreamError", err)
			}
			if up.Service != tc.service {
				t.Errorf("Service = %q, quiero %q", up.Service, tc.service)
			}
			if up.StatusCode != http.StatusInternalServerError {
				t.Errorf("StatusCode = %d", up.StatusCode)
			}
			if up.CorrelationID != "corr-from-ai" {
				t.Errorf("CorrelationID = %q", up.CorrelationID)
			}
			if strings.Contains(err.Error(), "Paciente") || strings.Contains(err.Error(), "Ana Pérez") {
				t.Errorf("el error filtró el body: %q", err.Error())
			}
			if strings.Contains(err.Error(), "/tmp/nota.png") || strings.Contains(err.Error(), "ai-ocr:8000") {
				t.Errorf("el error filtró ruta/host: %q", err.Error())
			}
		})
	}
}

func TestDeIDBatchKeepsResidualPIISentinel(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusInternalServerError)
		_, _ = io.WriteString(w, `{"detail":"residual_pii"}`)
	}))
	defer srv.Close()

	c := New(srv.URL, "", srv.URL, "test-token")
	_, err := c.DeIDBatch(context.Background(), []string{"Paciente Ana Pérez"}, "display")
	if !errors.Is(err, ErrResidualPII) {
		t.Fatalf("error = %v, quiero ErrResidualPII", err)
	}
	if strings.Contains(err.Error(), "Paciente") || strings.Contains(err.Error(), "Ana Pérez") {
		t.Fatalf("ErrResidualPII filtró texto: %q", err.Error())
	}
}

func TestAIClientSendsCorrelationID(t *testing.T) {
	const correlationID = "job-correlation-123"
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if got := r.Header.Get("X-Correlation-ID"); got != correlationID {
			t.Errorf("X-Correlation-ID = %q, quiero %q", got, correlationID)
		}
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/v1/ocr":
			_, _ = io.WriteString(w, `{"text":"","blocks":[],"meta":{}}`)
		case "/v1/asr":
			_, _ = io.WriteString(w, `{"text":"","segments":[],"language":"es","duration_s":0,"meta":{}}`)
		case "/v1/deid/scan":
			_, _ = io.WriteString(w, `{"text":"","entities":[],"meta":{}}`)
		case "/v1/deid/scan-multi":
			_, _ = io.WriteString(w, `{"texts":[""],"entities":[],"meta":{}}`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()

	c := New(srv.URL, srv.URL, srv.URL, "test-token")
	ctx := WithCorrelationID(context.Background(), correlationID)

	if _, err := c.OCR(ctx, testFile("foto.png", "image/png", "x"), "", 0, "", ""); err != nil {
		t.Fatalf("OCR: %v", err)
	}
	if _, err := c.ASR(ctx, testFile("audio.wav", "audio/wav", "x"), "es"); err != nil {
		t.Fatalf("ASR: %v", err)
	}
	if _, err := c.DeID(ctx, "texto", "display", false); err != nil {
		t.Fatalf("DeID: %v", err)
	}
	if _, err := c.DeIDBatch(ctx, []string{"texto"}, "display"); err != nil {
		t.Fatalf("DeIDBatch: %v", err)
	}
}

func TestAIClientIgnoresUnsafeCorrelationID(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Correlation-ID", "bad id\nwith newline")
		w.WriteHeader(http.StatusInternalServerError)
	}))
	defer srv.Close()

	c := New(srv.URL, srv.URL, srv.URL, "test-token")
	ctx := WithCorrelationID(context.Background(), "corr-1")
	_, err := c.OCR(ctx, testFile("foto.png", "image/png", "x"), "", 0, "", "")
	if err == nil {
		t.Fatal("se esperaba error")
	}
	var up *UpstreamError
	if !errors.As(err, &up) {
		t.Fatalf("error = %T, quiero *UpstreamError", err)
	}
	if up.CorrelationID != "corr-1" {
		t.Fatalf("CorrelationID = %q, quiero el fallback", up.CorrelationID)
	}
}

func TestAIClientTransportErrorHidesURL(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {}))
	baseURL := srv.URL
	srv.Close()

	c := New(baseURL, baseURL, baseURL, "test-token")
	_, err := c.OCR(context.Background(), testFile("foto.png", "image/png", "x"), "", 0, "", "")
	if err == nil {
		t.Fatal("se esperaba error de transporte")
	}
	if strings.Contains(err.Error(), "127.0.0.1") || strings.Contains(err.Error(), "http://") {
		t.Fatalf("el error filtró la URL/host: %q", err.Error())
	}
}

func testFile(name, contentType, body string) File {
	return File{Name: name, ContentType: contentType, Size: int64(len(body)), Reader: bytes.NewReader([]byte(body))}
}
