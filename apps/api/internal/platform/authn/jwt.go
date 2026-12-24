package authn

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/golang-jwt/jwt/v5"

	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/cryptox"
)

const (
	DefaultIssuer   = "mednexo"
	DefaultAudience = "mednexo-api"
)

var ErrInvalidToken = errors.New("token inválido")

type Claims struct {
	Typ string `json:"typ"`
	jwt.RegisteredClaims
}

// DeriveSigningKey deriva una clave exclusiva para firma JWT usando HKDF-SHA256
// sobre el secreto maestro configurado, evitando reutilización entre dominios (#132).
func DeriveSigningKey(secret []byte) ([]byte, error) {
	return cryptox.DeriveDomainKey(secret, cryptox.DomainJWTSigning, 32)
}

func newJTI() (string, error) {
	buf := make([]byte, 16)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return hex.EncodeToString(buf), nil
}

// JWTKeyRing permite rotar JWT_SECRET sin expulsar sesiones activas mediante
// una ventana de convivencia entre la clave activa y claves previas (#132 / SEC-11).
type JWTKeyRing struct {
	activeKID  string
	activeKey  []byte
	verifyKeys map[string][]byte
	ordered    [][]byte
}

// NewJWTKeyRing construye un llavero con clave activa (kid obligatorio) y cero
// o más claves previas para verificación durante la ventana de rotación.
// Todas las claves se derivan vía HKDF-SHA256 para el dominio de firma JWT.
func NewJWTKeyRing(activeKID string, activeSecret []byte, previous map[string][]byte) (*JWTKeyRing, error) {
	kid := strings.TrimSpace(activeKID)
	if kid == "" {
		kid = "v1"
	}
	if len(activeSecret) < 16 {
		return nil, errors.New("clave JWT activa demasiado corta")
	}
	derivedActive, err := DeriveSigningKey(activeSecret)
	if err != nil {
		return nil, err
	}

	verify := make(map[string][]byte, 1+len(previous))
	ordered := make([][]byte, 0, 1+len(previous))

	verify[kid] = derivedActive
	ordered = append(ordered, derivedActive)

	for pkid, psecret := range previous {
		pkid = strings.TrimSpace(pkid)
		if pkid == "" || len(psecret) < 16 || pkid == kid {
			continue
		}
		derivedPrev, err := DeriveSigningKey(psecret)
		if err != nil {
			return nil, err
		}
		verify[pkid] = derivedPrev
		ordered = append(ordered, derivedPrev)
	}
	return &JWTKeyRing{
		activeKID:  kid,
		activeKey:  derivedActive,
		verifyKeys: verify,
		ordered:    ordered,
	}, nil
}

func (kr *JWTKeyRing) ActiveKID() string { return kr.activeKID }

// Issue firma un JWT de acceso con la clave activa incluyendo `kid`, `jti` y `aud`.
func (kr *JWTKeyRing) Issue(userID string, ttl time.Duration) (string, error) {
	return issueWithDerivedKey(kr.activeKID, kr.activeKey, userID, time.Now(), ttl)
}

// ParseClaims valida un JWT usando el header `kid` (si existe) o probando las
// claves de la ventana de convivencia para tokens emitidos sin `kid`.
// Exige `iss`, `aud`, `jti`, `sub` y `typ == "access"`.
func (kr *JWTKeyRing) ParseClaims(raw string) (Claims, error) {
	if kr == nil || len(kr.activeKey) == 0 {
		return Claims{}, ErrInvalidToken
	}
	var claims Claims
	tok, err := jwt.ParseWithClaims(raw, &claims, func(t *jwt.Token) (any, error) {
		if t.Method.Alg() != jwt.SigningMethodHS256.Alg() {
			return nil, ErrInvalidToken
		}
		if rawKID, ok := t.Header["kid"].(string); ok && strings.TrimSpace(rawKID) != "" {
			key, exists := kr.verifyKeys[strings.TrimSpace(rawKID)]
			if !exists {
				return nil, fmt.Errorf("%w: kid desconocido", ErrInvalidToken)
			}
			return key, nil
		}
		return kr.activeKey, nil
	}, jwt.WithValidMethods([]string{"HS256"}), jwt.WithIssuer(DefaultIssuer), jwt.WithAudience(DefaultAudience))
	if err == nil && tok.Valid && claimsValid(claims) {
		return claims, nil
	}

	// Fallback para tokens emitidos sin `kid` dentro de la ventana de rotación.
	for _, candidate := range kr.ordered[1:] {
		if c, perr := parseClaimsWithDerivedKey(candidate, raw); perr == nil {
			return c, nil
		}
	}
	return Claims{}, ErrInvalidToken
}

func Issue(secret []byte, userID string, ttl time.Duration) (string, error) {
	return IssueWithKID("v1", secret, userID, ttl)
}

func IssueWithKID(kid string, secret []byte, userID string, ttl time.Duration) (string, error) {
	key, err := DeriveSigningKey(secret)
	if err != nil {
		return "", err
	}
	return issueWithDerivedKey(kid, key, userID, time.Now(), ttl)
}

func issueWithDerivedKey(kid string, signingKey []byte, userID string, now time.Time, ttl time.Duration) (string, error) {
	jti, err := newJTI()
	if err != nil {
		return "", err
	}
	claims := Claims{
		Typ: "access",
		RegisteredClaims: jwt.RegisteredClaims{
			ID:        jti,
			Subject:   userID,
			Audience:  jwt.ClaimStrings{DefaultAudience},
			IssuedAt:  jwt.NewNumericDate(now),
			ExpiresAt: jwt.NewNumericDate(now.Add(ttl)),
			Issuer:    DefaultIssuer,
		},
	}
	token := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	if strings.TrimSpace(kid) != "" {
		token.Header["kid"] = strings.TrimSpace(kid)
	}
	return token.SignedString(signingKey)
}

func Parse(secret []byte, raw string) (string, error) {
	claims, err := ParseClaims(secret, raw)
	if err != nil {
		return "", err
	}
	return claims.Subject, nil
}

func ParseClaims(secret []byte, raw string) (Claims, error) {
	key, err := DeriveSigningKey(secret)
	if err != nil {
		return Claims{}, ErrInvalidToken
	}
	return parseClaimsWithDerivedKey(key, raw)
}

func parseClaimsWithDerivedKey(signingKey []byte, raw string) (Claims, error) {
	var claims Claims
	tok, err := jwt.ParseWithClaims(raw, &claims, func(t *jwt.Token) (any, error) {
		if t.Method.Alg() != jwt.SigningMethodHS256.Alg() {
			return nil, ErrInvalidToken
		}
		return signingKey, nil
	}, jwt.WithValidMethods([]string{"HS256"}), jwt.WithIssuer(DefaultIssuer), jwt.WithAudience(DefaultAudience))
	if err != nil || !tok.Valid || !claimsValid(claims) {
		return Claims{}, ErrInvalidToken
	}
	return claims, nil
}

func claimsValid(claims Claims) bool {
	return claims.Subject != "" &&
		claims.Typ == "access" &&
		strings.TrimSpace(claims.ID) != "" &&
		len(claims.Audience) > 0
}
