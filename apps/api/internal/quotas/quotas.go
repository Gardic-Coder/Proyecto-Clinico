package quotas

import (
	"errors"
	"net/http"
	"strings"
	"sync"
	"time"
)

type Plan string

const (
	PlanBase Plan = "base"
	PlanPlus Plan = "plus"
)

type Endpoint string

const (
	EndpointMapping    Endpoint = "mapping"
	EndpointRAGQuery   Endpoint = "rag_query"
	EndpointOCRPages   Endpoint = "ocr_pages"
	EndpointASRSeconds Endpoint = "asr_seconds"
)

var ErrInvalidUnits = errors.New("las unidades de consumo deben ser >= 1")

// PlanPolicy define límites diarios de IA y referencia de cuota de almacenamiento (#231 / #253 / #42).
type PlanPolicy struct {
	Plan                 Plan             `json:"plan"`
	DailyLimits          map[Endpoint]int `json:"daily_limits"`
	StorageQuotaBytesRef int64            `json:"storage_quota_bytes_ref"`
}

func DefaultPolicies() map[Plan]PlanPolicy {
	return map[Plan]PlanPolicy{
		PlanBase: {
			Plan: PlanBase,
			DailyLimits: map[Endpoint]int{
				EndpointMapping:    10,
				EndpointRAGQuery:   5,
				EndpointOCRPages:   15,
				EndpointASRSeconds: 300, // 5 min/día
			},
			StorageQuotaBytesRef: 50 << 20, // 50 MiB (#253)
		},
		PlanPlus: {
			Plan: PlanPlus,
			DailyLimits: map[Endpoint]int{
				EndpointMapping:    200,
				EndpointRAGQuery:   150,
				EndpointOCRPages:   300,
				EndpointASRSeconds: 7200, // 2 h/día fair use
			},
			StorageQuotaBytesRef: 500 << 20, // 500 MiB (#253)
		},
	}
}

// NormalizePlan evita escalado de privilegios: cualquier plan desconocido cae a PlanBase.
func NormalizePlan(raw string) Plan {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "plus", "pro":
		return PlanPlus
	default:
		return PlanBase
	}
}

type Decision struct {
	Allowed           bool          `json:"allowed"`
	Plan              Plan          `json:"plan"`
	Endpoint          Endpoint      `json:"endpoint"`
	Platform          string        `json:"platform"`
	Limit             int           `json:"limit"`
	Used              int           `json:"used"`
	Remaining         int           `json:"remaining"`
	ResetAt           time.Time     `json:"reset_at"`
	RetryAfter        time.Duration `json:"-"`
	RetryAfterSeconds int           `json:"retry_after_seconds,omitempty"`
	LocalFallbackHint string        `json:"local_fallback,omitempty"`
}

type Override struct {
	Limit     int
	Reason    string
	UpdatedAt time.Time
}

type Snapshot struct {
	Plan                 Plan               `json:"plan"`
	ResetAt              time.Time          `json:"reset_at"`
	StorageQuotaBytesRef int64              `json:"storage_quota_bytes_ref"`
	Usage                map[Endpoint]Usage `json:"usage"`
}

type Usage struct {
	Limit     int `json:"limit"`
	Used      int `json:"used"`
	Remaining int `json:"remaining"`
}

// Manager gestiona cuotas diarias por usuario/endpoint con reset UTC configurable,
// protección contra concurrencia y overrides administrativos auditables (#231).
type Manager struct {
	mu        sync.Mutex
	policies  map[Plan]PlanPolicy
	resetHour int // 0..23 UTC
	now       func() time.Time
	counters  map[string]int      // "dayKey|userID|endpoint" -> used
	overrides map[string]Override // "userID|endpoint" -> Override
	plans     map[string]Plan     // userID -> Plan
}

func NewManager(resetHourUTC int) *Manager {
	if resetHourUTC < 0 || resetHourUTC > 23 {
		resetHourUTC = 0
	}
	return &Manager{
		policies:  DefaultPolicies(),
		resetHour: resetHourUTC,
		now:       time.Now,
		counters:  make(map[string]int),
		overrides: make(map[string]Override),
		plans:     make(map[string]Plan),
	}
}

func (m *Manager) SetUserPlan(userID string, plan Plan) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.plans[userID] = NormalizePlan(string(plan))
}

func (m *Manager) UserPlan(userID string) Plan {
	m.mu.Lock()
	defer m.mu.Unlock()
	if p, ok := m.plans[userID]; ok {
		return p
	}
	return PlanBase
}

