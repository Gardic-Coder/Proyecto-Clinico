package httpapi

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/proyectoclinico/mednexo/apps/api/internal/dlc"
)

func TestDLCCatalogAndCapabilities(t *testing.T) {
	srv, token := newTestMVPServer(t)
	handler := srv.Router()

	// Sin autenticación devuelve 401.
	reqUnauth := httptest.NewRequest(http.MethodGet, "/v1/dlc/catalog", nil)
	recUnauth := httptest.NewRecorder()
	handler.ServeHTTP(recUnauth, reqUnauth)
	if recUnauth.Code != http.StatusUnauthorized {
		t.Fatalf("esperado 401 sin token, got %d", recUnauth.Code)
	}

	// Sin HF_TOKEN ni DLC_LOCAL_DIR: available=false.
	req := httptest.NewRequest(http.MethodGet, "/v1/dlc/catalog", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("esperado 200 en /v1/dlc/catalog, got %d (%s)", rec.Code, rec.Body.String())
	}
	var bundle dlc.Bundle
	if err := json.Unmarshal(rec.Body.Bytes(), &bundle); err != nil {
		t.Fatalf("decode catalog: %v", err)
	}
	if bundle.Version != dlc.ActiveVersion {
		t.Errorf("version esperada %q, got %q", dlc.ActiveVersion, bundle.Version)
	}
	if bundle.Available {
		t.Errorf("available debía ser false sin HF_TOKEN ni DLC_LOCAL_DIR")
	}
	if len(bundle.Artifacts) != 4 {
		t.Fatalf("esperados 4 artefactos, got %d", len(bundle.Artifacts))
	}
	if !strings.Contains(bundle.PublicKeyEd25519PEM, "BEGIN PUBLIC KEY") {
		t.Errorf("falta clave pública Ed25519 en catálogo")
	}
	if bundle.TotalBytes <= 0 {
		t.Errorf("total_bytes debía ser > 0, got %d", bundle.TotalBytes)
	}

	// Con HF_TOKEN configurado: available=true y /v1/capabilities.dlc.enabled=true.
	srv.cfg.DLC.HFToken = "hf_test_readonly_token"

	req2 := httptest.NewRequest(http.MethodGet, "/v1/dlc/catalog", nil)
	req2.Header.Set("Authorization", "Bearer "+token)
	rec2 := httptest.NewRecorder()
	handler.ServeHTTP(rec2, req2)
	if err := json.Unmarshal(rec2.Body.Bytes(), &bundle); err != nil {
		t.Fatalf("decode catalog 2: %v", err)
	}
	if !bundle.Available {
		t.Errorf("available debía ser true con HF_TOKEN")
	}

	reqCap := httptest.NewRequest(http.MethodGet, "/v1/capabilities", nil)
	reqCap.Header.Set("Authorization", "Bearer "+token)
	recCap := httptest.NewRecorder()
	handler.ServeHTTP(recCap, reqCap)
	var caps map[string]capabilityState
	if err := json.Unmarshal(recCap.Body.Bytes(), &caps); err != nil {
		t.Fatalf("decode capabilities: %v", err)
	}
	if !caps["dlc"].Enabled || !caps["dlc"].Healthy {
		t.Errorf("capability dlc debía estar activa con HF_TOKEN, got %+v", caps["dlc"])
	}
}

func TestDLCDownloadNotFoundAndUnavailable(t *testing.T) {
	srv, token := newTestMVPServer(t)
	handler := srv.Router()

	cases := []struct {
		path string
		want int
	}{
		{"/v1/dlc/9.9.9/files/rag_manifest", http.StatusNotFound},
		{"/v1/dlc/" + dlc.ActiveVersion + "/files/no_existe", http.StatusNotFound},
		// Artefacto privado sin HF_TOKEN ni archivo local -> 503.
		{"/v1/dlc/" + dlc.ActiveVersion + "/files/rag_manifest", http.StatusServiceUnavailable},
	}

	for _, tc := range cases {
		req := httptest.NewRequest(http.MethodGet, tc.path, nil)
		req.Header.Set("Authorization", "Bearer "+token)
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		if rec.Code != tc.want {
			t.Errorf("GET %s: esperado %d, got %d (%s)", tc.path, tc.want, rec.Code, rec.Body.String())
		}
	}
}

