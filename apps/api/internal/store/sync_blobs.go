package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
)

var (
	ErrVersionConflict = errors.New("conflicto de versión optimista")
	ErrQuotaExceeded   = errors.New("cuota de almacenamiento excedida")
)

// UpsertEncryptedEntity inserta o actualiza un blob cifrado aplicando
// concurrencia optimista (`baseVersion`) y cuota por usuario en una transacción (#253).
func (s *Store) UpsertEncryptedEntity(
	ctx context.Context,
	userID string,
	entity domain.EncryptedEntity,
	baseVersion int64,
	maxUserBytes int64,
	maxUserEntities int,
) (domain.EncryptedEntity, *domain.EncryptedEntity, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return domain.EncryptedEntity{}, nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var current domain.EncryptedEntity
	err = tx.QueryRow(ctx,
		`select user_id::text, entity_type, entity_id, version, key_version,
		        ciphertext, iv, auth_tag, size_bytes, updated_at, deleted_at, seq
		 from encrypted_entities
		 where user_id = $1::uuid and entity_type = $2 and entity_id = $3
		 for update`,
		userID, entity.EntityType, entity.EntityID,
	).Scan(
		&current.UserID, &current.EntityType, &current.EntityID,
		&current.Version, &current.KeyVersion, &current.Ciphertext,
		&current.IV, &current.AuthTag, &current.SizeBytes,
		&current.UpdatedAt, &current.DeletedAt, &current.Seq,
	)

	exists := true
	if errors.Is(err, pgx.ErrNoRows) {
		exists = false
	} else if err != nil {
		return domain.EncryptedEntity{}, nil, err
	}

	var currentVersion int64
	var prevSize int64
	if exists {
		currentVersion = current.Version
		prevSize = int64(current.SizeBytes)
	}
	if currentVersion != baseVersion {
		if exists {
			return domain.EncryptedEntity{}, &current, ErrVersionConflict
		}
		return domain.EncryptedEntity{}, nil, ErrVersionConflict
	}

	// Validar cuota por usuario (bytes totales y número máximo de entidades).
	var totalBytes int64
	var totalCount int
	if err := tx.QueryRow(ctx,
		`select coalesce(sum(size_bytes), 0), count(*)
		 from encrypted_entities
		 where user_id = $1::uuid and deleted_at is null`,
		userID,
	).Scan(&totalBytes, &totalCount); err != nil {
		return domain.EncryptedEntity{}, nil, err
	}
	newTotalBytes := totalBytes - prevSize + int64(entity.SizeBytes)
	newTotalCount := totalCount
	if !exists || current.DeletedAt != nil {
		newTotalCount++
	}
	if (maxUserBytes > 0 && newTotalBytes > maxUserBytes) || (maxUserEntities > 0 && newTotalCount > maxUserEntities) {
		return domain.EncryptedEntity{}, nil, ErrQuotaExceeded
	}

	nextVersion := currentVersion + 1
	now := time.Now().UTC()

	var saved domain.EncryptedEntity
	if !exists {
		err = tx.QueryRow(ctx,
			`insert into encrypted_entities(
				user_id, entity_type, entity_id, version, key_version,
				ciphertext, iv, auth_tag, size_bytes, updated_at, deleted_at
			) values ($1::uuid, $2, $3, $4, $5, $6, $7, $8, $9, $10, null)
			returning user_id::text, entity_type, entity_id, version, key_version,
			          ciphertext, iv, auth_tag, size_bytes, updated_at, deleted_at, seq`,
			userID, entity.EntityType, entity.EntityID, nextVersion, entity.KeyVersion,
			entity.Ciphertext, entity.IV, entity.AuthTag, entity.SizeBytes, now,
		).Scan(
			&saved.UserID, &saved.EntityType, &saved.EntityID,
			&saved.Version, &saved.KeyVersion, &saved.Ciphertext,
			&saved.IV, &saved.AuthTag, &saved.SizeBytes,
			&saved.UpdatedAt, &saved.DeletedAt, &saved.Seq,
		)
	} else {
		err = tx.QueryRow(ctx,
			`update encrypted_entities
			 set version = $4,
			     key_version = $5,
			     ciphertext = $6,
			     iv = $7,
			     auth_tag = $8,
			     size_bytes = $9,
			     updated_at = $10,
			     deleted_at = null,
			     seq = nextval(pg_get_serial_sequence('encrypted_entities', 'seq'))
			 where user_id = $1::uuid and entity_type = $2 and entity_id = $3
			 returning user_id::text, entity_type, entity_id, version, key_version,
			           ciphertext, iv, auth_tag, size_bytes, updated_at, deleted_at, seq`,
			userID, entity.EntityType, entity.EntityID, nextVersion, entity.KeyVersion,
			entity.Ciphertext, entity.IV, entity.AuthTag, entity.SizeBytes, now,
		).Scan(
			&saved.UserID, &saved.EntityType, &saved.EntityID,
			&saved.Version, &saved.KeyVersion, &saved.Ciphertext,
			&saved.IV, &saved.AuthTag, &saved.SizeBytes,
			&saved.UpdatedAt, &saved.DeletedAt, &saved.Seq,
		)
	}
	if err != nil {
		return domain.EncryptedEntity{}, nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return domain.EncryptedEntity{}, nil, err
	}
	return saved, nil, nil
}

