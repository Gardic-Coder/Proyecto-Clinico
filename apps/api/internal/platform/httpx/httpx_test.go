package httpx

import (
	"net/http/httptest"
	"strings"
	"testing"
)

type payload struct {
	Email string `json:"email"`
}

func TestDecodeJSONStrict(t *testing.T) {
	cases := []struct {
		name string
		body string
		ok   bool
	}{
		{"válido", `{"email":"a@b.co"}`, true},
		{"campo desconocido", `{"email":"a@b.co","patient_name":"Ana"}`, false},
		{"json roto", `{"email":`, false},
		{"dos objetos", `{"email":"a@b.co"}{"email":"c@d.co"}`, false},
		{"vacío", ``, false},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			rec := httptest.NewRecorder()
			req := httptest.NewRequest("POST", "/", strings.NewReader(tc.body))

			var in payload
			err := DecodeJSON(rec, req, &in)
			if tc.ok && err != nil {
				t.Fatalf("se esperaba éxito, error: %v", err)
			}
			if !tc.ok && err == nil {
				t.Fatal("se esperaba error")
			}
		})
	}
}

func TestDecodeJSONRejectsHugeBody(t *testing.T) {
	rec := httptest.NewRecorder()
	body := `{"email":"` + strings.Repeat("a", 2<<20) + `"}`
	req := httptest.NewRequest("POST", "/", strings.NewReader(body))

	var in payload
	if err := DecodeJSON(rec, req, &in); err == nil {
		t.Fatal("se esperaba error por cuerpo demasiado grande")
	}
}

func TestErrorShape(t *testing.T) {
	rec := httptest.NewRecorder()
	req := httptest.NewRequest("POST", "/v1/jobs", nil)
	req.Header.Set("X-Request-Id", "req-1")

	Error(rec, req, 400, "invalid_kind", "kind debe ser ocr o asr")

	if rec.Code != 400 {
		t.Fatalf("status = %d", rec.Code)
	}
	body := rec.Body.String()
	for _, want := range []string{`"code":"invalid_kind"`, `"message":"kind debe ser ocr o asr"`} {
		if !strings.Contains(body, want) {
			t.Fatalf("respuesta sin %s: %s", want, body)
		}
	}
}
