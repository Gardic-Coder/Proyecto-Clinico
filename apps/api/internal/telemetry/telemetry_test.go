package telemetry

import (
	"strings"
	"testing"
	"time"
)

var fixedNow = time.Date(2026, 4, 15, 14, 0, 0, 0, time.UTC)

func validEvent() EventInput {
	return EventInput{
		EventID:     "01950f3a-0000-7000-8000-000000000010",
		EventName:   "note_created",
		OccurredAt:  fixedNow.Add(-5 * time.Minute).Format(time.RFC3339),
		AppVersion:  "0.2.0",
		BuildNumber: 12,
		Platform:    "android",
		OSMajor:     "14",
		RAMBucket:   "8_12gb",
		Properties: map[string]any{
			"template_origin": "seed",
			"seed_slug":       "soap",
		},
	}
}

func validErrorReport() ErrorReportInput {
	return ErrorReportInput{
		ErrorID:       "01950f3a-0000-7000-8000-000000000020",
		OccurredAt:    fixedNow.Add(-2 * time.Minute).Format(time.RFC3339),
		AppVersion:    "0.2.0",
		BuildNumber:   12,
		OSVersion:     "14.0",
		DeviceModel:   "Pixel 8",
		ScreenRoute:   "/notes/:id",
		ErrorCode:     "storage_decryption_failed",
		ExceptionType: "DatabaseDecryptionException",
		StackTrace: strings.Join([]string{
			"#0      MedNexoDatabase.openFile (package:mednexo/storage/mednexo_database.dart:64:7)",
			"<asynchronous suspension>",
			"#1      LocalStorageController.initialize (package:mednexo/storage/local_storage_controller.dart:98:18)",
		}, "\n"),
	}
}

func TestValidateEventValidCases(t *testing.T) {
	ev, err := ValidateEvent(validEvent(), fixedNow)
	if err != nil {
		t.Fatalf("evento válido falló: %v", err)
	}
	if ev.EventName != "note_created" {
		t.Fatalf("event_name = %q", ev.EventName)
	}

	// Calculadora oficial permitida con slug.
	calcEv := validEvent()
	calcEv.EventID = "01950f3a-0000-7000-8000-000000000011"
	calcEv.EventName = "calculator_computed"
	calcEv.Properties = map[string]any{
		"calculator_origin": "official",
		"calculator_id":     "imc",
		"duration_bucket":   "lt_500ms",
		"success":           true,
	}
	if _, err := ValidateEvent(calcEv, fixedNow); err != nil {
		t.Fatalf("calculator_computed oficial falló: %v", err)
	}

	// Calculadora de usuario permitida solo con calculator_id="custom".
	userCalc := calcEv
	userCalc.EventID = "01950f3a-0000-7000-8000-000000000012"
	userCalc.Properties = map[string]any{
		"calculator_origin": "user",
		"calculator_id":     "custom",
		"duration_bucket":   "lt_500ms",
		"success":           true,
	}
	if _, err := ValidateEvent(userCalc, fixedNow); err != nil {
		t.Fatalf("calculator_computed usuario custom falló: %v", err)
	}
}

func TestValidateEventRejectsInvalidAndPII(t *testing.T) {
	cases := []struct {
		name   string
		mutate func(e *EventInput)
	}{
		{"uuid inválido", func(e *EventInput) { e.EventID = "not-a-uuid" }},
		{"evento fuera del catálogo", func(e *EventInput) { e.EventName = "custom_free_event" }},
		{"timestamp futuro", func(e *EventInput) { e.OccurredAt = fixedNow.Add(2 * time.Hour).Format(time.RFC3339) }},
		{"timestamp muy viejo", func(e *EventInput) { e.OccurredAt = fixedNow.Add(-45 * 24 * time.Hour).Format(time.RFC3339) }},
		{"app_version inválida", func(e *EventInput) { e.AppVersion = "beta-juan-perez" }},
		{"build_number 0", func(e *EventInput) { e.BuildNumber = 0 }},
		{"platform desconocida", func(e *EventInput) { e.Platform = "windows" }},
		{"os_major con texto", func(e *EventInput) { e.OSMajor = "Android 14" }},
		{"ram_bucket inválido", func(e *EventInput) { e.RAMBucket = "128gb" }},
		{"propiedad prohibida note", func(e *EventInput) { e.Properties = map[string]any{"note": "Cefalea intensa"} }},
		{"propiedad desconocida", func(e *EventInput) { e.Properties = map[string]any{"extra_label": "Paciente Ana"} }},
		{"enum fuera de lista", func(e *EventInput) { e.Properties = map[string]any{"seed_slug": "mi_plantilla_juan"} }},
		{"tipo incorrecto", func(e *EventInput) {
			e.EventName = "note_saved"
			e.Properties = map[string]any{"filled_fields_count": 3.5}
		}},
		{"rango excedido", func(e *EventInput) {
			e.EventName = "note_saved"
			e.Properties = map[string]any{"filled_fields_count": 9999}
		}},
		{"calculadora usuario con nombre propio", func(e *EventInput) {
			e.EventName = "calculator_computed"
			e.Properties = map[string]any{
				"calculator_origin": "user",
				"calculator_id":     "dosis_dr_martinez",
				"success":           true,
			}
		}},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			in := validEvent()
			tc.mutate(&in)
			if _, err := ValidateEvent(in, fixedNow); err == nil {
				t.Fatalf("caso %q debía fallar validación", tc.name)
			}
		})
	}
}

