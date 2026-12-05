package aiclient

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"strings"
	"time"
)

// ErrResidualPII indica que el motor DeID no pudo garantizar la redacción.
// El worker debe fallar el job sin persistir resultado.
var ErrResidualPII = errors.New("deid: PII residual")

type Client struct {
	ocrURL  string
	asrURL  string
	deidURL string
	token   string
	http    *http.Client
}

func New(ocrURL, asrURL, deidURL, token string) *Client {
	return &Client{
		ocrURL:  strings.TrimRight(ocrURL, "/"),
		asrURL:  strings.TrimRight(asrURL, "/"),
		deidURL: strings.TrimRight(deidURL, "/"),
		token:   token,
		http: &http.Client{
			Transport: &http.Transport{
				MaxIdleConns:        20,
				MaxIdleConnsPerHost: 10,
				IdleConnTimeout:     90 * time.Second,
			},
		},
	}
}

func (c *Client) HasOCR() bool  { return c.ocrURL != "" }
func (c *Client) HasASR() bool  { return c.asrURL != "" }
func (c *Client) HasDeID() bool { return c.deidURL != "" }

type Block struct {
	Text       string    `json:"text"`
	BBox       []float64 `json:"bbox,omitempty"`
	Confidence float64   `json:"confidence,omitempty"`
	Line       int       `json:"line,omitempty"`
}

type Segment struct {
	Start float64 `json:"start"`
	End   float64 `json:"end"`
	Text  string  `json:"text"`
}

type OCRResult struct {
	Text   string          `json:"text"`
	Blocks []Block         `json:"blocks"`
	Meta   json.RawMessage `json:"meta"`
}

type ASRResult struct {
	Text      string          `json:"text"`
	Segments  []Segment       `json:"segments"`
	Language  string          `json:"language"`
	DurationS float64         `json:"duration_s"`
	Meta      json.RawMessage `json:"meta"`
}

type EntityCount struct {
	Type  string `json:"type"`
	Count int    `json:"count"`
}

type DeIDResult struct {
	Text     string            `json:"text"`
	Entities []EntityCount     `json:"entities"`
	Mapping  map[string]string `json:"mapping,omitempty"`
	Meta     json.RawMessage   `json:"meta"`
}

// DeIDBatchResult es la respuesta de /v1/deid/scan-multi: un texto redactado
// por cada entrada, con tokens compartidos y un único mapping.
type DeIDBatchResult struct {
	Texts    []string          `json:"texts"`
	Entities []EntityCount     `json:"entities"`
	Mapping  map[string]string `json:"mapping,omitempty"`
	Meta     json.RawMessage   `json:"meta"`
}

type ocrOptions struct {
	Lang string `json:"lang,omitempty"`
	PSM  int    `json:"psm,omitempty"`
}

type asrOptions struct {
	Language string `json:"language,omitempty"`
	Model    string `json:"model,omitempty"`
}

func (c *Client) OCR(ctx context.Context, filename, contentType string, data []byte, lang string, psm int, engine, preprocessMode string) (OCRResult, error) {
	var out OCRResult
	if c.ocrURL == "" {
		return out, fmt.Errorf("módulo OCR deshabilitado")
	}
	fields := map[string]string{}
	if lang != "" {
		fields["lang"] = lang
	}
	if psm > 0 {
		fields["psm"] = fmt.Sprint(psm)
	}
	if engine != "" {
		fields["engine"] = engine
	}
	if preprocessMode != "" {
		fields["preprocess"] = preprocessMode
	}
	err := c.postFile(ctx, ServiceOCR, c.ocrURL+"/v1/ocr", filename, contentType, data, fields, 3*time.Minute, &out)
	return out, err
}

func (c *Client) ASR(ctx context.Context, filename, contentType string, data []byte, language string) (ASRResult, error) {
	var out ASRResult
	if c.asrURL == "" {
		return out, fmt.Errorf("módulo ASR deshabilitado")
	}
	fields := map[string]string{}
	if language != "" {
		fields["language"] = language
	}
	err := c.postFile(ctx, ServiceASR, c.asrURL+"/v1/asr", filename, contentType, data, fields, 20*time.Minute, &out)
	return out, err
}

type deidRequest struct {
	Text  string `json:"text"`
	Mode  string `json:"mode"`
	Debug bool   `json:"debug"`
}

func (c *Client) DeID(ctx context.Context, text, mode string, debug bool) (DeIDResult, error) {
	var out DeIDResult
	if c.deidURL == "" {
		return out, fmt.Errorf("módulo DeID deshabilitado")
	}
	body, err := json.Marshal(deidRequest{Text: text, Mode: mode, Debug: debug})
	if err != nil {
		return out, err
	}
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	correlationID := CorrelationIDFromContext(ctx)

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.deidURL+"/v1/deid/scan", bytes.NewReader(body))
	if err != nil {
		return out, &UpstreamError{Service: ServiceDeID, Reason: ReasonRequest, CorrelationID: correlationID}
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Internal-Token", c.token)
	setCorrelationID(req, correlationID)

	resp, err := c.http.Do(req)
	if err != nil {
		return out, &UpstreamError{Service: ServiceDeID, Reason: ReasonTransport, CorrelationID: correlationID}
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return out, &UpstreamError{
			Service:       ServiceDeID,
			Reason:        ReasonStatus,
			StatusCode:    resp.StatusCode,
			CorrelationID: responseCorrelationID(resp, correlationID),
		}
	}
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		return out, &UpstreamError{
			Service:       ServiceDeID,
			Reason:        ReasonDecode,
			CorrelationID: responseCorrelationID(resp, correlationID),
		}
	}
	return out, nil
}