func (s *Store) GetEncryptedEntity(ctx context.Context, userID, entityType, entityID string) (domain.EncryptedEntity, error) {
	var e domain.EncryptedEntity
	err := s.pool.QueryRow(ctx,
		`select user_id::text, entity_type, entity_id, version, key_version,
		        ciphertext, iv, auth_tag, size_bytes, updated_at, deleted_at, seq
		 from encrypted_entities
		 where user_id = $1::uuid and entity_type = $2 and entity_id = $3`,
		userID, entityType, entityID,
	).Scan(
		&e.UserID, &e.EntityType, &e.EntityID,
		&e.Version, &e.KeyVersion, &e.Ciphertext,
		&e.IV, &e.AuthTag, &e.SizeBytes,
		&e.UpdatedAt, &e.DeletedAt, &e.Seq,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return domain.EncryptedEntity{}, ErrNotFound
	}
	return e, err
}

func (s *Store) ListEncryptedEntities(ctx context.Context, userID string, cursor int64, limit int) ([]domain.EncryptedEntity, int64, bool, error) {
	if limit <= 0 || limit > 100 {
		limit = 50
	}
	rows, err := s.pool.Query(ctx,
		`select user_id::text, entity_type, entity_id, version, key_version,
		        ciphertext, iv, auth_tag, size_bytes, updated_at, deleted_at, seq
		 from encrypted_entities
		 where user_id = $1::uuid and seq > $2
		 order by seq asc
		 limit $3`,
		userID, cursor, limit+1,
	)
	if err != nil {
		return nil, cursor, false, err
	}
	defer rows.Close()

	items := make([]domain.EncryptedEntity, 0, limit)
	for rows.Next() {
		var e domain.EncryptedEntity
		if err := rows.Scan(
			&e.UserID, &e.EntityType, &e.EntityID,
			&e.Version, &e.KeyVersion, &e.Ciphertext,
			&e.IV, &e.AuthTag, &e.SizeBytes,
			&e.UpdatedAt, &e.DeletedAt, &e.Seq,
		); err != nil {
			return nil, cursor, false, err
		}
		items = append(items, e)
	}
	if err := rows.Err(); err != nil {
		return nil, cursor, false, err
	}

	hasMore := false
	if len(items) > limit {
		hasMore = true
		items = items[:limit]
	}
	nextCursor := cursor
	if len(items) > 0 {
		nextCursor = items[len(items)-1].Seq
	}
	return items, nextCursor, hasMore, nil
}

// DeleteEncryptedEntity marca tombstone (deleted_at=now(), vacía ciphertext,
// incrementa versión y avanza seq) verificando baseVersion si >= 0 (#253).
func (s *Store) DeleteEncryptedEntity(ctx context.Context, userID, entityType, entityID string, baseVersion int64) (domain.EncryptedEntity, *domain.EncryptedEntity, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return domain.EncryptedEntity{}, nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var current domain.EncryptedEntity
	err = tx.QueryRow(ctx,
		`select user_id::text, entity_type, entity_id, version, key_version,
		        ciphertext, iv, auth_tag, size_bytes, updated_at, deleted_at, seq
		 from encrypted_entities
		 where user_id = $1::uuid and entity_type = $2 and entity_id = $3
		 for update`,
		userID, entityType, entityID,
	).Scan(
		&current.UserID, &current.EntityType, &current.EntityID,
		&current.Version, &current.KeyVersion, &current.Ciphertext,
		&current.IV, &current.AuthTag, &current.SizeBytes,
		&current.UpdatedAt, &current.DeletedAt, &current.Seq,
	)
	if errors.Is(err, pgx.ErrNoRows) {
		return domain.EncryptedEntity{}, nil, ErrNotFound
	}
	if err != nil {
		return domain.EncryptedEntity{}, nil, err
	}
	if baseVersion >= 0 && current.Version != baseVersion {
		return domain.EncryptedEntity{}, &current, ErrVersionConflict
	}

	now := time.Now().UTC()
	var tomb domain.EncryptedEntity
	err = tx.QueryRow(ctx,
		`update encrypted_entities
		 set version = version + 1,
		     ciphertext = ''::bytea,
		     size_bytes = 0,
		     updated_at = $4,
		     deleted_at = $4,
		     seq = nextval(pg_get_serial_sequence('encrypted_entities', 'seq'))
		 where user_id = $1::uuid and entity_type = $2 and entity_id = $3
		 returning user_id::text, entity_type, entity_id, version, key_version,
		           ciphertext, iv, auth_tag, size_bytes, updated_at, deleted_at, seq`,
		userID, entityType, entityID, now,
	).Scan(
		&tomb.UserID, &tomb.EntityType, &tomb.EntityID,
		&tomb.Version, &tomb.KeyVersion, &tomb.Ciphertext,
		&tomb.IV, &tomb.AuthTag, &tomb.SizeBytes,
		&tomb.UpdatedAt, &tomb.DeletedAt, &tomb.Seq,
	)
	if err != nil {
		return domain.EncryptedEntity{}, nil, err
	}
	if err := tx.Commit(ctx); err != nil {
		return domain.EncryptedEntity{}, nil, err
	}
	return tomb, nil, nil
}

// PurgeExpiredTombstones elimina definitivamente los tombstones cuya ventana
// de retención haya vencido (#253).
func (s *Store) PurgeExpiredTombstones(ctx context.Context, retention time.Duration) (int64, error) {
	cutoff := time.Now().UTC().Add(-retention)
	tag, err := s.pool.Exec(ctx,
		`delete from encrypted_entities where deleted_at is not null and deleted_at < $1`,
		cutoff,
	)
	if err != nil {
		return 0, err
	}
	return tag.RowsAffected(), nil
}
