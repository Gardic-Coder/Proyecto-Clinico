package media

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
)

func TestValidateMediaFormatsSafariChromeCorruptAndOversized(t *testing.T) {
	// Safari MP4/AAC fixture (`ftypmp42`).
	safariMP4 := append([]byte{0x00, 0x00, 0x00, 0x18, 'f', 't', 'y', 'p', 'm', 'p', '4', '2'}, make([]byte, 32)...)
	detSafari, err := ValidateMediaBytes(domain.KindASR, "nota-safari.mp4", safariMP4)
	if err != nil || detSafari.MIME != "audio/mp4" {
		t.Fatalf("MP4 Safari debía detectarse como audio/mp4: det=%+v err=%v", detSafari, err)
	}

	// Chrome WebM/Opus fixture (`\x1aE\xdf\xa3`).
	chromeWebM := append([]byte{0x1a, 0x45, 0xdf, 0xa3}, make([]byte, 32)...)
	detChrome, err := ValidateMediaBytes(domain.KindASR, "nota-chrome.webm", chromeWebM)
	if err != nil || detChrome.MIME != "audio/webm" {
		t.Fatalf("WebM Chrome debía detectarse como audio/webm: det=%+v err=%v", detChrome, err)
	}

	// Archivo corrupto / spoofed (extensión .mp4 pero texto plano).
	if _, err := ValidateMediaBytes(domain.KindASR, "falso.mp4", []byte("no soy audio real")); !errors.Is(err, ErrCorruptOrSpoofed) {
		t.Fatalf("archivo spoofed debía devolver ErrCorruptOrSpoofed, got %v", err)
	}

	// Archivo sobredimensionado.
	huge := make([]byte, MaxAudioBytes+1)
	copy(huge, chromeWebM)
	if _, err := ValidateMediaBytes(domain.KindASR, "gigante.webm", huge); !errors.Is(err, ErrFileTooLarge) {
		t.Fatalf("archivo > MaxAudioBytes debía devolver ErrFileTooLarge, got %v", err)
	}

	// Sin ffmpeg -> ErrFFmpegUnavailable (controlado).
	tr := FFmpegTranscoder{Binary: "nonexistent-ffmpeg-binary-xyz"}
	if _, err := tr.ToWAV16kMono(context.Background(), "mp4", safariMP4); !errors.Is(err, ErrFFmpegUnavailable) {
		t.Fatalf("sin ffmpeg debía devolver ErrFFmpegUnavailable, got %v", err)
	}

	// Normalización de BBox OCR.
	bb := NormalizeBBox(-0.1, 0.8, 0.5, 0.5)
	if bb.X != 0 || bb.Y != 0.8 || bb.W != 0.5 || bb.H < 0.19 || bb.H > 0.21 {
		t.Fatalf("NormalizeBBox inesperado: %+v", bb)
	}
}

func TestEphemeralStoreDeleteOnFetchIDORAndTTLExpiry(t *testing.T) {
	st := NewEphemeralStore(2 * time.Minute)
	now := time.Date(2026, 12, 24, 12, 0, 0, 0, time.UTC)
	st.now = func() time.Time { return now }

	saved := st.Put("u-a", EphemeralJobResult{Kind: "asr", ASR: &ASRResult{Text: "ok"}})
	// Usuario B no puede leerlo (anti-IDOR).
	if _, err := st.FetchAndDelete("u-b", saved.JobID); !errors.Is(err, ErrJobNotFound) {
		t.Fatalf("IDOR debía devolver ErrJobNotFound, got %v", err)
	}
	// Usuario A lo recupera una vez y queda eliminado.
	got, err := st.FetchAndDelete("u-a", saved.JobID)
	if err != nil || got.JobID != saved.JobID {
		t.Fatalf("primer FetchAndDelete falló: %v", err)
	}
	if _, err := st.FetchAndDelete("u-a", saved.JobID); !errors.Is(err, ErrJobNotFound) {
		t.Fatalf("segunda lectura debía devolver ErrJobNotFound (borrado al recuperar)")
	}

	// Expiración TTL borra job no consumido.
	expJob := st.Put("u-a", EphemeralJobResult{Kind: "ocr"})
	now = now.Add(3 * time.Minute)
	if _, err := st.FetchAndDelete("u-a", expJob.JobID); !errors.Is(err, ErrJobNotFound) {
		t.Fatalf("job expirado por TTL debía devolver ErrJobNotFound")
	}
}
