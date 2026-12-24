package config

import (
	"net"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const (
	testJWTSecret       = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	testMappingKey      = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
	testAIToken         = "0123456789abcdef0123456789abcdef"
	testMinIOSecret     = "0123456789abcdef"
	testRedisPassword   = "redis-prod-secret-9876543210"
	testOpenRouterKey   = "sk-or-v1-prod-tee-key-9876543210abcdef"
	testPostgresURL     = "postgres://mednexo:test_password@localhost:5432/mednexo?sslmode=disable"
	testPostgresProdURL = "postgres://mednexo:test_password@postgres:5432/mednexo?sslmode=verify-full"
)

// setBaseEnv deja el entorno en un estado determinista para cada test. Los
// tests no deben depender de variables del host.
func setBaseEnv(t *testing.T) {
	t.Helper()
	t.Setenv("MEDNEXO_ENV", "dev")
	t.Setenv("JWT_SECRET", testJWTSecret)
	t.Setenv("POSTGRES_URL", testPostgresURL)
	t.Setenv("SERVER_AI_ENABLED", "false")
	t.Setenv("MAPPING_KEY", "")
	t.Setenv("AI_TOKEN", "")
	t.Setenv("MINIO_SECRET_KEY", "")
	t.Setenv("S3_SECRET_KEY", "")
	t.Setenv("S3_USE_SSL", "")
	t.Setenv("MINIO_USE_SSL", "")
	t.Setenv("REDIS_PASSWORD", "")
	t.Setenv("REDIS_TLS", "")
	t.Setenv("ALLOW_SERVER_AI", "")
	t.Setenv("DPIA_APPROVED", "")
	t.Setenv("SERVER_AI_KILL_SWITCH", "")
	t.Setenv("OPENROUTER_API_KEY", "")
	t.Setenv("OPENROUTER_BASE_URL", "")
	t.Setenv("TEE_ALLOWED_PROVIDERS", "")
	t.Setenv("TEE_ZDR_REQUIRED", "")
	t.Setenv("AI_OCR_URL", "")
	t.Setenv("AI_ASR_URL", "")
	t.Setenv("AI_DEID_URL", "")
	t.Setenv("DEMO_MODE", "false")
	t.Setenv("DEMO_ALLOWED_EMAILS", "")
	t.Setenv("DEMO_ALLOWED_DOMAINS", "")
	t.Setenv("GOOGLE_OAUTH_CLIENT_IDS", "")
	t.Setenv("TRUSTED_PROXIES", "")
}

func TestLoadDefaultsToMVPWithoutServerAI(t *testing.T) {
	setBaseEnv(t)

	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load() devolvió error inesperado: %v", err)
	}
	if cfg.Environment != EnvDev {
		t.Fatalf("Environment inesperado: %q", cfg.Environment)
	}
	if cfg.ServerAIEnabled {
		t.Fatal("ServerAIEnabled debe ser false por defecto en MVP")
	}
	if cfg.AI.OCRURL != "" || cfg.AI.ASRURL != "" || cfg.AI.DeIDURL != "" {
		t.Fatalf("las URLs de IA deben permanecer vacías en MVP, got %+v", cfg.AI)
	}
	if cfg.RedisAddr != "" || cfg.MinIO.Endpoint != "" || len(cfg.MappingKey) != 0 {
		t.Fatalf("Redis, MinIO y MappingKey no deben cargarse en modo MVP")
	}
}

