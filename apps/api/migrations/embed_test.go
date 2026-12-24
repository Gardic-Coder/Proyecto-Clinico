package migrations_test

import (
	"io/fs"
	"strings"
	"testing"

	"github.com/proyectoclinico/mednexo/apps/api/migrations"
)

func TestCoreMigrationsExcludeClinicalTables(t *testing.T) {
	entries, err := fs.Glob(migrations.CoreFS(), "*.sql")
	if err != nil {
		t.Fatalf("glob core: %v", err)
	}
	if len(entries) == 0 {
		t.Fatal("se esperaba al menos una migración core")
	}

	forbidden := []string{"jobs", "job_mappings", "deid_events"}
	for _, name := range entries {
		raw, err := fs.ReadFile(migrations.CoreFS(), name)
		if err != nil {
			t.Fatalf("leer %s: %v", name, err)
		}
		sql := strings.ToLower(string(raw))
		for _, table := range forbidden {
			if strings.Contains(sql, "create table if not exists "+table) ||
				strings.Contains(sql, "create table "+table) {
				t.Errorf("migración core %s no debe crear la tabla %q en MVP", name, table)
			}
		}
	}
}

func TestCoreTelemetryMigrationPIIFree(t *testing.T) {
	raw, err := fs.ReadFile(migrations.CoreFS(), "0002_telemetry.sql")
	if err != nil {
		t.Fatalf("leer 0002_telemetry.sql: %v", err)
	}
	sql := strings.ToLower(string(raw))
	for _, want := range []string{
		"create table if not exists telemetry_events",
		"create table if not exists telemetry_errors",
		"on delete set null",
	} {
		if !strings.Contains(sql, want) {
			t.Errorf("0002_telemetry.sql debe contener %q", want)
		}
	}
	for _, forbiddenCol := range []string{" ip ", "ip_address", "exception_message", "email "} {
		if strings.Contains(sql, forbiddenCol) {
			t.Errorf("0002_telemetry.sql no debe contener columna prohibida %q", forbiddenCol)
		}
	}
}

func TestCoreOAuthMigration(t *testing.T) {
	raw, err := fs.ReadFile(migrations.CoreFS(), "0003_oauth.sql")
	if err != nil {
		t.Fatalf("leer 0003_oauth.sql: %v", err)
	}
	sql := strings.ToLower(string(raw))
	for _, want := range []string{
		"alter table users",
		"alter column password_hash drop not null",
		"create table if not exists auth_identities",
		"on delete cascade",
		"unique (provider, subject)",
	} {
		if !strings.Contains(sql, want) {
			t.Errorf("0003_oauth.sql debe contener %q", want)
		}
	}
}

func TestCorePasswordResetMigration(t *testing.T) {
	raw, err := fs.ReadFile(migrations.CoreFS(), "0004_password_reset.sql")
	if err != nil {
		t.Fatalf("leer 0004_password_reset.sql: %v", err)
	}
	sql := strings.ToLower(string(raw))
	for _, want := range []string{
		"create table if not exists password_reset_tokens",
		"token_hash",
		"expires_at",
		"used_at",
		"on delete cascade",
	} {
		if !strings.Contains(sql, want) {
			t.Errorf("0004_password_reset.sql debe contener %q", want)
		}
	}
}

func TestCorePasswordResetAttemptsMigration(t *testing.T) {
	raw, err := fs.ReadFile(migrations.CoreFS(), "0005_password_reset_attempts.sql")
	if err != nil {
		t.Fatalf("leer 0005_password_reset_attempts.sql: %v", err)
	}
	sql := strings.ToLower(string(raw))
	for _, want := range []string{
		"alter table password_reset_tokens",
		"add column if not exists attempts",
		"default 0",
	} {
		if !strings.Contains(sql, want) {
			t.Errorf("0005_password_reset_attempts.sql debe contener %q", want)
		}
	}
}

func TestCoreRateLimitCountersMigration(t *testing.T) {
	raw, err := fs.ReadFile(migrations.CoreFS(), "0006_rate_limit_counters.sql")
	if err != nil {
		t.Fatalf("leer 0006_rate_limit_counters.sql: %v", err)
	}
	sql := strings.ToLower(string(raw))
	for _, want := range []string{
		"create table if not exists rate_limit_counters",
		"bucket       text primary key",
		"expires_at",
	} {
		if !strings.Contains(sql, want) {
			t.Errorf("0006_rate_limit_counters.sql debe contener %q", want)
		}
	}
	for _, forbidden := range []string{" email ", " ip_address ", " token "} {
		if strings.Contains(sql, forbidden) {
			t.Errorf("0006_rate_limit_counters.sql no debe almacenar %q en claro", forbidden)
		}
	}
}

func TestCoreEncryptedEntitiesMigrationZeroKnowledge(t *testing.T) {
	raw, err := fs.ReadFile(migrations.CoreFS(), "0007_encrypted_entities.sql")
	if err != nil {
		t.Fatalf("leer 0007_encrypted_entities.sql: %v", err)
	}
	sql := strings.ToLower(string(raw))
	for _, want := range []string{
		"create table if not exists encrypted_entities",
		"user_id",
		"entity_type",
		"entity_id",
		"version",
		"key_version",
		"ciphertext",
		"iv",
		"auth_tag",
		"size_bytes",
		"deleted_at",
		"seq",
	} {
		if !strings.Contains(sql, want) {
			t.Errorf("0007_encrypted_entities.sql debe contener %q", want)
		}
	}
	for _, forbidden := range []string{" title ", " content ", " body ", " clinical_text ", " patient_name ", " master_key "} {
		if strings.Contains(sql, forbidden) {
			t.Errorf("0007_encrypted_entities.sql no debe contener columna clínica/clave %q", forbidden)
		}
	}
}

func TestCoreTelemetryWebPlatformMigration(t *testing.T) {
	raw, err := fs.ReadFile(migrations.CoreFS(), "0008_telemetry_web_platform.sql")
	if err != nil {
		t.Fatalf("leer 0008_telemetry_web_platform.sql: %v", err)
	}
	sql := strings.ToLower(string(raw))
	if !strings.Contains(sql, "'web'") || !strings.Contains(sql, "telemetry_events") {
		t.Errorf("0008_telemetry_web_platform.sql debe habilitar platform='web'")
	}
}

func TestServerAIJobErrorMigrationSanitizesLegacyRows(t *testing.T) {
	raw, err := fs.ReadFile(migrations.ServerAIFS(), "0002_sanitize_job_errors.sql")
	if err != nil {
		t.Fatalf("leer 0002_sanitize_job_errors.sql: %v", err)
	}
	sql := strings.ToLower(string(raw))
	for _, want := range []string{
		"update jobs",
		"set error = 'job_failed'",
		"ocr_failed",
		"deid_residual_pii",
		"deid_invalid_response",
		"invalid_options",
		"queue_unavailable",
	} {
		if !strings.Contains(sql, want) {
			t.Errorf("0002_sanitize_job_errors.sql debe contener %q", want)
		}
	}
}

func TestServerAIMigrationsContainDormantTables(t *testing.T) {
	raw, err := fs.ReadFile(migrations.ServerAIFS(), "0001_server_ai.sql")
	if err != nil {
		t.Fatalf("leer migración server_ai: %v", err)
	}
	sql := strings.ToLower(string(raw))
	for _, table := range []string{"jobs", "job_mappings", "deid_events"} {
		if !strings.Contains(sql, "create table if not exists "+table) {
			t.Errorf("migración server_ai debe definir tabla %q", table)
		}
	}
}
