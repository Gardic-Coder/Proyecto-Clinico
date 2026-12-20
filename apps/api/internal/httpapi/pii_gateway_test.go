package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/piigateway"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
)

func TestPIIGatewayVerifyEndpoint(t *testing.T) {
	fakeAuth := newFakeAuthStore()
	var logBuf bytes.Buffer
	srv := New(config.Config{
		JWTSecret: []byte("test-secret-32-bytes-minimum-len!"),
	}, slog.New(slog.NewTextHandler(&logBuf, nil)), nil, nil, nil, nil)
	srv.authStore = fakeAuth

	call := func(body string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPost, "/v1/ai/gateway/verify", bytes.NewBufferString(body))
		req = req.WithContext(withAuth(req.Context(), domain.User{ID: "user-99"}, authn.Claims{}))
		rec := httptest.NewRecorder()
		srv.piiGatewayVerify(rec, req)
		return rec
	}

	// 1. Texto seudonimizado válido -> 200 OK, sin mapping en respuesta.
	recOK := call(`{"text":"Paciente [PACIENTE_1] ([DOC_1]) con TA 120/80 mmHg."}`)
	if recOK.Code != http.StatusOK {
		t.Fatalf("esperado 200, got %d (%s)", recOK.Code, recOK.Body.String())
	}
	if strings.Contains(recOK.Body.String(), "mapping") {
		t.Fatalf("la respuesta no debe incluir mapping: %s", recOK.Body.String())
	}
	var out piiGatewayVerifyResponse
	if err := json.Unmarshal(recOK.Body.Bytes(), &out); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if !out.OK || out.TokenCount != 2 {
		t.Fatalf("respuesta inesperada: %+v", out)
	}

	// 2. Texto con PII evidente -> 400 pii_detected y cero PII en respuesta/logs/auditoría.
	rawName := "Juan Pérez"
	rawDoc := "V-19876543"
	rawEmail := "juan.perez@example.com"
	recBad := call(`{"text":"Paciente Juan Pérez, doc V-19876543, correo juan.perez@example.com"}`)
	if recBad.Code != http.StatusBadRequest {
		t.Fatalf("esperado 400, got %d (%s)", recBad.Code, recBad.Body.String())
	}
	if !strings.Contains(recBad.Body.String(), "pii_detected") {
		t.Fatalf("esperado código pii_detected, got %s", recBad.Body.String())
	}
	for _, sensitive := range []string{rawName, rawDoc, rawEmail} {
		if strings.Contains(recBad.Body.String(), sensitive) {
			t.Fatalf("respuesta filtró PII (%q): %s", sensitive, recBad.Body.String())
		}
		if strings.Contains(logBuf.String(), sensitive) {
			t.Fatalf("log filtró PII (%q): %s", sensitive, logBuf.String())
		}
		for _, ev := range fakeAuth.audits {
			raw, _ := json.Marshal(ev.detail)
			if strings.Contains(string(raw), sensitive) {
				t.Fatalf("audit_log filtró PII (%q): %s", sensitive, string(raw))
			}
		}
	}

	// 3. Fail-closed si el verificador extra falla -> 503 pii_verification_unavailable.
	srv.piiGateway = piigateway.New(func(_ context.Context, _ string) ([]piigateway.EntityCount, error) {
		return nil, errors.New("upstream down")
	})
	recFail := call(`{"text":"Paciente [PACIENTE_1] estable."}`)
	if recFail.Code != http.StatusServiceUnavailable {
		t.Fatalf("esperado 503 fail-closed, got %d (%s)", recFail.Code, recFail.Body.String())
	}
	if !strings.Contains(recFail.Body.String(), "pii_verification_unavailable") {
		t.Fatalf("esperado pii_verification_unavailable, got %s", recFail.Body.String())
	}

	_ = io.Discard
}
