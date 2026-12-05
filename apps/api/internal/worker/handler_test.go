package worker

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/hibiken/asynq"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
)

type fakeJobStore struct {
	job          domain.Job
	status       domain.JobStatus
	errMsg       string
	finished     []byte
	finishCalls  int
	savedMapping []byte
	deidEvents   int
}

func (f *fakeJobStore) JobByID(context.Context, string) (domain.Job, error) {
	return f.job, nil
}

func (f *fakeJobStore) SetJobStatus(_ context.Context, _ string, status domain.JobStatus, errMsg string) error {
	f.status = status
	f.errMsg = errMsg
	return nil
}

func (f *fakeJobStore) FinishJob(_ context.Context, _ string, result []byte, _, _ string, _ int) error {
	f.finishCalls++
	f.finished = result
	return nil
}

func (f *fakeJobStore) SaveMapping(_ context.Context, _ string, ciphertext []byte, _ time.Time) error {
	f.savedMapping = ciphertext
	return nil
}

func (f *fakeJobStore) InsertDeidEvent(context.Context, string, string, []byte, int, int) error {
	f.deidEvents++
	return nil
}

type fakeBlobStore struct {
	data    []byte
	deleted bool
}

func (f *fakeBlobStore) Get(context.Context, string) (io.ReadCloser, error) {
	return io.NopCloser(bytes.NewReader(f.data)), nil
}

func (f *fakeBlobStore) Delete(context.Context, string) error {
	f.deleted = true
	return nil
}

func newFakeAI(t *testing.T, ocrJSON, deidJSON string) *aiclient.Client {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("/v1/ocr", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, ocrJSON)
	})
	mux.HandleFunc("/v1/deid/scan-multi", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, deidJSON)
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	return aiclient.New(srv.URL, "", srv.URL, "test-token")
}

func newTestHandler(t *testing.T, ocrJSON, deidJSON string) (*Handler, *fakeJobStore, *fakeBlobStore) {
	t.Helper()
	jobs := &fakeJobStore{job: domain.Job{
		ID:          "job-1",
		Kind:        domain.KindOCR,
		Status:      domain.StatusQueued,
		Ext:         "png",
		ContentType: "image/png",
		SizeBytes:   16,
		ObjectKey:   "jobs/job-1.png",
	}}
	blobs := &fakeBlobStore{data: []byte("imagen-sintetica")}
	h := NewHandler(
		jobs,
		blobs,
		newFakeAI(t, ocrJSON, deidJSON),
		slog.New(slog.NewTextHandler(io.Discard, nil)),
		make([]byte, 32),
	)
	return h, jobs, blobs
}

func runJob(t *testing.T, h *Handler) error {
	t.Helper()
	return h.Process(context.Background(), asynq.NewTask("ai:ocr", []byte(`{"job_id":"job-1"}`)))
}

const ocrWithBlocks = `{
  "text": "Paciente: María Rodríguez",
  "blocks": [
    {"text": "Paciente: María", "line": 1},
    {"text": "MARÍA   RODRÍGUEZ refiere cefalea", "line": 2}
  ],
  "meta": {"model": "fake-ocr", "version": "1"}
}`

func TestProcessFailsClosedWhenBlockStillHasPII(t *testing.T) {
	// El fake simula un motor que redacta el texto agregado pero deja pasar la
	// variante del bloque. La verificación en Go debe impedir persistir result.
	deidLeaky := `{
	  "texts": [
	    "Paciente: [PACIENTE_1]",
	    "Paciente: [PACIENTE_1]",
	    "MARÍA   RODRÍGUEZ refiere cefalea"
	  ],
	  "entities": [{"type": "PERSON", "count": 1}],
	  "mapping": {"[PACIENTE_1]": "María Rodríguez"},
	  "meta": {"latency_ms": 1}
	}`
	h, jobs, blobs := newTestHandler(t, ocrWithBlocks, deidLeaky)

	if err := runJob(t, h); err != nil {
		t.Fatalf("Process devolvió error: %v", err)
	}

	if jobs.finishCalls != 0 {
		t.Fatal("no debía persistir resultado cuando queda PII residual")
	}
	if jobs.status != domain.StatusFailed {
		t.Fatalf("estado = %q, quiero failed", jobs.status)
	}
	if jobs.errMsg != "deid_residual_pii" {
		t.Fatalf("error = %q, quiero deid_residual_pii", jobs.errMsg)
	}
	if len(jobs.savedMapping) != 0 {
		t.Fatal("no debía guardar el mapping de un job fallido")
	}
	if jobs.deidEvents != 0 {
		t.Fatal("no debía registrar deid_event de un job fallido")
	}
	if !blobs.deleted {
		t.Fatal("el artefacto debía borrarse")
	}
}

