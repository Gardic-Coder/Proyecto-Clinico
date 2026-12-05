package ratelimit

import (
	"context"
	"sync"
	"testing"
	"time"
)

func TestMemoryCounterWindowsAndReset(t *testing.T) {
	counter := NewMemoryCounter([]byte("secret"))
	now := time.Date(2026, 12, 5, 12, 0, 0, 0, time.UTC)
	counter.now = func() time.Time { return now }

	ctx := context.Background()
	window := time.Minute

	for i := 1; i <= 3; i++ {
		res, err := counter.Increment(ctx, "account|doc@mednexo.local", window)
		if err != nil {
			t.Fatalf("increment %d: %v", i, err)
		}
		if res.Count != i {
			t.Fatalf("count = %d, want %d", res.Count, i)
		}
	}

	res, err := counter.Peek(ctx, "account|doc@mednexo.local")
	if err != nil || res.Count != 3 {
		t.Fatalf("peek = %+v, err=%v", res, err)
	}

	now = now.Add(2 * time.Minute)
	res, err = counter.Peek(ctx, "account|doc@mednexo.local")
	if err != nil || res.Count != 0 {
		t.Fatalf("la ventana expirada debía devolver 0, got %+v err=%v", res, err)
	}

	if _, err := counter.Increment(ctx, "account|doc@mednexo.local", window); err != nil {
		t.Fatalf("increment tras expirar: %v", err)
	}
	if err := counter.Reset(ctx, "account|doc@mednexo.local"); err != nil {
		t.Fatalf("reset: %v", err)
	}
	res, _ = counter.Peek(ctx, "account|doc@mednexo.local")
	if res.Count != 0 {
		t.Fatalf("reset debía limpiar el bucket, got %d", res.Count)
	}
}

func TestMemoryCounterConcurrentIncrements(t *testing.T) {
	counter := NewMemoryCounter([]byte("secret"))
	ctx := context.Background()

	const workers = 50
	var wg sync.WaitGroup
	wg.Add(workers)
	for i := 0; i < workers; i++ {
		go func() {
			defer wg.Done()
			_, _ = counter.Increment(ctx, "same-key", time.Minute)
		}()
	}
	wg.Wait()

	res, err := counter.Peek(ctx, "same-key")
	if err != nil {
		t.Fatalf("peek: %v", err)
	}
	if res.Count != workers {
		t.Fatalf("count concurrente = %d, want %d", res.Count, workers)
	}
}

func TestLimiterBlocksAndResets(t *testing.T) {
	counter := NewMemoryCounter([]byte("secret"))
	now := time.Date(2026, 12, 5, 12, 0, 0, 0, time.UTC)
	counter.now = func() time.Time { return now }

	limiter := NewLimiter(counter, "login", 2, 10*time.Minute)
	ctx := context.Background()

	if _, ok := limiter.Allow(ctx, "doc@mednexo.local"); !ok {
		t.Fatal("el primer intento debía permitirse")
	}
	limiter.Fail(ctx, "doc@mednexo.local")
	limiter.Fail(ctx, "doc@mednexo.local")

	retry, ok := limiter.Allow(ctx, "doc@mednexo.local")
	if ok || retry <= 0 {
		t.Fatalf("se esperaba bloqueo con retry > 0, ok=%v retry=%v", ok, retry)
	}

	now = now.Add(11 * time.Minute)
	if _, ok := limiter.Allow(ctx, "doc@mednexo.local"); !ok {
		t.Fatal("tras la ventana debía permitirse de nuevo")
	}

	limiter.Fail(ctx, "doc@mednexo.local")
	limiter.Reset(ctx, "doc@mednexo.local")
	if _, ok := limiter.Allow(ctx, "doc@mednexo.local"); !ok {
		t.Fatal("Reset debía limpiar el estado")
	}
}

func TestNilLimiterFailsOpen(t *testing.T) {
	var limiter *Limiter
	if _, ok := limiter.Allow(context.Background(), "x"); !ok {
		t.Fatal("un limiter nil debe permitir")
	}
	limiter.Fail(context.Background(), "x")
	limiter.Reset(context.Background(), "x")
}