func TestLoadWithServerAIEnabled(t *testing.T) {
	setBaseEnv(t)
	t.Setenv("SERVER_AI_ENABLED", "true")
	t.Setenv("AI_OCR_URL", "http://ai-ocr:8000")
	t.Setenv("AI_ASR_URL", "disabled")
	t.Setenv("AI_DEID_URL", "")
	t.Setenv("AI_TOKEN", testAIToken)
	t.Setenv("MINIO_SECRET_KEY", testMinIOSecret)

	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load() devolvió error inesperado: %v", err)
	}
	if !cfg.ServerAIEnabled {
		t.Fatal("ServerAIEnabled debe ser true")
	}
	if cfg.AI.OCRURL != "http://ai-ocr:8000" {
		t.Fatalf("AI.OCRURL inesperado: %q", cfg.AI.OCRURL)
	}
	if cfg.AI.ASRURL != "" {
		t.Fatalf("AI.ASRURL debía quedar deshabilitada, got %q", cfg.AI.ASRURL)
	}
	if cfg.AI.DeIDURL != "http://ai-ocr:8000" {
		t.Fatalf("AI.DeIDURL debía hacer fallback a OCRURL, got %q", cfg.AI.DeIDURL)
	}
	if cfg.RedisAddr == "" || cfg.MinIO.Endpoint == "" || len(cfg.MappingKey) != 32 {
		t.Fatalf("dependencias de IA en servidor incompletas: redis=%q minio=%q mapping=%d", cfg.RedisAddr, cfg.MinIO.Endpoint, len(cfg.MappingKey))
	}
	if cfg.AI.Token != testAIToken {
		t.Fatalf("AI.Token inesperado: %q", cfg.AI.Token)
	}
	if cfg.MinIO.SecretKey != testMinIOSecret {
		t.Fatalf("MinIO.SecretKey inesperado")
	}
}

func TestLoadFailsWithDefaults(t *testing.T) {
	// Sin MEDNEXO_ENV se asume production; sin JWT_SECRET el arranque debe fallar.
	t.Setenv("MEDNEXO_ENV", "")
	t.Setenv("JWT_SECRET", "")
	t.Setenv("POSTGRES_URL", "")
	t.Setenv("SERVER_AI_ENABLED", "false")

	if _, err := Load(); err == nil {
		t.Fatal("un arranque con valores por defecto debe fallar")
	}
}

func TestLoadRequiresStrongJWTSecret(t *testing.T) {
	cases := []struct {
		name   string
		secret string
	}{
		{"vacío", ""},
		{"corto", "corto"},
		{"31 bytes", strings.Repeat("a", 31)},
		{"32 bytes repetidos", strings.Repeat("a", 32)},
		{"valor de ejemplo", "dev-only-change-me-please-32-bytes-min"},
		{"placeholder", "REEMPLAZAR_CON_HEX_ALEATORIO_64_CHARS"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			setBaseEnv(t)
			t.Setenv("JWT_SECRET", tc.secret)
			if _, err := Load(); err == nil {
				t.Fatalf("se esperaba error con JWT_SECRET %q", tc.secret)
			}
		})
	}
}

func TestLoadRejectsInvalidMappingKey(t *testing.T) {
	setBaseEnv(t)
	t.Setenv("SERVER_AI_ENABLED", "true")
	t.Setenv("AI_TOKEN", testAIToken)
	t.Setenv("MINIO_SECRET_KEY", testMinIOSecret)
	t.Setenv("MAPPING_KEY", "no-es-hex")
	if _, err := Load(); err == nil {
		t.Fatal("se esperaba error con MAPPING_KEY inválida")
	}
}

func TestLoadIgnoresAISecretsWhenAIDisabled(t *testing.T) {
	setBaseEnv(t)
	t.Setenv("MAPPING_KEY", "no-es-hex")
	t.Setenv("AI_TOKEN", "dev-internal-token")
	t.Setenv("MINIO_SECRET_KEY", "mednexo_dev_secret")

	if _, err := Load(); err != nil {
		t.Fatalf("con la IA dormida no deben exigirse secretos de IA: %v", err)
	}
}

func TestLoadRejectsInvalidEnvironment(t *testing.T) {
	setBaseEnv(t)
	t.Setenv("MEDNEXO_ENV", "qa")
	if _, err := Load(); err == nil {
		t.Fatal("se esperaba error con MEDNEXO_ENV inválido")
	}
}

