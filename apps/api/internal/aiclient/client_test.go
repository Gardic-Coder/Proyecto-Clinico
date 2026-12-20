package aiclient

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestDeIDBatchParsesSharedMapping(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/deid/scan-multi" {
			t.Errorf("ruta = %s", r.URL.Path)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{
			"texts": ["Paciente: [PACIENTE_1]", "[PACIENTE_1] refiere cefalea"],
			"entities": [{"type": "PERSON", "count": 1}],
			"mapping": {"[PACIENTE_1]": "Ana Pérez"},
			"meta": {"latency_ms": 3}
		}`)
	}))
	defer srv.Close()

	client := New(srv.URL, "", srv.URL, "token")
	got, err := client.DeIDBatch(context.Background(), []string{"Paciente: Ana Pérez", "Ana Pérez refiere cefalea"}, "display")
	if err != nil {
		t.Fatalf("DeIDBatch: %v", err)
	}
	if len(got.Texts) != 2 {
		t.Fatalf("textos = %d, quiero 2", len(got.Texts))
	}
	if got.Mapping["[PACIENTE_1]"] != "Ana Pérez" {
		t.Fatalf("mapping = %v", got.Mapping)
	}
}

func TestDeIDBatchMapsResidualPII(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusInternalServerError)
		_, _ = io.WriteString(w, `{"detail":"residual_pii"}`)
	}))
	defer srv.Close()

	client := New(srv.URL, "", srv.URL, "token")
	_, err := client.DeIDBatch(context.Background(), []string{"Paciente: Ana Pérez"}, "display")
	if !errors.Is(err, ErrResidualPII) {
		t.Fatalf("error = %v, quiero ErrResidualPII", err)
	}
}

func TestDeIDBatchFailsClosedWhenDisabled(t *testing.T) {
	client := New("", "", "", "token")
	if _, err := client.DeIDBatch(context.Background(), []string{"x"}, "display"); err == nil {
		t.Fatal("debía fallar sin módulo DeID")
	}
}
