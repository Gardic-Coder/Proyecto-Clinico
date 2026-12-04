package config

import (
	"crypto/sha256"
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
)

type MinIO struct {
	Endpoint  string
	AccessKey string
	SecretKey string
	Bucket    string
	UseSSL    bool
}

type AI struct {
	OCRURL  string
	ASRURL  string
	DeIDURL string
	Token   string
	Timeout time.Duration
}

// Mail configura el proveedor de correo transaccional para recuperación de
// contraseña (#97). Permite dejar configurados Resend y SMTP simultáneamente y
// alternar con MAIL_PROVIDER=resend|smtp|auto|disabled.
type Mail struct {
	Provider     string
	From         string
	ResendAPIKey string
	SMTPHost     string
	SMTPPort     int
	SMTPUser     string
	SMTPPass     string
	ResetTTL     time.Duration
}

// ActiveProvider resuelve qué adaptador de correo está activo según MAIL_PROVIDER
// y las credenciales presentes. Devuelve "resend", "smtp" o "" (deshabilitado).
func (m Mail) ActiveProvider() string {
	from := strings.TrimSpace(m.From)
	if from == "" {
		return ""
	}
	hasResend := strings.TrimSpace(m.ResendAPIKey) != ""
	hasSMTP := strings.TrimSpace(m.SMTPHost) != ""

	switch strings.ToLower(strings.TrimSpace(m.Provider)) {
	case "disabled", "off", "none", "false":
		return ""
	case "resend":
		if hasResend {
			return "resend"
		}
		return ""
	case "smtp":
		if hasSMTP {
			return "smtp"
		}
		return ""
	default: // "auto" o vacío
		if hasResend {
			return "resend"
		}
		if hasSMTP {
			return "smtp"
		}
		return ""
	}
}

type Config struct {
	Addr                 string
	DatabaseURL          string
	ServerAIEnabled      bool
	RedisAddr            string
	MinIO                MinIO
	JWTSecret            []byte
	MappingKey           []byte
	AccessTTL            time.Duration
	RefreshTTL           time.Duration
	MaxUploadBytes       int64
	AI                   AI
	Mail                 Mail
	GoogleOAuthClientIDs []string
	DemoMode             bool
	DemoAllowedEmails    map[string]struct{}
	DemoAllowedDomains   map[string]struct{}
}

// GoogleOAuthEnabled indica si hay al menos un Client ID de Google configurado.
func (c Config) GoogleOAuthEnabled() bool {
	return len(c.GoogleOAuthClientIDs) > 0
}

// PasswordResetEnabled indica si hay un proveedor de correo listo para enviar
// códigos de recuperación de contraseña.
func (c Config) PasswordResetEnabled() bool {
	return c.Mail.ActiveProvider() != ""
}

// IsEmailAllowed verifica si el correo está autorizado para registrarse/entrar
// bajo DEMO_MODE. Si DEMO_MODE=false permite cualquier correo.
func (c Config) IsEmailAllowed(email string) bool {
	if !c.DemoMode {
		return true
	}
	norm := strings.ToLower(strings.TrimSpace(email))
	if norm == "" {
		return false
	}
	if _, ok := c.DemoAllowedEmails[norm]; ok {
		return true
	}
	at := strings.LastIndex(norm, "@")
	if at <= 0 || at >= len(norm)-1 {
		return false
	}
	domain := norm[at+1:]
	_, ok := c.DemoAllowedDomains[domain]
	return ok
}

