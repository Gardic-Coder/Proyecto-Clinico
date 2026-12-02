package config

import "testing"

func TestLoadDefaultsToMVPWithoutServerAI(t *testing.T) {
	t.Setenv("JWT_SECRET", "test-secret-with-at-least-16-bytes")
	t.Setenv("SERVER_AI_ENABLED", "")
	t.Setenv("AI_OCR_URL", "http://ai-ocr:8000")
	t.Setenv("AI_ASR_URL", "http://ai-asr:8000")
	t.Setenv("AI_DEID_URL", "http://ai-ocr:8000")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load() devolvió error inesperado: %v", err)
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
	t.Setenv("JWT_SECRET", "test-secret-with-at-least-16-bytes")
	t.Setenv("SERVER_AI_ENABLED", "true")
	t.Setenv("AI_OCR_URL", "http://ai-ocr:8000")
	t.Setenv("AI_ASR_URL", "disabled")
	t.Setenv("AI_DEID_URL", "")
	t.Setenv("MAPPING_KEY", "")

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
}

func TestLoadRequiresStrongJWTSecret(t *testing.T) {
	t.Setenv("JWT_SECRET", "corto")
	if _, err := Load(); err == nil {
		t.Fatal("se esperaba error con JWT_SECRET < 16 caracteres")
	}
}