func TestValidateEventBatchLimits(t *testing.T) {
	if _, err := ValidateEventBatch(EventBatchRequest{}, fixedNow); err == nil {
		t.Fatal("lote vacío debía rechazarse")
	}

	tooMany := make([]EventInput, MaxEventsPerBatch+1)
	for i := range tooMany {
		tooMany[i] = validEvent()
	}
	if _, err := ValidateEventBatch(EventBatchRequest{Events: tooMany}, fixedNow); err == nil {
		t.Fatal("lote > 50 debía rechazarse")
	}
}

func TestValidateErrorReportValidAndDeterministicFingerprint(t *testing.T) {
	r1, err := ValidateErrorReport(validErrorReport(), fixedNow)
	if err != nil {
		t.Fatalf("error report válido falló: %v", err)
	}
	r2, err := ValidateErrorReport(validErrorReport(), fixedNow)
	if err != nil {
		t.Fatalf("segundo error report válido falló: %v", err)
	}
	if r1.Fingerprint == "" || r1.Fingerprint != r2.Fingerprint {
		t.Fatalf("fingerprint debe ser determinista: %q vs %q", r1.Fingerprint, r2.Fingerprint)
	}

	// También acepta frames JVM/Android sanitizados.
	jvm := validErrorReport()
	jvm.StackTrace = strings.Join([]string{
		"at com.proyectoclinico.mednexo.MainActivity.decodeAudioToWav16kMono(MainActivity.kt:78)",
		"at android.media.MediaCodec.native_dequeueInputBuffer(Native Method)",
		"Caused by: java.lang.IllegalStateException",
	}, "\n")
	if _, err := ValidateErrorReport(jvm, fixedNow); err != nil {
		t.Fatalf("stack trace JVM sanitizado falló: %v", err)
	}
}

func TestValidateErrorReportScrubberRejectsPIIAndFreeText(t *testing.T) {
	cases := []struct {
		name   string
		mutate func(r *ErrorReportInput)
	}{
		{"email en stack trace", func(r *ErrorReportInput) {
			r.StackTrace = "#0      Login.run (package:mednexo/maria.gomez@hospital.org:12:3)"
		}},
		{"teléfono VE en stack trace", func(r *ErrorReportInput) {
			r.StackTrace = "#0      Phone0414-555-1234 (package:mednexo/app.dart:1:1)"
		}},
		{"cédula en stack trace", func(r *ErrorReportInput) {
			r.StackTrace = "#0      V-19482310 (package:mednexo/app.dart:1:1)"
		}},
		{"ruta local Android en stack trace", func(r *ErrorReportInput) {
			r.StackTrace = "#0      File.open (file:///data/user/0/com.proyectoclinico.mednexo/files/mednexo_clinical.db:1:1)"
		}},
		{"JWT en stack trace", func(r *ErrorReportInput) {
			r.StackTrace = "#0      Auth (package:mednexo/eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abc:1:1)"
		}},
		{"mensaje libre en stack trace", func(r *ErrorReportInput) {
			r.StackTrace = "Exception: Paciente Juan Perez con hipertension 180/110\n#0      main (package:mednexo/main.dart:7:3)"
		}},
		{"SQL en stack trace", func(r *ErrorReportInput) {
			r.StackTrace = "SELECT * FROM notes WHERE title = 'Cefalea'"
		}},
		{"exception_type con mensaje", func(r *ErrorReportInput) {
			r.ExceptionType = "SqliteException: near Juan Perez"
		}},
		{"screen_route con UUID literal", func(r *ErrorReportInput) {
			r.ScreenRoute = "/notes/01950f3a-0000-7000-8000-000000001001"
		}},
		{"screen_route con query string", func(r *ErrorReportInput) {
			r.ScreenRoute = "/notes?q=cefalea"
		}},
		{"screen_route con ID numérico largo", func(r *ErrorReportInput) {
			r.ScreenRoute = "/notes/19482310"
		}},
		{"error_code fuera del catálogo", func(r *ErrorReportInput) {
			r.ErrorCode = "arbitrary_error"
		}},
		{"device_model con email", func(r *ErrorReportInput) {
			r.DeviceModel = "dr.lopez@clinica.com"
		}},
		{"stack_trace excede bytes máximos", func(r *ErrorReportInput) {
			line := "#0      MedNexoDatabase.openFile (package:mednexo/storage/mednexo_database.dart:64:7)\n"
			r.StackTrace = strings.Repeat(line, 80)
		}},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			in := validErrorReport()
			tc.mutate(&in)
			if _, err := ValidateErrorReport(in, fixedNow); err == nil {
				t.Fatalf("caso adversario %q debía rechazarse (fail-closed)", tc.name)
			}
		})
	}
}
