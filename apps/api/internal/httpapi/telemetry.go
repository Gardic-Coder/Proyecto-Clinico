package httpapi

import (
	"context"
	"errors"
	"net/http"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
	"github.com/proyectoclinico/mednexo/apps/api/internal/telemetry"
)

const (
	maxTelemetryEventsBodyBytes = 64 << 10 // 64 KiB
	maxTelemetryErrorBodyBytes  = 32 << 10 // 32 KiB
)

// TelemetryStore desacopla la persistencia de eventos y errores sin PII de Postgres.
type TelemetryStore interface {
	InsertTelemetryEvents(ctx context.Context, userID string, events []telemetry.ValidatedEvent) (int, error)
	InsertTelemetryError(ctx context.Context, userID string, report telemetry.ValidatedErrorReport) (bool, error)
}

var _ TelemetryStore = (*store.Store)(nil)

func (s *Server) ingestTelemetryEvents(w http.ResponseWriter, r *http.Request) {
	if s.telemetryStore == nil {
		httpx.Error(w, r, http.StatusServiceUnavailable, "telemetry_unavailable", "telemetría no disponible")
		return
	}

	var in telemetry.EventBatchRequest
	if err := httpx.DecodeJSONLimit(w, r, &in, maxTelemetryEventsBodyBytes); err != nil {
		// Fail-closed: nunca se registra el body rechazado en logs (ADR 0007 §2.3.4).
		httpx.Error(w, r, http.StatusBadRequest, "invalid_telemetry_payload", "payload de eventos inválido o contiene campos no permitidos")
		return
	}

	validated, err := telemetry.ValidateEventBatch(in, time.Now().UTC())
	if err != nil {
		var valErr *telemetry.ValidationError
		if errors.As(err, &valErr) {
			httpx.Error(w, r, http.StatusBadRequest, valErr.Code, valErr.Message)
			return
		}
		httpx.Error(w, r, http.StatusBadRequest, "invalid_telemetry_payload", "payload de eventos inválido")
		return
	}

	inserted, err := s.telemetryStore.InsertTelemetryEvents(r.Context(), userID(r.Context()), validated)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	httpx.JSON(w, http.StatusAccepted, map[string]int{
		"accepted":     inserted,
		"deduplicated": len(validated) - inserted,
	})
}

func (s *Server) ingestTelemetryError(w http.ResponseWriter, r *http.Request) {
	if s.telemetryStore == nil {
		httpx.Error(w, r, http.StatusServiceUnavailable, "telemetry_unavailable", "telemetría no disponible")
		return
	}

	var in telemetry.ErrorReportInput
	if err := httpx.DecodeJSONLimit(w, r, &in, maxTelemetryErrorBodyBytes); err != nil {
		// Fail-closed: nunca se registra el body rechazado en logs (ADR 0007 §2.3.4).
		httpx.Error(w, r, http.StatusBadRequest, "invalid_telemetry_payload", "reporte de error inválido o contiene campos no permitidos")
		return
	}

	validated, err := telemetry.ValidateErrorReport(in, time.Now().UTC())
	if err != nil {
		var valErr *telemetry.ValidationError
		if errors.As(err, &valErr) {
			httpx.Error(w, r, http.StatusBadRequest, valErr.Code, valErr.Message)
			return
		}
		httpx.Error(w, r, http.StatusBadRequest, "invalid_telemetry_payload", "reporte de error inválido")
		return
	}

	inserted, err := s.telemetryStore.InsertTelemetryError(r.Context(), userID(r.Context()), validated)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	httpx.JSON(w, http.StatusAccepted, map[string]any{
		"accepted":     true,
		"deduplicated": !inserted,
		"fingerprint":  validated.Fingerprint,
	})
}
