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

func TestPostFileStreamsWithContentLength(t *testing.T) {
	payload := []byte("imagen-sintetica")
	var gotBody []byte
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if got := r.Header.Get("X-File-Size"); got != "16" {
			t.Errorf("X-File-Size = %q", got)
		}
		if got := r.Header.Get("X-File-Content-Type"); got != "image/png" {
			t.Errorf("X-File-Content-Type = %q", got)
		}
		if r.ContentLength <= 0 {
			t.Errorf("ContentLength = %d", r.ContentLength)
		}
		body, err := io.ReadAll(r.Body)
		if err != nil {
			t.Errorf("leer body: %v", err)
		}
		if int64(len(body)) != r.ContentLength {
			t.Errorf("body = %d, ContentLength = %d", len(body), r.ContentLength)
		}
		gotBody = body
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{"text":"","blocks":[],"meta":{}}`)
	}))
	defer srv.Close()

	c := New(srv.URL, "", "", "token")
	_, err := c.OCR(context.Background(), File{
		Name:        "foto.png",
		ContentType: "image/png",
		Size:        int64(len(payload)),
		Reader:      bytes.NewReader(payload),
	}, "", 0, "", "")
	if err != nil {
		t.Fatalf("OCR: %v", err)
	}
	if !bytes.Contains(gotBody, payload) {
		t.Fatalf("el body multipart no contiene el archivo")
	}
	if !bytes.Contains(gotBody, []byte(`name="file"`)) {
		t.Fatalf("el body multipart no contiene la parte file")
	}
}

func TestPostFileShortReadFails(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.Copy(io.Discard, r.Body)
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{"text":"","blocks":[],"meta":{}}`)
	}))
	defer srv.Close()

	c := New(srv.URL, "", "", "token")
	_, err := c.OCR(context.Background(), File{
		Name:        "foto.png",
		ContentType: "image/png",
		Size:        100,
		Reader:      strings.NewReader("corto"),
	}, "", 0, "", "")
	if err == nil {
		t.Fatal("se esperaba error por short-read")
	}
	var up *UpstreamError
	if !errors.As(err, &up) {
		t.Fatalf("error = %T, quiero *UpstreamError", err)
	}
	if up.Reason != ReasonUpload && up.Reason != ReasonTransport {
		t.Fatalf("Reason = %q", up.Reason)
	}
}

func TestPostFileRejectsEmptyFile(t *testing.T) {
	c := New("http://example.invalid", "", "", "token")
	_, err := c.OCR(context.Background(), File{Name: "foto.png", Size: 0}, "", 0, "", "")
	if err == nil {
		t.Fatal("se esperaba error")
	}
	var up *UpstreamError
	if !errors.As(err, &up) || up.Reason != ReasonUpload {
		t.Fatalf("error = %v", err)
	}
}
