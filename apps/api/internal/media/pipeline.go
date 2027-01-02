package media

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/uploads"
)

const (
	MaxAudioBytes      = 25 << 20 // 25 MiB
	MaxImageBytes      = 15 << 20 // 15 MiB
	MaxAudioSeconds    = 900      // 15 min
	DefaultJobTTL      = 5 * time.Minute
	maxEphemeralJobs   = 2000
)

var (
	ErrFFmpegUnavailable = errors.New("ffmpeg no disponible en el servidor")
	ErrCorruptOrSpoofed  = errors.New("archivo corrupto o formato no coincide con su contenido")
	ErrFileTooLarge      = errors.New("archivo supera el tamaño máximo permitido")
	ErrDurationTooLong   = errors.New("duración de audio supera el límite permitido")
	ErrJobNotFound       = errors.New("job efímero no encontrado o ya consumido")
)

type NormalizedBBox struct {
	X float64 `json:"x"`
	Y float64 `json:"y"`
	W float64 `json:"w"`
	H float64 `json:"h"`
}

func NormalizeBBox(x, y, w, h float64) NormalizedBBox {
	clamp := func(v float64) float64 {
		if v < 0 {
			return 0
		}
		if v > 1 {
			return 1
		}
		return v
	}
	nx, ny := clamp(x), clamp(y)
	nw, nh := clamp(w), clamp(h)
	if nx+nw > 1 {
		nw = 1 - nx
	}
	if ny+nh > 1 {
		nh = 1 - ny
	}
	return NormalizedBBox{X: nx, Y: ny, W: nw, H: nh}
}

type OCRBlock struct {
	Text       string         `json:"text"`
	Page       int            `json:"page"`
	Confidence float64        `json:"confidence"`
	BBox       NormalizedBBox `json:"bbox"`
}

type OCRResult struct {
	Pages  int        `json:"pages"`
	Blocks []OCRBlock `json:"blocks"`
}

type ASRResult struct {
	Text            string `json:"text"`
	Format          string `json:"format"`
	DurationSeconds int    `json:"duration_seconds"`
	SampleRateHz    int    `json:"sample_rate_hz"`
	Channels        int    `json:"channels"`
}

type EphemeralJobResult struct {
	JobID     string     `json:"job_id"`
	Kind      string     `json:"kind"` // asr | ocr
	ASR       *ASRResult `json:"asr,omitempty"`
	OCR       *OCRResult `json:"ocr,omitempty"`
	CreatedAt time.Time  `json:"created_at"`
	ExpiresAt time.Time  `json:"expires_at"`
}

// AudioTranscoder normaliza cualquier formato soportado (MP4/AAC Safari,
// WebM/Opus Chrome, M4A, OGG, MP3, FLAC, WAV) a WAV 16 kHz mono (#255).
type AudioTranscoder interface {
	ToWAV16kMono(ctx context.Context, ext string, input []byte) ([]byte, error)
}

type ASREngine interface {
	Transcribe(ctx context.Context, wav16kMono []byte, durationHint int) (ASRResult, error)
}

type OCREngine interface {
	Extract(ctx context.Context, imageBytes []byte, mime string) (OCRResult, error)
}

// FFmpegTranscoder invoca ffmpeg en disco temporal efímero y borra todo al salir.
type FFmpegTranscoder struct {
	Binary string
}

