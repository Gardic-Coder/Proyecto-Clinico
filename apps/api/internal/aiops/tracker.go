package aiops

import (
	"crypto/sha256"
	"encoding/hex"
	"strings"
	"sync"
	"time"
)

// UsageEvent registra métricas técnicas y de coste por llamada sin PHI ni prompts (#232).
type UsageEvent struct {
	UserID           string
	Platform         string // android | ios | pwa | native
	Flow             string // mapping | rag_query | embeddings | ocr | asr | sync
	Plan             string // base | plus
	PromptTokens     int
	CompletionTokens int
	OCRPages         int
	ASRSeconds       int
	SyncBytes        int64
	CostUSD          float64
	LatencyMs        int64
	Failed           bool
}

type BucketMetrics struct {
	Requests         int     `json:"requests"`
	Errors           int     `json:"errors"`
	PromptTokens     int64   `json:"prompt_tokens"`
	CompletionTokens int64   `json:"completion_tokens"`
	OCRPages         int64   `json:"ocr_pages"`
	ASRSeconds       int64   `json:"asr_seconds"`
	SyncBytes        int64   `json:"sync_bytes"`
	CostUSD          float64 `json:"cost_usd"`
	MaxLatencyMs     int64   `json:"max_latency_ms"`
	TotalLatencyMs   int64   `json:"-"`
	AvgLatencyMs     int64   `json:"avg_latency_ms"`
}

func (b *BucketMetrics) add(ev UsageEvent) {
	b.Requests++
	if ev.Failed {
		b.Errors++
	}
	b.PromptTokens += int64(ev.PromptTokens)
	b.CompletionTokens += int64(ev.CompletionTokens)
	b.OCRPages += int64(ev.OCRPages)
	b.ASRSeconds += int64(ev.ASRSeconds)
	b.SyncBytes += ev.SyncBytes
	b.CostUSD += ev.CostUSD
	if ev.LatencyMs > b.MaxLatencyMs {
		b.MaxLatencyMs = ev.LatencyMs
	}
	b.TotalLatencyMs += ev.LatencyMs
	if b.Requests > 0 {
		b.AvgLatencyMs = b.TotalLatencyMs / int64(b.Requests)
	}
}

type Alert struct {
	Code      string    `json:"code"`
	Severity  string    `json:"severity"` // warning | critical
	Message   string    `json:"message"`
	FiredAt   time.Time `json:"fired_at"`
	Threshold float64   `json:"threshold"`
	Observed  float64   `json:"observed"`
}

type DashboardSnapshot struct {
	DayUTC             string                   `json:"day_utc"`
	KillSwitchActive   bool                     `json:"kill_switch_active"`
	DailyBudgetUSD     float64                  `json:"daily_budget_usd"`
	DailyCostUSD       float64                  `json:"daily_cost_usd"`
	StorageAlertBytes  int64                    `json:"storage_alert_bytes"`
	TotalSyncBytes     int64                    `json:"total_sync_bytes"`
	ActiveUsersCount   int                      `json:"active_users_count"`
	ByPlatform         map[string]BucketMetrics `json:"by_platform"`
	ByFlow             map[string]BucketMetrics `json:"by_flow"`
	ByPlan             map[string]BucketMetrics `json:"by_plan"`
	Alerts             []Alert                  `json:"alerts"`
}

type Config struct {
	DailyBudgetUSD           float64
	StorageAlertBytes        int64
	AutoKillOnBudgetExceeded bool
	OnAlert                  func(Alert)
	OnKillSwitch             func(active bool, reason string)
}

// Tracker agrega métricas de uso/coste PII-free, dispara alertas de presupuesto
// y puede activar automáticamente el kill switch remoto (#232).
type Tracker struct {
	mu               sync.Mutex
	dailyBudgetUSD   float64
	storageAlertByte int64
	autoKill         bool
	onAlert          func(Alert)
	onKillSwitch     func(active bool, reason string)
	now              func() time.Time

	dayKey         string
	dailyCostUSD   float64
	totalSyncBytes int64
	byPlatform     map[string]*BucketMetrics
	byFlow         map[string]*BucketMetrics
	byPlan         map[string]*BucketMetrics
	byUserCost     map[string]float64 // sha256(userID)[:16] -> cost
	alerts         []Alert
	firedCodes     map[string]bool
}

func NewTracker(cfg Config) *Tracker {
	budget := cfg.DailyBudgetUSD
	if budget <= 0 {
		budget = 10.0
	}
	storageAlert := cfg.StorageAlertBytes
	if storageAlert <= 0 {
		storageAlert = 5 << 30 // 5 GiB
	}
	t := &Tracker{
		dailyBudgetUSD:   budget,
		storageAlertByte: storageAlert,
		autoKill:         cfg.AutoKillOnBudgetExceeded,
		onAlert:          cfg.OnAlert,
		onKillSwitch:     cfg.OnKillSwitch,
		now:              time.Now,
	}
	t.resetDayLocked(t.now().UTC().Format("2006-01-02"))
	return t
}

