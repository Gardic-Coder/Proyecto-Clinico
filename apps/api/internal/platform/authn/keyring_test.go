package authn

import (
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

func TestJWTKeyRingRotationAndClaimsEnforcement(t *testing.T) {
	secretV1 := []byte("0123456789abcdef0123456789abcdef-v1")
	secretV2 := []byte("fedcba9876543210fedcba9876543210-v2")

	v1Ring, err := NewJWTKeyRing("v1", secretV1, nil)
	if err != nil {
		t.Fatalf("NewJWTKeyRing v1: %v", err)
	}
	v1Tok, err := v1Ring.Issue("user-1", 15*time.Minute)
	if err != nil {
		t.Fatalf("Issue v1: %v", err)
	}
	legacyTok, err := IssueWithKID("", secretV1, "user-1", 15*time.Minute)
	if err != nil {
		t.Fatalf("Issue sin kid: %v", err)
	}

	// Ventana de convivencia: clave activa v2 + clave previa v1.
	v2Ring, err := NewJWTKeyRing("v2", secretV2, map[string][]byte{"v1": secretV1})
	if err != nil {
		t.Fatalf("NewJWTKeyRing v2: %v", err)
	}
	v2Tok, err := v2Ring.Issue("user-1", 15*time.Minute)
	if err != nil {
		t.Fatalf("Issue v2: %v", err)
	}

	for _, tok := range []string{v1Tok, legacyTok, v2Tok} {
		claims, err := v2Ring.ParseClaims(tok)
		if err != nil {
			t.Fatalf("token válido en ventana de rotación debía verificarse: %v", err)
		}
		if claims.Subject != "user-1" {
			t.Fatalf("sub esperado user-1, got %q", claims.Subject)
		}
		if claims.ID == "" {
			t.Fatalf("jti debe estar presente")
		}
		if len(claims.Audience) == 0 || claims.Audience[0] != DefaultAudience {
			t.Fatalf("aud esperada %q, got %v", DefaultAudience, claims.Audience)
		}
	}

	// Verificar que el header `kid` esté presente en los tokens emitidos por el llavero.
	parser := jwt.NewParser()
	parsedUnverified, _, err := parser.ParseUnverified(v2Tok, &Claims{})
	if err != nil {
		t.Fatalf("ParseUnverified: %v", err)
	}
	if parsedUnverified.Header["kid"] != "v2" {
		t.Fatalf("kid esperado v2, got %v", parsedUnverified.Header["kid"])
	}

	// Retirada de v1: solo los tokens v2 siguen válidos.
	v2OnlyRing, err := NewJWTKeyRing("v2", secretV2, nil)
	if err != nil {
		t.Fatalf("NewJWTKeyRing v2Only: %v", err)
	}
	if _, err := v2OnlyRing.ParseClaims(v1Tok); err == nil {
		t.Fatalf("token v1 debía fallar tras retirar la clave previa")
	}
	if _, err := v2OnlyRing.ParseClaims(legacyTok); err == nil {
		t.Fatalf("token sin kid firmado con v1 debía fallar tras retirar v1")
	}
	if _, err := v2OnlyRing.ParseClaims(v2Tok); err != nil {
		t.Fatalf("token v2 debía seguir válido: %v", err)
	}
}

func TestJWTRejectsMissingAudienceOrJTI(t *testing.T) {
	secret := []byte("0123456789abcdef0123456789abcdef-v1")
	derived, err := DeriveSigningKey(secret)
	if err != nil {
		t.Fatalf("DeriveSigningKey: %v", err)
	}
	ring, err := NewJWTKeyRing("v1", secret, nil)
	if err != nil {
		t.Fatalf("NewJWTKeyRing: %v", err)
	}

	// Token sin `aud`.
	noAudClaims := Claims{
		Typ: "access",
		RegisteredClaims: jwt.RegisteredClaims{
			ID:        "jti-123",
			Subject:   "user-1",
			Issuer:    DefaultIssuer,
			IssuedAt:  jwt.NewNumericDate(time.Now()),
			ExpiresAt: jwt.NewNumericDate(time.Now().Add(10 * time.Minute)),
		},
	}
	noAudTok, _ := jwt.NewWithClaims(jwt.SigningMethodHS256, noAudClaims).SignedString(derived)
	if _, err := ring.ParseClaims(noAudTok); err == nil {
		t.Fatalf("token sin aud debía ser rechazado")
	}

	// Token sin `jti`.
	noJTIClaims := Claims{
		Typ: "access",
		RegisteredClaims: jwt.RegisteredClaims{
			Subject:   "user-1",
			Audience:  jwt.ClaimStrings{DefaultAudience},
			Issuer:    DefaultIssuer,
			IssuedAt:  jwt.NewNumericDate(time.Now()),
			ExpiresAt: jwt.NewNumericDate(time.Now().Add(10 * time.Minute)),
		},
	}
	noJTITok, _ := jwt.NewWithClaims(jwt.SigningMethodHS256, noJTIClaims).SignedString(derived)
	if _, err := ring.ParseClaims(noJTITok); err == nil {
		t.Fatalf("token sin jti debía ser rechazado")
	}

	// Token firmado con el secreto maestro sin derivar vía HKDF debe fallar.
	rawSecretClaims := Claims{
		Typ: "access",
		RegisteredClaims: jwt.RegisteredClaims{
			ID:        "jti-raw",
			Subject:   "user-1",
			Audience:  jwt.ClaimStrings{DefaultAudience},
			Issuer:    DefaultIssuer,
			IssuedAt:  jwt.NewNumericDate(time.Now()),
			ExpiresAt: jwt.NewNumericDate(time.Now().Add(10 * time.Minute)),
		},
	}
	rawTok, _ := jwt.NewWithClaims(jwt.SigningMethodHS256, rawSecretClaims).SignedString(secret)
	if _, err := ring.ParseClaims(rawTok); err == nil {
		t.Fatalf("token firmado con secreto maestro sin derivación HKDF debía ser rechazado")
	}
}