func Load() (Config, error) {
	c := Config{
		Addr:                 env("API_ADDR", ":8080"),
		DatabaseURL:          env("POSTGRES_URL", "postgres://mednexo:mednexo_dev@localhost:5432/mednexo?sslmode=disable"),
		ServerAIEnabled:      envBool("SERVER_AI_ENABLED", false),
		AccessTTL:            envDuration("ACCESS_TTL", 15*time.Minute),
		RefreshTTL:           envDuration("REFRESH_TTL", 30*24*time.Hour),
		MaxUploadBytes:       int64(envInt("MAX_UPLOAD_MB", 50)) << 20,
		GoogleOAuthClientIDs: envCSV("GOOGLE_OAUTH_CLIENT_IDS", false),
		DemoMode:             envBool("DEMO_MODE", false),
		DemoAllowedEmails:    csvSet(envCSV("DEMO_ALLOWED_EMAILS", true)),
		DemoAllowedDomains:   domainSet(envCSV("DEMO_ALLOWED_DOMAINS", true)),
		AI: AI{
			Timeout: envDuration("AI_TIMEOUT", 15*time.Minute),
		},
		Mail: Mail{
			Provider:     env("MAIL_PROVIDER", "auto"),
			From:         env("MAIL_FROM", ""),
			ResendAPIKey: env("RESEND_API_KEY", ""),
			SMTPHost:     env("SMTP_HOST", ""),
			SMTPPort:     envInt("SMTP_PORT", 587),
			SMTPUser:     env("SMTP_USER", ""),
			SMTPPass:     env("SMTP_PASS", ""),
			ResetTTL:     envDuration("PASSWORD_RESET_TTL", 30*time.Minute),
		},
	}

	secret := env("JWT_SECRET", "")
	if len(secret) < 16 {
		return c, fmt.Errorf("JWT_SECRET debe tener al menos 16 caracteres")
	}
	c.JWTSecret = []byte(secret)

	if c.DemoMode && len(c.DemoAllowedEmails) == 0 && len(c.DemoAllowedDomains) == 0 {
		return c, fmt.Errorf("DEMO_MODE=true requiere al menos un correo en DEMO_ALLOWED_EMAILS o un dominio en DEMO_ALLOWED_DOMAINS")
	}

	if !c.ServerAIEnabled {
		return c, nil
	}

	c.RedisAddr = env("REDIS_ADDR", "localhost:6379")
	c.MinIO = MinIO{
		Endpoint:  env("MINIO_ENDPOINT", "localhost:9000"),
		AccessKey: env("MINIO_ACCESS_KEY", "mednexo"),
		SecretKey: env("MINIO_SECRET_KEY", "mednexo_dev_secret"),
		Bucket:    env("MINIO_BUCKET", "mednexo-uploads"),
		UseSSL:    envBool("MINIO_USE_SSL", false),
	}
	c.AI.OCRURL = envOptionalURL("AI_OCR_URL", "http://localhost:8001")
	c.AI.ASRURL = envOptionalURL("AI_ASR_URL", "http://localhost:8002")
	c.AI.DeIDURL = envOptionalURL("AI_DEID_URL", "")
	c.AI.Token = env("AI_TOKEN", "dev-internal-token")

	if raw := env("MAPPING_KEY", ""); raw != "" {
		if len(raw) != 64 {
			return c, fmt.Errorf("MAPPING_KEY debe ser hex de 32 bytes (64 caracteres)")
		}
		key, err := hexDecode(raw)
		if err != nil {
			return c, fmt.Errorf("MAPPING_KEY inválida: %w", err)
		}
		c.MappingKey = key
	} else {
		// Derivación de desarrollo. En producción MAPPING_KEY debe venir de un secreto propio.
		sum := sha256.Sum256([]byte(secret + "|mapping"))
		c.MappingKey = sum[:]
	}
	// Fallback automático de DeID: si AI_DEID_URL no fue fijado explícitamente
	// (ni deshabilitado), usa OCRURL o en su defecto ASRURL.
	if _, explicit := os.LookupEnv("AI_DEID_URL"); !explicit || strings.TrimSpace(os.Getenv("AI_DEID_URL")) == "" {
		if c.AI.OCRURL != "" {
			c.AI.DeIDURL = c.AI.OCRURL
		} else if c.AI.ASRURL != "" {
			c.AI.DeIDURL = c.AI.ASRURL
		}
	}
	return c, nil
}

func envOptionalURL(k, def string) string {
	v, ok := os.LookupEnv(k)
	if !ok {
		return def
	}
	trimmed := strings.TrimSpace(v)
	switch strings.ToLower(trimmed) {
	case "", "disabled", "none", "off", "false":
		return ""
	}
	return trimmed
}

func env(k, def string) string {
	if v, ok := os.LookupEnv(k); ok && v != "" {
		return v
	}
	return def
}

func envCSV(k string, lower bool) []string {
	raw := strings.TrimSpace(os.Getenv(k))
	if raw == "" {
		return nil
	}
	parts := strings.Split(raw, ",")
	seen := make(map[string]struct{}, len(parts))
	out := make([]string, 0, len(parts))
	for _, p := range parts {
		item := strings.TrimSpace(p)
		if lower {
			item = strings.ToLower(item)
		}
		if item == "" {
			continue
		}
		if _, dup := seen[item]; dup {
			continue
		}
		seen[item] = struct{}{}
		out = append(out, item)
	}
	return out
}

func csvSet(items []string) map[string]struct{} {
	if len(items) == 0 {
		return nil
	}
	m := make(map[string]struct{}, len(items))
	for _, item := range items {
		m[item] = struct{}{}
	}
	return m
}

func domainSet(items []string) map[string]struct{} {
	if len(items) == 0 {
		return nil
	}
	m := make(map[string]struct{}, len(items))
	for _, item := range items {
		cleaned := strings.TrimPrefix(strings.ToLower(strings.TrimSpace(item)), "@")
		if cleaned != "" {
			m[cleaned] = struct{}{}
		}
	}
	return m
}

func envBool(k string, def bool) bool {
	v, ok := os.LookupEnv(k)
	if !ok || v == "" {
		return def
	}
	b, err := strconv.ParseBool(v)
	if err != nil {
		return def
	}
	return b
}

func envInt(k string, def int) int {
	v, ok := os.LookupEnv(k)
	if !ok || v == "" {
		return def
	}
	n, err := strconv.Atoi(v)
	if err != nil {
		return def
	}
	return n
}

func envDuration(k string, def time.Duration) time.Duration {
	v, ok := os.LookupEnv(k)
	if !ok || v == "" {
		return def
	}
	d, err := time.ParseDuration(v)
	if err != nil {
		return def
	}
	return d
}

func hexDecode(s string) ([]byte, error) {
	out := make([]byte, len(s)/2)
	for i := 0; i < len(out); i++ {
		hi, err := hexVal(s[i*2])
		if err != nil {
			return nil, err
		}
		lo, err := hexVal(s[i*2+1])
		if err != nil {
			return nil, err
		}
		out[i] = hi<<4 | lo
	}
	return out, nil
}

func hexVal(b byte) (byte, error) {
	switch {
	case b >= '0' && b <= '9':
		return b - '0', nil
	case b >= 'a' && b <= 'f':
		return b - 'a' + 10, nil
	case b >= 'A' && b <= 'F':
		return b - 'A' + 10, nil
	}
	return 0, fmt.Errorf("carácter hex inválido %q", b)
}
