package worker

import (
	"context"
	"io"
	"log/slog"
	"sync"
	"testing"
	"time"
)

type fakePurgeStore struct {
	mu    sync.Mutex
	calls int
	keys  []string
}

func (f *fakePurgeStore) PurgeExpired(_ context.Context) ([]string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls++
	out := append([]string(nil), f.keys...)
	f.keys = nil
	return out, nil
}

type fakeBlobDeleter struct {
	mu      sync.Mutex
	deleted []string
}

func (f *fakeBlobDeleter) Delete(_ context.Context, key string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.deleted = append(f.deleted, key)
	return nil
}

func TestScheduledPurgeDeletesExpiredArtifacts(t *testing.T) {
	st := &fakePurgeStore{keys: []string{"uploads/expired-1.jpg", "uploads/expired-2.wav"}}
	bl := &fakeBlobDeleter{}
	log := slog.New(slog.NewTextHandler(io.Discard, nil))

	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		defer close(done)
		purgeLoop(ctx, st, bl, log, 10*time.Millisecond)
	}()

	deadline := time.Now().Add(500 * time.Millisecond)
	for time.Now().Before(deadline) {
		bl.mu.Lock()
		n := len(bl.deleted)
		bl.mu.Unlock()
		if n == 2 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	cancel()
	<-done

	st.mu.Lock()
	calls := st.calls
	st.mu.Unlock()
	if calls == 0 {
		t.Fatal("se esperaba al menos una ejecución de PurgeExpired en purgeLoop")
	}

	bl.mu.Lock()
	defer bl.mu.Unlock()
	if len(bl.deleted) != 2 {
		t.Fatalf("artefactos borrados = %d, quiero 2 (%v)", len(bl.deleted), bl.deleted)
	}
}
