package uploads

import (
	"errors"
	"strings"

	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
)

var (
	ErrUnsupported = errors.New("tipo de archivo no permitido")
	ErrMismatch    = errors.New("la extensión no coincide con el contenido")
)

// Detected es el tipo canónico derivado del contenido, nunca del cliente.
type Detected struct {
	MIME string
	Ext  string
}

type format struct {
	kind  domain.JobKind
	mime  string
	exts  []string
	match func([]byte) bool
}

var formats = []format{
	{domain.KindOCR, "image/jpeg", []string{"jpg", "jpeg"}, isJPEG},
	{domain.KindOCR, "image/png", []string{"png"}, isPNG},
	{domain.KindOCR, "image/webp", []string{"webp"}, isWebP},
	{domain.KindOCR, "image/bmp", []string{"bmp"}, isBMP},
	{domain.KindOCR, "image/tiff", []string{"tif", "tiff"}, isTIFF},
	{domain.KindASR, "audio/wav", []string{"wav"}, isWAV},
	{domain.KindASR, "audio/mpeg", []string{"mp3"}, isMP3},
	{domain.KindASR, "audio/mp4", []string{"m4a", "mp4"}, isMP4Audio},
	{domain.KindASR, "audio/ogg", []string{"ogg", "oga", "opus"}, isOgg},
	{domain.KindASR, "audio/webm", []string{"webm"}, isWebM},
	{domain.KindASR, "audio/flac", []string{"flac"}, isFLAC},
	{domain.KindASR, "audio/aac", []string{"aac"}, isAAC},
}

// ExtensionAllowed valida la extensión sin leer el contenido. La comprobación
// definitiva es Detect.
func ExtensionAllowed(kind domain.JobKind, ext string) bool {
	ext = normalizeExt(ext)
	for _, f := range formats {
		if f.kind != kind {
			continue
		}
		for _, candidate := range f.exts {
			if candidate == ext {
				return true
			}
		}
	}
	return false
}

// Detect identifica el formato por magic bytes y exige que coincida con la
// extensión declarada. Devuelve MIME y extensión canónicos.
func Detect(kind domain.JobKind, ext string, prefix []byte) (Detected, error) {
	ext = normalizeExt(ext)
	if ext == "" {
		return Detected{}, ErrUnsupported
	}
	for _, f := range formats {
		if f.kind != kind || !f.match(prefix) {
			continue
		}
		for _, candidate := range f.exts {
			if candidate == ext {
				return Detected{MIME: f.mime, Ext: ext}, nil
			}
		}
		return Detected{}, ErrMismatch
	}
	return Detected{}, ErrUnsupported
}

func normalizeExt(ext string) string {
	return strings.ToLower(strings.TrimPrefix(strings.TrimSpace(ext), "."))
}

func hasPrefix(b []byte, prefix string) bool {
	if len(b) < len(prefix) {
		return false
	}
	return string(b[:len(prefix)]) == prefix
}

func isJPEG(b []byte) bool {
	return len(b) >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF
}

func isPNG(b []byte) bool {
	return hasPrefix(b, "\x89PNG\r\n\x1a\n")
}

func isWebP(b []byte) bool {
	return len(b) >= 12 && string(b[0:4]) == "RIFF" && string(b[8:12]) == "WEBP"
}

func isBMP(b []byte) bool {
	return hasPrefix(b, "BM")
}

func isTIFF(b []byte) bool {
	return hasPrefix(b, "II*\x00") || hasPrefix(b, "MM\x00*")
}

func isWAV(b []byte) bool {
	return len(b) >= 12 && string(b[0:4]) == "RIFF" && string(b[8:12]) == "WAVE"
}

func isMP3(b []byte) bool {
	if hasPrefix(b, "ID3") {
		return true
	}
	return len(b) >= 2 && b[0] == 0xFF && (b[1] == 0xE2 || b[1] == 0xE3 || b[1] == 0xF2 || b[1] == 0xF3 || b[1] == 0xFB)
}

func isMP4Audio(b []byte) bool {
	if len(b) < 12 || string(b[4:8]) != "ftyp" {
		return false
	}
	brand := string(b[8:12])
	switch brand {
	case "M4A ", "M4B ", "M4P ", "mp41", "mp42", "isom", "iso2", "dash", "MSNV":
		return true
	default:
		return false
	}
}

func isOgg(b []byte) bool {
	return hasPrefix(b, "OggS")
}

func isWebM(b []byte) bool {
	return hasPrefix(b, "\x1aE\xdf\xa3")
}

func isFLAC(b []byte) bool {
	return hasPrefix(b, "fLaC")
}

func isAAC(b []byte) bool {
	return len(b) >= 2 && b[0] == 0xFF && (b[1]&0xF6) == 0xF0
}
