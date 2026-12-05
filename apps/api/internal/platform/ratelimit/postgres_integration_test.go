package ratelimit

import (
	"context"
	"fmt"
	"os"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/db"
	"github.com/proyectoclinico/mednexo/apps/api/migrations"
)

// TestPostgresCounterIsSharedAndAtomic requiere una Postgres real. En CI se
// configura TEST_POSTGRES_URL; en local el test se omite si no está definida.
func TestPostgresCounterIsSharedAndAtomic(t *testing.T) {
	dsn := os.Getenv("TEST_POSTGRES_URL")
	if dsn == "" {
		t.Skip("TEST_POSTGRES_URL no configurado")
	}

	ctx := context.Background()
	admin, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatalf("conectar a Postgres: %v", err)
	}
	defer admin.Close()

	schema := fmt.Sprintf("mednexo_ratelimit_%d", time.Now().UnixNano())
	if _, err := admin.Exec(ctx, "create schema "+pgx.Identifier{schema}.Sanitize()); err != nil {
		t.Fatalf("crear schema de test: %v", err)
	}
	t.Cleanup(func() {
		_, _ = admin.Exec(context.Background(), "drop schema "+pgx.Identifier{schema}.Sanitize()+" cascade")
	})

	cfg, err := pgxpool.ParseConfig(dsn)
	if err != nil {
		t.Fatalf("parsear DSN: %v", err)
	}
	cfg.ConnConfig.RuntimeParams["search_path"] = schema
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatalf("crear pool de test: %v", err)
	}
	defer pool.Close()

	if err := db.Migrate(ctx, pool, migrations.CoreFS()); err != nil {
		t.Fatalf("aplicar migraciones: %v", err)
	}

	counter := NewPostgresCounter(pool, []byte("test-secret"))
	const workers = 30
	var wg sync.WaitGroup
	wg.Add(workers)
	for i := 0; i < workers; i++ {
		go func() {
			defer wg.Done()
			_, _ = counter.Increment(ctx, "login|doc@mednexo.local", time.Minute)
		}()
	}
	wg.Wait()

	res, err := counter.Peek(ctx, "login|doc@mednexo.local")
	if err != nil {
		t.Fatalf("peek: %v", err)
	}
	if res.Count != workers {
		t.Fatalf("count atómico = %d, want %d", res.Count, workers)
	}

	// La clave en claro no debe persistirse: solo el HMAC.
	var raw int
	if err := pool.QueryRow(ctx,
		`select count(*) from rate_limit_counters where bucket = $1`,
		"login|doc@mednexo.local",
	).Scan(&raw); err != nil {
		t.Fatalf("consultar clave cruda: %v", err)
	}
	if raw != 0 {
		t.Fatal("la clave del bucket no debe guardarse en claro")
	}

	if err := counter.Reset(ctx, "login|doc@mednexo.local"); err != nil {
		t.Fatalf("reset: %v", err)
	}
	res, _ = counter.Peek(ctx, "login|doc@mednexo.local")
	if res.Count != 0 {
		t.Fatalf("tras reset el count debe ser 0, got %d", res.Count)
	}

	if err := counter.Cleanup(ctx); err != nil {
		t.Fatalf("cleanup: %v", err)
	}
}