func TestLoadProdDoesNotRequireAISecretsWhenAIDisabled(t *testing.T) {
	setBaseEnv(t)
	t.Setenv("MEDNEXO_ENV", "production")
	t.Setenv("POSTGRES_URL", testPostgresProdURL)
	t.Setenv("SERVER_AI_ENABLED", "false")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load() no debe exigir secretos de IA con la IA dormida: %v", err)
	}
	if len(cfg.MappingKey) != 0 {
		t.Fatalf("MappingKey debe quedar vacío con la IA dormida, got %d bytes", len(cfg.MappingKey))
	}
}

func setProdServerAIGateEnv(t *testing.T) {
	t.Helper()
	t.Setenv("MEDNEXO_ENV", "production")
	t.Setenv("POSTGRES_URL", testPostgresProdURL)
	t.Setenv("SERVER_AI_ENABLED", "true")
	t.Setenv("ALLOW_SERVER_AI", "true")
	t.Setenv("DPIA_APPROVED", "true")
	t.Setenv("OPENROUTER_API_KEY", testOpenRouterKey)
	t.Setenv("TEE_ALLOWED_PROVIDERS", "phala,tinfoil")
	t.Setenv("TEE_ZDR_REQUIRED", "true")
	t.Setenv("REDIS_PASSWORD", testRedisPassword)
}

func TestLoadProdRequiresMappingKeyWhenAIEnabled(t *testing.T) {
	setBaseEnv(t)
	setProdServerAIGateEnv(t)
	t.Setenv("AI_TOKEN", testAIToken)
	t.Setenv("MINIO_SECRET_KEY", testMinIOSecret)

	_, err := Load()
	if err == nil || !strings.Contains(err.Error(), "MAPPING_KEY") {
		t.Fatalf("se esperaba error por MAPPING_KEY ausente, got %v", err)
	}
}

func TestLoadProdRequiresAITokenWhenAIEnabled(t *testing.T) {
	setBaseEnv(t)
	setProdServerAIGateEnv(t)
	t.Setenv("MAPPING_KEY", testMappingKey)
	t.Setenv("MINIO_SECRET_KEY", testMinIOSecret)

	_, err := Load()
	if err == nil || !strings.Contains(err.Error(), "AI_TOKEN") {
		t.Fatalf("se esperaba error por AI_TOKEN ausente, got %v", err)
	}
}

func TestLoadProdRequiresMinIOSecretWhenAIEnabled(t *testing.T) {
	setBaseEnv(t)
	setProdServerAIGateEnv(t)
	t.Setenv("MAPPING_KEY", testMappingKey)
	t.Setenv("AI_TOKEN", testAIToken)

	_, err := Load()
	if err == nil || !strings.Contains(err.Error(), "MINIO_SECRET_KEY") {
		t.Fatalf("se esperaba error por MINIO_SECRET_KEY ausente, got %v", err)
	}
}

func TestLoadProdAcceptsStrongAISecrets(t *testing.T) {
	setBaseEnv(t)
	setProdServerAIGateEnv(t)
	t.Setenv("MAPPING_KEY", testMappingKey)
	t.Setenv("AI_TOKEN", testAIToken)
	t.Setenv("MINIO_SECRET_KEY", testMinIOSecret)

	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load() con secretos fuertes devolvió error: %v", err)
	}
	if len(cfg.MappingKey) != 32 {
		t.Fatalf("MappingKey inesperado: %d bytes", len(cfg.MappingKey))
	}
	if cfg.AI.Token != testAIToken || cfg.MinIO.SecretKey != testMinIOSecret {
		t.Fatal("AI_TOKEN o MINIO_SECRET_KEY no se cargaron correctamente")
	}
	if !cfg.RedisTLS || !cfg.MinIO.UseSSL || cfg.RedisTLSConfig() == nil {
		t.Fatalf("TLS en Redis y S3 debía quedar activo en producción")
	}
	if !cfg.AllowServerAI || !cfg.DPIAApproved || !cfg.TEE.ZDRRequired || len(cfg.TEE.AllowedProviders) != 2 {
		t.Fatalf("gate SEC-21/TEE inesperado: %+v", cfg.TEE)
	}
}

