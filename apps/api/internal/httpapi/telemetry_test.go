package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
	"github.com/proyectoclinico/mednexo/apps/api/internal/telemetry"
)

type storedTelemetryEvent struct {
	userID string
	event  telemetry.ValidatedEvent
}

type storedTelemetryError struct {
	userID string
	report telemetry.ValidatedErrorReport
}

type fakeTelemetryStore struct {
	mu     sync.Mutex
	events map[string]*storedTelemetryEvent
	errors map[string]*storedTelemetryError
}

func newFakeTelemetryStore() *fakeTelemetryStore {
	return &fakeTelemetryStore{
		events: map[string]*storedTelemetryEvent{},
		errors: map[string]*storedTelemetryError{},
	}
}

func (f *fakeTelemetryStore) InsertTelemetryEvents(_ context.Context, userID string, events []telemetry.ValidatedEvent) (int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	inserted := 0
	for _, ev := range events {
		if _, exists := f.events[ev.EventID]; exists {
			continue
		}
		f.events[ev.EventID] = &storedTelemetryEvent{userID: userID, event: ev}
		inserted++
	}
	return inserted, nil
}

func (f *fakeTelemetryStore) InsertTelemetryError(_ context.Context, userID string, report telemetry.ValidatedErrorReport) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if _, exists := f.errors[report.ErrorID]; exists {
		return false, nil
	}
	f.errors[report.ErrorID] = &storedTelemetryError{userID: userID, report: report}
	return true, nil
}

// unlinkUser simula el efecto de ON DELETE SET NULL en Postgres al borrar la cuenta.
func (f *fakeTelemetryStore) unlinkUser(userID string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, ev := range f.events {
		if ev.userID == userID {
			ev.userID = ""
		}
	}
	for _, er := range f.errors {
		if er.userID == userID {
			er.userID = ""
		}
	}
}

type linkedAuthAndTelemetryStore struct {
	*fakeAuthStore
	telemetry *fakeTelemetryStore
}

func (l *linkedAuthAndTelemetryStore) DeleteUser(ctx context.Context, userID, ipHash, authType string, collectJobObjects bool) ([]string, error) {
	keys, err := l.fakeAuthStore.DeleteUser(ctx, userID, ipHash, authType, collectJobObjects)
	if err == nil {
		l.telemetry.unlinkUser(userID)
	}
	return keys, err
}

func newTestTelemetryServer(t *testing.T) (*Server, *linkedAuthAndTelemetryStore, *fakeTelemetryStore, *bytes.Buffer, string, http.Handler) {
	t.Helper()
	secret := []byte("test-telemetry-secret-at-least-32-bytes")
	cfg := config.Config{
		ServerAIEnabled: false,
		JWTSecret:       secret,
		AccessTTL:       15 * time.Minute,
		RefreshTTL:      30 * 24 * time.Hour,
	}
	var logBuf bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&logBuf, nil))

	authFake := newFakeAuthStore()
	telFake := newFakeTelemetryStore()
	linked := &linkedAuthAndTelemetryStore{fakeAuthStore: authFake, telemetry: telFake}

	pwHash, err := authn.Hash("clave-segura-1234")
	if err != nil {
		t.Fatalf("hash test password: %v", err)
	}
	userID := "00000000-0000-0000-0000-000000000042"
	authFake.seedUser(domain.User{
		ID:           userID,
		Email:        "medico@mednexo.local",
		PasswordHash: pwHash,
		HasPassword:  true,
		CreatedAt:    time.Now().UTC(),
	})

	token, err := authn.Issue(secret, userID, 15*time.Minute)
	if err != nil {
		t.Fatalf("issue token: %v", err)
	}

	srv := New(cfg, logger, nil, nil, nil, nil)
	srv.authStore = linked
	srv.telemetryStore = telFake
	srv.authRateLimit = nil
	srv.telemetryRateLimit = nil

	return srv, linked, telFake, &logBuf, token, srv.Router()
}

func doRawJSON(h http.Handler, method, path, token, rawBody string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, strings.NewReader(rawBody))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Real-IP", "198.51.100.77")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestTelemetryEndpointsRequireAuth(t *testing.T) {
	_, _, _, _, _, h := newTestTelemetryServer(t)

	for _, path := range []string{"/v1/telemetry/events", "/v1/telemetry/errors"} {
		rec := doRawJSON(h, http.MethodPost, path, "", `{}`)
		if rec.Code != http.StatusUnauthorized {
			t.Errorf("POST %s sin token debía devolver 401, got %d", path, rec.Code)
		}
	}
}

