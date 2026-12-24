package domain

import "time"

// EncryptedEntity representa un blob cifrado Zero-Knowledge del modelo v2 (#253).
// El servidor nunca descifra ni indexa su contenido clínico.
type EncryptedEntity struct {
	UserID     string     `json:"-"`
	EntityType string     `json:"entity_type"`
	EntityID   string     `json:"entity_id"`
	Version    int64      `json:"version"`
	KeyVersion int        `json:"key_version"`
	Ciphertext []byte     `json:"-"`
	IV         []byte     `json:"-"`
	AuthTag    []byte     `json:"-"`
	SizeBytes  int        `json:"size_bytes"`
	UpdatedAt  time.Time  `json:"updated_at"`
	DeletedAt  *time.Time `json:"deleted_at,omitempty"`
	Seq        int64      `json:"seq"`
}

// ValidSyncEntityType valida los tipos de entidad clínica permitidos (ADR 0018).
func ValidSyncEntityType(t string) bool {
	switch t {
	case "patient", "encounter", "note", "fragment", "template", "anchor":
		return true
	default:
		return false
	}
}
