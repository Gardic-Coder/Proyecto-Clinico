package piigateway

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"testing"
	"time"
)

func TestVerifyPseudonymizedAcceptsCanonicalTokensAndClinicalData(t *testing.T) {
	gw := New(nil)
	text := "Paciente [PACIENTE_1] ([DOC_1]) acude el [FECHA_1] por cefalea frontal. " +
		"TA 135/85 mmHg, FC 76 lpm, Temp 36.8 C. Tratamiento: paracetamol 500 mg c/8h. " +
		"Contacto [TEL_1] / [EMAIL_1] en [ORG_1]."

	res, err := gw.VerifyPseudonymized(context.Background(), text)
	if err != nil {
		t.Fatalf("esperado limpio, got error: %v", err)
	}
	if res.TokenCount != 6 {
		t.Fatalf("token_count = %d, want 6", res.TokenCount)
	}
}

func TestVerifyPseudonymizedRejectsObviousPIIWithoutLeakingValues(t *testing.T) {
	gw := New(nil)
	cases := []struct {
		name      string
		text      string
		sensitive string
		category  string
	}{
		{"email", "Enviar informe a ana.perez@clinica.org por favor.", "ana.perez@clinica.org", "EMAIL"},
		{"cedula", "Titular con documento V-19876543 para control.", "V-19876543", "DOC"},
		{"telefono", "Llamar al +58 412 555 0199 en caso de alarma.", "412 555 0199", "TEL"},
		{"fecha", "Ingresó el 14/03/2026 con fiebre.", "14/03/2026", "FECHA"},
		{"paciente", "Paciente Carlos Mendoza refiere dolor torácico.", "Carlos Mendoza", "PACIENTE"},
		{"direccion", "Reside en Avenida Libertador 42 piso 3.", "Avenida Libertador", "DIRECCION"},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			_, err := gw.VerifyPseudonymized(context.Background(), tc.text)
			if !errors.Is(err, ErrPIIDetected) {
				t.Fatalf("esperado ErrPIIDetected para %s, got %v", tc.name, err)
			}
			// El error jamás puede contener el valor original de PII.
			if strings.Contains(err.Error(), tc.sensitive) {
				t.Fatalf("el error filtró PII (%q): %s", tc.sensitive, err.Error())
			}
			var piiErr *ResidualPIIError
			if !errors.As(err, &piiErr) {
				t.Fatalf("esperado *ResidualPIIError, got %T", err)
			}
			foundCat := false
			for _, ent := range piiErr.Entities {
				if ent.Type == tc.category {
					foundCat = true
				}
			}
			if !foundCat {
				t.Fatalf("categoría %s ausente en %+v", tc.category, piiErr.Entities)
			}
		})
	}
}

func TestVerifyPseudonymizedFailClosedOnExtraVerifierError(t *testing.T) {
	gw := New(func(_ context.Context, _ string) ([]EntityCount, error) {
		return nil, errors.New("timeout upstream")
	})

	_, err := gw.VerifyPseudonymized(context.Background(), "Paciente [PACIENTE_1] estable.")
	if !errors.Is(err, ErrVerificationUnavailable) {
		t.Fatalf("esperado ErrVerificationUnavailable (fail-closed), got %v", err)
	}
}

func TestEphemeralMappingStoreRAMOnlyAuditExpirationAndNoLeaks(t *testing.T) {
	now := time.Date(2026, 12, 7, 12, 0, 0, 0, time.UTC)
	var audits []struct {
		actor  string
		action string
		detail map[string]any
	}

	st := NewEphemeralMappingStore(60*time.Second, func(_ context.Context, actorID, action, _ string, detail map[string]any) {
		audits = append(audits, struct {
			actor  string
			action string
			detail map[string]any
		}{actor: actorID, action: action, detail: detail})
	})
	st.now = func() time.Time { return now }

	secretValue := "María Fernanda Gómez"
	st.Put("req-1", map[string]string{"[PACIENTE_1]": secretValue}, 30*time.Second)

	// No debe filtrarse al imprimir ni al pasar por slog.
	if strings.Contains(fmt.Sprint(st), secretValue) {
		t.Fatal("String() filtró el mapping efímero")
	}
	var logBuf bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&logBuf, nil))
	logger.Info("debug", "store", st)
	if strings.Contains(logBuf.String(), secretValue) {
		t.Fatalf("slog filtró el mapping efímero: %s", logBuf.String())
	}

	// Toda lectura genera auditoría sin PII.
	got, err := st.Read(context.Background(), "req-1", "user-7")
	if err != nil {
		t.Fatalf("Read: %v", err)
	}
	if got["[PACIENTE_1]"] != secretValue {
		t.Fatalf("valor esperado %q, got %q", secretValue, got["[PACIENTE_1]"])
	}
	if len(audits) != 1 || audits[0].action != "transient_mapping.read" || audits[0].actor != "user-7" {
		t.Fatalf("auditoría inesperada: %+v", audits)
	}
	if strings.Contains(fmt.Sprint(audits[0].detail), secretValue) {
		t.Fatalf("auditoría filtró PII: %+v", audits[0].detail)
	}

	// Expiración por TTL y purga explícita.
	now = now.Add(31 * time.Second)
	if _, err := st.Read(context.Background(), "req-1", "user-7"); !errors.Is(err, ErrMappingNotFound) {
		t.Fatalf("esperado ErrMappingNotFound tras expirar, got %v", err)
	}

	st.Put("req-2", map[string]string{"[DOC_1]": "V-99887766"}, 10*time.Second)
	st.Put("req-3", map[string]string{"[DOC_1]": "V-11223344"}, 45*time.Second)
	now = now.Add(15 * time.Second)
	purged := st.PurgeExpired()
	if purged != 1 || st.Len() != 1 {
		t.Fatalf("purged=%d len=%d, quiero purged=1 len=1", purged, st.Len())
	}

	// Descarte inmediato al terminar la petición.
	st.Discard("req-3")
	if st.Len() != 0 {
		t.Fatalf("len tras Discard = %d, quiero 0", st.Len())
	}
}
