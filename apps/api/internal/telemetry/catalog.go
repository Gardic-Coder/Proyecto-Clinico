package telemetry

import "regexp"

// propKind define el tipo estricto permitido para cada clave de `properties`.
// No existe un tipo "free text" — cualquier string debe pertenecer a un enum
// cerrado o a un slug oficial validado.
type propKind uint8

const (
	propEnum propKind = iota + 1
	propBool
	propIntRange
	propOfficialSlug
)

type propSpec struct {
	kind       propKind
	allowed    map[string]struct{}
	minInt     int
	maxInt     int
	slugRegexp *regexp.Regexp
}

func enumSet(values ...string) map[string]struct{} {
	m := make(map[string]struct{}, len(values))
	for _, v := range values {
		m[v] = struct{}{}
	}
	return m
}

func enumProp(values ...string) propSpec {
	return propSpec{kind: propEnum, allowed: enumSet(values...)}
}

func boolProp() propSpec {
	return propSpec{kind: propBool}
}

func intRangeProp(minV, maxV int) propSpec {
	return propSpec{kind: propIntRange, minInt: minV, maxInt: maxV}
}

var officialSlugPattern = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{1,39}$`)

func officialSlugProp() propSpec {
	return propSpec{kind: propOfficialSlug, slugRegexp: officialSlugPattern}
}

var (
	allowedPlatforms = enumSet("android", "ios", "web")

	allowedRAMBuckets = enumSet(
		"lt_4gb",
		"4_6gb",
		"6_8gb",
		"8_12gb",
		"gt_12gb",
		"unknown",
	)

	durationBucketSpec = enumProp("lt_500ms", "500ms_2s", "2s_5s", "gt_5s")
	notesCountSpec     = enumProp("0", "1_10", "11_50", "51_200", "gt_200")
	templateOriginSpec = enumProp("seed", "user")
	seedSlugSpec       = enumProp("soap", "evolucion", "ingreso", "custom")
	aiEngineSpec       = enumProp("whisper_local", "mlkit_ocr", "heuristic_mapper", "ml_extractor")

	// forbiddenPropertyKeys refuerza la defensa en profundidad frente a claves
	// propensas a filtrar PII o texto clínico libre (ADR 0007 §2.4).
	forbiddenPropertyKeys = enumSet(
		"text", "note", "notes", "content", "message", "title", "name",
		"patient", "patient_name", "email", "phone", "cedula", "dni",
		"metadata", "query", "search", "result", "value", "values",
		"filename", "file_path", "path", "body", "payload", "raw",
		"stack_trace", "exception_message", "user_id", "ip",
	)

	// eventCatalog define el catálogo cerrado de 19 eventos del ADR 0007 §2.2
	// junto con el esquema exacto de propiedades permitidas para cada uno.
	eventCatalog = map[string]map[string]propSpec{
		// Ciclo de vida y privacidad
		"app_opened": {
			"cold_start": boolProp(),
		},
		"onboarding_completed": {
			"usage_metrics_enabled": boolProp(),
			"crash_reports_enabled": boolProp(),
		},
		"privacy_settings_updated": {
			"usage_metrics_enabled":     boolProp(),
			"crash_reports_enabled":     boolProp(),
			"screen_protection_enabled": boolProp(),
		},

		// Notas
		"note_created": {
			"template_origin": templateOriginSpec,
			"seed_slug":       seedSlugSpec,
		},
		"note_saved": {
			"status":              enumProp("draft", "finalized"),
			"filled_fields_count": intRangeProp(0, 200),
			"template_origin":     templateOriginSpec,
		},
		"note_deleted": {
			"delete_mode": enumProp("soft", "hard"),
		},
		"note_exported_pdf": {
			"duration_bucket": durationBucketSpec,
			"success":         boolProp(),
			"page_count":      intRangeProp(1, 100),
		},
		"note_imported_pdf": {
			"duration_bucket": durationBucketSpec,
			"success":         boolProp(),
			"page_count":      intRangeProp(1, 100),
		},

		// Plantillas
		"template_created": {
			"source":       enumProp("blank", "duplicate_seed", "duplicate_user", "import_json"),
			"fields_count": intRangeProp(1, 200),
		},
		"template_version_created": {
			"fields_count": intRangeProp(1, 200),
		},
		"template_archived": {
			"has_notes": boolProp(),
		},

		// Calculadoras (nunca valores de entrada ni resultado clínico)
		"calculator_opened": {
			"calculator_origin": enumProp("official", "user"),
			"calculator_id":     officialSlugProp(),
		},
		"calculator_computed": {
			"calculator_origin": enumProp("official", "user"),
			"calculator_id":     officialSlugProp(),
			"duration_bucket":   durationBucketSpec,
			"success":           boolProp(),
		},

		// Almacenamiento local
		"backup_exported": {
			"duration_bucket":    durationBucketSpec,
			"success":            boolProp(),
			"notes_count_bucket": notesCountSpec,
		},
		"backup_restored": {
			"duration_bucket":    durationBucketSpec,
			"success":            boolProp(),
			"notes_count_bucket": notesCountSpec,
		},
		"local_data_wiped": {
			"trigger": enumProp("user_settings", "recovery_screen"),
		},

		// Personalización y pruebas beta
		"app_icon_selected": {
			"icon_id": enumProp("option_a", "option_b", "option_c"),
		},

		// IA on-device (Ola 3)
		"ai_asr_run": {
			"engine":          aiEngineSpec,
			"duration_bucket": durationBucketSpec,
			"success":         boolProp(),
		},
		"ai_ocr_run": {
			"engine":          aiEngineSpec,
			"duration_bucket": durationBucketSpec,
			"success":         boolProp(),
		},
		"ai_mapping_applied": {
			"engine":                 aiEngineSpec,
			"duration_bucket":        durationBucketSpec,
			"success":                boolProp(),
			"fields_accepted_count":  intRangeProp(0, 200),
			"fields_suggested_count": intRangeProp(0, 200),
		},
	}

	// allowedErrorCodes define el catálogo cerrado de códigos técnicos de fallo
	// permitidos en POST /v1/telemetry/errors (ADR 0007 §2.1 y §2.3.4).
	allowedErrorCodes = enumSet(
		// Almacenamiento local y Keystore
		"storage_decryption_failed",
		"storage_keystore_error",
		"storage_migration_failed",
		"storage_io_error",
		"storage_integrity_error",
		// Autenticación y red
		"auth_refresh_failed",
		"auth_session_expired",
		"network_timeout",
		"network_unreachable",
		"api_unexpected_status",
		// Dominio clínico local (sin datos del paciente)
		"template_validation_failed",
		"note_save_failed",
		"note_search_failed",
		"calculator_eval_failed",
		// PDF y backups portables
		"pdf_export_failed",
		"pdf_import_failed",
		"backup_export_failed",
		"backup_restore_failed",
		// IA on-device
		"ai_asr_failed",
		"ai_ocr_failed",
		"ai_mapping_failed",
		// UI y fallback controlado
		"ui_render_error",
		"unhandled_exception",
	)
)