type deidBatchRequest struct {
	Texts []string `json:"texts"`
	Mode  string   `json:"mode"`
}

// DeIDBatch redacta el texto agregado y sus bloques/segmentos en una sola
// llamada, con tokens compartidos. Si el motor detecta PII residual devuelve
// ErrResidualPII para que el worker falle cerrado.
func (c *Client) DeIDBatch(ctx context.Context, texts []string, mode string) (DeIDBatchResult, error) {
	var out DeIDBatchResult
	if c.deidURL == "" {
		return out, fmt.Errorf("módulo DeID deshabilitado")
	}
	if len(texts) == 0 {
		return out, fmt.Errorf("deid: lote vacío")
	}
	body, err := json.Marshal(deidBatchRequest{Texts: texts, Mode: mode})
	if err != nil {
		return out, err
	}
	ctx, cancel := context.WithTimeout(ctx, 60*time.Second)
	defer cancel()
	correlationID := CorrelationIDFromContext(ctx)

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.deidURL+"/v1/deid/scan-multi", bytes.NewReader(body))
	if err != nil {
		return out, &UpstreamError{Service: ServiceDeID, Reason: ReasonRequest, CorrelationID: correlationID}
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Internal-Token", c.token)
	setCorrelationID(req, correlationID)

	resp, err := c.http.Do(req)
	if err != nil {
		return out, &UpstreamError{Service: ServiceDeID, Reason: ReasonTransport, CorrelationID: correlationID}
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		// El snippet solo se usa para reconocer el sentinel de PII residual;
		// nunca se propaga ni se registra.
		snippet := readSnippet(resp.Body)
		if resp.StatusCode == http.StatusInternalServerError && strings.Contains(snippet, "residual_pii") {
			return out, ErrResidualPII
		}
		return out, &UpstreamError{
			Service:       ServiceDeID,
			Reason:        ReasonStatus,
			StatusCode:    resp.StatusCode,
			CorrelationID: responseCorrelationID(resp, correlationID),
		}
	}
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		return out, &UpstreamError{
			Service:       ServiceDeID,
			Reason:        ReasonDecode,
			CorrelationID: responseCorrelationID(resp, correlationID),
		}
	}
	return out, nil
}

func (c *Client) postFile(ctx context.Context, service, url, filename, contentType string, data []byte, fields map[string]string, timeout time.Duration, out any) error {
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	correlationID := CorrelationIDFromContext(ctx)

	var buf bytes.Buffer
	mw := multipart.NewWriter(&buf)
	part, err := mw.CreateFormFile("file", filename)
	if err != nil {
		return err
	}
	if _, err := part.Write(data); err != nil {
		return err
	}
	for k, v := range fields {
		if err := mw.WriteField(k, v); err != nil {
			return err
		}
	}
	if err := mw.Close(); err != nil {
		return err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, &buf)
	if err != nil {
		return &UpstreamError{Service: service, Reason: ReasonRequest, CorrelationID: correlationID}
	}
	req.Header.Set("Content-Type", mw.FormDataContentType())
	req.Header.Set("X-Internal-Token", c.token)
	setCorrelationID(req, correlationID)

	resp, err := c.http.Do(req)
	if err != nil {
		return &UpstreamError{Service: service, Reason: ReasonTransport, CorrelationID: correlationID}
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return &UpstreamError{
			Service:       service,
			Reason:        ReasonStatus,
			StatusCode:    resp.StatusCode,
			CorrelationID: responseCorrelationID(resp, correlationID),
		}
	}
	if err := json.NewDecoder(resp.Body).Decode(out); err != nil {
		return &UpstreamError{
			Service:       service,
			Reason:        ReasonDecode,
			CorrelationID: responseCorrelationID(resp, correlationID),
		}
	}
	return nil
}

func (c *Client) Healthy(ctx context.Context, baseURL string) error {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, strings.TrimRight(baseURL, "/")+"/healthz", nil)
	if err != nil {
		return err
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("healthz: status %d", resp.StatusCode)
	}
	return nil
}

func setCorrelationID(req *http.Request, correlationID string) {
	if correlationID != "" {
		req.Header.Set("X-Correlation-ID", correlationID)
	}
}

func responseCorrelationID(resp *http.Response, fallback string) string {
	id := strings.TrimSpace(resp.Header.Get("X-Correlation-ID"))
	if id != "" && validCorrelationID(id) {
		return id
	}
	return fallback
}

// readSnippet solo se usa para reconocer el sentinel interno "residual_pii".
// El resultado nunca se incluye en un error, ni se registra en logs.
func readSnippet(r io.Reader) string {
	b, _ := io.ReadAll(io.LimitReader(r, 512))
	return strings.TrimSpace(string(b))
}

func validCorrelationID(id string) bool {
	if id == "" || len(id) > 64 {
		return false
	}
	for _, r := range id {
		switch {
		case r >= 'a' && r <= 'z':
		case r >= 'A' && r <= 'Z':
		case r >= '0' && r <= '9':
		case r == '.', r == '_', r == ':', r == '-':
		default:
			return false
		}
	}
	return true
}
