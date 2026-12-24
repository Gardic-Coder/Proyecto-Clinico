package httpapi

import (
	"context"
	"encoding/base64"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/httpx"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

const (
	maxSyncEntityBodyBytes  = 3 << 20  // 3 MiB JSON envelope
	maxSyncCiphertextBytes  = 2 << 20  // 2 MiB ciphertext per entity
	defaultSyncQuotaBytes   = 50 << 20 // 50 MiB per user (plan Free/Pro base #42)
	defaultSyncQuotaCount   = 10000
	defaultSyncPageLimit    = 50
	maxSyncPageLimit        = 100
	syncEntityIVBytes       = 12
	syncEntityAuthTagBytes  = 16
	maxSyncEntityIDLen      = 128
)

// SyncStore desacopla los handlers de sincronización ZK respecto a Postgres (#253).
type SyncStore interface {
	UpsertEncryptedEntity(
		ctx context.Context,
		userID string,
		entity domain.EncryptedEntity,
		baseVersion int64,
		maxUserBytes int64,
		maxUserEntities int,
	) (domain.EncryptedEntity, *domain.EncryptedEntity, error)
	GetEncryptedEntity(ctx context.Context, userID, entityType, entityID string) (domain.EncryptedEntity, error)
	ListEncryptedEntities(ctx context.Context, userID string, cursor int64, limit int) ([]domain.EncryptedEntity, int64, bool, error)
	DeleteEncryptedEntity(ctx context.Context, userID, entityType, entityID string, baseVersion int64) (domain.EncryptedEntity, *domain.EncryptedEntity, error)
}

var _ SyncStore = (*store.Store)(nil)

type syncEntityPutRequest struct {
	BaseVersion *int64 `json:"base_version,omitempty"`
	KeyVersion  int    `json:"key_version"`
	Ciphertext  string `json:"ciphertext"`
	IV          string `json:"iv"`
	AuthTag     string `json:"auth_tag"`
}

type syncEntityWire struct {
	EntityType string     `json:"entity_type"`
	EntityID   string     `json:"entity_id"`
	Version    int64      `json:"version"`
	KeyVersion int        `json:"key_version"`
	Ciphertext string     `json:"ciphertext"`
	IV         string     `json:"iv"`
	AuthTag    string     `json:"auth_tag"`
	SizeBytes  int        `json:"size_bytes"`
	UpdatedAt  time.Time  `json:"updated_at"`
	DeletedAt  *time.Time `json:"deleted_at,omitempty"`
	Seq        int64      `json:"seq"`
}

func toSyncWire(e domain.EncryptedEntity) syncEntityWire {
	return syncEntityWire{
		EntityType: e.EntityType,
		EntityID:   e.EntityID,
		Version:    e.Version,
		KeyVersion: e.KeyVersion,
		Ciphertext: base64.StdEncoding.EncodeToString(e.Ciphertext),
		IV:         base64.StdEncoding.EncodeToString(e.IV),
		AuthTag:    base64.StdEncoding.EncodeToString(e.AuthTag),
		SizeBytes:  e.SizeBytes,
		UpdatedAt:  e.UpdatedAt.UTC(),
		DeletedAt:  e.DeletedAt,
		Seq:        e.Seq,
	}
}

func parseIfMatchVersion(header string) (int64, bool, error) {
	raw := strings.TrimSpace(header)
	if raw == "" {
		return 0, false, nil
	}
	raw = strings.TrimPrefix(raw, "W/")
	raw = strings.Trim(raw, "\"")
	v, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || v < 0 {
		return 0, false, errors.New("If-Match inválido")
	}
	return v, true, nil
}

func validSyncEntityID(id string) bool {
	if id == "" || len(id) > maxSyncEntityIDLen {
		return false
	}
	for i := 0; i < len(id); i++ {
		c := id[i]
		if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
			(c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' {
			continue
		}
		return false
	}
	return true
}

func (s *Server) syncQuota() (int64, int) {
	maxBytes := s.syncMaxBytes
	if maxBytes <= 0 {
		maxBytes = defaultSyncQuotaBytes
	}
	maxCount := s.syncMaxEntities
	if maxCount <= 0 {
		maxCount = defaultSyncQuotaCount
	}
	return maxBytes, maxCount
}

func (s *Server) putSyncEntity(w http.ResponseWriter, r *http.Request) {
	if s.syncStore == nil {
		httpx.Error(w, r, http.StatusServiceUnavailable, "sync_unavailable", "almacén de sincronización no disponible")
		return
	}

	entityType := strings.ToLower(strings.TrimSpace(chi.URLParam(r, "type")))
	entityID := strings.TrimSpace(chi.URLParam(r, "id"))
	if !domain.ValidSyncEntityType(entityType) {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_entity_type", "tipo de entidad inválido")
		return
	}
	if !validSyncEntityID(entityID) {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_entity_id", "identificador de entidad inválido")
		return
	}

	var in syncEntityPutRequest
	if err := httpx.DecodeJSONLimit(w, r, &in, maxSyncEntityBodyBytes); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_body", "cuerpo inválido o con campos no permitidos")
		return
	}
	if in.KeyVersion < 1 {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_key_version", "key_version debe ser >= 1")
		return
	}

	var baseVersion int64
	ifMatchVer, hasIfMatch, err := parseIfMatchVersion(r.Header.Get("If-Match"))
	if err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_if_match", "cabecera If-Match inválida")
		return
	}
	switch {
	case hasIfMatch && in.BaseVersion != nil && *in.BaseVersion != ifMatchVer:
		httpx.Error(w, r, http.StatusBadRequest, "version_mismatch", "If-Match y base_version no coinciden")
		return
	case hasIfMatch:
		baseVersion = ifMatchVer
	case in.BaseVersion != nil:
		if *in.BaseVersion < 0 {
			httpx.Error(w, r, http.StatusBadRequest, "invalid_base_version", "base_version debe ser >= 0")
			return
		}
		baseVersion = *in.BaseVersion
	}

	iv, err := base64.StdEncoding.DecodeString(strings.TrimSpace(in.IV))
	if err != nil || len(iv) != syncEntityIVBytes {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_iv", "iv debe ser base64 de 12 bytes")
		return
	}
	authTag, err := base64.StdEncoding.DecodeString(strings.TrimSpace(in.AuthTag))
	if err != nil || len(authTag) != syncEntityAuthTagBytes {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_auth_tag", "auth_tag debe ser base64 de 16 bytes")
		return
	}
	ciphertext, err := base64.StdEncoding.DecodeString(strings.TrimSpace(in.Ciphertext))
	if err != nil || len(ciphertext) == 0 || len(ciphertext) > maxSyncCiphertextBytes {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_ciphertext", "ciphertext inválido o supera el tamaño máximo")
		return
	}

	uid := userID(r.Context())
	maxBytes, maxCount := s.syncQuota()
	saved, remote, err := s.syncStore.UpsertEncryptedEntity(
		r.Context(),
		uid,
		domain.EncryptedEntity{
			UserID:     uid,
			EntityType: entityType,
			EntityID:   entityID,
			KeyVersion: in.KeyVersion,
			Ciphertext: ciphertext,
			IV:         iv,
			AuthTag:    authTag,
			SizeBytes:  len(ciphertext),
		},
		baseVersion,
		maxBytes,
		maxCount,
	)
	if errors.Is(err, store.ErrVersionConflict) {
		resp := map[string]any{
			"error": map[string]string{
				"code":    "version_conflict",
				"message": "la entidad fue modificada por otra versión",
			},
		}
		if remote != nil {
			resp["remote"] = toSyncWire(*remote)
		}
		httpx.JSON(w, http.StatusConflict, resp)
		return
	}
	if errors.Is(err, store.ErrQuotaExceeded) {
		s.audit(r.Context(), uid, "sync.quota_exceeded", "encrypted_entity", r, map[string]any{
			"entity_type": entityType,
			"size_bytes":  len(ciphertext),
		})
		httpx.Error(w, r, http.StatusRequestEntityTooLarge, "quota_exceeded", "cuota de almacenamiento cifrado excedida")
		return
	}
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	// Auditoría estrictamente de metadatos (sin ciphertext ni contenido clínico).
	s.audit(r.Context(), uid, "sync.entity_put", "encrypted_entity", r, map[string]any{
		"entity_type": saved.EntityType,
		"version":     saved.Version,
		"key_version": saved.KeyVersion,
		"size_bytes":  saved.SizeBytes,
	})
	w.Header().Set("ETag", `"`+strconv.FormatInt(saved.Version, 10)+`"`)
	httpx.JSON(w, http.StatusOK, toSyncWire(saved))
}

