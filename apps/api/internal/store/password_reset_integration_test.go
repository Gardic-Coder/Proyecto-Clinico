package store_test

import (
	"context"
	"errors"
	"fmt"
	"os"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/db"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
	"github.com/proyectoclinico/mednexo/apps/api/migrations"
)

// TestConsumePasswordResetAttemptsAreAtomic requiere una Postgres real. En CI
// se configura TEST_POSTGRES_URL con el servicio postgres del job API; en local
// el test se omite si la variable no está definida.
func TestConsumePasswordResetAttemptsAreAtomic(t *testing.T) {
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

	schema := fmt.Sprintf("mednexo_test_%d", time.Now().UnixNano())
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

	st := store.New(pool)
	user, err := st.CreateUser(ctx, "reset@mednexo.local", "hash-inicial")
	if err != nil {
		t.Fatalf("crear usuario: %v", err)
	}
	const correctHash = "hash-correcto"
	if err := st.CreatePasswordResetToken(ctx, user.ID, correctHash, time.Now().Add(time.Hour)); err != nil {
		t.Fatalf("crear token: %v", err)
	}

	const attempts = 20
	errs := make(chan error, attempts)
	var wg sync.WaitGroup
	for i := 0; i < attempts; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, err := st.ConsumePasswordResetAndUpdatePassword(ctx, "reset@mednexo.local", "hash-incorrecto", "hash-nuevo")
			errs <- err
		}()
	}
	wg.Wait()
	close(errs)

	locked := 0
	for err := range errs {
		switch {
		case errors.Is(err, store.ErrResetLocked):
			locked++
		case errors.Is(err, store.ErrTokenInvalid):
		default:
			t.Fatalf("error inesperado en intento concurrente: %v", err)
		}
	}
	if locked != 1 {
		t.Fatalf("se esperaba exactamente un bloqueo, got %d", locked)
	}

	var (
		storedAttempts int
		usedAt         *time.Time
	)
	if err := pool.QueryRow(ctx,
		`select attempts, used_at from password_reset_tokens where token_hash = $1`,
		correctHash,
	).Scan(&storedAttempts, &usedAt); err != nil {
		t.Fatalf("leer token: %v", err)
	}
	if storedAttempts != 5 {
		t.Fatalf("attempts debe quedar en 5 pese a 20 intentos concurrentes, got %d", storedAttempts)
	}
	if usedAt == nil {
		t.Fatal("el token debía quedar invalidado tras 5 fallos")
	}

	if _, err := st.ConsumePasswordResetAndUpdatePassword(ctx, "reset@mednexo.local", correctHash, "hash-nuevo"); !errors.Is(err, store.ErrTokenInvalid) {
		t.Fatalf("el token válido ya no debe funcionar tras el bloqueo, got %v", err)
	}
}
