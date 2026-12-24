package quotas

import (
	"errors"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func TestBaseExhaustionPlusFairUseResetAndOverride(t *testing.T) {
	mgr := NewManager(6) // reset diario a las 06:00 UTC
	now := time.Date(2026, 12, 24, 10, 0, 0, 0, time.UTC)
	mgr.now = func() time.Time { return now }

	// 1. Plan Base: cuota de 5 consultas RAG -> 5 permitidas, la 6ª rechazada con reset accionable.
	for i := 0; i < 5; i++ {
		d, err := mgr.Consume("u-base", EndpointRAGQuery, "pwa", 1)
		if err != nil || !d.Allowed {
			t.Fatalf("llamada %d de Base debía permitirse: d=%+v err=%v", i+1, d, err)
		}
	}
	denied, err := mgr.Consume("u-base", EndpointRAGQuery, "pwa", 1)
	if err != nil || denied.Allowed {
		t.Fatalf("6ª llamada Base debía denegarse, got %+v", denied)
	}
	if denied.RetryAfterSeconds <= 0 || denied.LocalFallbackHint == "" || denied.ResetAt.Hour() != 6 {
		t.Fatalf("respuesta 429 debía ser accionable con reset a las 06:00 UTC: %+v", denied)
	}

	// 2. Unidades de media (segundos de audio ASR): Base tiene 300s.
	dAudio1, _ := mgr.Consume("u-base", EndpointASRSeconds, "pwa", 240)
	if !dAudio1.Allowed || dAudio1.Remaining != 60 {
		t.Fatalf("consumo ASR 240s inesperado: %+v", dAudio1)
	}
	dAudio2, _ := mgr.Consume("u-base", EndpointASRSeconds, "pwa", 120)
	if dAudio2.Allowed {
		t.Fatalf("exceder 300s ASR en Base debía denegarse")
	}

	// 3. Plan Plus: fair use amplio no bloquea uso clínico intensivo.
	mgr.SetUserPlan("u-plus", PlanPlus)
	for i := 0; i < 50; i++ {
		d, err := mgr.Consume("u-plus", EndpointRAGQuery, "ios", 1)
		if err != nil || !d.Allowed {
			t.Fatalf("Plus dentro de fair use no debía bloquearse en iter %d", i)
		}
	}

	// 4. Reset automático al cruzar la hora configurada (06:00 UTC día siguiente).
	now = time.Date(2026, 12, 25, 6, 1, 0, 0, time.UTC)
	afterReset, err := mgr.Consume("u-base", EndpointRAGQuery, "pwa", 1)
	if err != nil || !afterReset.Allowed || afterReset.Used != 1 {
		t.Fatalf("cuota debía resetearse tras 06:00 UTC: %+v err=%v", afterReset, err)
	}

	// 5. Override administrativo aumenta límite de un usuario específico.
	mgr.SetOverride("u-base", EndpointRAGQuery, 20, "soporte clínico piloto")
	snap := mgr.Snapshot("u-base")
	if snap.Usage[EndpointRAGQuery].Limit != 20 {
		t.Fatalf("override esperado 20, got %d", snap.Usage[EndpointRAGQuery].Limit)
	}
}

func TestQuotasConcurrencyAndBypassRejection(t *testing.T) {
	mgr := NewManager(0)

	// Bypass: unidades <= 0 rechazadas.
	if _, err := mgr.Consume("u-bypass", EndpointMapping, "pwa", 0); !errors.Is(err, ErrInvalidUnits) {
		t.Fatalf("units=0 debía devolver ErrInvalidUnits, got %v", err)
	}
	if _, err := mgr.Consume("u-bypass", EndpointMapping, "pwa", -5); !errors.Is(err, ErrInvalidUnits) {
		t.Fatalf("units=-5 debía devolver ErrInvalidUnits, got %v", err)
	}
	if NormalizePlan("unlimited-hacker") != PlanBase {
		t.Fatal("plan desconocido debía degradar a PlanBase")
	}

	// Concurrencia: 50 goroutines compitiendo por límite 10 (EndpointMapping en Base) -> exactamente 10 éxitos.
	var allowed atomic.Int32
	var wg sync.WaitGroup
	for i := 0; i < 50; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			d, err := mgr.Consume("u-race", EndpointMapping, "android", 1)
			if err == nil && d.Allowed {
				allowed.Add(1)
			}
		}()
	}
	wg.Wait()
	if allowed.Load() != 10 {
		t.Fatalf("concurrencia debía permitir exactamente 10 de 50, permitió %d", allowed.Load())
	}
}