func TestLoadProdServerAIGateEnforcesAllowDPIATee(t *testing.T) {
	// Sin ALLOW_SERVER_AI -> falla.
	setBaseEnv(t)
	setProdServerAIGateEnv(t)
	t.Setenv("MAPPING_KEY", testMappingKey)
	t.Setenv("AI_TOKEN", testAIToken)
	t.Setenv("MINIO_SECRET_KEY", testMinIOSecret)
	t.Setenv("ALLOW_SERVER_AI", "false")
	if _, err := Load(); err == nil || !strings.Contains(err.Error(), "ALLOW_SERVER_AI") {
		t.Fatalf("debía exigir ALLOW_SERVER_AI=true, got %v", err)
	}

	// Sin DPIA_APPROVED -> falla.
	t.Setenv("ALLOW_SERVER_AI", "true")
	t.Setenv("DPIA_APPROVED", "false")
	if _, err := Load(); err == nil || !strings.Contains(err.Error(), "DPIA_APPROVED") {
		t.Fatalf("debía exigir DPIA_APPROVED=true, got %v", err)
	}

	// Sin OPENROUTER_API_KEY -> falla.
	t.Setenv("DPIA_APPROVED", "true")
	t.Setenv("OPENROUTER_API_KEY", "")
	if _, err := Load(); err == nil || !strings.Contains(err.Error(), "OPENROUTER_API_KEY") {
		t.Fatalf("debía exigir OPENROUTER_API_KEY, got %v", err)
	}

	// Sin TEE_ALLOWED_PROVIDERS -> falla.
	t.Setenv("OPENROUTER_API_KEY", testOpenRouterKey)
	t.Setenv("TEE_ALLOWED_PROVIDERS", "")
	if _, err := Load(); err == nil || !strings.Contains(err.Error(), "TEE_ALLOWED_PROVIDERS") {
		t.Fatalf("debía exigir TEE_ALLOWED_PROVIDERS, got %v", err)
	}

	// Con TEE_ZDR_REQUIRED=false -> falla.
	t.Setenv("TEE_ALLOWED_PROVIDERS", "phala")
	t.Setenv("TEE_ZDR_REQUIRED", "false")
	if _, err := Load(); err == nil || !strings.Contains(err.Error(), "TEE_ZDR_REQUIRED") {
		t.Fatalf("debía exigir TEE_ZDR_REQUIRED=true, got %v", err)
	}
}

