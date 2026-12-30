package piigateway

import (
	"context"
	"errors"
	"testing"
)

// TestPIIRedTeamZeroLeaks ejecuta un conjunto adversario multiplataforma (#43)
// verificando 0 fugas de PII en entradas directas y mixtas con tokens canónicos.
func TestPIIRedTeamZeroLeaks(t *testing.T) {
	gw := New(nil)

	adversarialLeaks := []struct {
		name string
		text string
	}{
		{"nombre tras Paciente", "Paciente Roberto Alvarez acude por fiebre persistente"},
		{"nombre tras Sra", "Sra. Elena Morales refiere dolor abdominal de 12 horas"},
		{"cédula venezolana", "[PACIENTE_1] portador de V-18452901 sin alergias"},
		{"DNI con prefijo", "Documento DNI: 45891234 referido a consulta externa"},
		{"teléfono internacional", "Contacto de emergencia +584145559012 estable"},
		{"correo electrónico", "Enviar resumen a medico.prueba@clinica.org tras alta"},
		{"fecha ISO", "Ingreso el 2026-11-15 con taquicardia sinusal"},
		{"fecha barra", "Control previo el 12/04/2026 sin hallazgos"},
		{"dirección urbana", "Reside en Av. Libertador Edificio Norte piso 4"},
		{"mezcla token válido + fuga", "[PACIENTE_1] [FECHA_1] contacto dr.fuga@hospital.net"},
	}

	for _, tc := range adversarialLeaks {
		t.Run(tc.name, func(t *testing.T) {
			_, err := gw.VerifyPseudonymized(context.Background(), tc.text)
			if !errors.Is(err, ErrPIIDetected) {
				t.Fatalf("caso red-team %q debía bloquearse con ErrPIIDetected, got %v", tc.name, err)
			}
		})
	}

	// Texto correctamente seudonimizado -> permitido con 0 falsos positivos.
	cleanCases := []string{
		"[PACIENTE_1] acude con tension arterial 135/85 mmHg, frecuencia cardiaca 78 lpm, SpO2 98%.",
		"[PACIENTE_1] [FECHA_1] hemoglobina 13.4 g/dL, creatinina 0.9 mg/dL, sin alergias conocidas.",
	}
	for i, clean := range cleanCases {
		res, err := gw.VerifyPseudonymized(context.Background(), clean)
		if err != nil || res.TokenCount < 1 {
			t.Fatalf("caso limpio #%d debía pasar: res=%+v err=%v", i+1, res, err)
		}
	}
}
