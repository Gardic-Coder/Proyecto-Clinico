package authn

import (
	"strings"
	"testing"
	"time"
)

var secret = []byte("0123456789abcdef0123456789abcdef")

func TestIssueParseRoundtrip(t *testing.T) {
	token, err := Issue(secret, "user-123", time.Minute)
	if err != nil {
		t.Fatalf("Issue: %v", err)
	}
	uid, err := Parse(secret, token)
	if err != nil {
		t.Fatalf("Parse: %v", err)
	}
	if uid != "user-123" {
		t.Fatalf("uid = %q, quiero user-123", uid)
	}
	claims, err := ParseClaims(secret, token)
	if err != nil {
		t.Fatalf("ParseClaims: %v", err)
	}
	if claims.Subject != "user-123" || claims.IssuedAt == nil {
		t.Fatalf("claims inesperados: %+v", claims)
	}
}

func TestParseRejectsWrongSecret(t *testing.T) {
	token, err := Issue(secret, "user-123", time.Minute)
	if err != nil {
		t.Fatalf("Issue: %v", err)
	}
	if _, err := Parse([]byte(strings.Repeat("x", 32)), token); err == nil {
		t.Fatal("se esperaba error de firma")
	}
}

func TestParseRejectsExpired(t *testing.T) {
	token, err := Issue(secret, "user-123", -time.Minute)
	if err != nil {
		t.Fatalf("Issue: %v", err)
	}
	if _, err := Parse(secret, token); err == nil {
		t.Fatal("se esperaba error por token expirado")
	}
}

func TestParseRejectsGarbage(t *testing.T) {
	if _, err := Parse(secret, "no-es-un-jwt"); err == nil {
		t.Fatal("se esperaba error con un token inválido")
	}
}

func TestHashVerify(t *testing.T) {
	hash, err := Hash("contraseña-larga")
	if err != nil {
		t.Fatalf("Hash: %v", err)
	}
	if strings.Contains(hash, "contraseña-larga") {
		t.Fatal("el hash contiene la contraseña")
	}

	ok, err := Verify(hash, "contraseña-larga")
	if err != nil || !ok {
		t.Fatalf("Verify correcta = %v, %v", ok, err)
	}
	ok, err = Verify(hash, "otra-contraseña")
	if err != nil {
		t.Fatalf("Verify: %v", err)
	}
	if ok {
		t.Fatal("Verify aceptó una contraseña incorrecta")
	}
}

func TestHashIsSalted(t *testing.T) {
	first, _ := Hash("misma-clave")
	second, _ := Hash("misma-clave")
	if first == second {
		t.Fatal("dos hashes de la misma clave deberían diferir (sal aleatoria)")
	}
}