func TestTelemetryEventsIngestAndDeduplication(t *testing.T) {
	_, _, telFake, logBuf, token, h := newTestTelemetryServer(t)
	now := time.Now().UTC().Add(-1 * time.Minute).Format(time.RFC3339)

	body := map[string]any{
		"events": []map[string]any{
			{
				"event_id":     "01950f3a-0000-7000-8000-000000000101",
				"event_name":   "note_created",
				"occurred_at":  now,
				"app_version":  "0.2.0",
				"build_number": 5,
				"platform":     "android",
				"os_major":     "14",
				"ram_bucket":   "8_12gb",
				"properties": map[string]any{
					"template_origin": "seed",
					"seed_slug":       "soap",
				},
			},
			{
				"event_id":     "01950f3a-0000-7000-8000-000000000102",
				"event_name":   "calculator_computed",
				"occurred_at":  now,
				"app_version":  "0.2.0",
				"build_number": 5,
				"platform":     "android",
				"os_major":     "14",
				"ram_bucket":   "8_12gb",
				"properties": map[string]any{
					"calculator_origin": "official",
					"calculator_id":     "imc",
					"duration_bucket":   "lt_500ms",
					"success":           true,
				},
			},
		},
	}

	raw, _ := json.Marshal(body)
	rec1 := doRawJSON(h, http.MethodPost, "/v1/telemetry/events", token, string(raw))
	if rec1.Code != http.StatusAccepted {
		t.Fatalf("esperado 202, got %d (%s)", rec1.Code, rec1.Body.String())
	}
	var resp1 struct {
		Accepted     int `json:"accepted"`
		Deduplicated int `json:"deduplicated"`
	}
	_ = json.Unmarshal(rec1.Body.Bytes(), &resp1)
	if resp1.Accepted != 2 || resp1.Deduplicated != 0 {
		t.Fatalf("respuesta inesperada en primer envío: %+v", resp1)
	}

	// Reenvío del mismo lote (idempotencia por event_id).
	rec2 := doRawJSON(h, http.MethodPost, "/v1/telemetry/events", token, string(raw))
	if rec2.Code != http.StatusAccepted {
		t.Fatalf("esperado 202 en reenvío, got %d", rec2.Code)
	}
	var resp2 struct {
		Accepted     int `json:"accepted"`
		Deduplicated int `json:"deduplicated"`
	}
	_ = json.Unmarshal(rec2.Body.Bytes(), &resp2)
	if resp2.Accepted != 0 || resp2.Deduplicated != 2 {
		t.Fatalf("se esperaba deduplicación completa: %+v", resp2)
	}
	if len(telFake.events) != 2 {
		t.Fatalf("esperados 2 eventos almacenados, got %d", len(telFake.events))
	}
	if strings.Contains(logBuf.String(), "198.51.100.77") {
		t.Fatalf("los logs HTTP no deben registrar la IP en claro: %s", logBuf.String())
	}
}

func TestTelemetryErrorIngestAndDeduplication(t *testing.T) {
	_, _, telFake, _, token, h := newTestTelemetryServer(t)
	now := time.Now().UTC().Add(-1 * time.Minute).Format(time.RFC3339)

	payload := map[string]any{
		"error_id":       "01950f3a-0000-7000-8000-000000000201",
		"occurred_at":    now,
		"app_version":    "0.2.0",
		"build_number":   5,
		"os_version":     "14.0",
		"device_model":   "SM-S911B",
		"screen_route":   "/notes/:id",
		"error_code":     "storage_decryption_failed",
		"exception_type": "DatabaseDecryptionException",
		"stack_trace":    "#0      MedNexoDatabase.openFile (package:mednexo/storage/mednexo_database.dart:64:7)\n#1      LocalStorageController.initialize (package:mednexo/storage/local_storage_controller.dart:98:18)",
	}
	raw, _ := json.Marshal(payload)

	rec1 := doRawJSON(h, http.MethodPost, "/v1/telemetry/errors", token, string(raw))
	if rec1.Code != http.StatusAccepted {
		t.Fatalf("esperado 202, got %d (%s)", rec1.Code, rec1.Body.String())
	}
	var resp1 struct {
		Accepted     bool   `json:"accepted"`
		Deduplicated bool   `json:"deduplicated"`
		Fingerprint  string `json:"fingerprint"`
	}
	_ = json.Unmarshal(rec1.Body.Bytes(), &resp1)
	if !resp1.Accepted || resp1.Deduplicated || len(resp1.Fingerprint) != 32 {
		t.Fatalf("respuesta inesperada: %+v", resp1)
	}

	rec2 := doRawJSON(h, http.MethodPost, "/v1/telemetry/errors", token, string(raw))
	if rec2.Code != http.StatusAccepted {
		t.Fatalf("esperado 202 en duplicado, got %d", rec2.Code)
	}
	var resp2 struct {
		Deduplicated bool `json:"deduplicated"`
	}
	_ = json.Unmarshal(rec2.Body.Bytes(), &resp2)
	if !resp2.Deduplicated || len(telFake.errors) != 1 {
		t.Fatalf("se esperaba deduplicación por error_id: %+v (len=%d)", resp2, len(telFake.errors))
	}
}

