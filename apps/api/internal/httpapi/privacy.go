package httpapi

import (
	_ "embed"
	"net/http"
)

//go:embed privacy.html
var privacyPolicyHTML []byte

func (s *Server) privacy(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "public, max-age=300")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(privacyPolicyHTML)
}
