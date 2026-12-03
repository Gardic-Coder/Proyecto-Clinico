package domain

import (
	"encoding/json"
	"time"
)

type User struct {
	ID           string     `json:"id"`
	Email        string     `json:"email"`
	PasswordHash string     `json:"-"`
	HasPassword  bool       `json:"has_password"`
	CreatedAt    time.Time  `json:"created_at"`
	DisabledAt   *time.Time `json:"-"`
}

func (u User) IsDisabled() bool { return u.DisabledAt != nil }

type JobKind string

const (
	KindOCR JobKind = "ocr"
	KindASR JobKind = "asr"
)

func (k JobKind) Valid() bool { return k == KindOCR || k == KindASR }

type JobStatus string

const (
	StatusQueued     JobStatus = "queued"
	StatusProcessing JobStatus = "processing"
	StatusDone       JobStatus = "done"
	StatusFailed     JobStatus = "failed"
)

type Job struct {
	ID            string          `json:"id"`
	UserID        string          `json:"-"`
	Kind          JobKind         `json:"kind"`
	Status        JobStatus       `json:"status"`
	Ext           string          `json:"ext"`
	ContentType   string          `json:"content_type"`
	SizeBytes     int64           `json:"size_bytes"`
	ObjectKey     string          `json:"-"`
	Options       json.RawMessage `json:"options,omitempty"`
	Result        json.RawMessage `json:"result,omitempty"`
	Error         string          `json:"error,omitempty"`
	ModelName     string          `json:"model_name,omitempty"`
	ModelVersion  string          `json:"model_version,omitempty"`
	LatencyMS     int             `json:"latency_ms,omitempty"`
	CreatedAt     time.Time       `json:"created_at"`
	UpdatedAt     time.Time       `json:"updated_at"`
	ExpiresAt     time.Time       `json:"expires_at"`
}