// TestTelemetryAdversarialPIIFailClosed cumple ADR 0007 §2.4:
// inyecta PII sintética en eventos, errores, propiedades y campos desconocidos
// verificando: 400 Bad Request, 0 persistidos, 0 fugas en logs y 0 eco en respuesta.
func TestTelemetryAdversarialPIIFailClosed(t *testing.T) {
	_, _, telFake, logBuf, token, h := newTestTelemetryServer(t)
	now := time.Now().UTC().Add(-1 * time.Minute).Format(time.RFC3339)

	syntheticSecrets := []string{
		"Maria Rodriguez",
		"V-19482310",
		"0414-555-1234",
		"paciente.secreto@clinica.org",
		"Cefalea occipital refractaria",
		"/data/user/0/com.proyectoclinico.mednexo/files/clinical.db",
		"eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1c2VyMTIzIn0.sig",
		"mi_calculadora_dr_perez",
	}

	cases := []struct {
		name string
		path string
		body string
	}{
		{
			name: "evento con campo desconocido note_title",
			path: "/v1/telemetry/events",
			body: `{"events":[{"event_id":"01950f3a-0000-7000-8000-000000000301","event_name":"note_created","occurred_at":"` + now + `","app_version":"0.2.0","build_number":5,"platform":"android","os_major":"14","ram_bucket":"8_12gb","note_title":"Maria Rodriguez"}]}`,
		},
		{
			name: "evento intentando inyectar user_id en body",
			path: "/v1/telemetry/events",
			body: `{"events":[{"event_id":"01950f3a-0000-7000-8000-000000000302","user_id":"00000000-0000-0000-0000-000000000099","event_name":"app_opened","occurred_at":"` + now + `","app_version":"0.2.0","build_number":5,"platform":"android","os_major":"14","ram_bucket":"8_12gb"}]}`,
		},
		{
			name: "evento con contenido clínico en properties",
			path: "/v1/telemetry/events",
			body: `{"events":[{"event_id":"01950f3a-0000-7000-8000-000000000303","event_name":"note_saved","occurred_at":"` + now + `","app_version":"0.2.0","build_number":5,"platform":"android","os_major":"14","ram_bucket":"8_12gb","properties":{"text":"Cefalea occipital refractaria","cedula":"V-19482310"}}]}`,
		},
		{
			name: "evento calculadora usuario con título personal",
			path: "/v1/telemetry/events",
			body: `{"events":[{"event_id":"01950f3a-0000-7000-8000-000000000304","event_name":"calculator_computed","occurred_at":"` + now + `","app_version":"0.2.0","build_number":5,"platform":"android","os_major":"14","ram_bucket":"8_12gb","properties":{"calculator_origin":"user","calculator_id":"mi_calculadora_dr_perez","success":true}}]}`,
		},
		{
			name: "lote mixto (1 válido + 1 con PII) falla atómicamente",
			path: "/v1/telemetry/events",
			body: `{"events":[` +
				`{"event_id":"01950f3a-0000-7000-8000-000000000305","event_name":"app_opened","occurred_at":"` + now + `","app_version":"0.2.0","build_number":5,"platform":"android","os_major":"14","ram_bucket":"8_12gb"},` +
				`{"event_id":"01950f3a-0000-7000-8000-000000000306","event_name":"note_created","occurred_at":"` + now + `","app_version":"0.2.0","build_number":5,"platform":"android","os_major":"14","ram_bucket":"8_12gb","properties":{"patient_name":"Maria Rodriguez"}}` +
				`]}`,
		},
		{
			name: "error con campo prohibido message",
			path: "/v1/telemetry/errors",
			body: `{"error_id":"01950f3a-0000-7000-8000-000000000401","occurred_at":"` + now + `","app_version":"0.2.0","build_number":5,"os_version":"14.0","device_model":"Pixel 8","screen_route":"/notes/:id","error_code":"note_save_failed","exception_type":"StateError","message":"Paciente: Maria Rodriguez V-19482310","stack_trace":"#0 main (package:mednexo/main.dart:1:1)"}`,
		},
		{
			name: "error con email y teléfono en stack_trace",
			path: "/v1/telemetry/errors",
			body: `{"error_id":"01950f3a-0000-7000-8000-000000000402","occurred_at":"` + now + `","app_version":"0.2.0","build_number":5,"os_version":"14.0","device_model":"Pixel 8","screen_route":"/notes/:id","error_code":"note_save_failed","exception_type":"StateError","stack_trace":"#0 send (package:mednexo/paciente.secreto@clinica.org:0414-555-1234)"}`,
		},
		{
			name: "error con ruta local de dispositivo",
			path: "/v1/telemetry/errors",
			body: `{"error_id":"01950f3a-0000-7000-8000-000000000403","occurred_at":"` + now + `","app_version":"0.2.0","build_number":5,"os_version":"14.0","device_model":"Pixel 8","screen_route":"/notes/:id","error_code":"storage_io_error","exception_type":"FileSystemException","stack_trace":"#0 open (file:///data/user/0/com.proyectoclinico.mednexo/files/clinical.db:1:1)"}`,
		},
		{
			name: "error con JWT en stack_trace",
			path: "/v1/telemetry/errors",
			body: `{"error_id":"01950f3a-0000-7000-8000-000000000404","occurred_at":"` + now + `","app_version":"0.2.0","build_number":5,"os_version":"14.0","device_model":"Pixel 8","screen_route":"/notes/:id","error_code":"auth_refresh_failed","exception_type":"ApiException","stack_trace":"#0 auth (package:mednexo/eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1c2VyMTIzIn0.sig:1:1)"}`,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			rec := doRawJSON(h, http.MethodPost, tc.path, token, tc.body)
			if rec.Code != http.StatusBadRequest {
				t.Fatalf("esperado 400, got %d (%s)", rec.Code, rec.Body.String())
			}
			respText := rec.Body.String()
			for _, secret := range syntheticSecrets {
				if strings.Contains(respText, secret) {
					t.Errorf("la respuesta HTTP reflejó PII %q: %s", secret, respText)
				}
			}
		})
	}

	if len(telFake.events) != 0 || len(telFake.errors) != 0 {
		t.Fatalf("no debía persistirse ningún registro adversario: events=%d errors=%d", len(telFake.events), len(telFake.errors))
	}

	allLogs := logBuf.String()
	for _, secret := range syntheticSecrets {
		if strings.Contains(allLogs, secret) {
			t.Errorf("los logs slog filtraron PII %q: %s", secret, allLogs)
		}
	}
}

