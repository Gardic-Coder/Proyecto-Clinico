package jobopts

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"

	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
)

const maxOptionsBytes = 4096

var ErrInvalid = errors.New("opciones de job inválidas")

type OCROptions struct {
	Lang       string `json:"lang"`
	PSM        int    `json:"psm"`
	Engine     string `json:"engine"`
	Preprocess string `json:"preprocess"`
}

type ocrInput struct {
	Lang       *string `json:"lang"`
	PSM        *int    `json:"psm"`
	Engine     *string `json:"engine"`
	Preprocess *string `json:"preprocess"`
}

var (
	allowedLangs      = map[string]struct{}{"spa": {}, "eng": {}, "spa+eng": {}}
	allowedPSM        = map[int]struct{}{3: {}, 4: {}, 6: {}, 11: {}, 12: {}, 13: {}}
	allowedEngines    = map[string]struct{}{"": {}, "rapidocr": {}, "tesseract": {}}
	allowedPreprocess = map[string]struct{}{
		"auto": {}, "none": {}, "binary": {}, "contrast": {},
	}
)

// Parse valida y canonicaliza las opciones del job. ASR no admite opciones.
func Parse(kind domain.JobKind, raw string) (json.RawMessage, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		raw = "{}"
	}
	if len(raw) > maxOptionsBytes {
		return nil, fmt.Errorf("%w: demasiado grandes", ErrInvalid)
	}

	switch kind {
	case domain.KindOCR:
		opts, err := parseOCR([]byte(raw))
		if err != nil {
			return nil, err
		}
		out, err := json.Marshal(opts)
		if err != nil {
			return nil, fmt.Errorf("%w: no se pudo serializar", ErrInvalid)
		}
		return out, nil
	case domain.KindASR:
		if err := decodeStrict([]byte(raw), &struct{}{}); err != nil {
			return nil, fmt.Errorf("%w: ASR no admite opciones", ErrInvalid)
		}
		return json.RawMessage(`{}`), nil
	default:
		return nil, fmt.Errorf("%w: kind no soportado", ErrInvalid)
	}
}

// ParseOCR parsea opciones ya canonicalizadas por Parse.
func ParseOCR(raw json.RawMessage) (OCROptions, error) {
	if len(raw) == 0 {
		raw = json.RawMessage(`{}`)
	}
	return parseOCR(raw)
}

func parseOCR(raw []byte) (OCROptions, error) {
	var in ocrInput
	if err := decodeStrict(raw, &in); err != nil {
		return OCROptions{}, fmt.Errorf("%w: %v", ErrInvalid, err)
	}

	opts := OCROptions{
		Lang:       "spa+eng",
		PSM:        6,
		Preprocess: "auto",
	}
	if in.Lang != nil {
		opts.Lang = strings.ToLower(strings.TrimSpace(*in.Lang))
	}
	if in.PSM != nil {
		opts.PSM = *in.PSM
	}
	if in.Engine != nil {
		opts.Engine = strings.ToLower(strings.TrimSpace(*in.Engine))
	}
	if in.Preprocess != nil {
		opts.Preprocess = strings.ToLower(strings.TrimSpace(*in.Preprocess))
	}

	if _, ok := allowedLangs[opts.Lang]; !ok {
		return OCROptions{}, fmt.Errorf("%w: lang no permitido", ErrInvalid)
	}
	if _, ok := allowedPSM[opts.PSM]; !ok {
		return OCROptions{}, fmt.Errorf("%w: psm no permitido", ErrInvalid)
	}
	if _, ok := allowedEngines[opts.Engine]; !ok {
		return OCROptions{}, fmt.Errorf("%w: engine no permitido", ErrInvalid)
	}
	if _, ok := allowedPreprocess[opts.Preprocess]; !ok {
		return OCROptions{}, fmt.Errorf("%w: preprocess no permitido", ErrInvalid)
	}
	if opts.Preprocess == "binary" && opts.Engine != "tesseract" {
		return OCROptions{}, fmt.Errorf("%w: preprocess binary requiere tesseract", ErrInvalid)
	}
	return opts, nil
}

func decodeStrict(raw []byte, dst any) error {
	dec := json.NewDecoder(strings.NewReader(string(raw)))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return err
	}
	var trailing any
	if err := dec.Decode(&trailing); !errors.Is(err, io.EOF) {
		return errors.New("datos extra")
	}
	return nil
}
