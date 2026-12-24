package cryptox

import (
	"bytes"
	"encoding/hex"
	"strings"
	"testing"
)

func TestHKDFDomainSeparation(t *testing.T) {
	master := []byte("0123456789abcdef0123456789abcdef-master")

	kJWT, err := DeriveDomainKey(master, DomainJWTSigning, 32)
	if err != nil {
		t.Fatalf("DeriveDomainKey JWT: %v", err)
	}
	kAudit, err := DeriveDomainKey(master, DomainAuditIP, 32)
	if err != nil {
		t.Fatalf("DeriveDomainKey Audit: %v", err)
	}
	kReset, err := DeriveDomainKey(master, DomainResetCode, 32)
	if err != nil {
		t.Fatalf("DeriveDomainKey Reset: %v", err)
	}
	kMap, err := DeriveDomainKey(master, DomainMapping, 32)
	if err != nil {
		t.Fatalf("DeriveDomainKey Mapping: %v", err)
	}

	keys := [][]byte{kJWT, kAudit, kReset, kMap}
	for i := range keys {
		if len(keys[i]) != 32 {
			t.Fatalf("clave derivada %d debe medir 32 bytes, got %d", i, len(keys[i]))
		}
		for j := i + 1; j < len(keys); j++ {
			if bytes.Equal(keys[i], keys[j]) {
				t.Fatalf("dominios HKDF %d y %d colisionaron", i, j)
			}
		}
	}
}

func TestHMACKeyRingRotation(t *testing.T) {
	k1 := []byte("hmac-secret-key-version-1-32bytes!")
	k2 := []byte("hmac-secret-key-version-2-32bytes!")

	ringV1, err := NewDomainHMACKeyRing(DomainResetCode, k1)
	if err != nil {
		t.Fatalf("NewDomainHMACKeyRing v1: %v", err)
	}
	sigV1 := ringV1.SignHex([]byte("reset-token-abc"))

	ringV2, err := NewDomainHMACKeyRing(DomainResetCode, k2, k1)
	if err != nil {
		t.Fatalf("NewDomainHMACKeyRing v2: %v", err)
	}
	sigV2 := ringV2.SignHex([]byte("reset-token-abc"))

	if sigV1 == sigV2 {
		t.Fatalf("firmas con claves distintas no deben coincidir")
	}
	if !ringV2.VerifyHex([]byte("reset-token-abc"), sigV1) {
		t.Fatalf("firma v1 debía validarse durante la ventana de rotación")
	}
	if !ringV2.VerifyHex([]byte("reset-token-abc"), sigV2) {
		t.Fatalf("firma v2 debía validarse con la clave activa")
	}

	ringV2Only, _ := NewDomainHMACKeyRing(DomainResetCode, k2)
	if ringV2Only.VerifyHex([]byte("reset-token-abc"), sigV1) {
		t.Fatalf("firma v1 debía rechazarse tras retirar k1")
	}
}

func TestMappingKeyRingRotationAndReencrypt(t *testing.T) {
	keyV1 := bytes.Repeat([]byte{0x11}, 32)
	keyV2 := bytes.Repeat([]byte{0x22}, 32)
	plain := []byte(`{"[PACIENTE_1]":"paciente sintético"}`)

	ringV1, err := NewMappingKeyRing(1, keyV1, nil)
	if err != nil {
		t.Fatalf("NewMappingKeyRing v1: %v", err)
	}
	sealedV1, err := ringV1.Seal("job-42", plain)
	if err != nil {
		t.Fatalf("Seal v1: %v", err)
	}
	if sealedV1[0] != 1 {
		t.Fatalf("versión esperada 1, got %d", sealedV1[0])
	}

	ringV2, err := NewMappingKeyRing(2, keyV2, map[byte][]byte{1: keyV1})
	if err != nil {
		t.Fatalf("NewMappingKeyRing v2: %v", err)
	}
	openedV1, err := ringV2.Open("job-42", sealedV1)
	if err != nil {
		t.Fatalf("Open v1 durante convivencia: %v", err)
	}
	if !bytes.Equal(openedV1, plain) {
		t.Fatalf("plaintext inesperado: %q", string(openedV1))
	}

	migrated, err := ringV2.Reencrypt("job-42", sealedV1)
	if err != nil {
		t.Fatalf("Reencrypt: %v", err)
	}
	if migrated[0] != 2 {
		t.Fatalf("versión migrada esperada 2, got %d", migrated[0])
	}

	ringV2Only, err := NewMappingKeyRing(2, keyV2, nil)
	if err != nil {
		t.Fatalf("NewMappingKeyRing v2Only: %v", err)
	}
	if _, err := ringV2Only.Open("job-42", sealedV1); err == nil {
		t.Fatalf("ciphertext v1 debía fallar tras retirar v1")
	}
	openedV2, err := ringV2Only.Open("job-42", migrated)
	if err != nil || !bytes.Equal(openedV2, plain) {
		t.Fatalf("ciphertext migrado v2 debía abrirse tras retirar v1: %v", err)
	}
}

func TestWrappedContentKeyMetadataValidation(t *testing.T) {
	valid := WrappedContentKeyMetadata{
		KeyVersion:   2,
		WrapMethod:   "kek_password",
		Algorithm:    "AES-256-GCM",
		WrappedMKHex: hex.EncodeToString(bytes.Repeat([]byte{0xAB}, 48)),
		IVHex:        hex.EncodeToString(bytes.Repeat([]byte{0x01}, 12)),
	}
	if err := valid.Validate(); err != nil {
		t.Fatalf("sobre válido debía aceptarse: %v", err)
	}

	badVersion := valid
	badVersion.KeyVersion = 0
	if err := badVersion.Validate(); err == nil {
		t.Fatalf("key_version=0 debía rechazarse")
	}

	badShortMK := valid
	badShortMK.WrappedMKHex = strings.Repeat("aa", 32) // 32 bytes sin tag GCM
	if err := badShortMK.Validate(); err == nil {
		t.Fatalf("MK sin tag GCM (< 48 bytes) debía rechazarse")
	}
}
