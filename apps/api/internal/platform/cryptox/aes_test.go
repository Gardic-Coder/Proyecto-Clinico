package cryptox

import (
	"bytes"
	"testing"
)

func TestSealOpenRoundtrip(t *testing.T) {
	key, err := NewKey()
	if err != nil {
		t.Fatalf("NewKey: %v", err)
	}

	plain := []byte(`{"[PACIENTE_1]":"Ana Pérez"}`)
	sealed, err := Seal(key, plain)
	if err != nil {
		t.Fatalf("Seal: %v", err)
	}
	if bytes.Contains(sealed, plain) {
		t.Fatal("el texto plano aparece en el criptograma")
	}

	got, err := Open(key, sealed)
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	if !bytes.Equal(got, plain) {
		t.Fatalf("roundtrip distinto: %q != %q", got, plain)
	}
}

func TestSealUsesFreshNonce(t *testing.T) {
	key, _ := NewKey()
	plain := []byte("mismo texto")

	first, err := Seal(key, plain)
	if err != nil {
		t.Fatalf("Seal: %v", err)
	}
	second, err := Seal(key, plain)
	if err != nil {
		t.Fatalf("Seal: %v", err)
	}
	if bytes.Equal(first, second) {
		t.Fatal("dos sellados del mismo texto deberían diferir por el nonce")
	}
}

func TestOpenRejectsTampering(t *testing.T) {
	key, _ := NewKey()
	sealed, err := Seal(key, []byte("dato clínico"))
	if err != nil {
		t.Fatalf("Seal: %v", err)
	}

	sealed[len(sealed)-1] ^= 0xff
	if _, err := Open(key, sealed); err == nil {
		t.Fatal("se esperaba error de autenticación con el criptograma alterado")
	}
}

func TestOpenRejectsWrongKey(t *testing.T) {
	key, _ := NewKey()
	other, _ := NewKey()
	sealed, err := Seal(key, []byte("dato clínico"))
	if err != nil {
		t.Fatalf("Seal: %v", err)
	}
	if _, err := Open(other, sealed); err == nil {
		t.Fatal("se esperaba error con otra clave")
	}
}

func TestSealRejectsBadKeyLength(t *testing.T) {
	if _, err := Seal([]byte("corta"), []byte("x")); err == nil {
		t.Fatal("se esperaba error con clave de 5 bytes")
	}
}

func TestSealOpenVersionedWithAAD(t *testing.T) {
	key, err := NewKey()
	if err != nil {
		t.Fatalf("NewKey: %v", err)
	}

	plain := []byte(`{"[PACIENTE_1]":"Ana Pérez"}`)
	aadJob1 := MappingAAD("job-1111", MappingKeyVersion)
	sealed, err := SealVersioned(key, MappingKeyVersion, plain, aadJob1)
	if err != nil {
		t.Fatalf("SealVersioned: %v", err)
	}
	if sealed[0] != MappingKeyVersion {
		t.Fatalf("prefijo de versión = %d, want %d", sealed[0], MappingKeyVersion)
	}

	got, err := OpenVersioned(key, MappingKeyVersion, sealed, aadJob1)
	if err != nil {
		t.Fatalf("OpenVersioned: %v", err)
	}
	if !bytes.Equal(got, plain) {
		t.Fatalf("roundtrip distinto: %q != %q", got, plain)
	}

	// Mover el blob a otro job_id debe fallar la autenticación GCM.
	aadJob2 := MappingAAD("job-2222", MappingKeyVersion)
	if _, err := OpenVersioned(key, MappingKeyVersion, sealed, aadJob2); err == nil {
		t.Fatal("se esperaba error al descifrar con otro job_id (AAD distinto)")
	}

	// Versión de clave distinta debe fallar.
	if _, err := OpenVersioned(key, MappingKeyVersion+1, sealed, aadJob1); err == nil {
		t.Fatal("se esperaba error con versión de clave distinta")
	}

	// AAD vacío debe rechazarse.
	if _, err := SealVersioned(key, MappingKeyVersion, plain, nil); err == nil {
		t.Fatal("se esperaba error con AAD vacío")
	}
}
