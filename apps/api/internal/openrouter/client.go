package openrouter

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
)

var (
	ErrInsecureConfig     = errors.New("configuración OpenRouter TEE/ZDR insegura")
	ErrProviderNotAllowed = errors.New("proveedor TEE no autorizado")
	ErrModelNotAllowed    = errors.New("modelo LLM no autorizado")
	ErrUntrustedProvider  = errors.New("respuesta recibida desde proveedor fuera de allowlist TEE")
	ErrCircuitOpen        = errors.New("circuit breaker OpenRouter abierto")
	ErrKillSwitchActive   = errors.New("kill switch de IA de servidor activo")
)

// Config define las invariantes obligatorias del cliente OpenRouter TEE/ZDR (#227).
type Config struct {
	APIKey           string
	BaseURL          string // Por defecto https://openrouter.ai/api/v1
	AllowedHosts     []string
	AllowedProviders []string
	AllowedModels    []string
	ZDRRequired      bool
	Timeout          time.Duration
	MaxRetries       int
	BreakerThreshold int
	BreakerCooldown  time.Duration
	KillSwitch       func() bool
	HTTPClient       *http.Client
	Logger           *slog.Logger
	// AllowInsecureTestEndpoint solo para httptest.Server local en pruebas unitarias.
	AllowInsecureTestEndpoint bool
}

type Message struct {
	Role    string `json:"role"`
	Content string `json:"content"`
}

type ChatRequest struct {
	Model       string    `json:"model"`
	Messages    []Message `json:"messages"`
	Temperature *float64  `json:"temperature,omitempty"`
	MaxTokens   int       `json:"max_tokens,omitempty"`
	// Platform identifica android | ios | pwa solo para métricas de coste/uso (sin PII).
	Platform string `json:"-"`
	// Providers permite restringir a un subconjunto de AllowedProviders.
	Providers []string `json:"-"`
}

type Usage struct {
	PromptTokens     int     `json:"prompt_tokens"`
	CompletionTokens int     `json:"completion_tokens"`
	TotalTokens      int     `json:"total_tokens"`
	EstimatedCostUSD float64 `json:"estimated_cost_usd"`
}

type ChatResponse struct {
	ID         string
	Model      string
	Provider   string
	Content    string
	Usage      Usage
	DurationMs int64
}

type wireProviderRouting struct {
	Only              []string `json:"only"`
	AllowFallbacks    bool     `json:"allow_fallbacks"`
	DataCollection    string   `json:"data_collection"`
	ZDR               bool     `json:"zdr"`
	RequireParameters bool     `json:"require_parameters"`
}

type wireChatRequest struct {
	Model       string              `json:"model"`
	Messages    []Message           `json:"messages"`
	Temperature *float64            `json:"temperature,omitempty"`
	MaxTokens   int                 `json:"max_tokens,omitempty"`
	Provider    wireProviderRouting `json:"provider"`
}

type wireChatResponse struct {
	ID       string `json:"id"`
	Model    string `json:"model"`
	Provider string `json:"provider"`
	Choices  []struct {
		Message struct {
			Content string `json:"content"`
		} `json:"message"`
	} `json:"choices"`
	Usage struct {
		PromptTokens     int     `json:"prompt_tokens"`
		CompletionTokens int     `json:"completion_tokens"`
		TotalTokens      int     `json:"total_tokens"`
		Cost             float64 `json:"cost"`
	} `json:"usage"`
}

// Client ejecuta llamadas LLM exclusivamente a proveedores TEE + ZDR sin fallback (#227).
type Client struct {
	apiKey           string
	endpointURL      string
	allowedProviders map[string]struct{}
	providerList     []string
	allowedModels    map[string]struct{}
	maxRetries       int
	breakerThreshold int
	breakerCooldown  time.Duration
	killSwitch       func() bool
	httpClient       *http.Client
	log              *slog.Logger

	mu          sync.Mutex
	failures    int
	openUntil   time.Time
	now         func() time.Time
}

