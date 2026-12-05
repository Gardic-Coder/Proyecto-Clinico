package telemetry

import (
	"regexp"
	"strings"
)

const maxLogDetailRunes = 512

// Reglas adicionales que solo se aplican a logs técnicos. No se usan en la
// validación de telemetría para no cambiar el contrato de esos endpoints.
var logOnlyRules = []piiRule{
	{
		name:    "url",
		pattern: regexp.MustCompile(`(?i)https?://[^\s"']+`),
	},
	{
		name:    "ip",
		pattern: regexp.MustCompile(`\b(?:\d{1,3}\.){3}\d{1,3}(?::\d{2,5})?\b`),
	},
	{
		name:    "host_port",
		pattern: regexp.MustCompile(`(?i)\b(?:localhost|[a-z][a-z0-9-]*\.[a-z]{2,}|[a-z][a-z0-9-]*):\d{2,5}\b`),
	},
	{
		name:    "tmp_path",
		pattern: regexp.MustCompile(`(?i)(?:/tmp/|/var/tmp/)[^\s"']+`),
	},
	{
		name:    "clinical_name",
		pattern: regexp.MustCompile(`(?i)\b(?:paciente|dr\.?|dra\.?)\s+[a-záéíóúñ][a-záéíóúñ]+(?:\s+[a-záéíóúñ][a-záéíóúñ]+)?`),
	},
}

// SanitizeForLog elimina PII, secretos, rutas locales, URLs, hosts e IPs de un
// detalle técnico antes de escribirlo en logs. Además colapsa saltos de línea
// para evitar inyección de logs y limita el tamaño.
func SanitizeForLog(input string) string {
	if input == "" {
		return ""
	}

	out := input
	for _, rule := range piiRules {
		out = rule.pattern.ReplaceAllString(out, "[REDACTED:"+rule.name+"]")
	}
	for _, rule := range logOnlyRules {
		out = rule.pattern.ReplaceAllString(out, "[REDACTED:"+rule.name+"]")
	}

	out = strings.Join(strings.Fields(out), " ")
	runes := []rune(out)
	if len(runes) > maxLogDetailRunes {
		out = string(runes[:maxLogDetailRunes]) + "…"
	}
	return out
}
