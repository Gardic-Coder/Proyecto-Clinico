package piigateway

import (
	"context"
	"errors"
	"log/slog"
	"sync"
	"time"
)

// ErrMappingNotFound indica que el mapping efímero no existe o expiró.
var ErrMappingNotFound = errors.New("ephemeral_mapping_not_found")

// AuditFunc registra accesos a datos transitorios sin exponer PII.
type AuditFunc func(ctx context.Context, actorID, action, resource string, detail map[string]any)

type ephemeralEntry struct {
	mapping   map[string]string
	expiresAt time.Time
}

// EphemeralMappingStore almacena mappings efímeros exclusivamente en RAM (#229).
// Nunca persiste en disco, Postgres ni S3, aplica TTL corto, audita toda lectura
// y limpia las entradas al descartarse o expirar.
type EphemeralMappingStore struct {
	mu      sync.RWMutex
	entries map[string]ephemeralEntry
	maxTTL  time.Duration
	now     func() time.Time
	audit   AuditFunc
}

// NewEphemeralMappingStore crea un almacén RAM-only con TTL acotado (máx. 5 min).
func NewEphemeralMappingStore(maxTTL time.Duration, audit AuditFunc) *EphemeralMappingStore {
	if maxTTL <= 0 || maxTTL > 5*time.Minute {
		maxTTL = 60 * time.Second
	}
	return &EphemeralMappingStore{
		entries: make(map[string]ephemeralEntry),
		maxTTL:  maxTTL,
		now:     time.Now,
		audit:   audit,
	}
}

// String impide fugas accidentales si la estructura se imprime en logs o errores.
func (s *EphemeralMappingStore) String() string {
	return "[REDACTED_EPHEMERAL_MAPPING_STORE]"
}

// LogValue impide que slog serialice contenido interno del almacén.
func (s *EphemeralMappingStore) LogValue() slog.Value {
	return slog.StringValue("[REDACTED_EPHEMERAL_MAPPING_STORE]")
}

// Put guarda una copia defensiva del mapping en RAM con TTL acotado.
func (s *EphemeralMappingStore) Put(requestID string, mapping map[string]string, ttl time.Duration) {
	if requestID == "" || len(mapping) == 0 {
		return
	}
	if ttl <= 0 || ttl > s.maxTTL {
		ttl = s.maxTTL
	}
	copied := make(map[string]string, len(mapping))
	for k, v := range mapping {
		copied[k] = v
	}
	s.mu.Lock()
	s.entries[requestID] = ephemeralEntry{
		mapping:   copied,
		expiresAt: s.now().Add(ttl),
	}
	s.mu.Unlock()
}

// Read devuelve una copia del mapping si sigue vigente y registra auditoría obligatoria.
func (s *EphemeralMappingStore) Read(ctx context.Context, requestID, actorID string) (map[string]string, error) {
	s.mu.Lock()
	entry, ok := s.entries[requestID]
	if !ok {
		s.mu.Unlock()
		return nil, ErrMappingNotFound
	}
	if !s.now().Before(entry.expiresAt) {
		clear(entry.mapping)
		delete(s.entries, requestID)
		s.mu.Unlock()
		return nil, ErrMappingNotFound
	}
	out := make(map[string]string, len(entry.mapping))
	for k, v := range entry.mapping {
		out[k] = v
	}
	s.mu.Unlock()

	if s.audit != nil {
		s.audit(ctx, actorID, "transient_mapping.read", "ephemeral_mapping", map[string]any{
			"request_id":  requestID,
			"token_count": len(out),
		})
	}
	return out, nil
}

// Discard borra inmediatamente el mapping de RAM al finalizar la petición.
func (s *EphemeralMappingStore) Discard(requestID string) {
	s.mu.Lock()
	if entry, ok := s.entries[requestID]; ok {
		clear(entry.mapping)
		delete(s.entries, requestID)
	}
	s.mu.Unlock()
}

// PurgeExpired elimina todas las entradas vencidas y devuelve cuántas se purgaron.
func (s *EphemeralMappingStore) PurgeExpired() int {
	now := s.now()
	purged := 0
	s.mu.Lock()
	for id, entry := range s.entries {
		if !now.Before(entry.expiresAt) {
			clear(entry.mapping)
			delete(s.entries, id)
			purged++
		}
	}
	s.mu.Unlock()
	return purged
}

// Len devuelve el número de entradas activas (solo para métricas/tests).
func (s *EphemeralMappingStore) Len() int {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return len(s.entries)
}
