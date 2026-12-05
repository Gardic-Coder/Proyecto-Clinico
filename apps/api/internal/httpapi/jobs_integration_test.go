package httpapi

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/hibiken/asynq"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/proyectoclinico/mednexo/apps/api/internal/aiclient"
	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/blob"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

// TestGetJobNeverReturnsRawError comprueba la defensa en lectura: aunque una
// fila antigua tenga un mensaje con PHI, GET /v1/jobs/{id} solo devuelve un
// código público.
func TestGetJobNeverReturnsRawError(t *testing.T) {
	dsn := os.Getenv("TEST_POSTGRES_URL")
	if dsn == "" {
		t.Skip("TEST_POSTGRES_URL no configurado")
	}

	ctx := context.Background()
	admin, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatalf("conectar a Postgres: %v", err)
	}

	schema := fmt.Sprintf("mednexo_jobs_%d", time.Now().UnixNano())
	if _, err := admin.Exec(ctx, "create schema "+pgx.Identifier{schema}.Sanitize()); err != nil {
		admin.Close()
		t.Fatalf("crear schema: %v", err)
	}
	t.Cleanup(func() {
		_, _ = admin.Exec(context.Background(), "drop schema "+pgx.Identifier{schema}.Sanitize()+" cascade")
		admin.Close()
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
	defer pool.Close()

	// Esquema mínimo sin extensiones: evita competir con otros tests de
	// integración que aplican migraciones en paralelo sobre la misma base.
	if _, err := pool.Exec(ctx, `
		create table users (
			id uuid primary key,
			email text not null unique,
			password_hash text not null,
			created_at timestamptz not null default now(),
			disabled_at timestamptz
		);
		create table jobs (
			id uuid primary key,
			user_id uuid not null references users(id) on delete cascade,
			kind text not null,
			status text not null default 'queued',
			ext text not null,
			content_type text not null,
			size_bytes bigint not null,
			object_key text not null,
			options jsonb not null default '{}'::jsonb,
			result jsonb,
			error text,
			model_name text,
			model_version text,
			latency_ms int,
			created_at timestamptz not null default now(),
			updated_at timestamptz not null default now(),
			expires_at timestamptz not null default now() + interval '1 hour'
		);
		create table job_mappings (
			job_id uuid primary key references jobs(id) on delete cascade,
			ciphertext bytea not null,
			expires_at timestamptz not null
		);
	`); err != nil {
		t.Fatalf("crear esquema mínimo: %v", err)
	}

	st := store.New(pool)
	userID := uuid.NewString()
	if _, err := pool.Exec(ctx,
		`insert into users(id, email, password_hash) values ($1::uuid, $2, $3)`,
		userID, "sec127@mednexo.local", "hash",
	); err != nil {
		t.Fatalf("crear usuario: %v", err)
	}

	job := domain.Job{
		ID:          uuid.NewString(),
		UserID:      userID,
		Kind:        domain.KindOCR,
		Status:      domain.StatusQueued,
		Ext:         "png",
		ContentType: "image/png",
		SizeBytes:   1,
		ObjectKey:   "test/object.png",
		ExpiresAt:   time.Now().Add(time.Hour),
	}
	if err := st.CreateJob(ctx, job); err != nil {
		t.Fatalf("crear job: %v", err)
	}

	secret := []byte("sec127-test-secret-with-32-bytes!!")
	srv := New(
		config.Config{ServerAIEnabled: true, JWTSecret: secret},
		slog.New(slog.NewTextHandler(io.Discard, nil)),
		st,
		&blob.Store{},
		&asynq.Client{},
		aiclient.New("", "", "", ""),
	)
	token, err := authn.Issue(secret, userID, 15*time.Minute)
	if err != nil {
		t.Fatalf("emitir token: %v", err)
	}

	t.Run("fila antigua con texto crudo", func(t *testing.T) {
		raw := "Paciente Ana Pérez C.I. V-12345678 /tmp/nota.png http://ai-ocr:8000"
		if err := st.SetJobStatus(ctx, job.ID, domain.StatusFailed, raw); err != nil {
			t.Fatalf("guardar error crudo: %v", err)
		}

		body := getJobBody(t, srv, job.ID, token)
		if body["error"] != domain.JobErrorGeneric {
			t.Fatalf("error = %v, quiero %q", body["error"], domain.JobErrorGeneric)
		}
		rawBody := fmt.Sprintf("%v", body)
		for _, forbidden := range []string{"Paciente", "Ana", "V-12345678", "/tmp", "ai-ocr"} {
			if strings.Contains(rawBody, forbidden) {
				t.Fatalf("GET /v1/jobs filtró %q: %s", forbidden, rawBody)
			}
		}
	})

	t.Run("código público permitido", func(t *testing.T) {
		if err := st.SetJobStatus(ctx, job.ID, domain.StatusFailed, domain.JobErrorOCRFailed); err != nil {
			t.Fatalf("guardar código: %v", err)
		}
		body := getJobBody(t, srv, job.ID, token)
		if body["error"] != domain.JobErrorOCRFailed {
			t.Fatalf("error = %v, quiero %q", body["error"], domain.JobErrorOCRFailed)
		}
	})
}

func getJobBody(t *testing.T, srv *Server, jobID, token string) map[string]any {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, "/v1/jobs/"+jobID, nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	srv.Router().ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET job = %d: %s", rec.Code, rec.Body.String())
	}
	var body map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode respuesta: %v", err)
	}
	return body
}
