package aiclient

import "fmt"

// Servicios internos del cliente de IA.
const (
	ServiceOCR  = "ocr"
	ServiceASR  = "asr"
	ServiceDeID = "deid"
)

// Motivos de fallo de una llamada al servicio de IA.
const (
	ReasonStatus    = "status"
	ReasonTransport = "transport"
	ReasonRequest   = "request"
	ReasonDecode    = "decode"
	ReasonUpload    = "upload"
)

// UpstreamError es el error seguro que devuelve el cliente de IA. Deliberadamente
// no conserva el body de la respuesta, la URL ni el error de transporte: solo
// servicio, motivo, estado HTTP y el identificador de correlación.
type UpstreamError struct {
	Service       string
	Reason        string
	StatusCode    int
	CorrelationID string
}

func (e *UpstreamError) Error() string {
	service := e.Service
	if service == "" {
		service = "ai"
	}
	reason := e.Reason
	if reason == "" {
		reason = "upstream_error"
	}
	correlationID := e.CorrelationID
	if correlationID == "" {
		correlationID = "none"
	}
	if e.StatusCode > 0 {
		return fmt.Sprintf("%s: %s status %d (correlation_id=%s)", service, reason, e.StatusCode, correlationID)
	}
	return fmt.Sprintf("%s: %s (correlation_id=%s)", service, reason, correlationID)
}
