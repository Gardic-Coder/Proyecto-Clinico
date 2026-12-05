package worker

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"os"
	"testing"
	"time"

	"github.com/hibiken/asynq"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/db"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
	"github.com/proyectoclinico/mednexo/apps/api/migrations"
)

// TestProcessFailsClosedPersistsNoResult exige Postgres real porque comprueba
// que jobs.result queda NULL cuando el DeID deja PII residual en un bloque.
func TestProcessFailsClosedPersistsNoResult(t *testing.T) {
	st, pool := newPostgresStore(t)
	ctx := context.Background()

	user, err := st.CreateUser(ctx, "sec05@mednexo.local", "hash-inicial")
	if err != nil {
		t.Fatalf("crear usuario: %v", err)
	}
	jobID := "00000000-0000-7000-8000-000000000126"
	if err := st.CreateJob(ctx, domain.Job{
		ID:          jobID,
		UserID:      user.ID,
		Kind:        domain.KindOCR,
		Status:      domain.StatusQueued,
		Ext:         "png",
		ContentType: "image/png",
		SizeBytes:   16,
		ObjectKey:   "jobs/sec05.png",
		Options:     json.RawMessage(`{}`),
		ExpiresAt:   time.Now().Add(time.Hour),
	}); err != nil {
		t.Fatalf("crear job: %v", err)
	}

	deidLeaky := `{
	  "texts": [
	    "Paciente: [PACIENTE_1]",
	    "Paciente: [PACIENTE_1]",
	    "MARÍA   RODRÍGUEZ refiere cefalea"
	  ],
	  "entities": [{"type": "PERSON", "count": 1}],
	  "mapping": {"[PACIENTE_1]": "María Rodríguez"},
	  "meta": {"latency_ms": 1}
	}`
	blobs := &fakeBlobStore{data: []byte("imagen-sintetica")}
	h := NewHandler(
		st,
		blobs,
		newFakeAI(t, ocrWithBlocks, deidLeaky),
		slog.New(slog.NewTextHandler(io.Discard, nil)),
		make([]byte, 32),
	)

	if err := h.Process(ctx, asynq.NewTask("ai:ocr", []byte(`{"job_id":"`+jobID+`"}`))); err != nil {
		t.Fatalf("Process devolvió error: %v", err)
	}

	var (
		status string
		result []byte
		errMsg *string
	)
	if err := pool.QueryRow(ctx,
		`select status, result, error from jobs where id = $1::uuid`, jobID,
	).Scan(&status, &result, &errMsg); err != nil {
		t.Fatalf("leer job: %v", err)
	}
	if status != string(domain.StatusFailed) {
		t.Fatalf("status = %q, quiero failed", status)
	}
	if result != nil {
		t.Fatalf("jobs.result debía ser NULL, got %s", string(result))
	}
	if errMsg == nil || *errMsg != "deid_residual_pii" {
		t.Fatalf("error = %v, quiero deid_residual_pii", errMsg)
	}
	if !blobs.deleted {
		t.Fatal("el artefacto debía borrarse")
	}
}

// TestProcessPersistsRedactedBlocks verifica el camino feliz contra Postgres:
// el resultado guardado no contiene PII ni en el texto ni en los bloques.
func TestProcessPersistsRedactedBlocks(t *testing.T) {
	st, pool := newPostgresStore(t)
	ctx := context.Background()

	user, err := st.CreateUser(ctx, "sec05-ok@mednexo.local", "hash-inicial")
	if err != nil {
		t.Fatalf("crear usuario: %v", err)
	}
	jobID := "00000000-0000-7000-8000-000000000127"
	if err := st.CreateJob(ctx, domain.Job{
		ID:          jobID,
		UserID:      user.ID,
		Kind:        domain.KindOCR,
		Status:      domain.StatusQueued,
		Ext:         "png",
		ContentType: "image/png",
		SizeBytes:   16,
		ObjectKey:   "jobs/sec05-ok.png",
		Options:     json.RawMessage(`{}`),
		ExpiresAt:   time.Now().Add(time.Hour),
	}); err != nil {
		t.Fatalf("crear job: %v", err)
	}

	deidClean := `{
	  "texts": [
	    "Paciente: [PACIENTE_1]",
	    "Paciente: [PACIENTE_1]",
	    "[PACIENTE_1] refiere cefalea"
	  ],
	  "entities": [{"type": "PERSON", "count": 1}],
	  "mapping": {"[PACIENTE_1]": "María Rodríguez"},
	  "meta": {"latency_ms": 1}
	}`
	h := NewHandler(
		st,
		&fakeBlobStore{data: []byte("imagen-sintetica")},
		newFakeAI(t, ocrWithBlocks, deidClean),
		slog.New(slog.NewTextHandler(io.Discard, nil)),
		make([]byte, 32),
	)

	if err := h.Process(ctx, asynq.NewTask("ai:ocr", []byte(`{"job_id":"`+jobID+`"}`))); err != nil {
		t.Fatalf("Process devolvió error: %v", err)
	}

	var (
		status string
		raw    []byte
		errMsg *string
	)
	if err := pool.QueryRow(ctx,
		`select status, result, error from jobs where id = $1::uuid`, jobID,
	).Scan(&status, &raw, &errMsg); err != nil {
		t.Fatalf("leer job: %v", err)
	}
	if status != string(domain.StatusDone) {
		t.Fatalf("status = %q, error = %v", status, errMsg)
	}
	var result struct {
		Text   string           `json:"text"`
		Blocks []aiclient.Block `json:"blocks"`
	}
	if err := json.Unmarshal(raw, &result); err != nil {
		t.Fatalf("result inválido: %v", err)
	}
	if result.Text != "Paciente: [PACIENTE_1]" {
		t.Fatalf("text = %q", result.Text)
	}
	if len(result.Blocks) != 2 || result.Blocks[1].Text != "[PACIENTE_1] refiere cefalea" {
		t.Fatalf("blocks = %+v", result.Blocks)
	}
}

func newPostgresStore(t *testing.T) (*store.Store, *pgxpool.Pool) {
	t.Helper()
	dsn := os.Getenv("TEST_POSTGRES_URL")
	if dsn == "" {
		t.Skip("TEST_POSTGRES_URL no configurado")
	}
	ctx := context.Background()

	admin, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatalf("conectar a Postgres: %v", err)
	}
	t.Cleanup(admin.Close)

	schema := fmt.Sprintf("mednexo_worker_test_%d", time.Now().UnixNano())
	if _, err := admin.Exec(ctx, "create schema "+pgx.Identifier{schema}.Sanitize()); err != nil {
		t.Fatalf("crear schema: %v", err)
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
		t.Fatalf("crear pool: %v", err)
	}
	t.Cleanup(pool.Close)

	if err := db.Migrate(ctx, pool, migrations.CoreFS()); err != nil {
		t.Fatalf("aplicar migraciones core: %v", err)
	}
	if err := db.Migrate(ctx, pool, migrations.ServerAIFS()); err != nil {
		t.Fatalf("aplicar migraciones server_ai: %v", err)
	}
	return store.New(pool), pool
}
