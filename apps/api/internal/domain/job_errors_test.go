package domain

import "testing"

func TestPublicJobErrorAllowsKnownCodes(t *testing.T) {
	codes := []string{
		JobErrorOCRFailed,
		JobErrorASRFailed,
		JobErrorDeIDFailed,
		JobErrorDeIDResidualPII,
		JobErrorDeIDInvalidResponse,
		JobErrorArtifactUnavailable,
		JobErrorUnsupportedKind,
		JobErrorInvalidOptions,
		JobErrorResultInvalid,
		JobErrorQueueUnavailable,
		JobErrorGeneric,
	}
	for _, code := range codes {
		if got := PublicJobError(code); got != code {
			t.Errorf("PublicJobError(%q) = %q", code, got)
		}
	}
}

func TestPublicJobErrorNormalizesRawText(t *testing.T) {
	raw := "Paciente Ana Pérez C.I. V-12345678 /tmp/nota.png http://ai-ocr:8000"
	if got := PublicJobError(raw); got != JobErrorGeneric {
		t.Fatalf("PublicJobError(texto crudo) = %q, quiero %q", got, JobErrorGeneric)
	}
}

func TestPublicJobErrorEmpty(t *testing.T) {
	if got := PublicJobError(""); got != "" {
		t.Fatalf("PublicJobError(\"\") = %q, quiero vacío", got)
	}
}
