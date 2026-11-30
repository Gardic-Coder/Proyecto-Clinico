package config

import (
	"crypto/sha256"
	"fmt"
	"os"
	"strconv"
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
	Token   string
	Timeout time.Duration
}

type Config struct {
	Addr           string
	DatabaseURL    string
	RedisAddr      string
	MinIO          MinIO
	JWTSecret      []byte
	MappingKey     []byte
	AccessTTL      time.Duration
	RefreshTTL     time.Duration
	MaxUploadBytes int64
	AI             AI
}

func Load() (Config, error) {
	c := Config{
		Addr:        env("API_ADDR", ":8080"),
		DatabaseURL: env("POSTGRES_URL", "postgres://mednexo:mednexo_dev@localhost:5432/mednexo?sslmode=disable"),
		RedisAddr:   env("REDIS_ADDR", "localhost:6379"),
		MinIO: MinIO{
			Endpoint:  env("MINIO_ENDPOINT", "localhost:9000"),
			AccessKey: env("MINIO_ACCESS_KEY", "mednexo"),
			SecretKey: env("MINIO_SECRET_KEY", "mednexo_dev_secret"),
			Bucket:    env("MINIO_BUCKET", "mednexo-uploads"),
			UseSSL:    envBool("MINIO_USE_SSL", false),
		},
		AI: AI{
			OCRURL:  env("AI_OCR_URL", "http://localhost:8001"),
			ASRURL:  env("AI_ASR_URL", "http://localhost:8002"),
			Token:   env("AI_TOKEN", "dev-internal-token"),
			Timeout: envDuration("AI_TIMEOUT", 15*time.Minute),
		},
		AccessTTL:      envDuration("ACCESS_TTL", 15*time.Minute),
		RefreshTTL:     envDuration("REFRESH_TTL", 30*24*time.Hour),
		MaxUploadBytes: int64(envInt("MAX_UPLOAD_MB", 50)) << 20,
	}

	secret := env("JWT_SECRET", "")
	if len(secret) < 16 {
		return c, fmt.Errorf("JWT_SECRET debe tener al menos 16 caracteres")
	}
	c.JWTSecret = []byte(secret)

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
	return c, nil
}

func env(k, def string) string {
	if v, ok := os.LookupEnv(k); ok && v != "" {
		return v
	}
	return def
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