func NewClient(cfg Config) (*Client, error) {
	apiKey := strings.TrimSpace(cfg.APIKey)
	if len(apiKey) < 16 {
		return nil, fmt.Errorf("%w: APIKey vacía o demasiado corta", ErrInsecureConfig)
	}
	if !cfg.ZDRRequired {
		return nil, fmt.Errorf("%w: ZDRRequired debe ser true", ErrInsecureConfig)
	}

	baseURL := strings.TrimRight(strings.TrimSpace(cfg.BaseURL), "/")
	if baseURL == "" {
		baseURL = "https://openrouter.ai/api/v1"
	}
	parsed, err := url.Parse(baseURL)
	if err != nil || parsed.Hostname() == "" {
		return nil, fmt.Errorf("%w: BaseURL inválida", ErrInsecureConfig)
	}
	if !cfg.AllowInsecureTestEndpoint {
		if parsed.Scheme != "https" {
			return nil, fmt.Errorf("%w: BaseURL requiere HTTPS", ErrInsecureConfig)
		}
		hosts := cfg.AllowedHosts
		if len(hosts) == 0 {
			hosts = []string{"openrouter.ai", "api.openrouter.ai"}
		}
		hostAllowed := false
		for _, h := range hosts {
			if strings.EqualFold(parsed.Hostname(), strings.TrimSpace(h)) {
				hostAllowed = true
				break
			}
		}
		if !hostAllowed {
			return nil, fmt.Errorf("%w: host %q fuera de allowlist", ErrInsecureConfig, parsed.Hostname())
		}
	}

	provSet := make(map[string]struct{}, len(cfg.AllowedProviders))
	provList := make([]string, 0, len(cfg.AllowedProviders))
	for _, p := range cfg.AllowedProviders {
		norm := strings.ToLower(strings.TrimSpace(p))
		if norm == "" {
			continue
		}
		if _, dup := provSet[norm]; !dup {
			provSet[norm] = struct{}{}
			provList = append(provList, norm)
		}
	}
	if len(provList) == 0 {
		return nil, fmt.Errorf("%w: AllowedProviders no puede estar vacío", ErrInsecureConfig)
	}

	modelSet := make(map[string]struct{}, len(cfg.AllowedModels))
	for _, m := range cfg.AllowedModels {
		norm := strings.TrimSpace(m)
		if norm != "" {
			modelSet[norm] = struct{}{}
		}
	}
	if len(modelSet) == 0 {
		return nil, fmt.Errorf("%w: AllowedModels no puede estar vacío", ErrInsecureConfig)
	}

	timeout := cfg.Timeout
	if timeout <= 0 {
		timeout = 20 * time.Second
	}
	httpClient := cfg.HTTPClient
	if httpClient == nil {
		httpClient = &http.Client{Timeout: timeout}
	}
	maxRetries := cfg.MaxRetries
	if maxRetries < 0 {
		maxRetries = 0
	}
	if maxRetries > 2 {
		maxRetries = 2
	}
	threshold := cfg.BreakerThreshold
	if threshold <= 0 {
		threshold = 5
	}
	cooldown := cfg.BreakerCooldown
	if cooldown <= 0 {
		cooldown = 30 * time.Second
	}
	logger := cfg.Logger
	if logger == nil {
		logger = slog.New(slog.NewJSONHandler(io.Discard, nil))
	}

	return &Client{
		apiKey:           apiKey,
		endpointURL:      baseURL + "/chat/completions",
		allowedProviders: provSet,
		providerList:     provList,
		allowedModels:    modelSet,
		maxRetries:       maxRetries,
		breakerThreshold: threshold,
		breakerCooldown:  cooldown,
		killSwitch:       cfg.KillSwitch,
		httpClient:       httpClient,
		log:              logger,
		now:              time.Now,
	}, nil
}

// Complete envía una petición de chat estrictamente enrutada a proveedores TEE+ZDR.
// Nunca registra prompts, respuestas ni la API key en logs (#227).
func (c *Client) Complete(ctx context.Context, req ChatRequest) (ChatResponse, error) {
	if c == nil {
		return ChatResponse{}, ErrInsecureConfig
	}
	if c.killSwitch != nil && c.killSwitch() {
		return ChatResponse{}, ErrKillSwitchActive
	}

	model := strings.TrimSpace(req.Model)
	if _, ok := c.allowedModels[model]; !ok {
		return ChatResponse{}, fmt.Errorf("%w: %q", ErrModelNotAllowed, model)
	}

	providers := c.providerList
	if len(req.Providers) > 0 {
		filtered := make([]string, 0, len(req.Providers))
		for _, p := range req.Providers {
			norm := strings.ToLower(strings.TrimSpace(p))
			if _, ok := c.allowedProviders[norm]; !ok {
				return ChatResponse{}, fmt.Errorf("%w: %q", ErrProviderNotAllowed, norm)
			}
			filtered = append(filtered, norm)
		}
		providers = filtered
	}

	if !c.breakerAllow() {
		return ChatResponse{}, ErrCircuitOpen
	}

	payload := wireChatRequest{
		Model:       model,
		Messages:    req.Messages,
		Temperature: req.Temperature,
		MaxTokens:   req.MaxTokens,
		Provider: wireProviderRouting{
			Only:              providers,
			AllowFallbacks:    false,
			DataCollection:    "deny",
			ZDR:               true,
			RequireParameters: true,
		},
	}
	bodyBytes, err := json.Marshal(payload)
	if err != nil {
		return ChatResponse{}, err
	}

	start := c.now()
	var lastErr error
	for attempt := 0; attempt <= c.maxRetries; attempt++ {
		resp, retryable, callErr := c.doOnce(ctx, bodyBytes)
		if callErr == nil {
			c.breakerSuccess()
			resp.DurationMs = c.now().Sub(start).Milliseconds()
			platform := strings.TrimSpace(req.Platform)
			if platform == "" {
				platform = "unknown"
			}
			// Logs estrictamente sin prompts ni respuestas (solo metadatos y coste).
			c.log.Info("openrouter_tee_call",
				"model", resp.Model,
				"provider", resp.Provider,
				"platform", platform,
				"prompt_tokens", resp.Usage.PromptTokens,
				"completion_tokens", resp.Usage.CompletionTokens,
				"cost_usd", resp.Usage.EstimatedCostUSD,
				"duration_ms", resp.DurationMs,
			)
			return resp, nil
		}
		lastErr = callErr
		if !retryable || attempt == c.maxRetries {
			break
		}
		select {
		case <-ctx.Done():
			return ChatResponse{}, ctx.Err()
		case <-time.After(time.Duration(attempt+1) * 100 * time.Millisecond):
		}
	}

	c.breakerFailure()
	c.log.Warn("openrouter_tee_error",
		"model", model,
		"platform", req.Platform,
		"duration_ms", c.now().Sub(start).Milliseconds(),
		"error_type", classifyError(lastErr),
	)
	return ChatResponse{}, lastErr
}

