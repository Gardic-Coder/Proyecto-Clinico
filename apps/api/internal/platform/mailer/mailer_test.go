package mailer

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
)

func TestNewFromConfigProviderSelection(t *testing.T) {
	both := config.Mail{
		From:         "MedNexo <no-reply@gardic-coder.dev>",
		ResendAPIKey: "re_test_123",
		SMTPHost:     "smtp.gmail.com",
		SMTPPort:     587,
		SMTPUser:     "user@gmail.com",
		SMTPPass:     "app-pass",
	}

	// auto prefiere Resend cuando ambos están configurados.
	both.Provider = "auto"
	m := NewFromConfig(both)
	if m == nil || m.ProviderName() != "resend" {
		t.Fatalf("auto con ambos esperaba resend, obtuvo %v", m)
	}

	// smtp fuerza SMTP aunque RESEND_API_KEY siga en .env.
	both.Provider = "smtp"
	m = NewFromConfig(both)
	if m == nil || m.ProviderName() != "smtp" {
		t.Fatalf("provider=smtp esperaba smtp, obtuvo %v", m)
	}

	// resend fuerza Resend.
	both.Provider = "resend"
	m = NewFromConfig(both)
	if m == nil || m.ProviderName() != "resend" {
		t.Fatalf("provider=resend esperaba resend, obtuvo %v", m)
	}

	// disabled apaga sin borrar credenciales.
	both.Provider = "disabled"
	if got := NewFromConfig(both); got != nil {
		t.Fatalf("provider=disabled esperaba nil, obtuvo %v", got)
	}
}

func TestResendMailerSendsExpectedPayload(t *testing.T) {
	var (
		gotAuth string
		gotBody map[string]any
	)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotAuth = r.Header.Get("Authorization")
		if err := json.NewDecoder(r.Body).Decode(&gotBody); err != nil {
			t.Errorf("decode body: %v", err)
		}
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"id":"email_123"}`))
	}))
	defer srv.Close()

	m := NewResend("re_secret_key", "MedNexo <no-reply@gardic-coder.dev>")
	m.Endpoint = srv.URL

	if err := m.SendPasswordReset(context.Background(), "doc@mednexo.local", "48291034", 30*time.Minute); err != nil {
		t.Fatalf("SendPasswordReset: %v", err)
	}
	if gotAuth != "Bearer re_secret_key" {
		t.Fatalf("Authorization inesperado: %q", gotAuth)
	}
	text, _ := gotBody["text"].(string)
	if !strings.Contains(text, "48291034") || !strings.Contains(text, "30 minutos") {
		t.Fatalf("cuerpo del correo incompleto: %q", text)
	}
}
