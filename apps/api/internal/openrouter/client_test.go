package openrouter

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func TestNewClientRejectsInsecureConfigurations(t *testing.T) {
	valid := Config{
		APIKey:           "sk-or-v1-test-key-32bytes-01234567",
		BaseURL:          "https://openrouter.ai/api/v1",
		AllowedProviders: []string{"phala", "tinfoil"},
		AllowedModels:    []string{"meta-llama/llama-3.3-70b-instruct"},
		ZDRRequired:      true,
	}
	if _, err := NewClient(valid); err != nil {
		t.Fatalf("config válida falló: %v", err)
	}

	cases := []struct {
		name   string
		mutate func(*Config)
	}{
		{"sin ZDR", func(c *Config) { c.ZDRRequired = false }},
		{"sin API key", func(c *Config) { c.APIKey = "" }},
		{"sin proveedores TEE", func(c *Config) { c.AllowedProviders = nil }},
		{"sin modelos", func(c *Config) { c.AllowedModels = nil }},
		{"HTTP sin TLS", func(c *Config) { c.BaseURL = "http://openrouter.ai/api/v1" }},
		{"host no autorizado", func(c *Config) { c.BaseURL = "https://evil.example.com/v1" }},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			cfg := valid
			tc.mutate(&cfg)
			if _, err := NewClient(cfg); !errors.Is(err, ErrInsecureConfig) {
				t.Fatalf("esperado ErrInsecureConfig para %s, got %v", tc.name, err)
			}
		})
	}
}

func TestClientEnforcesTEEFlagsAllowlistNoPromptLogsAndCircuitBreaker(t *testing.T) {
	var hits atomic.Int32
	var captured wireChatRequest
	var returnProvider string = "phala"
	var returnStatus int = http.StatusOK

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits.Add(1)
		_ = json.NewDecoder(r.Body).Decode(&captured)
		if returnStatus != http.StatusOK {
			w.WriteHeader(returnStatus)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"id":       "gen-123",
			"model":    captured.Model,
			"provider": returnProvider,
			"choices": []map[string]any{
				{"message": map[string]string{"content": "respuesta-secreta-sintetica-42"}},
			},
			"usage": map[string]any{
				"prompt_tokens":     120,
				"completion_tokens": 45,
				"total_tokens":      165,
				"cost":              0.00012,
			},
		})
	}))
	defer srv.Close()

	var logBuf bytes.Buffer
	killed := false
	client, err := NewClient(Config{
		APIKey:                    "sk-or-v1-super-secret-key-999999",
		BaseURL:                   srv.URL,
		AllowedProviders:          []string{"phala", "tinfoil"},
		AllowedModels:             []string{"qwen/qwen-2.5-72b-instruct"},
		ZDRRequired:               true,
		MaxRetries:                0,
		BreakerThreshold:          2,
		BreakerCooldown:           time.Minute,
		KillSwitch:                func() bool { return killed },
		Logger:                    slog.New(slog.NewJSONHandler(&logBuf, nil)),
		AllowInsecureTestEndpoint: true,
	})
	if err != nil {
		t.Fatalf("NewClient: %v", err)
	}

	// 1. Proveedor o modelo fuera de allowlist se rechazan ANTES de enviar HTTP.
	if _, err := client.Complete(context.Background(), ChatRequest{
		Model:    "openai/gpt-4o",
		Messages: []Message{{Role: "user", Content: "hola"}},
	}); !errors.Is(err, ErrModelNotAllowed) {
		t.Fatalf("modelo no permitido debía fallar con ErrModelNotAllowed, got %v", err)
	}
	if _, err := client.Complete(context.Background(), ChatRequest{
		Model:     "qwen/qwen-2.5-72b-instruct",
		Providers: []string{"untrusted-cloud"},
		Messages:  []Message{{Role: "user", Content: "hola"}},
	}); !errors.Is(err, ErrProviderNotAllowed) {
		t.Fatalf("proveedor no permitido debía fallar con ErrProviderNotAllowed, got %v", err)
	}
	if hits.Load() != 0 {
		t.Fatalf("no debía emitirse ninguna petición HTTP para modelo/proveedor rechazado, hits=%d", hits.Load())
	}

	// 2. Petición válida verifica allow_fallbacks=false, data_collection=deny, zdr=true y cero prompts en logs.
	promptSecret := "[PACIENTE_1] dolor toracico sintético secreto-98765"
	resp, err := client.Complete(context.Background(), ChatRequest{
		Model:    "qwen/qwen-2.5-72b-instruct",
		Platform: "pwa",
		Messages: []Message{{Role: "user", Content: promptSecret}},
	})
	if err != nil {
		t.Fatalf("Complete válido falló: %v", err)
	}
	if captured.Provider.AllowFallbacks != false || captured.Provider.DataCollection != "deny" || !captured.Provider.ZDR {
		t.Fatalf("routing TEE/ZDR inválido enviado: %+v", captured.Provider)
	}
	if resp.Provider != "phala" || resp.Content != "respuesta-secreta-sintetica-42" {
		t.Fatalf("respuesta inesperada: %+v", resp)
	}
	for _, sensitive := range []string{promptSecret, "respuesta-secreta-sintetica-42", "sk-or-v1-super-secret-key-999999"} {
		if strings.Contains(logBuf.String(), sensitive) {
			t.Fatalf("log filtró prompt, respuesta o API key (%q): %s", sensitive, logBuf.String())
		}
	}

	// 3. Respuesta devuelta por proveedor no-TEE -> ErrUntrustedProvider.
	returnProvider = "random-non-tee"
	if _, err := client.Complete(context.Background(), ChatRequest{
		Model:    "qwen/qwen-2.5-72b-instruct",
		Messages: []Message{{Role: "user", Content: "test"}},
	}); !errors.Is(err, ErrUntrustedProvider) {
		t.Fatalf("proveedor devuelto fuera de allowlist debía fallar ErrUntrustedProvider, got %v", err)
	}

	// 4. Circuit breaker abre tras 2 fallos consecutivos y bloquea sin contactar servidor.
	returnProvider = "phala"
	returnStatus = http.StatusServiceUnavailable
	_, _ = client.Complete(context.Background(), ChatRequest{
		Model:    "qwen/qwen-2.5-72b-instruct",
		Messages: []Message{{Role: "user", Content: "fail2"}},
	})
	hitsBeforeOpen := hits.Load()
	if _, err := client.Complete(context.Background(), ChatRequest{
		Model:    "qwen/qwen-2.5-72b-instruct",
		Messages: []Message{{Role: "user", Content: "blocked"}},
	}); !errors.Is(err, ErrCircuitOpen) {
		t.Fatalf("circuit breaker debía estar abierto (ErrCircuitOpen), got %v", err)
	}
	if hits.Load() != hitsBeforeOpen {
		t.Fatalf("circuit breaker abierto no debe contactar upstream")
	}

	// 5. Kill switch bloquea de inmediato.
	killed = true
	if _, err := client.Complete(context.Background(), ChatRequest{
		Model:    "qwen/qwen-2.5-72b-instruct",
		Messages: []Message{{Role: "user", Content: "killed"}},
	}); !errors.Is(err, ErrKillSwitchActive) {
		t.Fatalf("kill switch debía devolver ErrKillSwitchActive, got %v", err)
	}
}