func (s *Server) getSyncEntity(w http.ResponseWriter, r *http.Request) {
	if s.syncStore == nil {
		httpx.Error(w, r, http.StatusServiceUnavailable, "sync_unavailable", "almacén de sincronización no disponible")
		return
	}
	entityType := strings.ToLower(strings.TrimSpace(chi.URLParam(r, "type")))
	entityID := strings.TrimSpace(chi.URLParam(r, "id"))
	if !domain.ValidSyncEntityType(entityType) || !validSyncEntityID(entityID) {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_entity", "tipo o identificador inválido")
		return
	}
	e, err := s.syncStore.GetEncryptedEntity(r.Context(), userID(r.Context()), entityType, entityID)
	if errors.Is(err, store.ErrNotFound) {
		httpx.Error(w, r, http.StatusNotFound, "not_found", "entidad no encontrada")
		return
	}
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	w.Header().Set("ETag", `"`+strconv.FormatInt(e.Version, 10)+`"`)
	httpx.JSON(w, http.StatusOK, toSyncWire(e))
}

func (s *Server) listSyncEntities(w http.ResponseWriter, r *http.Request) {
	if s.syncStore == nil {
		httpx.Error(w, r, http.StatusServiceUnavailable, "sync_unavailable", "almacén de sincronización no disponible")
		return
	}
	var cursor int64
	if raw := strings.TrimSpace(r.URL.Query().Get("cursor")); raw != "" {
		v, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || v < 0 {
			httpx.Error(w, r, http.StatusBadRequest, "invalid_cursor", "cursor inválido")
			return
		}
		cursor = v
	}
	limit := defaultSyncPageLimit
	if raw := strings.TrimSpace(r.URL.Query().Get("limit")); raw != "" {
		v, err := strconv.Atoi(raw)
		if err != nil || v < 1 || v > maxSyncPageLimit {
			httpx.Error(w, r, http.StatusBadRequest, "invalid_limit", "limit debe estar entre 1 y 100")
			return
		}
		limit = v
	}

	items, nextCursor, hasMore, err := s.syncStore.ListEncryptedEntities(r.Context(), userID(r.Context()), cursor, limit)
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}
	wire := make([]syncEntityWire, 0, len(items))
	for _, it := range items {
		wire = append(wire, toSyncWire(it))
	}
	httpx.JSON(w, http.StatusOK, map[string]any{
		"items":       wire,
		"next_cursor": strconv.FormatInt(nextCursor, 10),
		"has_more":    hasMore,
	})
}