func TestDLCDownloadFromLocalDirWithRange(t *testing.T) {
	srv, token := newTestMVPServer(t)
	tmpDir := t.TempDir()
	srv.cfg.DLC.LocalDir = tmpDir

	art, ok := dlc.Lookup(dlc.ActiveVersion, "rag_manifest")
	if !ok {
		t.Fatal("artefacto rag_manifest no encontrado en catálogo")
	}
	fullPath := filepath.Join(tmpDir, art.LocalRelPath)
	if err := os.MkdirAll(filepath.Dir(fullPath), 0o755); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	payload := `{"version":"0.1.0","test":true}`
	if err := os.WriteFile(fullPath, []byte(payload), 0o600); err != nil {
		t.Fatalf("write file: %v", err)
	}

	handler := srv.Router()

	// Descarga completa.
	req := httptest.NewRequest(http.MethodGet, art.DownloadPath, nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("esperado 200 desde DLC_LOCAL_DIR, got %d (%s)", rec.Code, rec.Body.String())
	}
	if rec.Body.String() != payload {
		t.Errorf("payload inesperado: %q", rec.Body.String())
	}
	if got := rec.Header().Get("X-Content-SHA256"); got != art.SHA256 {
		t.Errorf("X-Content-SHA256 esperado %q, got %q", art.SHA256, got)
	}

	// Descarga parcial (Range) para reanudación.
	reqRange := httptest.NewRequest(http.MethodGet, art.DownloadPath, nil)
	reqRange.Header.Set("Authorization", "Bearer "+token)
	reqRange.Header.Set("Range", "bytes=0-9")
	recRange := httptest.NewRecorder()
	handler.ServeHTTP(recRange, reqRange)

	if recRange.Code != http.StatusPartialContent {
		t.Fatalf("esperado 206 Partial Content, got %d", recRange.Code)
	}
	if recRange.Body.String() != payload[:10] {
		t.Errorf("rango inesperado: %q", recRange.Body.String())
	}
}

func TestDLCDownloadProxiesHFAndStripsTokenOnRedirect(t *testing.T) {
	const testToken = "hf_secret_do_not_leak"
	const bodyData = "0123456789abcdef-mock-rag-payload"

	var cdnAuthHeader string
	cdn := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		cdnAuthHeader = r.Header.Get("Authorization")
		if r.Header.Get("Range") == "bytes=5-14" {
			w.Header().Set("Content-Range", "bytes 5-14/33")
			w.Header().Set("Content-Length", "10")
			w.WriteHeader(http.StatusPartialContent)
			_, _ = w.Write([]byte(bodyData[5:15]))
			return
		}
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(bodyData))
	}))
	defer cdn.Close()

	var hfAuthHeader string
	var hfPath string
	hf := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hfAuthHeader = r.Header.Get("Authorization")
		hfPath = r.URL.Path
		http.Redirect(w, r, cdn.URL+"/blob/signed", http.StatusFound)
	}))
	defer hf.Close()

	srv, token := newTestMVPServer(t)
	srv.cfg.DLC.HFToken = testToken
	srv.cfg.DLC.HFBaseURL = hf.URL
	handler := srv.Router()

	art, _ := dlc.Lookup(dlc.ActiveVersion, "rag_manifest")
	req := httptest.NewRequest(http.MethodGet, art.DownloadPath, nil)
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Range", "bytes=5-14")
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)

	if rec.Code != http.StatusPartialContent {
		t.Fatalf("esperado 206, got %d (%s)", rec.Code, rec.Body.String())
	}
	if rec.Body.String() != bodyData[5:15] {
		t.Errorf("body esperado %q, got %q", bodyData[5:15], rec.Body.String())
	}
	if hfAuthHeader != "Bearer "+testToken {
		t.Errorf("HF debía recibir Authorization Bearer, got %q", hfAuthHeader)
	}
	if cdnAuthHeader != "" {
		t.Errorf("CDN externo NO debía recibir HF_TOKEN tras redirect, got %q", cdnAuthHeader)
	}
	if !strings.Contains(hfPath, "/datasets/Gardic/mednexo-rag/resolve/") {
		t.Errorf("ruta HF inesperada: %q", hfPath)
	}
	if got := rec.Header().Get("X-Content-SHA256"); got != art.SHA256 {
		t.Errorf("X-Content-SHA256 esperado %q, got %q", art.SHA256, got)
	}
}
