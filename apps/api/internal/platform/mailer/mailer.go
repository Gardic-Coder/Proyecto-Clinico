package mailer

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/smtp"
	"strings"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
)

// Mailer abstrae el envío de correos transaccionales sin acoplar los handlers
// HTTP a un proveedor específico.
type Mailer interface {
	ProviderName() string
	SendPasswordReset(ctx context.Context, toEmail, code string, expiresIn time.Duration) error
}

// NewFromConfig construye el adaptador activo según MAIL_PROVIDER (resend|smtp|auto|disabled).
// Devuelve nil cuando el servicio de correo no está configurado o está deshabilitado.
func NewFromConfig(cfg config.Mail) Mailer {
	switch cfg.ActiveProvider() {
	case "resend":
		return NewResend(cfg.ResendAPIKey, cfg.From)
	case "smtp":
		return NewSMTP(cfg.SMTPHost, cfg.SMTPPort, cfg.SMTPUser, cfg.SMTPPass, cfg.From)
	default:
		return nil
	}
}

func buildResetMessage(code string, expiresIn time.Duration) (subject, textBody string) {
	mins := int(expiresIn.Minutes())
	if mins < 1 {
		mins = 30
	}
	subject = "Recuperación de contraseña de MedNexo"
	textBody = fmt.Sprintf(
		"Hola,\n\n"+
			"Recibimos una solicitud para restablecer la contraseña de tu cuenta en MedNexo.\n\n"+
			"Tu código de recuperación es (cópialo y pégalo en la app):\n\n"+
			"    %s\n\n"+
			"Este código caduca en %d minutos y es de un solo uso. Tras 5 intentos\n"+
			"fallidos se invalida y deberás solicitar uno nuevo.\n\n"+
			"Si no solicitaste este cambio, puedes ignorar este correo de forma segura.\n"+
			"MedNexo nunca te pedirá datos clínicos ni contraseñas por correo.\n",
		code,
		mins,
	)
	return subject, textBody
}

// ResendMailer envía correos mediante la API HTTP de Resend (puerto 443 HTTPS,
// ideal para VPS con puertos SMTP bloqueados).
type ResendMailer struct {
	APIKey   string
	From     string
	Endpoint string
	Client   *http.Client
}

func NewResend(apiKey, from string) *ResendMailer {
	return &ResendMailer{
		APIKey:   strings.TrimSpace(apiKey),
		From:     strings.TrimSpace(from),
		Endpoint: "https://api.resend.com/emails",
		Client:   &http.Client{Timeout: 8 * time.Second},
	}
}

func (m *ResendMailer) ProviderName() string { return "resend" }

func (m *ResendMailer) SendPasswordReset(ctx context.Context, toEmail, code string, expiresIn time.Duration) error {
	subject, textBody := buildResetMessage(code, expiresIn)
	payload := map[string]any{
		"from":    m.From,
		"to":      []string{toEmail},
		"subject": subject,
		"text":    textBody,
	}
	raw, err := json.Marshal(payload)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, m.Endpoint, bytes.NewReader(raw))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+m.APIKey)
	req.Header.Set("Content-Type", "application/json")

	client := m.Client
	if client == nil {
		client = &http.Client{Timeout: 8 * time.Second}
	}
	resp, err := client.Do(req)
	if err != nil {
		return fmt.Errorf("resend request failed")
	}
	defer func() { _ = resp.Body.Close() }()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("resend rejected request with status %d", resp.StatusCode)
	}
	return nil
}

// SMTPMailer envía correos vía SMTP estándar (STARTTLS en puerto 587 o TLS
// implícito en puerto 465), compatible con Gmail App Password, Brevo, etc.
type SMTPMailer struct {
	Host string
	Port int
	User string
	Pass string
	From string
}

func NewSMTP(host string, port int, user, pass, from string) *SMTPMailer {
	if port <= 0 {
		port = 587
	}
	return &SMTPMailer{
		Host: strings.TrimSpace(host),
		Port: port,
		User: strings.TrimSpace(user),
		Pass: pass,
		From: strings.TrimSpace(from),
	}
}

func (m *SMTPMailer) ProviderName() string { return "smtp" }

func (m *SMTPMailer) SendPasswordReset(ctx context.Context, toEmail, code string, expiresIn time.Duration) error {
	subject, textBody := buildResetMessage(code, expiresIn)
	msg := strings.Join([]string{
		"From: " + m.From,
		"To: " + toEmail,
		"Subject: " + subject,
		"MIME-Version: 1.0",
		"Content-Type: text/plain; charset=UTF-8",
		"",
		textBody,
	}, "\r\n")

	addr := net.JoinHostPort(m.Host, fmt.Sprintf("%d", m.Port))
	dialer := &net.Dialer{Timeout: 8 * time.Second}

	var (
		conn net.Conn
		err  error
	)
	if m.Port == 465 {
		conn, err = tls.DialWithDialer(dialer, "tcp", addr, &tls.Config{
			ServerName: m.Host,
			MinVersion: tls.VersionTLS12,
		})
	} else {
		conn, err = dialer.DialContext(ctx, "tcp", addr)
	}
	if err != nil {
		return fmt.Errorf("smtp dial failed")
	}

	client, err := smtp.NewClient(conn, m.Host)
	if err != nil {
		_ = conn.Close()
		return fmt.Errorf("smtp client init failed")
	}
	defer func() { _ = client.Close() }()

	if m.Port != 465 {
		if ok, _ := client.Extension("STARTTLS"); ok {
			if err := client.StartTLS(&tls.Config{
				ServerName: m.Host,
				MinVersion: tls.VersionTLS12,
			}); err != nil {
				return fmt.Errorf("smtp starttls failed")
			}
		}
	}

	if m.User != "" {
		auth := smtp.PlainAuth("", m.User, m.Pass, m.Host)
		if err := client.Auth(auth); err != nil {
			return fmt.Errorf("smtp auth failed")
		}
	}

	if err := client.Mail(extractBareAddress(m.From)); err != nil {
		return fmt.Errorf("smtp mail from failed")
	}
	if err := client.Rcpt(toEmail); err != nil {
		return fmt.Errorf("smtp rcpt failed")
	}
	w, err := client.Data()
	if err != nil {
		return fmt.Errorf("smtp data failed")
	}
	if _, err := w.Write([]byte(msg)); err != nil {
		_ = w.Close()
		return fmt.Errorf("smtp write failed")
	}
	if err := w.Close(); err != nil {
		return fmt.Errorf("smtp close failed")
	}
	_ = client.Quit()
	return nil
}

func extractBareAddress(from string) string {
	start := strings.Index(from, "<")
	end := strings.Index(from, ">")
	if start >= 0 && end > start+1 {
		return strings.TrimSpace(from[start+1 : end])
	}
	return strings.TrimSpace(from)
}
