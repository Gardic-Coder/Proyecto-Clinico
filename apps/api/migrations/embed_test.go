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
