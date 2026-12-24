package blob

import (
	"bytes"
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

// fakeS3Server implementa el subconjunto path-style S3 (HEAD bucket, PUT/GET/HEAD/DELETE object)
// para validar el cliente minio-go/v7 contra un servidor S3 compatible (SeaweedFS) sin Docker.
type fakeS3Server struct {
	mu      sync.Mutex
	objects map[string][]byte
	meta    map[string]http.Header
}

func newFakeS3Server() *httptest.Server {
	s := &fakeS3Server{
		objects: make(map[string][]byte),
		meta:    make(map[string]http.Header),
	}
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		path := strings.TrimPrefix(r.URL.Path, "/")
		parts := strings.SplitN(path, "/", 2)
		if len(parts) == 1 || parts[1] == "" {
			if r.URL.Query().Has("location") {
				w.Header().Set("Content-Type", "application/xml")
				w.WriteHeader(http.StatusOK)
				_, _ = w.Write([]byte(`<?xml version="1.0" encoding="UTF-8"?><LocationConstraint xmlns="http://s3.amazonaws.com/doc/2006-03-01/">us-east-1</LocationConstraint>`))
				return
			}
			// Bucket check (HEAD /bucket)
			w.WriteHeader(http.StatusOK)
			return
		}
		key := path
		s.mu.Lock()
		defer s.mu.Unlock()

		switch r.Method {
		case http.MethodPut:
			body, _ := io.ReadAll(r.Body)
			if strings.Contains(r.Header.Get("X-Amz-Content-Sha256"), "STREAMING-") {
				body = decodeAwsChunked(body)
			}
			s.objects[key] = body
			hdr := make(http.Header)
			for k, vals := range r.Header {
				if strings.HasPrefix(strings.ToLower(k), "x-amz-meta-") || strings.EqualFold(k, "content-type") {
					hdr[k] = append([]string(nil), vals...)
				}
			}
			s.meta[key] = hdr
			w.Header().Set("ETag", `"synthetic-etag"`)
			w.WriteHeader(http.StatusOK)
		case http.MethodHead:
			body, ok := s.objects[key]
			if !ok {
				w.WriteHeader(http.StatusNotFound)
				return
			}
			for k, vals := range s.meta[key] {
				for _, v := range vals {
					w.Header().Add(k, v)
				}
			}
			w.Header().Set("Content-Length", itoa(len(body)))
			w.Header().Set("ETag", `"synthetic-etag"`)
			w.Header().Set("Last-Modified", time.Now().UTC().Format(http.TimeFormat))
			w.WriteHeader(http.StatusOK)
		case http.MethodGet:
			body, ok := s.objects[key]
			if !ok {
				w.WriteHeader(http.StatusNotFound)
				return
			}
			w.Header().Set("Content-Length", itoa(len(body)))
			w.Header().Set("ETag", `"synthetic-etag"`)
			w.Header().Set("Last-Modified", time.Now().UTC().Format(http.TimeFormat))
			w.WriteHeader(http.StatusOK)
			_, _ = w.Write(body)
		case http.MethodDelete:
			delete(s.objects, key)
			delete(s.meta, key)
			w.WriteHeader(http.StatusNoContent)
		default:
			w.WriteHeader(http.StatusMethodNotAllowed)
		}
	}))
}

func decodeAwsChunked(raw []byte) []byte {
	var out bytes.Buffer
	rest := raw
	for len(rest) > 0 {
		idx := bytes.Index(rest, []byte("\r\n"))
		if idx < 0 {
			break
		}
		header := string(rest[:idx])
		sizeHex := strings.SplitN(header, ";", 2)[0]
		var n int
		for _, ch := range sizeHex {
			n <<= 4
			switch {
			case ch >= '0' && ch <= '9':
				n |= int(ch - '0')
			case ch >= 'a' && ch <= 'f':
				n |= int(ch-'a') + 10
			case ch >= 'A' && ch <= 'F':
				n |= int(ch-'A') + 10
			}
		}
		rest = rest[idx+2:]
		if n == 0 || n > len(rest) {
			break
		}
		out.Write(rest[:n])
		rest = rest[n:]
		if bytes.HasPrefix(rest, []byte("\r\n")) {
			rest = rest[2:]
		}
	}
	return out.Bytes()
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var digits []byte
	for n > 0 {
		digits = append([]byte{byte('0' + n%10)}, digits...)
		n /= 10
	}
	return string(digits)
}

func TestStoreS3UploadDownloadDeleteAndTTL(t *testing.T) {
	srv := newFakeS3Server()
	defer srv.Close()

	endpoint := strings.TrimPrefix(srv.URL, "http://")
	st, err := New(endpoint, "mednexo-test-key", "mednexo-test-secret", "mednexo-uploads", false)
	if err != nil {
		t.Fatalf("New() error = %v", err)
	}

	ctx := context.Background()
	if err := st.Healthy(ctx); err != nil {
		t.Fatalf("Healthy() error = %v", err)
	}

	payload := []byte("ciphertext-zk-blob-synthetic-bytes")
	if err := st.PutWithTTL(ctx, "ephemeral/job-1.bin", bytes.NewReader(payload), int64(len(payload)), "application/octet-stream", 30*time.Minute); err != nil {
		t.Fatalf("PutWithTTL() error = %v", err)
	}

	rc, err := st.Get(ctx, "ephemeral/job-1.bin")
	if err != nil {
		t.Fatalf("Get() error = %v", err)
	}
	got, _ := io.ReadAll(rc)
	_ = rc.Close()
	if !bytes.Equal(got, payload) {
		t.Fatalf("Get() payload mismatch: got %q, want %q", got, payload)
	}

	if err := st.Delete(ctx, "ephemeral/job-1.bin"); err != nil {
		t.Fatalf("Delete() error = %v", err)
	}
	if _, err := st.Get(ctx, "ephemeral/job-1.bin"); err == nil {
		t.Fatal("esperaba error tras Delete(), pero el objeto sigue accesible")
	}
}
