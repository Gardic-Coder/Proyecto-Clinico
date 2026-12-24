package telemetry

import (
	"encoding/json"
	"math"
	"regexp"
	"strings"
	"time"

	"github.com/google/uuid"
)

const (
	MaxEventsPerBatch = 50
	MaxEventAge       = 30 * 24 * time.Hour
	MaxFutureSkew     = 15 * time.Minute
)

var (
	semverPattern        = regexp.MustCompile(`^\d+\.\d+\.\d+(?:-[A-Za-z0-9.]+)?$`)
	osMajorPattern       = regexp.MustCompile(`^\d{1,3}$`)
	osVersionPattern     = regexp.MustCompile(`^\d{1,3}(?:\.\d{1,3}){0,2}$`)
	deviceModelPattern   = regexp.MustCompile(`^[A-Za-z0-9 _.\-]{1,64}$`)
	exceptionTypePattern = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_.$]{0,95}$`)
)

// ValidationError representa un fallo controlado de validación o política PII-free.
// Nunca incluye valores recibidos del cliente para evitar eco o fugas en logs.
type ValidationError struct {
	Code    string
	Message string
}

func (e *ValidationError) Error() string { return e.Code + ": " + e.Message }

func newValidationError(code, message string) *ValidationError {
	return &ValidationError{Code: code, Message: message}
}

// EventBatchRequest es el contrato de entrada de POST /v1/telemetry/events.
// Nota: `user_id` nunca se acepta en el JSON; se deriva exclusivamente del JWT.
type EventBatchRequest struct {
	Events []EventInput `json:"events"`
}

type EventInput struct {
	EventID     string         `json:"event_id"`
	EventName   string         `json:"event_name"`
	OccurredAt  string         `json:"occurred_at"`
	AppVersion  string         `json:"app_version"`
	BuildNumber int            `json:"build_number"`
	Platform    string         `json:"platform"`
	OSMajor     string         `json:"os_major"`
	RAMBucket   string         `json:"ram_bucket"`
	Properties  map[string]any `json:"properties,omitempty"`
}

// ValidatedEvent es la representación inmutable y validada lista para persistencia.
type ValidatedEvent struct {
	EventID     string
	EventName   string
	OccurredAt  time.Time
	AppVersion  string
	BuildNumber int
	Platform    string
	OSMajor     string
	RAMBucket   string
	Properties  []byte
}

// ErrorReportInput es el contrato de entrada de POST /v1/telemetry/errors.
// Nota: no existe campo `message` ni `user_id` en el contrato (ADR 0007 §2.1).
type ErrorReportInput struct {
	ErrorID       string `json:"error_id"`
	OccurredAt    string `json:"occurred_at"`
	AppVersion    string `json:"app_version"`
	BuildNumber   int    `json:"build_number"`
	OSVersion     string `json:"os_version"`
	DeviceModel   string `json:"device_model"`
	ScreenRoute   string `json:"screen_route"`
	ErrorCode     string `json:"error_code"`
	ExceptionType string `json:"exception_type"`
	StackTrace    string `json:"stack_trace"`
}

// ValidatedErrorReport es el reporte técnico validado y libre de PII listo para persistencia.
type ValidatedErrorReport struct {
	ErrorID       string
	OccurredAt    time.Time
	AppVersion    string
	BuildNumber   int
	OSVersion     string
	DeviceModel   string
	ScreenRoute   string
	ErrorCode     string
	ExceptionType string
	StackTrace    string
	Fingerprint   string
}

// ValidateEventBatch valida un lote de eventos de forma atómica (fail-closed).
func ValidateEventBatch(req EventBatchRequest, now time.Time) ([]ValidatedEvent, error) {
	if len(req.Events) == 0 {
		return nil, newValidationError("empty_batch", "events debe incluir al menos un evento")
	}
	if len(req.Events) > MaxEventsPerBatch {
		return nil, newValidationError("batch_too_large", "events excede el máximo de 50 elementos por solicitud")
	}

	out := make([]ValidatedEvent, 0, len(req.Events))
	for _, item := range req.Events {
		validated, err := ValidateEvent(item, now)
		if err != nil {
			return nil, err
		}
		out = append(out, validated)
	}
	return out, nil
}

// ValidateEvent valida un único evento contra el catálogo cerrado del ADR 0007.
func ValidateEvent(in EventInput, now time.Time) (ValidatedEvent, error) {
	id, err := parseStrictUUID(in.EventID)
	if err != nil {
		return ValidatedEvent{}, newValidationError("invalid_event_id", "event_id debe ser un UUID válido")
	}

	propSchema, ok := eventCatalog[in.EventName]
	if !ok {
		return ValidatedEvent{}, newValidationError("unknown_event_name", "event_name no pertenece al catálogo permitido")
	}

	occurredAt, err := parseBoundedTimestamp(in.OccurredAt, now)
	if err != nil {
		return ValidatedEvent{}, err
	}

	appVersion := strings.TrimSpace(in.AppVersion)
	if len(appVersion) > 32 || !semverPattern.MatchString(appVersion) {
		return ValidatedEvent{}, newValidationError("invalid_app_version", "app_version debe seguir formato SemVer")
	}
	if in.BuildNumber < 1 || in.BuildNumber > 100_000_000 {
		return ValidatedEvent{}, newValidationError("invalid_build_number", "build_number inválido")
	}

	platform := strings.TrimSpace(in.Platform)
	if _, ok := allowedPlatforms[platform]; !ok {
		return ValidatedEvent{}, newValidationError("invalid_platform", "platform debe ser android, ios o web")
	}

	osMajor := strings.TrimSpace(in.OSMajor)
	if !osMajorPattern.MatchString(osMajor) {
		return ValidatedEvent{}, newValidationError("invalid_os_major", "os_major debe ser numérico")
	}

	ramBucket := strings.TrimSpace(in.RAMBucket)
	if _, ok := allowedRAMBuckets[ramBucket]; !ok {
		return ValidatedEvent{}, newValidationError("invalid_ram_bucket", "ram_bucket inválido")
	}

	cleanProps, err := validateProperties(in.EventName, propSchema, in.Properties)
	if err != nil {
		return ValidatedEvent{}, err
	}
	propsJSON, err := json.Marshal(cleanProps)
	if err != nil {
		return ValidatedEvent{}, newValidationError("invalid_properties", "properties inválidas")
	}

	return ValidatedEvent{
		EventID:     id,
		EventName:   in.EventName,
		OccurredAt:  occurredAt,
		AppVersion:  appVersion,
		BuildNumber: in.BuildNumber,
		Platform:    platform,
		OSMajor:     osMajor,
		RAMBucket:   ramBucket,
		Properties:  propsJSON,
	}, nil
}

// ValidateErrorReport valida y audita contra PII un reporte técnico de error.
func ValidateErrorReport(in ErrorReportInput, now time.Time) (ValidatedErrorReport, error) {
	id, err := parseStrictUUID(in.ErrorID)
	if err != nil {
		return ValidatedErrorReport{}, newValidationError("invalid_error_id", "error_id debe ser un UUID válido")
	}

	occurredAt, err := parseBoundedTimestamp(in.OccurredAt, now)
	if err != nil {
		return ValidatedErrorReport{}, err
	}

	appVersion := strings.TrimSpace(in.AppVersion)
	if len(appVersion) > 32 || !semverPattern.MatchString(appVersion) {
		return ValidatedErrorReport{}, newValidationError("invalid_app_version", "app_version debe seguir formato SemVer")
	}
	if in.BuildNumber < 1 || in.BuildNumber > 100_000_000 {
		return ValidatedErrorReport{}, newValidationError("invalid_build_number", "build_number inválido")
	}

	osVersion := strings.TrimSpace(in.OSVersion)
	if len(osVersion) > 16 || !osVersionPattern.MatchString(osVersion) {
		return ValidatedErrorReport{}, newValidationError("invalid_os_version", "os_version inválido")
	}

	deviceModel := strings.TrimSpace(in.DeviceModel)
	if !deviceModelPattern.MatchString(deviceModel) {
		return ValidatedErrorReport{}, newValidationError("invalid_device_model", "device_model inválido")
	}
	if _, found := ContainsPIIOrSensitive(deviceModel); found {
		return ValidatedErrorReport{}, newValidationError("pii_detected", "device_model rechazado por política PII-free")
	}

	if err := ValidateScreenRoute(in.ScreenRoute); err != nil {
		return ValidatedErrorReport{}, err
	}

	errorCode := strings.TrimSpace(in.ErrorCode)
	if _, ok := allowedErrorCodes[errorCode]; !ok {
		return ValidatedErrorReport{}, newValidationError("unknown_error_code", "error_code no pertenece al catálogo permitido")
	}

	exceptionType := strings.TrimSpace(in.ExceptionType)
	if !exceptionTypePattern.MatchString(exceptionType) {
		return ValidatedErrorReport{}, newValidationError("invalid_exception_type", "exception_type debe ser solo el nombre de clase sin mensaje")
	}

	if err := ValidateStackTrace(in.StackTrace); err != nil {
		return ValidatedErrorReport{}, err
	}

	normalizedTrace := normalizeStackTrace(in.StackTrace)
	fingerprint := ComputeErrorFingerprint(errorCode, exceptionType, normalizedTrace)

	return ValidatedErrorReport{
		ErrorID:       id,
		OccurredAt:    occurredAt,
		AppVersion:    appVersion,
		BuildNumber:   in.BuildNumber,
		OSVersion:     osVersion,
		DeviceModel:   deviceModel,
		ScreenRoute:   strings.TrimSpace(in.ScreenRoute),
		ErrorCode:     errorCode,
		ExceptionType: exceptionType,
		StackTrace:    normalizedTrace,
		Fingerprint:   fingerprint,
	}, nil
}

func validateProperties(eventName string, schema map[string]propSpec, raw map[string]any) (map[string]any, error) {
	clean := make(map[string]any, len(raw))
	if len(raw) == 0 {
		return clean, nil
	}

	for key, val := range raw {
		if _, forbidden := forbiddenPropertyKeys[strings.ToLower(strings.TrimSpace(key))]; forbidden {
			return nil, newValidationError("forbidden_property", "propiedad prohibida por política PII-free")
		}
		spec, allowed := schema[key]
		if !allowed {
			return nil, newValidationError("unknown_property", "propiedad no permitida para este evento")
		}

		switch spec.kind {
		case propEnum:
			s, ok := val.(string)
			if !ok {
				return nil, newValidationError("invalid_property_type", "tipo de propiedad inválido")
			}
			if _, ok := spec.allowed[s]; !ok {
				return nil, newValidationError("invalid_property_value", "valor de propiedad fuera del enum permitido")
			}
			clean[key] = s

		case propBool:
			b, ok := val.(bool)
			if !ok {
				return nil, newValidationError("invalid_property_type", "tipo de propiedad inválido")
			}
			clean[key] = b

		case propIntRange:
			n, ok := extractExactInt(val)
			if !ok {
				return nil, newValidationError("invalid_property_type", "tipo de propiedad inválido")
			}
			if n < spec.minInt || n > spec.maxInt {
				return nil, newValidationError("invalid_property_range", "valor numérico fuera del rango permitido")
			}
			clean[key] = n

		case propOfficialSlug:
			s, ok := val.(string)
			if !ok {
				return nil, newValidationError("invalid_property_type", "tipo de propiedad inválido")
			}
			if !spec.slugRegexp.MatchString(s) {
				return nil, newValidationError("invalid_property_value", "identificador de catálogo inválido")
			}
			if _, found := ContainsPIIOrSensitive(s); found {
				return nil, newValidationError("pii_detected", "propiedad rechazada por política PII-free")
			}
			clean[key] = s
		}
	}

	// Regla semántica adicional: en calculadoras personalizadas del usuario,
	// `calculator_id` solo puede ser el literal "custom" para nunca filtrar
	// nombres o títulos elegidos por el usuario (ADR 0007 §2.1).
	if eventName == "calculator_opened" || eventName == "calculator_computed" {
		if origin, _ := clean["calculator_origin"].(string); origin == "user" {
			if id, hasID := clean["calculator_id"].(string); hasID && id != "custom" {
				return nil, newValidationError(
					"pii_detected",
					"calculator_id debe ser 'custom' para calculadoras creadas por el usuario",
				)
			}
		}
	}

	return clean, nil
}

func extractExactInt(val any) (int, bool) {
	switch v := val.(type) {
	case int:
		return v, true
	case int64:
		return int(v), true
	case float64:
		if math.IsNaN(v) || math.IsInf(v, 0) || math.Trunc(v) != v {
			return 0, false
		}
		if v < math.MinInt32 || v > math.MaxInt32 {
			return 0, false
		}
		return int(v), true
	case json.Number:
		i, err := v.Int64()
		if err != nil || i < math.MinInt32 || i > math.MaxInt32 {
			return 0, false
		}
		return int(i), true
	default:
		return 0, false
	}
}

func parseStrictUUID(raw string) (string, error) {
	trimmed := strings.TrimSpace(raw)
	if len(trimmed) != 36 {
		return "", newValidationError("invalid_uuid", "UUID inválido")
	}
	parsed, err := uuid.Parse(trimmed)
	if err != nil {
		return "", err
	}
	return parsed.String(), nil
}

func parseBoundedTimestamp(raw string, now time.Time) (time.Time, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return time.Time{}, newValidationError("invalid_timestamp", "occurred_at requerido en RFC 3339")
	}
	ts, err := time.Parse(time.RFC3339Nano, trimmed)
	if err != nil {
		return time.Time{}, newValidationError("invalid_timestamp", "occurred_at debe estar en formato RFC 3339")
	}
	tsUTC := ts.UTC()
	nowUTC := now.UTC()
	if tsUTC.After(nowUTC.Add(MaxFutureSkew)) {
		return time.Time{}, newValidationError("invalid_timestamp", "occurred_at demasiado adelantado")
	}
	if tsUTC.Before(nowUTC.Add(-MaxEventAge)) {
		return time.Time{}, newValidationError("invalid_timestamp", "occurred_at fuera de la ventana de 30 días")
	}
	return tsUTC, nil
}

func normalizeStackTrace(trace string) string {
	normalized := strings.ReplaceAll(trace, "\r\n", "\n")
	lines := strings.Split(normalized, "\n")
	cleaned := make([]string, 0, len(lines))
	for _, raw := range lines {
		line := strings.TrimSpace(raw)
		if line != "" {
			cleaned = append(cleaned, line)
		}
	}
	return strings.Join(cleaned, "\n")
}