func TestProcessRedactsTextAndBlocksWithSharedTokens(t *testing.T) {
	deidClean := `{
	  "texts": [
	    "Paciente: [PACIENTE_1]",
	    "Paciente: [PACIENTE_1]",
	    "[PACIENTE_1] refiere cefalea"
	  ],
	  "entities": [{"type": "PERSON", "count": 1}],
	  "mapping": {"[PACIENTE_1]": "María Rodríguez"},
	  "meta": {"latency_ms": 1}
	}`
	h, jobs, _ := newTestHandler(t, ocrWithBlocks, deidClean)

	if err := runJob(t, h); err != nil {
		t.Fatalf("Process devolvió error: %v", err)
	}
	if jobs.finishCalls != 1 {
		t.Fatalf("FinishJob llamado %d veces, quiero 1", jobs.finishCalls)
	}
	if len(jobs.savedMapping) == 0 {
		t.Fatal("debía guardar el mapping cifrado")
	}
	if jobs.deidEvents != 1 {
		t.Fatalf("deid_events = %d, quiero 1", jobs.deidEvents)
	}

	var result struct {
		Text   string           `json:"text"`
		Blocks []aiclient.Block `json:"blocks"`
	}
	if err := json.Unmarshal(jobs.finished, &result); err != nil {
		t.Fatalf("result inválido: %v", err)
	}
	if result.Text != "Paciente: [PACIENTE_1]" {
		t.Fatalf("text = %q", result.Text)
	}
	if len(result.Blocks) != 2 {
		t.Fatalf("blocks = %d, quiero 2", len(result.Blocks))
	}
	if result.Blocks[1].Text != "[PACIENTE_1] refiere cefalea" {
		t.Fatalf("block[1] = %q", result.Blocks[1].Text)
	}
	if strings.Contains(strings.ToLower(result.Blocks[1].Text), "rodríguez") {
		t.Fatal("el bloque conserva PII")
	}
}

func TestProcessRejectsInvalidDeIDBatchSize(t *testing.T) {
	deidShort := `{
	  "texts": ["Paciente: [PACIENTE_1]"],
	  "entities": [],
	  "mapping": {},
	  "meta": {}
	}`
	h, jobs, _ := newTestHandler(t, ocrWithBlocks, deidShort)

	if err := runJob(t, h); err != nil {
		t.Fatalf("Process devolvió error: %v", err)
	}
	if jobs.finishCalls != 0 {
		t.Fatal("no debía persistir un lote incompleto")
	}
	if jobs.errMsg != "deid_invalid_response" {
		t.Fatalf("error = %q, quiero deid_invalid_response", jobs.errMsg)
	}
}

func TestVerifyNoResidualDetectsCasingAndSpacing(t *testing.T) {
	mapping := map[string]string{"[PACIENTE_1]": "María Rodríguez"}
	for _, text := range []string{
		"MARÍA   RODRÍGUEZ refiere cefalea",
		"maría\nrodríguez",
		"María\tRodríguez",
	} {
		if err := verifyNoResidual([]string{text}, mapping); !errors.Is(err, ErrResidualPII) {
			t.Fatalf("debía detectar PII residual en %q, got %v", text, err)
		}
	}
}

func TestVerifyNoResidualAcceptsCleanAndShortValues(t *testing.T) {
	mapping := map[string]string{
		"[PACIENTE_1]": "María Rodríguez",
		"[ID_1]":       "V-1",
	}
	clean := []string{"Paciente: [PACIENTE_1]", "[PACIENTE_1] refiere cefalea"}
	if err := verifyNoResidual(clean, mapping); err != nil {
		t.Fatalf("texto limpio marcado como residual: %v", err)
	}
}

func TestPublicErrorUsesStableCodes(t *testing.T) {
	if got := publicError(ErrInvalidDeIDResponse); got != "deid_invalid_response" {
		t.Fatalf("publicError = %q", got)
	}
	if got := publicError(ErrResidualPII); got != "deid_residual_pii" {
		t.Fatalf("publicError = %q", got)
	}
	if got := publicError(aiclient.ErrResidualPII); got != "deid_residual_pii" {
		t.Fatalf("publicError = %q", got)
	}
}

func TestPublicErrorReturnsStableCodes(t *testing.T) {
	cases := []struct {
		name string
		err  error
		want string
	}{
		{
			name: "ocr upstream",
			err:  jobErr(domain.JobErrorOCRFailed, &aiclient.UpstreamError{Service: aiclient.ServiceOCR, StatusCode: 500}),
			want: domain.JobErrorOCRFailed,
		},
		{
			name: "asr upstream",
			err:  jobErr(domain.JobErrorASRFailed, &aiclient.UpstreamError{Service: aiclient.ServiceASR, StatusCode: 500}),
			want: domain.JobErrorASRFailed,
		},
		{
			name: "deid upstream",
			err:  jobErr(domain.JobErrorDeIDFailed, &aiclient.UpstreamError{Service: aiclient.ServiceDeID, StatusCode: 500}),
			want: domain.JobErrorDeIDFailed,
		},
		{
			name: "direct upstream",
			err:  &aiclient.UpstreamError{Service: aiclient.ServiceOCR, StatusCode: 502},
			want: domain.JobErrorOCRFailed,
		},
		{
			name: "desconocido",
			err:  fmt.Errorf("fallo raro"),
			want: domain.JobErrorGeneric,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := publicError(tc.err); got != tc.want {
				t.Fatalf("publicError = %q, quiero %q", got, tc.want)
			}
		})
	}
}

func TestPublicErrorNeverLeaksClinicalText(t *testing.T) {
	raw := fmt.Errorf("Paciente Ana Pérez C.I. V-12345678 /tmp/nota.png http://ai-ocr:8000")
	got := publicError(jobErr(domain.JobErrorOCRFailed, raw))
	if got != domain.JobErrorOCRFailed {
		t.Fatalf("publicError = %q, quiero %q", got, domain.JobErrorOCRFailed)
	}
	if strings.Contains(got, "Ana") || strings.Contains(got, "V-12345678") || strings.Contains(got, "/tmp") {
		t.Fatalf("publicError filtró texto clínico: %q", got)
	}
}

func TestPublicErrorNil(t *testing.T) {
	if got := publicError(nil); got != "" {
		t.Fatalf("publicError(nil) = %q", got)
	}
}
