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
	"net/textproto"
	"strconv"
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

func (c *Client) OCR(ctx context.Context, file File, lang string, psm int, engine, preprocessMode string) (OCRResult, error) {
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
	err := c.postFile(ctx, ServiceOCR, c.ocrURL+"/v1/ocr", file, fields, 3*time.Minute, &out)
	return out, err
}

func (c *Client) ASR(ctx context.Context, file File, language string) (ASRResult, error) {
	var out ASRResult
	if c.asrURL == "" {
		return out, fmt.Errorf("módulo ASR deshabilitado")
	}
	fields := map[string]string{}
	if language != "" {
		fields["language"] = language
	}
	// 60 s de margen sobre ASR_TIMEOUT_S (1200 s) en services/ai para recibir 504 limpio.
	err := c.postFile(ctx, ServiceASR, c.asrURL+"/v1/asr", file, fields, 21*time.Minute, &out)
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

func (c *Client) postFile(ctx context.Context, service, url string, file File, fields map[string]string, timeout time.Duration, out any) error {
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	correlationID := CorrelationIDFromContext(ctx)

	if file.Reader == nil || file.Size <= 0 {
		return &UpstreamError{Service: service, Reason: ReasonUpload, CorrelationID: correlationID}
	}

	boundary, contentLength, err := multipartLayout(file, fields)
	if err != nil {
		return &UpstreamError{Service: service, Reason: ReasonUpload, CorrelationID: correlationID}
	}

	pr, pw := io.Pipe()
	mw := multipart.NewWriter(pw)
	if err := mw.SetBoundary(boundary); err != nil {
		_ = pr.CloseWithError(err)
		return &UpstreamError{Service: service, Reason: ReasonUpload, CorrelationID: correlationID}
	}
	writeErr := make(chan error, 1)
	go func() {
		err := writeMultipart(mw, file, fields)
		if err != nil {
			_ = pw.CloseWithError(err)
		} else {
			_ = pw.Close()
		}
		writeErr <- err
	}()

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, pr)
	if err != nil {
		_ = pr.CloseWithError(err)
		return &UpstreamError{Service: service, Reason: ReasonRequest, CorrelationID: correlationID}
	}
	req.ContentLength = contentLength
	req.Header.Set("Content-Type", mw.FormDataContentType())
	req.Header.Set("X-Internal-Token", c.token)
	req.Header.Set("X-File-Size", strconv.FormatInt(file.Size, 10))
	req.Header.Set("X-File-Content-Type", file.ContentType)
	setCorrelationID(req, correlationID)

	resp, err := c.http.Do(req)
	if err != nil {
		_ = pr.CloseWithError(err)
		select {
		case we := <-writeErr:
			if we != nil {
				return &UpstreamError{Service: service, Reason: ReasonUpload, CorrelationID: correlationID}
			}
		default:
		}
		return &UpstreamError{Service: service, Reason: ReasonTransport, CorrelationID: correlationID}
	}
	defer resp.Body.Close()
	defer pr.Close()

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

func multipartLayout(file File, fields map[string]string) (string, int64, error) {
	boundary := multipart.NewWriter(io.Discard).Boundary()
	envelope, err := buildEnvelope(boundary, file, fields)
	if err != nil {
		return "", 0, err
	}
	return boundary, int64(envelope.Len()) + file.Size, nil
}

func buildEnvelope(boundary string, file File, fields map[string]string) (*bytes.Buffer, error) {
	var buf bytes.Buffer
	mw := multipart.NewWriter(&buf)
	if err := mw.SetBoundary(boundary); err != nil {
		return nil, err
	}
	if err := writeFields(mw, fields); err != nil {
		return nil, err
	}
	if _, err := mw.CreatePart(filePartHeader(file)); err != nil {
		return nil, err
	}
	if err := mw.Close(); err != nil {
		return nil, err
	}
	return &buf, nil
}

func writeMultipart(mw *multipart.Writer, file File, fields map[string]string) error {
	if err := writeFields(mw, fields); err != nil {
		_ = mw.Close()
		return err
	}
	part, err := mw.CreatePart(filePartHeader(file))
	if err != nil {
		_ = mw.Close()
		return err
	}
	n, err := io.Copy(part, io.LimitReader(file.Reader, file.Size))
	if err != nil {
		_ = mw.Close()
		return err
	}
	if n != file.Size {
		_ = mw.Close()
		return io.ErrUnexpectedEOF
	}
	return mw.Close()
}

func writeFields(mw *multipart.Writer, fields map[string]string) error {
	for k, v := range fields {
		if err := mw.WriteField(k, v); err != nil {
			return err
		}
	}
	return nil
}

func filePartHeader(file File) textproto.MIMEHeader {
	h := make(textproto.MIMEHeader)
	h.Set("Content-Disposition", fmt.Sprintf(`form-data; name="file"; filename="%s"`, file.Name))
	h.Set("Content-Type", file.ContentType)
	return h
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