func (c *Client) doOnce(ctx context.Context, bodyBytes []byte) (ChatResponse, bool, error) {
	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, c.endpointURL, bytes.NewReader(bodyBytes))
	if err != nil {
		return ChatResponse{}, false, err
	}
	httpReq.Header.Set("Authorization", "Bearer "+c.apiKey)
	httpReq.Header.Set("Content-Type", "application/json")
	httpReq.Header.Set("X-Title", "MedNexo-TEE-Gateway")

	httpResp, err := c.httpClient.Do(httpReq)
	if err != nil {
		return ChatResponse{}, true, err
	}
	defer httpResp.Body.Close()

	limited := io.LimitReader(httpResp.Body, 2<<20)
	raw, err := io.ReadAll(limited)
	if err != nil {
		return ChatResponse{}, true, err
	}
	if httpResp.StatusCode == http.StatusTooManyRequests || httpResp.StatusCode >= 500 {
		return ChatResponse{}, true, fmt.Errorf("openrouter status %d", httpResp.StatusCode)
	}
	if httpResp.StatusCode != http.StatusOK {
		return ChatResponse{}, false, fmt.Errorf("openrouter status %d", httpResp.StatusCode)
	}

	var parsed wireChatResponse
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return ChatResponse{}, false, fmt.Errorf("respuesta JSON inválida de openrouter")
	}

	respProvider := strings.ToLower(strings.TrimSpace(parsed.Provider))
	if _, ok := c.allowedProviders[respProvider]; !ok {
		return ChatResponse{}, false, fmt.Errorf("%w: %q", ErrUntrustedProvider, respProvider)
	}
	if len(parsed.Choices) == 0 {
		return ChatResponse{}, false, errors.New("openrouter devolvió choices vacías")
	}

	cost := parsed.Usage.Cost
	if cost <= 0 {
		// Estimación conservadora por 1k tokens cuando el proveedor no devuelve `cost`.
		cost = float64(parsed.Usage.PromptTokens)*0.0000004 + float64(parsed.Usage.CompletionTokens)*0.0000008
	}

	return ChatResponse{
		ID:       parsed.ID,
		Model:    parsed.Model,
		Provider: respProvider,
		Content:  parsed.Choices[0].Message.Content,
		Usage: Usage{
			PromptTokens:     parsed.Usage.PromptTokens,
			CompletionTokens: parsed.Usage.CompletionTokens,
			TotalTokens:      parsed.Usage.TotalTokens,
			EstimatedCostUSD: cost,
		},
	}, false, nil
}

func (c *Client) breakerAllow() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.openUntil.IsZero() {
		return true
	}
	if c.now().After(c.openUntil) {
		c.openUntil = time.Time{}
		c.failures = 0
		return true
	}
	return false
}

func (c *Client) breakerSuccess() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.failures = 0
	c.openUntil = time.Time{}
}

func (c *Client) breakerFailure() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.failures++
	if c.failures >= c.breakerThreshold {
		c.openUntil = c.now().Add(c.breakerCooldown)
	}
}

func classifyError(err error) string {
	switch {
	case errors.Is(err, ErrUntrustedProvider):
		return "untrusted_provider"
	case errors.Is(err, ErrCircuitOpen):
		return "circuit_open"
	case errors.Is(err, ErrKillSwitchActive):
		return "kill_switch"
	default:
		return "upstream_error"
	}
}
