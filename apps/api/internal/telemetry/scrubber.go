package telemetry

import (
	"crypto/sha256"
	"encoding/hex"
	"regexp"
	"strings"
)

const (
	MaxStackTraceBytes      = 4096
	MaxStackTraceLines      = 40
	MaxStackTraceLineLength = 240
	MaxScreenRouteLength    = 96
)

type piiRule struct {
	name    string
	pattern *regexp.Regexp
}

// piiRules implementa el scrubber secundario fail-closed en servidor (ADR 0007 §2.3.4).
// Si cualquier regla coincide, el reporte completo se rechaza con 400 Bad Request
// sin persistir ni registrar el contenido rechazado en logs.
var piiRules = []piiRule{
	{
		name:    "email",
		pattern: regexp.MustCompile(`(?i)[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}`),
	},
	{
		name:    "jwt_or_bearer",
		pattern: regexp.MustCompile(`(?i)(bearer\s+[a-z0-9\-._~+/]+=*|eyj[a-z0-9_\-]{8,}\.eyj[a-z0-9_\-]{8,})`),
	},
	{
		name:    "secret_or_pragma",
		pattern: regexp.MustCompile(`(?i)(pragma\s+key|password\s*[:=]|refresh_token\s*[:=]|access_token\s*[:=]|authorization\s*[:=])`),
	},
	{
		name:    "national_id",
		pattern: regexp.MustCompile(`(?i)(\b[vejg][-\s.]?\d{6,9}\b|\b(?:c\.?i\.?|cedula|cédula|dni|curp|nit|rif)\s*[:#-]?\s*[a-z0-9.\-]{6,15})`),
	},
	{
		name:    "phone",
		pattern: regexp.MustCompile(`(\+\d{1,3}[\s.\-]?\(?\d{2,4}\)?[\s.\-]?\d{3,4}[\s.\-]?\d{3,4}|\b0(?:412|414|416|424|426|2\d{2})[\s.\-]?\d{3}[\s.\-]?\d{4}\b|\b\d{3}[\s.\-]\d{3}[\s.\-]\d{4}\b)`),
	},
	{
		name:    "local_path",
		pattern: regexp.MustCompile(`(?i)(/data/user/|/data/data/|/storage/emulated/|/sdcard/|/users/[^/\s]+|/home/[^/\s]+|[a-z]:\\users\\|file:///)`),
	},
	{
		name:    "sql_or_clinical_text",
		pattern: regexp.MustCompile(`(?i)(\bselect\s+.+\s+from\b|\binsert\s+into\b|\bupdate\s+\w+\s+set\b|\bdelete\s+from\b|\bpaciente\s*[:\-]|\bhistoria\s+cl[ií]nica\b|\bdr\.?\s+[A-ZÁÉÍÓÚÑ]|\bdra\.?\s+[A-ZÁÉÍÓÚÑ])`),
	},
}

var (
	screenRoutePattern = regexp.MustCompile(`^/[a-z0-9_/:.\-]{0,95}$`)
	uuidInRoutePattern = regexp.MustCompile(`(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}`)
	longNumSegment     = regexp.MustCompile(`/\d{4,}(/|$)`)

	// Formatos estrictos de frames técnicos sanitizados (Dart/Flutter y Android/JVM).
	dartFramePattern = regexp.MustCompile(
		`^#\d{1,3}\s+[A-Za-z0-9_<>.$\s/]+\((?:package:[A-Za-z0-9_./\-]+|dart:[A-Za-z0-9_./\-]+)(?::\d+(?::\d+)?)?\)$`,
	)
	dartAsyncGapPattern = regexp.MustCompile(`^<asynchronous suspension>$`)
	jvmFramePattern     = regexp.MustCompile(
		`^at\s+[A-Za-z0-9_$.<>]+\([A-Za-z0-9_.\-]+\.(?:kt|java):\d+\)|^at\s+[A-Za-z0-9_$.<>]+\((?:Native Method|Unknown Source)\)$`,
	)
	causedByClassOnly = regexp.MustCompile(`^Caused by:\s+[A-Za-z_][A-Za-z0-9_.$]{0,95}$`)
)

