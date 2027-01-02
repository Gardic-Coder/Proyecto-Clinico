package httpapi

import (
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/proyectoclinico/mednexo/apps/api/internal/dlc"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
)

// dlcHTTPClient se usa para hacer streaming de artefactos desde HF sin
// timeout de cuerpo total (controlado por el contexto de la petición HTTP).
var dlcHTTPClient = &http.Client{
	Transport: &http.Transport{
		ResponseHeaderTimeout: 30 * time.Second,
		IdleConnTimeout:       90 * time.Second,
	},
	CheckRedirect: func(req *http.Request, via []*http.Request) error {
		if len(via) >= 10 {
			return fmt.Errorf("demasiadas redirecciones")
		}
		// Al redirigir a un host CDN/Xet externo, nunca reenviar HF_TOKEN.
		if len(via) > 0 && req.URL.Host != via[0].URL.Host {
			req.Header.Del("Authorization")
		}
		return nil
	},
}

func (s *Server) dlcLocalFile(a dlc.Artifact) (string, bool) {
	dir := strings.TrimSpace(s.cfg.DLC.LocalDir)
	if dir == "" {
		return "", false
	}
	candidate := filepath.Join(dir, a.LocalRelPath)
	info, err := os.Stat(candidate)
	if err != nil || info.IsDir() {
		return "", false
	}
	return candidate, true
}

func (s *Server) dlcAvailable() bool {
	if strings.TrimSpace(s.cfg.DLC.HFToken) != "" {
		return true
	}
	// Si no hay HF_TOKEN, el DLC sigue disponible si todos los artefactos
	// privados existen en DLC_LOCAL_DIR.
	for _, a := range dlc.ActiveArtifacts() {
		if !a.RequiresToken {
			continue
		}
		if _, ok := s.dlcLocalFile(a); !ok {
			return false
		}
	}
	return true
}

func (s *Server) dlcCatalog(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, max-age=300")
	httpx.JSON(w, http.StatusOK, dlc.ActiveBundle(s.dlcAvailable()))
}

func (s *Server) dlcDownloadArtifact(w http.ResponseWriter, r *http.Request) {
	version := chi.URLParam(r, "version")
	artifactID := chi.URLParam(r, "artifactId")

	artifact, ok := dlc.Lookup(version, artifactID)
	if !ok {
		httpx.Error(w, r, http.StatusNotFound, "dlc_artifact_not_found", "artefacto DLC no encontrado")
		return
	}

	// Libera el WriteTimeout de 5 min para descargas largas en redes móviles.
	rc := http.NewResponseController(w)
	_ = rc.SetWriteDeadline(time.Time{})

	w.Header().Set("X-Content-SHA256", artifact.SHA256)
	w.Header().Set("Content-Disposition", fmt.Sprintf("attachment; filename=%q", artifact.Filename))
	w.Header().Set("Cache-Control", "private, max-age=3600")

	// 1) Fast-path: archivo local en DLC_LOCAL_DIR (soporta Range automáticamente).
	if localPath, ok := s.dlcLocalFile(artifact); ok {
		w.Header().Set("Content-Type", artifact.ContentType)
		http.ServeFile(w, r, localPath)
		return
	}

	// 2) Streaming proxy desde Hugging Face fijado por revisión.
	hfToken := strings.TrimSpace(s.cfg.DLC.HFToken)
	if artifact.RequiresToken && hfToken == "" {
		httpx.Error(w, r, http.StatusServiceUnavailable, "dlc_unavailable", "el servidor no tiene configurado HF_TOKEN para descargar el paquete DLC")
		return
	}

	baseURL := strings.TrimRight(strings.TrimSpace(s.cfg.DLC.HFBaseURL), "/")
	if baseURL == "" {
		baseURL = "https://huggingface.co"
	}
	upstreamURL := artifact.UpstreamURL(baseURL)

	// #nosec G704 -- URL construida desde HFBaseURL de configuración del servidor y catálogo interno.
	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, upstreamURL, nil)
	if err != nil {
		httpx.Error(w, r, http.StatusInternalServerError, "dlc_request_failed", "no se pudo preparar la descarga del artefacto")
		return
	}
	if hfToken != "" {
		req.Header.Set("Authorization", "Bearer "+hfToken)
	}
	if rangeHdr := strings.TrimSpace(r.Header.Get("Range")); rangeHdr != "" {
		req.Header.Set("Range", rangeHdr)
	}

	// #nosec G704 -- petición hacia HFBaseURL configurado en servidor (sin URL controlada por usuario).
	resp, err := dlcHTTPClient.Do(req)
	if err != nil {
		s.log.Warn("dlc upstream failed", "artifact", artifact.ID, "error", err.Error())
		httpx.Error(w, r, http.StatusBadGateway, "dlc_upstream_failed", "no se pudo obtener el artefacto DLC")
		return
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusPartialContent {
		s.log.Warn("dlc upstream status", "artifact", artifact.ID, "status", resp.StatusCode)
		if resp.StatusCode == http.StatusRequestedRangeNotSatisfiable {
			if cr := resp.Header.Get("Content-Range"); cr != "" {
				w.Header().Set("Content-Range", cr)
			}
			w.WriteHeader(http.StatusRequestedRangeNotSatisfiable)
			return
		}
		httpx.Error(w, r, http.StatusBadGateway, "dlc_upstream_status", "el origen de artefactos devolvió un error")
		return
	}

	w.Header().Set("Content-Type", artifact.ContentType)
	w.Header().Set("Accept-Ranges", "bytes")
	if cl := resp.Header.Get("Content-Length"); cl != "" {
		w.Header().Set("Content-Length", cl)
	}
	if cr := resp.Header.Get("Content-Range"); cr != "" {
		w.Header().Set("Content-Range", cr)
	}
	w.WriteHeader(resp.StatusCode)
	_, _ = io.Copy(w, resp.Body)
}
