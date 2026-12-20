package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/go-chi/chi/v5"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/cryptox"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

type fakeJobStore struct {
	jobs     map[string]domain.Job
	mappings map[string][]byte
}

func (f *fakeJobStore) CreateJob(_ context.Context, j domain.Job) error {
	f.jobs[j.ID] = j
	return nil
}

func (f *fakeJobStore) SetJobStatus(_ context.Context, id string, status domain.JobStatus, errMsg string) error {
	j := f.jobs[id]
	j.Status = status
	j.Error = errMsg
	f.jobs[id] = j
	return nil
}

func (f *fakeJobStore) JobByIDForUser(_ context.Context, id, userID string) (domain.Job, error) {
	j, ok := f.jobs[id]
	if !ok || j.UserID != userID {
		return domain.Job{}, store.ErrNotFound
	}
	return j, nil
}

func (f *fakeJobStore) DeleteJob(_ context.Context, id, userID string) (string, error) {
	j, ok := f.jobs[id]
	if !ok || j.UserID != userID {
		return "", store.ErrNotFound
	}
	delete(f.jobs, id)
	delete(f.mappings, id)
	return j.ObjectKey, nil
}

func (f *fakeJobStore) Mapping(_ context.Context, jobID string) ([]byte, error) {
	ct, ok := f.mappings[jobID]
	if !ok {
		return nil, store.ErrNotFound
	}
	return ct, nil
}

func TestGetJobMappingAADAndAudit(t *testing.T) {
	key, err := cryptox.NewKey()
	if err != nil {
		t.Fatalf("NewKey: %v", err)
	}
	fakeAuth := newFakeAuthStore()
	fakeJobs := &fakeJobStore{
		jobs: map[string]domain.Job{
			"job-1": {ID: "job-1", UserID: "user-1", Kind: domain.KindOCR, Status: domain.StatusDone},
			"job-2": {ID: "job-2", UserID: "user-1", Kind: domain.KindOCR, Status: domain.StatusDone},
		},
		mappings: map[string][]byte{},
	}

	plain := []byte(`{"[PACIENTE_1]":"María Pérez","[DOC_1]":"V-12345678"}`)
	aad1 := cryptox.MappingAAD("job-1", cryptox.MappingKeyVersion)
	sealedForJob1, err := cryptox.SealVersioned(key, cryptox.MappingKeyVersion, plain, aad1)
	if err != nil {
		t.Fatalf("SealVersioned: %v", err)
	}
	// job-1 tiene su propio blob; job-2 recibe el blob movido de job-1.
	fakeJobs.mappings["job-1"] = sealedForJob1
	fakeJobs.mappings["job-2"] = sealedForJob1

	srv := New(config.Config{
		JWTSecret:  []byte("test-secret-32-bytes-minimum-len!"),
		MappingKey: key,
	}, slog.New(slog.NewTextHandler(io.Discard, nil)), nil, nil, nil, nil)
	srv.authStore = fakeAuth
	srv.jobStore = fakeJobs

	callGetJob := func(jobID string) *httptest.ResponseRecorder {
		rctx := chi.NewRouteContext()
		rctx.URLParams.Add("id", jobID)
		req := httptest.NewRequest(http.MethodGet, "/v1/jobs/"+jobID, nil)
		ctx := context.WithValue(req.Context(), chi.RouteCtxKey, rctx)
		ctx = withAuth(ctx, domain.User{ID: "user-1"}, authn.Claims{})
		rec := httptest.NewRecorder()
		srv.getJob(rec, req.WithContext(ctx))
		return rec
	}

	// 1. job-1 descifra correctamente y genera auditoría job.mapping_read sin PII.
	rec1 := callGetJob("job-1")
	if rec1.Code != http.StatusOK {
		t.Fatalf("job-1 status = %d, want 200", rec1.Code)
	}
	var out1 jobResponse
	if err := json.Unmarshal(rec1.Body.Bytes(), &out1); err != nil {
		t.Fatalf("unmarshal job-1: %v", err)
	}
	if out1.Mapping["[PACIENTE_1]"] != "María Pérez" {
		t.Fatalf("mapping esperado para job-1, got %+v", out1.Mapping)
	}

	foundReadAudit := false
	for _, ev := range fakeAuth.audits {
		raw, _ := json.Marshal(ev.detail)
		if strings.Contains(string(raw), "María Pérez") || strings.Contains(string(raw), "V-12345678") {
			t.Fatalf("audit_log filtró PII: %s", string(raw))
		}
		if ev.action == "job.mapping_read" && ev.actorID == "user-1" {
			foundReadAudit = true
		}
	}
	if !foundReadAudit {
		t.Fatal("se esperaba evento de auditoría job.mapping_read")
	}

	// 2. job-2 con blob movido de job-1 debe fallar descifrado (AAD distinto) y auditar fallo.
	rec2 := callGetJob("job-2")
	if rec2.Code != http.StatusOK {
		t.Fatalf("job-2 status = %d, want 200", rec2.Code)
	}
	var out2 jobResponse
	if err := json.Unmarshal(rec2.Body.Bytes(), &out2); err != nil {
		t.Fatalf("unmarshal job-2: %v", err)
	}
	if len(out2.Mapping) != 0 {
		t.Fatalf("job-2 no debía descifrar blob movido de job-1, got %+v", out2.Mapping)
	}

	foundFailAudit := false
	for _, ev := range fakeAuth.audits {
		if ev.action == "job.mapping_decrypt_failed" && ev.detail["job_id"] == "job-2" {
			foundFailAudit = true
		}
	}
	if !foundFailAudit {
		t.Fatal("se esperaba evento de auditoría job.mapping_decrypt_failed para blob movido")
	}
}

func TestDeidScanAuditsAccessWithoutPHI(t *testing.T) {
	aiSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/deid/scan" {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{
			"redacted_text":"Paciente [PACIENTE_1] con cefalea.",
			"entities":[{"type":"PERSON","count":1}],
			"mapping":{"[PACIENTE_1]":"Carlos Gómez"}
		}`))
	}))
	defer aiSrv.Close()

	fakeAuth := newFakeAuthStore()
	aiClient := aiclient.New("", "", aiSrv.URL, "")
	srv := New(config.Config{
		JWTSecret: []byte("test-secret-32-bytes-minimum-len!"),
	}, slog.New(slog.NewTextHandler(io.Discard, nil)), nil, nil, nil, aiClient)
	srv.authStore = fakeAuth

	body := bytes.NewBufferString(`{"text":"Paciente Carlos Gómez con cefalea.","mode":"display"}`)
	req := httptest.NewRequest(http.MethodPost, "/v1/deid/scan", body)
	req = req.WithContext(withAuth(req.Context(), domain.User{ID: "user-42"}, authn.Claims{}))
	rec := httptest.NewRecorder()
	srv.deidScan(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("deidScan status = %d, want 200 (%s)", rec.Code, rec.Body.String())
	}

	found := false
	for _, ev := range fakeAuth.audits {
		raw, _ := json.Marshal(ev.detail)
		if strings.Contains(string(raw), "Carlos Gómez") {
			t.Fatalf("audit_log de deidScan filtró PII: %s", string(raw))
		}
		if ev.action == "deid.scan" && ev.actorID == "user-42" {
			found = true
		}
	}
	if !found {
		t.Fatal("se esperaba evento de auditoría deid.scan")
	}
}