// ContainsPIIOrSensitive escanea [input] buscando patrones de PII, secretos,
// rutas locales o fragmentos clínicos/SQL.
func ContainsPIIOrSensitive(input string) (string, bool) {
	if input == "" {
		return "", false
	}
	for _, r := range piiRules {
		if r.pattern.MatchString(input) {
			return r.name, true
		}
	}
	return "", false
}

// ValidateScreenRoute valida que la ruta siga un patrón sin IDs ni query strings
// (ej. `/notes/:id`, `/templates/:id/edit`).
func ValidateScreenRoute(route string) error {
	trimmed := strings.TrimSpace(route)
	if trimmed == "" || len(trimmed) > MaxScreenRouteLength {
		return newValidationError("invalid_screen_route", "screen_route inválido")
	}
	if strings.ContainsAny(trimmed, "?#& \t\r\n") {
		return newValidationError("invalid_screen_route", "screen_route no puede contener query strings ni espacios")
	}
	if !screenRoutePattern.MatchString(trimmed) {
		return newValidationError("invalid_screen_route", "screen_route no cumple el formato permitido")
	}
	if uuidInRoutePattern.MatchString(trimmed) || longNumSegment.MatchString(trimmed) {
		return newValidationError("pii_detected", "screen_route no puede contener identificadores literales")
	}
	if _, found := ContainsPIIOrSensitive(trimmed); found {
		return newValidationError("pii_detected", "screen_route rechazado por política PII-free")
	}
	return nil
}

// ValidateStackTrace valida que el stack trace contenga únicamente frames técnicos
// sanitizados (sin exception.message crudo, prosa libre, rutas locales ni PII).
func ValidateStackTrace(trace string) error {
	if len(trace) == 0 {
		return newValidationError("invalid_stack_trace", "stack_trace requerido")
	}
	if len(trace) > MaxStackTraceBytes {
		return newValidationError("invalid_stack_trace", "stack_trace excede el tamaño máximo permitido")
	}
	if _, found := ContainsPIIOrSensitive(trace); found {
		return newValidationError("pii_detected", "stack_trace rechazado por política PII-free")
	}

	normalized := strings.ReplaceAll(trace, "\r\n", "\n")
	lines := strings.Split(normalized, "\n")
	nonEmpty := 0
	for _, rawLine := range lines {
		line := strings.TrimSpace(rawLine)
		if line == "" {
			continue
		}
		nonEmpty++
		if nonEmpty > MaxStackTraceLines {
			return newValidationError("invalid_stack_trace", "stack_trace excede el máximo de frames")
		}
		if len(line) > MaxStackTraceLineLength {
			return newValidationError("invalid_stack_trace", "un frame de stack_trace excede la longitud máxima")
		}
		if !isAllowedStackFrame(line) {
			return newValidationError("invalid_stack_trace", "stack_trace debe contener solo frames técnicos sanitizados")
		}
	}
	if nonEmpty == 0 {
		return newValidationError("invalid_stack_trace", "stack_trace requerido")
	}
	return nil
}

func isAllowedStackFrame(line string) bool {
	return dartFramePattern.MatchString(line) ||
		dartAsyncGapPattern.MatchString(line) ||
		jvmFramePattern.MatchString(line) ||
		causedByClassOnly.MatchString(line)
}

// ComputeErrorFingerprint genera una huella determinista sin PII para agrupar
// errores equivalentes en el panel de métricas (#35).
func ComputeErrorFingerprint(errorCode, exceptionType, stackTrace string) string {
	normalized := strings.ReplaceAll(stackTrace, "\r\n", "\n")
	lines := strings.Split(normalized, "\n")
	topFrames := make([]string, 0, 3)
	for _, rawLine := range lines {
		line := strings.TrimSpace(rawLine)
		if line == "" || dartAsyncGapPattern.MatchString(line) {
			continue
		}
		topFrames = append(topFrames, line)
		if len(topFrames) == 3 {
			break
		}
	}
	sum := sha256.Sum256([]byte(errorCode + "|" + exceptionType + "|" + strings.Join(topFrames, "\n")))
	return hex.EncodeToString(sum[:16])
}