func TestDeleteAccountUnlinksTelemetryRecords(t *testing.T) {
	_, _, telFake, _, token, h := newTestTelemetryServer(t)
	now := time.Now().UTC().Add(-1 * time.Minute).Format(time.RFC3339)

	evRaw := `{"events":[{"event_id":"01950f3a-0000-7000-8000-000000000501","event_name":"app_opened","occurred_at":"` + now + `","app_version":"0.2.0","build_number":5,"platform":"android","os_major":"14","ram_bucket":"8_12gb","properties":{"cold_start":true}}]}`
	if rec := doRawJSON(h, http.MethodPost, "/v1/telemetry/events", token, evRaw); rec.Code != http.StatusAccepted {
		t.Fatalf("ingest event: %d (%s)", rec.Code, rec.Body.String())
	}

	errRaw := `{"error_id":"01950f3a-0000-7000-8000-000000000502","occurred_at":"` + now + `","app_version":"0.2.0","build_number":5,"os_version":"14.0","device_model":"Pixel 8","screen_route":"/notes","error_code":"ui_render_error","exception_type":"FlutterError","stack_trace":"#0 build (package:mednexo/app/app.dart:10:5)"}`
	if rec := doRawJSON(h, http.MethodPost, "/v1/telemetry/errors", token, errRaw); rec.Code != http.StatusAccepted {
		t.Fatalf("ingest error: %d (%s)", rec.Code, rec.Body.String())
	}

	delRec := doRawJSON(h, http.MethodDelete, "/v1/me", token, `{"password":"clave-segura-1234"}`)
	if delRec.Code != http.StatusNoContent {
		t.Fatalf("DELETE /v1/me esperado 204, got %d (%s)", delRec.Code, delRec.Body.String())
	}

	if got := telFake.events["01950f3a-0000-7000-8000-000000000501"].userID; got != "" {
		t.Fatalf("evento debía quedar desvinculado (user_id vacío), got %q", got)
	}
	if got := telFake.errors["01950f3a-0000-7000-8000-000000000502"].userID; got != "" {
		t.Fatalf("error debía quedar desvinculado (user_id vacío), got %q", got)
	}
}