func (m *Manager) SetOverride(userID string, endpoint Endpoint, customLimit int, reason string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if customLimit <= 0 {
		delete(m.overrides, userID+"|"+string(endpoint))
		return
	}
	m.overrides[userID+"|"+string(endpoint)] = Override{
		Limit:     customLimit,
		Reason:    strings.TrimSpace(reason),
		UpdatedAt: m.now().UTC(),
	}
}

func (m *Manager) currentWindow(now time.Time) (windowKey string, resetAt time.Time) {
	utc := now.UTC()
	todayReset := time.Date(utc.Year(), utc.Month(), utc.Day(), m.resetHour, 0, 0, 0, time.UTC)
	if utc.Before(todayReset) {
		prevStart := todayReset.Add(-24 * time.Hour)
		return prevStart.Format("2006-01-02T15"), todayReset
	}
	return todayReset.Format("2006-01-02T15"), todayReset.Add(24 * time.Hour)
}

func (m *Manager) limitLocked(userID string, plan Plan, ep Endpoint) int {
	if ov, ok := m.overrides[userID+"|"+string(ep)]; ok && ov.Limit > 0 {
		return ov.Limit
	}
	pol, ok := m.policies[plan]
	if !ok {
		pol = m.policies[PlanBase]
	}
	return pol.DailyLimits[ep]
}

// Consume intenta descontar `units` de forma atómica bajo lock exclusivo.
func (m *Manager) Consume(userID string, ep Endpoint, platform string, units int) (Decision, error) {
	if units <= 0 {
		return Decision{}, ErrInvalidUnits
	}
	normPlatform := strings.ToLower(strings.TrimSpace(platform))
	if normPlatform == "" {
		normPlatform = "native"
	}

	m.mu.Lock()
	defer m.mu.Unlock()

	now := m.now().UTC()
	winKey, resetAt := m.currentWindow(now)
	plan := PlanBase
	if p, ok := m.plans[userID]; ok {
		plan = p
	}
	limit := m.limitLocked(userID, plan, ep)
	key := winKey + "|" + userID + "|" + string(ep)
	used := m.counters[key]

	retryAfter := resetAt.Sub(now)
	if retryAfter < time.Second {
		retryAfter = time.Second
	}

	if used+units > limit {
		rem := limit - used
		if rem < 0 {
			rem = 0
		}
		return Decision{
			Allowed:           false,
			Plan:              plan,
			Endpoint:          ep,
			Platform:          normPlatform,
			Limit:             limit,
			Used:              used,
			Remaining:         rem,
			ResetAt:           resetAt,
			RetryAfter:        retryAfter,
			RetryAfterSeconds: int(retryAfter.Seconds()),
			LocalFallbackHint: "Cuota diaria de IA agotada; puedes seguir trabajando en modo local/heurístico sin límite.",
		}, nil
	}

	used += units
	m.counters[key] = used
	return Decision{
		Allowed:   true,
		Plan:      plan,
		Endpoint:  ep,
		Platform:  normPlatform,
		Limit:     limit,
		Used:      used,
		Remaining: limit - used,
		ResetAt:   resetAt,
	}, nil
}

func (m *Manager) Snapshot(userID string) Snapshot {
	m.mu.Lock()
	defer m.mu.Unlock()

	now := m.now().UTC()
	winKey, resetAt := m.currentWindow(now)
	plan := PlanBase
	if p, ok := m.plans[userID]; ok {
		plan = p
	}
	pol := m.policies[plan]
	usage := make(map[Endpoint]Usage, len(pol.DailyLimits))
	for ep := range pol.DailyLimits {
		lim := m.limitLocked(userID, plan, ep)
		u := m.counters[winKey+"|"+userID+"|"+string(ep)]
		rem := lim - u
		if rem < 0 {
			rem = 0
		}
		usage[ep] = Usage{Limit: lim, Used: u, Remaining: rem}
	}
	return Snapshot{
		Plan:                 plan,
		ResetAt:              resetAt,
		StorageQuotaBytesRef: pol.StorageQuotaBytesRef,
		Usage:                usage,
	}
}

// PlatformFromRequest normaliza la plataforma del cliente (pwa | ios | android | native).
func PlatformFromRequest(r *http.Request) string {
	p := strings.ToLower(strings.TrimSpace(r.Header.Get("X-Client-Platform")))
	switch p {
	case "pwa", "web":
		return "pwa"
	case "ios":
		return "ios"
	case "android":
		return "android"
	default:
		return "native"
	}
}