func (f FFmpegTranscoder) ToWAV16kMono(ctx context.Context, ext string, input []byte) ([]byte, error) {
	bin := strings.TrimSpace(f.Binary)
	if bin == "" {
		bin = "ffmpeg"
	}
	resolved, err := exec.LookPath(bin)
	if err != nil {
		return nil, ErrFFmpegUnavailable
	}

	tmpDir, err := os.MkdirTemp("", "mednexo-asr-*")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(tmpDir)

	inPath := filepath.Join(tmpDir, "in."+ext)
	outPath := filepath.Join(tmpDir, "out.wav")
	if err := os.WriteFile(inPath, input, 0o600); err != nil {
		return nil, err
	}

	// #nosec G204 -- binario ffmpeg resuelto en servidor y argumentos fijos sobre directorio temporal aislado.
	cmd := exec.CommandContext(ctx, resolved,
		"-nostdin", "-hide_banner", "-loglevel", "error", "-y",
		"-i", inPath,
		"-ar", "16000", "-ac", "1", "-f", "wav", outPath,
	)
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return nil, fmt.Errorf("%w: fallo transcodificando audio", ErrCorruptOrSpoofed)
	}
	// #nosec G304 -- outPath es "out.wav" dentro de os.MkdirTemp privado del proceso.
	return os.ReadFile(outPath)
}

// ValidateMediaBytes valida magic bytes + extensión + tamaño máximo (#255).
func ValidateMediaBytes(kind domain.JobKind, filename string, data []byte) (uploads.Detected, error) {
	if len(data) == 0 {
		return uploads.Detected{}, ErrCorruptOrSpoofed
	}
	maxBytes := MaxAudioBytes
	if kind == domain.KindOCR {
		maxBytes = MaxImageBytes
	}
	if len(data) > maxBytes {
		return uploads.Detected{}, ErrFileTooLarge
	}
	ext := strings.TrimPrefix(strings.ToLower(filepath.Ext(strings.TrimSpace(filename))), ".")
	prefix := data
	if len(prefix) > 64 {
		prefix = prefix[:64]
	}
	det, err := uploads.Detect(kind, ext, prefix)
	if err != nil {
		return uploads.Detected{}, ErrCorruptOrSpoofed
	}
	return det, nil
}

type storedJob struct {
	userID string
	result EphemeralJobResult
}

// EphemeralStore guarda resultados OCR/ASR solo en RAM con TTL corto y
// borrado inmediato al leer (consumo único, cero S3/disco, #255).
type EphemeralStore struct {
	mu   sync.Mutex
	ttl  time.Duration
	now  func() time.Time
	jobs map[string]storedJob
}

func NewEphemeralStore(ttl time.Duration) *EphemeralStore {
	if ttl <= 0 {
		ttl = DefaultJobTTL
	}
	return &EphemeralStore{
		ttl:  ttl,
		now:  time.Now,
		jobs: make(map[string]storedJob),
	}
}

func newJobID() string {
	buf := make([]byte, 16)
	_, _ = rand.Read(buf)
	return "mjob_" + base64.RawURLEncoding.EncodeToString(buf)
}

func (s *EphemeralStore) Put(userID string, res EphemeralJobResult) EphemeralJobResult {
	now := s.now().UTC()
	res.JobID = newJobID()
	res.CreatedAt = now
	res.ExpiresAt = now.Add(s.ttl)

	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.jobs) >= maxEphemeralJobs {
		for k, v := range s.jobs {
			if now.After(v.result.ExpiresAt) {
				delete(s.jobs, k)
			}
		}
	}
	s.jobs[res.JobID] = storedJob{userID: userID, result: res}
	return res
}

// FetchAndDelete entrega el resultado al propietario y lo elimina de inmediato.
func (s *EphemeralStore) FetchAndDelete(userID, jobID string) (EphemeralJobResult, error) {
	now := s.now().UTC()
	s.mu.Lock()
	defer s.mu.Unlock()

	st, ok := s.jobs[jobID]
	if !ok {
		return EphemeralJobResult{}, ErrJobNotFound
	}
	if now.After(st.result.ExpiresAt) {
		delete(s.jobs, jobID)
		return EphemeralJobResult{}, ErrJobNotFound
	}
	if st.userID != userID {
		return EphemeralJobResult{}, ErrJobNotFound
	}
	delete(s.jobs, jobID)
	return st.result, nil
}

func (s *EphemeralStore) ActiveCount() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.jobs)
}
