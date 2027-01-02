package config

import (
	"crypto/sha256"
	"crypto/tls"
	"fmt"
	"net"
	"net/url"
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

// TEE configura la puerta obligatoria de proveedores TEE + Zero Data Retention
// (OpenRouter) para cualquier activación de IA de servidor (#142 / #227).
type TEE struct {
	OpenRouterAPIKey  string
	OpenRouterBaseURL string
	AllowedProviders  []string
	AllowedModels     []string
	ZDRRequired       bool
}

// DLC configura la entrega del paquete Offline Plus (RAG ligero + embeddings
// móvil) desde disco local opcional o streaming desde Hugging Face (#56).
type DLC struct {
	HFToken   string
	LocalDir  string
	HFBaseURL string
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

// Environment identifica el modo de ejecución. Fuera de dev se exigen
// secretos reales y MAPPING_KEY nunca se deriva de JWT_SECRET.
type Environment string

const (
	EnvDev        Environment = "dev"
	EnvStaging    Environment = "staging"
	EnvProduction Environment = "production"
)

// IsDev indica si el entorno es de desarrollo local.
func (e Environment) IsDev() bool { return e == EnvDev }

type Config struct {
	Environment          Environment
	Addr                 string
	DatabaseURL          string
	ServerAIEnabled      bool
	AllowServerAI        bool
	DPIAApproved         bool
	ServerAIKillSwitch   bool
	RedisAddr            string
	RedisPassword        string
	RedisTLS             bool
	MinIO                MinIO
	TEE                  TEE
	TEEEgressAllowlist   []string
	JWTSecret            []byte
	JWTKeyID             string
	JWTSecretPrevious    []byte
	JWTPreviousKeyID     string
	MappingKey           []byte
	MappingKeyVersion    byte
	MappingKeyPrevious   []byte
	MappingPrevKeyVer    byte
	TrustedProxies       []*net.IPNet
	AccessTTL            time.Duration
	RefreshTTL           time.Duration
	WebInactivityTimeout time.Duration
	WebCookieSameSite    string
	MaxUploadBytes       int64
	AI                   AI
	DLC                  DLC
	Mail                 Mail
	GoogleOAuthClientIDs []string
	DemoMode             bool
	DemoAllowedEmails    map[string]struct{}
	DemoAllowedDomains   map[string]struct{}
	CORSAllowedOrigins   []string
	ReadyzToken          string
}

// IsDev indica si la configuración corresponde a un entorno de desarrollo.
func (c Config) IsDev() bool { return c.Environment.IsDev() }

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

const minSecretBytes = 32

// weakSecretPrefixes son valores de ejemplo o de baja entropía que no deben
// aceptarse en un despliegue real.
var weakSecretPrefixes = []string{
	"reemplazar",
	"cambiar",
	"changeme",
	"change-me",
	"dev-only-",
	"mednexo_dev",
	"dev-internal-token",
	"test-secret",
	"example",
	"placeholder",
}

func isWeakSecret(s string) bool {
	trimmed := strings.TrimSpace(s)
	if trimmed == "" {
		return true
	}
	lower := strings.ToLower(trimmed)
	for _, prefix := range weakSecretPrefixes {
		if strings.HasPrefix(lower, prefix) {
			return true
		}
	}
	// Rechaza cadenas como "aaaaaaaa..." que pasan la longitud pero no aportan entropía.
	for i := 1; i < len(trimmed); i++ {
		if trimmed[i] != trimmed[0] {
			return false
		}
	}
	return true
}

func sanitizeCORSOrigins(raw []string) []string {
	var out []string
	for _, origin := range raw {
		o := strings.TrimRight(strings.TrimSpace(origin), "/")
		if o == "" || o == "*" {
			continue
		}
		out = append(out, o)
	}
	return out
}

func resolveEnvironment() (Environment, error) {
	raw := strings.ToLower(strings.TrimSpace(env("MEDNEXO_ENV", string(EnvProduction))))
	switch raw {
	case "dev", "development", "local":
		return EnvDev, nil
	case "staging", "stage":
		return EnvStaging, nil
	case "prod", "production":
		return EnvProduction, nil
	default:
		return "", fmt.Errorf("MEDNEXO_ENV inválido %q: usa dev, staging o production", raw)
	}
}

func parseMappingKey(raw string) ([]byte, error) {
	raw = strings.TrimSpace(raw)
	if len(raw) != 64 {
		return nil, fmt.Errorf("MAPPING_KEY debe ser hex de 32 bytes (64 caracteres)")
	}
	key, err := hexDecode(raw)
	if err != nil {
		return nil, fmt.Errorf("MAPPING_KEY inválida: %w", err)
	}
	return key, nil
}

// parseTrustedProxies acepta una lista separada por comas de IPs o CIDRs. Solo
// estas redes pueden aportar CF-Connecting-IP / X-Real-IP / X-Forwarded-For.
func parseTrustedProxies(raw string) ([]*net.IPNet, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return nil, nil
	}

	var networks []*net.IPNet
	for _, part := range strings.Split(raw, ",") {
		value := strings.TrimSpace(part)
		if value == "" {
			continue
		}
		if strings.Contains(value, "/") {
			_, network, err := net.ParseCIDR(value)
			if err != nil {
				return nil, fmt.Errorf("TRUSTED_PROXIES contiene un CIDR inválido %q: %w", value, err)
			}
			networks = append(networks, network)
			continue
		}
		ip := net.ParseIP(value)
		if ip == nil {
			return nil, fmt.Errorf("TRUSTED_PROXIES contiene una IP inválida %q", value)
		}
		bits := 128
		if ip.To4() != nil {
			bits = 32
		}
		_, network, err := net.ParseCIDR(fmt.Sprintf("%s/%d", ip.String(), bits))
		if err != nil {
			return nil, fmt.Errorf("TRUSTED_PROXIES contiene una IP inválida %q: %w", value, err)
		}
		networks = append(networks, network)
	}
	return networks, nil
}

func Load() (Config, error) {
	environment, err := resolveEnvironment()
	if err != nil {
		return Config{}, err
	}
	trustedProxies, err := parseTrustedProxies(env("TRUSTED_PROXIES", ""))
	if err != nil {
		return Config{}, err
	}

	c := Config{
		Environment:          environment,
		Addr:                 env("API_ADDR", ":8080"),
		TrustedProxies:       trustedProxies,
		ServerAIEnabled:      envBool("SERVER_AI_ENABLED", false),
		AllowServerAI:        envBool("ALLOW_SERVER_AI", environment.IsDev()),
		DPIAApproved:         envBool("DPIA_APPROVED", environment.IsDev()),
		ServerAIKillSwitch:   envBool("SERVER_AI_KILL_SWITCH", false),
		AccessTTL:            envDuration("ACCESS_TTL", 15*time.Minute),
		RefreshTTL:           envDuration("REFRESH_TTL", 30*24*time.Hour),
		WebInactivityTimeout: envDuration("WEB_INACTIVITY_TIMEOUT", 30*time.Minute),
		WebCookieSameSite:    strings.ToLower(strings.TrimSpace(env("WEB_COOKIE_SAMESITE", "lax"))),
		MaxUploadBytes:       int64(envInt("MAX_UPLOAD_MB", 50)) << 20,
		GoogleOAuthClientIDs: envCSV("GOOGLE_OAUTH_CLIENT_IDS", false),
		DemoMode:             envBool("DEMO_MODE", false),
		DemoAllowedEmails:    csvSet(envCSV("DEMO_ALLOWED_EMAILS", true)),
		DemoAllowedDomains:   domainSet(envCSV("DEMO_ALLOWED_DOMAINS", true)),
		CORSAllowedOrigins:   sanitizeCORSOrigins(envCSV("CORS_ALLOWED_ORIGINS", false)),
		ReadyzToken:          strings.TrimSpace(envOrFile("READYZ_TOKEN", "")),
		TEEEgressAllowlist:   resolveTEEEgressAllowlist(),
		AI: AI{
			Timeout: envDuration("AI_TIMEOUT", 15*time.Minute),
		},
		DLC: DLC{
			HFToken:   strings.TrimSpace(env("HF_TOKEN", "")),
			LocalDir:  strings.TrimSpace(env("DLC_LOCAL_DIR", "")),
			HFBaseURL: strings.TrimRight(env("HF_BASE_URL", "https://huggingface.co"), "/"),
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

	c.DatabaseURL = envOrFile("POSTGRES_URL", "")
	if c.DatabaseURL == "" {
		if !environment.IsDev() {
			return c, fmt.Errorf("POSTGRES_URL es obligatoria cuando MEDNEXO_ENV=%s", environment)
		}
		c.DatabaseURL = "postgres://mednexo:mednexo_dev@localhost:5432/mednexo?sslmode=disable"
	}
	if !environment.IsDev() && (strings.Contains(c.DatabaseURL, "mednexo_dev") ||
		strings.Contains(c.DatabaseURL, "CAMBIAR_") ||
		strings.Contains(c.DatabaseURL, "REEMPLAZAR_")) {
		return c, fmt.Errorf("POSTGRES_URL no debe usar credenciales de ejemplo fuera de dev")
	}
	if !environment.IsDev() {
		if err := validatePostgresTLS(c.DatabaseURL); err != nil {
			return c, err
		}
	}

	secret := envOrFile("JWT_SECRET", "")
	if len([]byte(secret)) < minSecretBytes {
		return c, fmt.Errorf("JWT_SECRET debe tener al menos %d bytes", minSecretBytes)
	}
	if isWeakSecret(secret) {
		return c, fmt.Errorf("JWT_SECRET usa un valor de ejemplo o de baja entropía; genera uno con `openssl rand -hex 32`")
	}
	c.JWTSecret = []byte(secret)
	c.JWTKeyID = strings.TrimSpace(env("JWT_KEY_ID", "v1"))
	if c.JWTKeyID == "" {
		c.JWTKeyID = "v1"
	}
	if prevSecret := envOrFile("JWT_SECRET_PREVIOUS", ""); prevSecret != "" {
		if len([]byte(prevSecret)) < minSecretBytes || isWeakSecret(prevSecret) {
			return c, fmt.Errorf("JWT_SECRET_PREVIOUS debe tener al menos %d bytes de alta entropía", minSecretBytes)
		}
		c.JWTSecretPrevious = []byte(prevSecret)
		c.JWTPreviousKeyID = strings.TrimSpace(env("JWT_PREVIOUS_KEY_ID", "v0"))
		if c.JWTPreviousKeyID == "" || c.JWTPreviousKeyID == c.JWTKeyID {
			c.JWTPreviousKeyID = c.JWTKeyID + "-prev"
		}
	}

	if c.DemoMode && len(c.DemoAllowedEmails) == 0 && len(c.DemoAllowedDomains) == 0 {
		return c, fmt.Errorf("DEMO_MODE=true requiere al menos un correo en DEMO_ALLOWED_EMAILS o un dominio en DEMO_ALLOWED_DOMAINS")
	}

	if !c.ServerAIEnabled {
		return c, nil
	}

	// Puerta explícita SEC-21 (#142): fuera de dev, activar SERVER_AI_ENABLED
	// exige ALLOW_SERVER_AI=true, DPIA_APPROVED=true y configuración TEE/ZDR.
	if !environment.IsDev() {
		if !c.AllowServerAI {
			return c, fmt.Errorf("ALLOW_SERVER_AI=true es obligatorio para activar SERVER_AI_ENABLED=true en %s (SEC-21)", environment)
		}
		if !c.DPIAApproved {
			return c, fmt.Errorf("DPIA_APPROVED=true es obligatorio antes de procesar tráfico clínico en servidor en %s (SEC-15/SEC-21)", environment)
		}
	}

	c.TEE = TEE{
		OpenRouterAPIKey:  envOrFile("OPENROUTER_API_KEY", ""),
		OpenRouterBaseURL: strings.TrimRight(env("OPENROUTER_BASE_URL", "https://openrouter.ai/api/v1"), "/"),
		AllowedProviders:  envCSV("TEE_ALLOWED_PROVIDERS", true),
		AllowedModels:     envCSV("TEE_ALLOWED_MODELS", false),
		ZDRRequired:       envBool("TEE_ZDR_REQUIRED", true),
	}
	if !environment.IsDev() {
		if len([]byte(c.TEE.OpenRouterAPIKey)) < 16 || isWeakSecret(c.TEE.OpenRouterAPIKey) {
			return c, fmt.Errorf("OPENROUTER_API_KEY (>= 16 bytes) es obligatoria para activar SERVER_AI_ENABLED=true en %s", environment)
		}
		if !c.TEE.ZDRRequired {
			return c, fmt.Errorf("TEE_ZDR_REQUIRED=true es obligatorio fuera de dev (SEC-21 / #227)")
		}
		if len(c.TEE.AllowedProviders) == 0 {
			return c, fmt.Errorf("TEE_ALLOWED_PROVIDERS debe definir al menos un proveedor TEE autorizado fuera de dev")
		}
		if err := c.ValidateTEEEgressURL(c.TEE.OpenRouterBaseURL); err != nil {
			return c, fmt.Errorf("OPENROUTER_BASE_URL inválida: %w", err)
		}
	}

	c.RedisAddr = env("REDIS_ADDR", "localhost:6379")
	c.RedisPassword = envOrFile("REDIS_PASSWORD", "")
	c.RedisTLS = envBool("REDIS_TLS", !environment.IsDev())
	if !environment.IsDev() {
		if len([]byte(c.RedisPassword)) < 16 || isWeakSecret(c.RedisPassword) {
			return c, fmt.Errorf("REDIS_PASSWORD (>= 16 bytes de alta entropía) es obligatoria fuera de dev cuando SERVER_AI_ENABLED=true")
		}
		if !c.RedisTLS {
			return c, fmt.Errorf("REDIS_TLS=true es obligatoria fuera de dev cuando SERVER_AI_ENABLED=true")
		}
	}

	// MAPPING_KEY solo se exige con la IA activa. En dev se permite derivarla
	// del JWT; fuera de dev nunca se deriva.
	mappingKeyVer := envInt("MAPPING_KEY_VERSION", 1)
	if mappingKeyVer < 1 || mappingKeyVer > 255 {
		mappingKeyVer = 1
	}
	c.MappingKeyVersion = byte(mappingKeyVer)
	if raw := envOrFile("MAPPING_KEY", ""); raw != "" {
		key, err := parseMappingKey(raw)
		if err != nil {
			return c, err
		}
		c.MappingKey = key
	} else {
		if !environment.IsDev() {
			return c, fmt.Errorf("MAPPING_KEY es obligatoria cuando SERVER_AI_ENABLED=true y MEDNEXO_ENV=%s", environment)
		}
		sum := sha256.Sum256([]byte(secret + "|mapping"))
		c.MappingKey = sum[:]
	}
	if rawPrev := envOrFile("MAPPING_KEY_PREVIOUS", ""); rawPrev != "" {
		prevKey, err := parseMappingKey(rawPrev)
		if err != nil {
			return c, fmt.Errorf("MAPPING_KEY_PREVIOUS inválida: %w", err)
		}
		c.MappingKeyPrevious = prevKey
		prevVer := envInt("MAPPING_KEY_PREVIOUS_VERSION", int(c.MappingKeyVersion)-1)
		if prevVer < 1 || prevVer > 255 || byte(prevVer) == c.MappingKeyVersion {
			prevVer = 1
			if c.MappingKeyVersion == 1 {
				prevVer = 2
			}
		}
		c.MappingPrevKeyVer = byte(prevVer)
	}

	minioSecret := envOrFile("S3_SECRET_KEY", "")
	if minioSecret == "" {
		minioSecret = envOrFile("MINIO_SECRET_KEY", "")
	}
	if minioSecret == "" {
		return c, fmt.Errorf("MINIO_SECRET_KEY es obligatoria cuando SERVER_AI_ENABLED=true")
	}
	if len([]byte(minioSecret)) < 16 {
		return c, fmt.Errorf("MINIO_SECRET_KEY debe tener al menos 16 bytes")
	}
	if isWeakSecret(minioSecret) {
		return c, fmt.Errorf("MINIO_SECRET_KEY usa un valor de ejemplo o de baja entropía")
	}
	s3UseSSL := envBool("MINIO_USE_SSL", !environment.IsDev())
	if _, ok := os.LookupEnv("S3_USE_SSL"); ok {
		s3UseSSL = envBool("S3_USE_SSL", !environment.IsDev())
	}
	if !environment.IsDev() && !s3UseSSL {
		return c, fmt.Errorf("S3_USE_SSL=true (MINIO_USE_SSL=true) es obligatoria fuera de dev cuando SERVER_AI_ENABLED=true")
	}
	c.MinIO = MinIO{
		Endpoint:  env("S3_ENDPOINT", env("MINIO_ENDPOINT", "localhost:9000")),
		AccessKey: env("S3_ACCESS_KEY", env("MINIO_ACCESS_KEY", "mednexo")),
		SecretKey: minioSecret,
		Bucket:    env("S3_BUCKET", env("MINIO_BUCKET", "mednexo-uploads")),
		UseSSL:    s3UseSSL,
	}
	c.AI.OCRURL = envOptionalURL("AI_OCR_URL", "http://localhost:8001")
	c.AI.ASRURL = envOptionalURL("AI_ASR_URL", "http://localhost:8002")
	c.AI.DeIDURL = envOptionalURL("AI_DEID_URL", "")
	aiToken := envOrFile("AI_TOKEN", "")
	if aiToken == "" {
		return c, fmt.Errorf("AI_TOKEN es obligatoria cuando SERVER_AI_ENABLED=true")
	}
	if len([]byte(aiToken)) < minSecretBytes {
		return c, fmt.Errorf("AI_TOKEN debe tener al menos %d bytes", minSecretBytes)
	}
	if isWeakSecret(aiToken) {
		return c, fmt.Errorf("AI_TOKEN usa un valor de ejemplo o de baja entropía")
	}
	c.AI.Token = aiToken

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

// envOrFile lee una variable de entorno o, si existe `<KEY>_FILE`, lee el
// secreto desde el fichero (Docker secrets / volumen montado, #132 / #137).
func envOrFile(k, def string) string {
	if filePath := strings.TrimSpace(os.Getenv(k + "_FILE")); filePath != "" {
		// #nosec G304,G703 -- ruta de secreto controlada exclusivamente por variable de entorno del servidor (<KEY>_FILE).
		if raw, err := os.ReadFile(filePath); err == nil {
			if trimmed := strings.TrimSpace(string(raw)); trimmed != "" {
				return trimmed
			}
		}
	}
	return env(k, def)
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

func validatePostgresTLS(rawURL string) error {
	u, err := url.Parse(strings.TrimSpace(rawURL))
	if err != nil {
		return fmt.Errorf("POSTGRES_URL inválida: %w", err)
	}
	mode := strings.ToLower(strings.TrimSpace(u.Query().Get("sslmode")))
	switch mode {
	case "require", "verify-ca", "verify-full":
		return nil
	default:
		return fmt.Errorf("POSTGRES_URL requiere sslmode=require, verify-ca o verify-full fuera de dev (actual: %q)", mode)
	}
}

func resolveTEEEgressAllowlist() []string {
	hosts := envCSV("TEE_EGRESS_ALLOWLIST", true)
	if len(hosts) == 0 {
		return []string{"openrouter.ai", "api.openrouter.ai"}
	}
	return hosts
}

// ValidateTEEEgressURL garantiza que el egress hacia proveedores IA TEE utilice
// exclusivamente HTTPS y pertenezca a la allowlist configurada (#137 / SEC-16).
func (c Config) ValidateTEEEgressURL(rawURL string) error {
	u, err := url.Parse(strings.TrimSpace(rawURL))
	if err != nil || u.Scheme != "https" || u.Hostname() == "" {
		return fmt.Errorf("egress TEE requiere una URL https:// válida")
	}
	host := strings.ToLower(u.Hostname())
	for _, allowed := range c.TEEEgressAllowlist {
		if host == strings.ToLower(strings.TrimSpace(allowed)) {
			return nil
		}
	}
	return fmt.Errorf("host de egress TEE no autorizado: %q", host)
}

// RedisTLSConfig devuelve la configuración TLS mínima (TLS 1.2+) cuando RedisTLS está activo.
func (c Config) RedisTLSConfig() *tls.Config {
	if !c.RedisTLS {
		return nil
	}
	return &tls.Config{MinVersion: tls.VersionTLS12}
}
