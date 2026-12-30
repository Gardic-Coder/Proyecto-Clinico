package aiops

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestTrackerMetricsBudgetAlertAutoKillAndNoPII(t *testing.T) {
	var firedAlerts []Alert
	killCalled := false

	tr := NewTracker(Config{
		DailyBudgetUSD:           1.00,
		StorageAlertBytes:        1024,
		AutoKillOnBudgetExceeded: true,
		OnAlert:                  func(a Alert) { firedAlerts = append(firedAlerts, a) },
		OnKillSwitch: func(active bool, reason string) {
			if active && reason == "daily_budget_exceeded" {
				killCalled = true
			}
		},
	})

	tr.Record(UsageEvent{
		UserID:           "dr.secreto@hospital.org",
		Platform:         "pwa",
		Flow:             "rag_query",
		Plan:             "plus",
		PromptTokens:     1200,
		CompletionTokens: 400,
		CostUSD:          0.60,
		LatencyMs:        900,
	})
	tr.Record(UsageEvent{
		UserID:     "dr.secreto@hospital.org",
		Platform:   "android",
		Flow:       "asr",
		Plan:       "base",
		ASRSeconds: 120,
		OCRPages:   2,
		SyncBytes:  2048,
		CostUSD:    0.50,
		LatencyMs:  1400,
	})

	snap := tr.Snapshot(killCalled)
	if !killCalled {
		t.Fatal("superar presupuesto diario debía disparar auto kill switch")
	}
	if snap.DailyCostUSD < 1.09 || snap.ByPlatform["pwa"].PromptTokens != 1200 || snap.ByFlow["asr"].ASRSeconds != 120 {
		t.Fatalf("métricas agregadas inesperadas: %+v", snap)
	}
	if len(firedAlerts) < 3 {
		t.Fatalf("esperadas alertas budget_warning, budget_exceeded y storage_threshold, got %+v", firedAlerts)
	}

	raw, _ := json.Marshal(snap)
	if strings.Contains(string(raw), "dr.secreto@hospital.org") {
		t.Fatalf("snapshot de observabilidad filtró PII de usuario: %s", string(raw))
	}
}