func TestLoadProdEnforcesInternalTLSAndRedisAuth(t *testing.T) {
	// 1. Postgres sslmode=disable rechazado fuera de dev.
	setBaseEnv(t)
	t.Setenv("MEDNEXO_ENV", "production")
	t.Setenv("POSTGRES_URL", "postgres://mednexo:strongpass99@postgres:5432/mednexo?sslmode=disable")
	if _, err := Load(); err == nil || !strings.Contains(err.Error(), "sslmode") {
		t.Fatalf("sslmode=disable en producción debía fallar, got %v", err)
	}

	// 2. Redis sin password rechazado en producción con IA activa.
	setBaseEnv(t)
	setProdServerAIGateEnv(t)
	t.Setenv("REDIS_PASSWORD", "")
	t.Setenv("MAPPING_KEY", testMappingKey)
	t.Setenv("AI_TOKEN", testAIToken)
	t.Setenv("MINIO_SECRET_KEY", testMinIOSecret)
	if _, err := Load(); err == nil || !strings.Contains(err.Error(), "REDIS_PASSWORD") {
		t.Fatalf("REDIS_PASSWORD ausente en producción debía fallar, got %v", err)
	}

	// 3. Redis TLS=false rechazado en producción con IA activa.
	t.Setenv("REDIS_PASSWORD", testRedisPassword)
	t.Setenv("REDIS_TLS", "false")
	if _, err := Load(); err == nil || !strings.Contains(err.Error(), "REDIS_TLS") {
		t.Fatalf("REDIS_TLS=false en producción debía fallar, got %v", err)
	}

	// 4. S3_USE_SSL=false rechazado en producción con IA activa.
	t.Setenv("REDIS_TLS", "true")
	t.Setenv("S3_USE_SSL", "false")
	if _, err := Load(); err == nil || !strings.Contains(err.Error(), "S3_USE_SSL") {
		t.Fatalf("S3_USE_SSL=false en producción debía fallar, got %v", err)
	}

	// 5. Egress TEE solo permite HTTPS dentro de la allowlist.
	t.Setenv("S3_USE_SSL", "true")
	cfg, err := Load()
	if err != nil {
		t.Fatalf("configuración segura falló: %v", err)
	}
	if err := cfg.ValidateTEEEgressURL("https://openrouter.ai/api/v1/chat/completions"); err != nil {
		t.Fatalf("openrouter.ai HTTPS debía permitirse: %v", err)
	}
	if err := cfg.ValidateTEEEgressURL("http://openrouter.ai/api/v1/chat/completions"); err == nil {
		t.Fatal("HTTP sin TLS debía rechazarse en egress TEE")
	}
	if err := cfg.ValidateTEEEgressURL("https://evil.example.com/v1/chat"); err == nil {
		t.Fatal("host fuera de allowlist TEE debía rechazarse")
	}
}

func TestLoadProdRequiresExplicitPostgresURL(t *testing.T) {
	setBaseEnv(t)
	t.Setenv("MEDNEXO_ENV", "production")
	t.Setenv("POSTGRES_URL", "")

	if _, err := Load(); err == nil {
		t.Fatal("se esperaba error con POSTGRES_URL ausente en producción")
	}
}

func TestLoadProdRejectsExamplePostgresURL(t *testing.T) {
	setBaseEnv(t)
	t.Setenv("MEDNEXO_ENV", "production")
	t.Setenv("POSTGRES_URL", "postgres://mednexo:mednexo_dev@localhost:5432/mednexo?sslmode=disable")

	if _, err := Load(); err == nil {
		t.Fatal("se esperaba error con credenciales de ejemplo en POSTGRES_URL")
	}
}

func TestLoadRejectsShortMinIOSecret(t *testing.T) {
	setBaseEnv(t)
	t.Setenv("SERVER_AI_ENABLED", "true")
	t.Setenv("AI_TOKEN", testAIToken)
	t.Setenv("MINIO_SECRET_KEY", "corto")

	if _, err := Load(); err == nil {
		t.Fatal("se esperaba error con MINIO_SECRET_KEY corta")
	}
}

func TestLoadDemoModeFailFastWhenAllowlistEmpty(t *testing.T) {
	setBaseEnv(t)
	t.Setenv("DEMO_MODE", "true")
	t.Setenv("DEMO_ALLOWED_EMAILS", " , ")
	t.Setenv("DEMO_ALLOWED_DOMAINS", "")

	if _, err := Load(); err == nil {
		t.Fatal("DEMO_MODE=true sin allowlist debía fallar al arrancar")
	}
}

func TestLoadTrustedProxies(t *testing.T) {
	setBaseEnv(t)
	t.Setenv("TRUSTED_PROXIES", "172.18.0.0/16, 10.1.2.3, ::1")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load() devolvió error inesperado: %v", err)
	}
	if len(cfg.TrustedProxies) != 3 {
		t.Fatalf("se esperaban 3 redes de confianza, got %d", len(cfg.TrustedProxies))
	}
	if !cfg.TrustedProxies[0].Contains(net.ParseIP("172.18.4.5")) {
		t.Error("172.18.0.0/16 debía contener 172.18.4.5")
	}
	if !cfg.TrustedProxies[1].Contains(net.ParseIP("10.1.2.3")) {
		t.Error("la IP suelta debía convertirse en /32")
	}
	if !cfg.TrustedProxies[2].Contains(net.ParseIP("::1")) {
		t.Error("la IPv6 suelta debía convertirse en /128")
	}
}

