package piigateway

import (
	"context"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strings"
)

var (
	// ErrPIIDetected indica que el texto recibido contenía PII residual sin seudonimizar.
	ErrPIIDetected = errors.New("pii_detected")
	// ErrVerificationUnavailable indica fallo del verificador (comportamiento fail-closed).
	ErrVerificationUnavailable = errors.New("pii_verification_unavailable")
)

// EntityCount resume la cantidad de detecciones por categoría sin incluir texto crudo.
type EntityCount struct {
	Type  string `json:"type"`
	Count int    `json:"count"`
}

// ResidualPIIError encapsula las categorías detectadas sin exponer nunca el texto original.
type ResidualPIIError struct {
	Entities []EntityCount
}

func (e *ResidualPIIError) Error() string {
	types := make([]string, 0, len(e.Entities))
	for _, ent := range e.Entities {
		types = append(types, fmt.Sprintf("%s:%d", ent.Type, ent.Count))
	}
	return fmt.Sprintf("%s (%s)", ErrPIIDetected.Error(), strings.Join(types, ","))
}

func (e *ResidualPIIError) Unwrap() error {
	return ErrPIIDetected
}

// VerificationResult contiene únicamente metadatos sin PII del texto validado.
type VerificationResult struct {
	TokenCount int
}

// ExtraVerifier permite enchufar una verificación adicional (p. ej. DeID remoto).
// Si devuelve un error distinto de nil, el gateway falla cerrado (fail-closed).
type ExtraVerifier func(ctx context.Context, text string) ([]EntityCount, error)

// Patrones alineados con packages/contracts/schemas/pii-tokens.v1.schema.json y ADR 0019.
var (
	canonicalTokenRe = regexp.MustCompile(`\[(?:PACIENTE|DOC|TEL|EMAIL|DIRECCION|FECHA|ORG)_[1-9][0-9]*\]|\[REDACTED_(?:PACIENTE|DOC|TEL|EMAIL|DIRECCION|FECHA|ORG|DATO)\]`)

	emailRe = regexp.MustCompile(`(?i)\b[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}\b`)
	docRe   = regexp.MustCompile(`(?i)(?:\b[vejg]-\d{6,9}\b|\b(?:c\.?i\.?|c[eé]dula|dni|pasaporte|hc)\s*#?:?\s*[vejg]?-?\d{5,10}\b)`)
	telRe   = regexp.MustCompile(`(?:\+\d{1,3}[\s.\-]?)?(?:\(?\d{3,4}\)?[\s.\-])\d{3}[\s.\-]\d{4}\b|\+\d{10,13}\b`)
	dateRe  = regexp.MustCompile(`\b(?:\d{1,2}[/\-]\d{1,2}[/\-]\d{2,4}|\d{4}-\d{2}-\d{2})\b`)
	// Nombres propios introducidos explícitamente tras "Paciente", "Sr.", "Sra.", "Dr.", "Dra.".
	personIntroRe = regexp.MustCompile(`(?:\b[Pp]aciente|\b[Ss]ra?\.?|\b[Dd]ra?\.?)\s+[A-ZÁÉÍÓÚÑ][a-záéíóúñ]{2,}(?:\s+[A-ZÁÉÍÓÚÑ][a-záéíóúñ]{2,})+`)
	addressRe     = regexp.MustCompile(`(?i)\b(?:av\.?|avenida|calle|urb\.?|urbanizaci[oó]n|carrera|edificio)\s+[a-záéíóúñ0-9][^\n,;.]{3,50}`)
)

// Gateway verifica que el texto entrante para IA de servidor esté seudonimizado
// y bloquea peticiones con PII residual o fallos de verificación (fail-closed, #229).
type Gateway struct {
	extra ExtraVerifier
}

// New crea un gateway con verificación determinista local y verificador extra opcional.
func New(extra ExtraVerifier) *Gateway {
	return &Gateway{extra: extra}
}

// VerifyPseudonymized comprueba que el texto no contenga PII evidente.
// Nunca devuelve ni registra los valores originales detectados.
func (g *Gateway) VerifyPseudonymized(ctx context.Context, text string) (VerificationResult, error) {
	if strings.TrimSpace(text) == "" {
		return VerificationResult{}, nil
	}

	tokens := canonicalTokenRe.FindAllString(text, -1)
	// Se sustituyen los tokens canónicos por espacios antes de buscar PII residual.
	stripped := canonicalTokenRe.ReplaceAllString(text, " ")

	counts := map[string]int{}
	addMatches := func(category string, re *regexp.Regexp) {
		if m := re.FindAllString(stripped, -1); len(m) > 0 {
			counts[category] += len(m)
		}
	}

	addMatches("EMAIL", emailRe)
	addMatches("DOC", docRe)
	addMatches("TEL", telRe)
	addMatches("FECHA", dateRe)
	addMatches("PACIENTE", personIntroRe)
	addMatches("DIRECCION", addressRe)

	if g != nil && g.extra != nil {
		extraEntities, err := g.extra(ctx, stripped)
		if err != nil {
			// Fail-closed: si la segunda puerta falla, se rechaza la petición.
			return VerificationResult{}, fmt.Errorf("%w: verificador adicional no disponible", ErrVerificationUnavailable)
		}
		for _, ent := range extraEntities {
			if ent.Count > 0 && strings.TrimSpace(ent.Type) != "" {
				counts[strings.ToUpper(strings.TrimSpace(ent.Type))] += ent.Count
			}
		}
	}

	if len(counts) > 0 {
		entities := make([]EntityCount, 0, len(counts))
		for k, v := range counts {
			entities = append(entities, EntityCount{Type: k, Count: v})
		}
		sort.Slice(entities, func(i, j int) bool { return entities[i].Type < entities[j].Type })
		return VerificationResult{}, &ResidualPIIError{Entities: entities}
	}

	return VerificationResult{TokenCount: len(tokens)}, nil
}