func (s *Server) deleteSyncEntity(w http.ResponseWriter, r *http.Request) {
	if s.syncStore == nil {
		httpx.Error(w, r, http.StatusServiceUnavailable, "sync_unavailable", "almacén de sincronización no disponible")
		return
	}
	entityType := strings.ToLower(strings.TrimSpace(chi.URLParam(r, "type")))
	entityID := strings.TrimSpace(chi.URLParam(r, "id"))
	if !domain.ValidSyncEntityType(entityType) || !validSyncEntityID(entityID) {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_entity", "tipo o identificador inválido")
		return
	}

	baseVersion := int64(-1)
	if ifMatchVer, hasIfMatch, err := parseIfMatchVersion(r.Header.Get("If-Match")); err != nil {
		httpx.Error(w, r, http.StatusBadRequest, "invalid_if_match", "cabecera If-Match inválida")
		return
	} else if hasIfMatch {
		baseVersion = ifMatchVer
	} else if raw := strings.TrimSpace(r.URL.Query().Get("base_version")); raw != "" {
		v, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || v < 0 {
			httpx.Error(w, r, http.StatusBadRequest, "invalid_base_version", "base_version inválido")
			return
		}
		baseVersion = v
	}

	uid := userID(r.Context())
	tomb, remote, err := s.syncStore.DeleteEncryptedEntity(r.Context(), uid, entityType, entityID, baseVersion)
	if errors.Is(err, store.ErrNotFound) {
		httpx.Error(w, r, http.StatusNotFound, "not_found", "entidad no encontrada")
		return
	}
	if errors.Is(err, store.ErrVersionConflict) {
		resp := map[string]any{
			"error": map[string]string{
				"code":    "version_conflict",
				"message": "la entidad fue modificada por otra versión",
			},
		}
		if remote != nil {
			resp["remote"] = toSyncWire(*remote)
		}
		httpx.JSON(w, http.StatusConflict, resp)
		return
	}
	if err != nil {
		httpx.Internal(w, r, s.log, err)
		return
	}

	s.audit(r.Context(), uid, "sync.entity_delete", "encrypted_entity", r, map[string]any{
		"entity_type": tomb.EntityType,
		"version":     tomb.Version,
	})
	httpx.JSON(w, http.StatusOK, toSyncWire(tomb))
}