func (t *Tracker) resetDayLocked(day string) {
	t.dayKey = day
	t.dailyCostUSD = 0
	t.totalSyncBytes = 0
	t.byPlatform = make(map[string]*BucketMetrics)
	t.byFlow = make(map[string]*BucketMetrics)
	t.byPlan = make(map[string]*BucketMetrics)
	t.byUserCost = make(map[string]float64)
	t.alerts = nil
	t.firedCodes = make(map[string]bool)
}

func hashUserOpaque(userID string) string {
	sum := sha256.Sum256([]byte("mednexo-aiops|" + strings.TrimSpace(userID)))
	return hex.EncodeToString(sum[:8])
}

func normLabel(s, fallback string) string {
	v := strings.ToLower(strings.TrimSpace(s))
	if v == "" {
		return fallback
	}
	return v
}

func (t *Tracker) Record(ev UsageEvent) {
	t.mu.Lock()
	defer t.mu.Unlock()

	now := t.now().UTC()
	today := now.Format("2006-01-02")
	if today != t.dayKey {
		t.resetDayLocked(today)
	}

	platform := normLabel(ev.Platform, "native")
	flow := normLabel(ev.Flow, "unknown")
	plan := normLabel(ev.Plan, "base")

	addBucket := func(m map[string]*BucketMetrics, k string) {
		b, ok := m[k]
		if !ok {
			b = &BucketMetrics{}
			m[k] = b
		}
		b.add(ev)
	}
	addBucket(t.byPlatform, platform)
	addBucket(t.byFlow, flow)
	addBucket(t.byPlan, plan)

	t.dailyCostUSD += ev.CostUSD
	t.totalSyncBytes += ev.SyncBytes
	if strings.TrimSpace(ev.UserID) != "" {
		t.byUserCost[hashUserOpaque(ev.UserID)] += ev.CostUSD
	}

	// Alertas de presupuesto diario (80% warning, 100% critical).
	if t.dailyCostUSD >= t.dailyBudgetUSD*0.8 && !t.firedCodes["budget_warning"] {
		t.fireAlertLocked(Alert{
			Code:      "budget_warning",
			Severity:  "warning",
			Message:   "El coste diario de IA alcanzó el 80% del presupuesto configurado",
			FiredAt:   now,
			Threshold: t.dailyBudgetUSD * 0.8,
			Observed:  t.dailyCostUSD,
		})
	}
	if t.dailyCostUSD >= t.dailyBudgetUSD && !t.firedCodes["budget_exceeded"] {
		t.fireAlertLocked(Alert{
			Code:      "budget_exceeded",
			Severity:  "critical",
			Message:   "El coste diario de IA superó el 100% del presupuesto diario",
			FiredAt:   now,
			Threshold: t.dailyBudgetUSD,
			Observed:  t.dailyCostUSD,
		})
		if t.autoKill && t.onKillSwitch != nil {
			t.onKillSwitch(true, "daily_budget_exceeded")
		}
	}

	// Alerta de almacenamiento cifrado acumulado.
	if t.totalSyncBytes >= t.storageAlertByte && !t.firedCodes["storage_threshold"] {
		t.fireAlertLocked(Alert{
			Code:      "storage_threshold",
			Severity:  "warning",
			Message:   "El volumen diario de blobs sincronizados superó el umbral de alerta",
			FiredAt:   now,
			Threshold: float64(t.storageAlertByte),
			Observed:  float64(t.totalSyncBytes),
		})
	}

	// Alerta por tasa de errores > 10% con muestra >= 10 peticiones en el flujo.
	flowMetrics := t.byFlow[flow]
	if flowMetrics.Requests >= 10 && float64(flowMetrics.Errors)/float64(flowMetrics.Requests) > 0.10 {
		code := "error_rate_" + flow
		if !t.firedCodes[code] {
			t.fireAlertLocked(Alert{
				Code:      code,
				Severity:  "critical",
				Message:   "Tasa de errores elevada en flujo " + flow,
				FiredAt:   now,
				Threshold: 0.10,
				Observed:  float64(flowMetrics.Errors) / float64(flowMetrics.Requests),
			})
		}
	}
}

func (t *Tracker) fireAlertLocked(a Alert) {
	t.firedCodes[a.Code] = true
	t.alerts = append(t.alerts, a)
	if t.onAlert != nil {
		t.onAlert(a)
	}
}

func (t *Tracker) Snapshot(killSwitchActive bool) DashboardSnapshot {
	t.mu.Lock()
	defer t.mu.Unlock()

	copyMap := func(src map[string]*BucketMetrics) map[string]BucketMetrics {
		out := make(map[string]BucketMetrics, len(src))
		for k, v := range src {
			out[k] = *v
		}
		return out
	}
	alertsCopy := append([]Alert(nil), t.alerts...)
	return DashboardSnapshot{
		DayUTC:            t.dayKey,
		KillSwitchActive:  killSwitchActive,
		DailyBudgetUSD:    t.dailyBudgetUSD,
		DailyCostUSD:      t.dailyCostUSD,
		StorageAlertBytes: t.storageAlertByte,
		TotalSyncBytes:    t.totalSyncBytes,
		ActiveUsersCount:  len(t.byUserCost),
		ByPlatform:        copyMap(t.byPlatform),
		ByFlow:            copyMap(t.byFlow),
		ByPlan:            copyMap(t.byPlan),
		Alerts:            alertsCopy,
	}
}
