package uploads

import (
	"testing"

	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
)

func TestDetectValidFormats(t *testing.T) {
	cases := []struct {
		name   string
		kind   domain.JobKind
		ext    string
		prefix []byte
		want   string
	}{
		{"jpeg", domain.KindOCR, "jpg", []byte{0xFF, 0xD8, 0xFF, 0xE0}, "image/jpeg"},
		{"png", domain.KindOCR, "png", []byte("\x89PNG\r\n\x1a\n"), "image/png"},
		{"webp", domain.KindOCR, "webp", []byte("RIFF0000WEBP"), "image/webp"},
		{"bmp", domain.KindOCR, "bmp", []byte("BM0000"), "image/bmp"},
		{"tiff little", domain.KindOCR, "tif", []byte("II*\x00"), "image/tiff"},
		{"tiff big", domain.KindOCR, "tiff", []byte("MM\x00*"), "image/tiff"},
		{"wav", domain.KindASR, "wav", []byte("RIFF0000WAVE"), "audio/wav"},
		{"mp3 id3", domain.KindASR, "mp3", []byte("ID3\x04"), "audio/mpeg"},
		{"mp3 frame", domain.KindASR, "mp3", []byte{0xFF, 0xFB}, "audio/mpeg"},
		{"m4a", domain.KindASR, "m4a", []byte("\x00\x00\x00\x18ftypM4A "), "audio/mp4"},
		{"mp4", domain.KindASR, "mp4", []byte("\x00\x00\x00\x18ftypisom"), "audio/mp4"},
		{"ogg", domain.KindASR, "ogg", []byte("OggS"), "audio/ogg"},
		{"opus", domain.KindASR, "opus", []byte("OggS"), "audio/ogg"},
		{"webm", domain.KindASR, "webm", []byte("\x1aE\xdf\xa3"), "audio/webm"},
		{"flac", domain.KindASR, "flac", []byte("fLaC"), "audio/flac"},
		{"aac", domain.KindASR, "aac", []byte{0xFF, 0xF1}, "audio/aac"},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, err := Detect(tc.kind, tc.ext, tc.prefix)
			if err != nil {
				t.Fatalf("Detect: %v", err)
			}
			if got.MIME != tc.want {
				t.Fatalf("MIME = %q, quiero %q", got.MIME, tc.want)
			}
			if got.Ext != tc.ext {
				t.Fatalf("Ext = %q, quiero %q", got.Ext, tc.ext)
			}
		})
	}
}

func TestDetectRejectsMismatch(t *testing.T) {
	png := []byte("\x89PNG\r\n\x1a\n")
	if _, err := Detect(domain.KindOCR, "jpg", png); err != ErrMismatch {
		t.Fatalf("err = %v, quiero ErrMismatch", err)
	}
	jpeg := []byte{0xFF, 0xD8, 0xFF, 0xE0}
	if _, err := Detect(domain.KindOCR, "png", jpeg); err != ErrMismatch {
		t.Fatalf("err = %v, quiero ErrMismatch", err)
	}
	if _, err := Detect(domain.KindASR, "wav", png); err != ErrUnsupported {
		t.Fatalf("err = %v, quiero ErrUnsupported", err)
	}
}

func TestDetectRejectsUnknownAndTruncated(t *testing.T) {
	cases := [][]byte{
		nil,
		[]byte("PK\x03\x04"),
		[]byte("GIF89a"),
		[]byte{0xFF},
		[]byte("\x89PNG\r\n"),
	}
	for _, prefix := range cases {
		if _, err := Detect(domain.KindOCR, "png", prefix); err == nil {
			t.Fatalf("prefix %q debía fallar", string(prefix))
		}
	}
}

func TestExtensionAllowed(t *testing.T) {
	if !ExtensionAllowed(domain.KindOCR, ".JPG") {
		t.Fatal("jpg debía permitirse")
	}
	if ExtensionAllowed(domain.KindOCR, "zip") {
		t.Fatal("zip no debía permitirse")
	}
	if ExtensionAllowed(domain.KindASR, "png") {
		t.Fatal("png no debía permitirse para ASR")
	}
}

func TestDetectPolyglotPrefixKeepsFirstFormat(t *testing.T) {
	// Un PNG con un ZIP anexado sigue detectándose como PNG. La defensa
	// definitiva es decodificar a píxeles en el servicio IA, que descarta el
	// payload anexado.
	prefix := append([]byte("\x89PNG\r\n\x1a\n"), []byte("PK\x03\x04 payload")...)
	got, err := Detect(domain.KindOCR, "png", prefix)
	if err != nil {
		t.Fatalf("Detect: %v", err)
	}
	if got.MIME != "image/png" {
		t.Fatalf("MIME = %q", got.MIME)
	}
}

func FuzzDetect(f *testing.F) {
	f.Add(string(domain.KindOCR), "png", []byte("\x89PNG\r\n\x1a\n"))
	f.Add(string(domain.KindASR), "wav", []byte("RIFF0000WAVE"))
	f.Add(string(domain.KindOCR), "jpg", []byte{0xFF, 0xD8, 0xFF})
	f.Add(string(domain.KindASR), "mp3", []byte("ID3"))
	f.Fuzz(func(t *testing.T, kind string, ext string, prefix []byte) {
		got, err := Detect(domain.JobKind(kind), ext, prefix)
		if err != nil {
			return
		}
		if got.MIME == "" || got.Ext == "" {
			t.Fatalf("resultado incompleto: %+v", got)
		}
	})
}