func TestLoadRejectsInvalidTrustedProxies(t *testing.T) {
	for _, value := range []string{"no-es-ip", "10.0.0.0/33", "10.0.0.0/8, 999.1.1.1"} {
		t.Run(value, func(t *testing.T) {
			setBaseEnv(t)
			t.Setenv("TRUSTED_PROXIES", value)
			if _, err := Load(); err == nil {
				t.Fatalf("se esperaba error con TRUSTED_PROXIES=%q", value)
			}
		})
	}
}

func TestLoadOAuthAndDemoAllowlist(t *testing.T) {
	setBaseEnv(t)
	t.Setenv("GOOGLE_OAUTH_CLIENT_IDS", "web-id.apps.googleusercontent.com, android-id.apps.googleusercontent.com, web-id.apps.googleusercontent.com")
	t.Setenv("DEMO_MODE", "true")
	t.Setenv("DEMO_ALLOWED_EMAILS", " Invitado@Ejemplo.com , otro@clinica.org ")
	t.Setenv("DEMO_ALLOWED_DOMAINS", " @hospital.edu.ve , mednexo.local ")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load() devolvió error inesperado: %v", err)
	}
	if !cfg.GoogleOAuthEnabled() || len(cfg.GoogleOAuthClientIDs) != 2 {
		t.Fatalf("GoogleOAuthClientIDs inesperado: %+v", cfg.GoogleOAuthClientIDs)
	}
	if !cfg.IsEmailAllowed("INVITADO@ejemplo.com") {
		t.Error("correo explícito en allowlist debía permitirse")
	}
	if !cfg.IsEmailAllowed("dr.garcia@hospital.edu.ve") {
		t.Error("correo cuyo dominio está en allowlist debía permitirse")
	}
	if cfg.IsEmailAllowed("ajeno@gmail.com") {
		t.Error("correo fuera de allowlist debía rechazarse")
	}
}

func TestLoadKeyRotationAndFileSecrets(t *testing.T) {
	setBaseEnv(t)
	dir := t.TempDir()
	secretFile := filepath.Join(dir, "jwt_secret")
	prevSecretFile := filepath.Join(dir, "jwt_secret_prev")
	if err := os.WriteFile(secretFile, []byte("file-loaded-strong-jwt-secret-v2-32bytes!\n"), 0o600); err != nil {
		t.Fatalf("write secretFile: %v", err)
	}
	if err := os.WriteFile(prevSecretFile, []byte("file-loaded-strong-jwt-secret-v1-32bytes!\n"), 0o600); err != nil {
		t.Fatalf("write prevSecretFile: %v", err)
	}

	t.Setenv("JWT_SECRET", "")
	t.Setenv("JWT_SECRET_FILE", secretFile)
	t.Setenv("JWT_KEY_ID", "v2")
	t.Setenv("JWT_SECRET_PREVIOUS_FILE", prevSecretFile)
	t.Setenv("JWT_PREVIOUS_KEY_ID", "v1")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load() con *_FILE y rotación falló: %v", err)
	}
	if cfg.JWTKeyID != "v2" || cfg.JWTPreviousKeyID != "v1" {
		t.Fatalf("KIDs inesperados: active=%q prev=%q", cfg.JWTKeyID, cfg.JWTPreviousKeyID)
	}
	if string(cfg.JWTSecret) != "file-loaded-strong-jwt-secret-v2-32bytes!" {
		t.Fatalf("JWTSecret no se leyó desde *_FILE")
	}
	if string(cfg.JWTSecretPrevious) != "file-loaded-strong-jwt-secret-v1-32bytes!" {
		t.Fatalf("JWTSecretPrevious no se leyó desde *_FILE")
	}
}
