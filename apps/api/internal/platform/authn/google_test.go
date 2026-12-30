package authn

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/go-jose/go-jose/v4"
)

func newTestGoogleJWKS(t *testing.T) (*rsa.PrivateKey, *httptest.Server) {
	t.Helper()
	priv, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate rsa key: %v", err)
	}
	jwks := jose.JSONWebKeySet{
		Keys: []jose.JSONWebKey{
			{
				Key:       priv.Public(),
				KeyID:     "test-kid-1",
				Algorithm: string(jose.RS256),
				Use:       "sig",
			},
		},
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(jwks)
	}))
	t.Cleanup(srv.Close)
	return priv, srv
}

func signTestIDToken(t *testing.T, priv *rsa.PrivateKey, claims map[string]any) string {
	t.Helper()
	signer, err := jose.NewSigner(
		jose.SigningKey{Algorithm: jose.RS256, Key: priv},
		(&jose.SignerOptions{}).WithHeader(jose.HeaderKey("kid"), "test-kid-1").WithType("JWT"),
	)
	if err != nil {
		t.Fatalf("new signer: %v", err)
	}
	payload, err := json.Marshal(claims)
	if err != nil {
		t.Fatalf("marshal claims: %v", err)
	}
	jws, err := signer.Sign(payload)
	if err != nil {
		t.Fatalf("sign jwt: %v", err)
	}
	compact, err := jws.CompactSerialize()
	if err != nil {
		t.Fatalf("serialize jwt: %v", err)
	}
	return compact
}

func TestGoogleIDTokenVerifierValidAndRejections(t *testing.T) {
	priv, srv := newTestGoogleJWKS(t)
	now := time.Date(2026, 6, 1, 12, 0, 0, 0, time.UTC)

	v := newGoogleVerifierWithOptions(
		srv.URL,
		[]string{"web-client.apps.googleusercontent.com", "android-client.apps.googleusercontent.com"},
		srv.Client(),
		func() time.Time { return now },
	)

	// Token válido con Web Client ID y nonce.
	validTok := signTestIDToken(t, priv, map[string]any{
		"iss":            "https://accounts.google.com",
		"aud":            "web-client.apps.googleusercontent.com",
		"sub":            "google-sub-12345",
		"email":          "Medico@Hospital.org",
		"email_verified": true,
		"nonce":          "nonce-test-abc-123",
		"iat":            now.Add(-30 * time.Second).Unix(),
		"exp":            now.Add(10 * time.Minute).Unix(),
	})
	id, err := v.Verify(context.Background(), validTok)
	if err != nil {
		t.Fatalf("token válido falló: %v", err)
	}
	if id.Provider != "google" || id.Subject != "google-sub-12345" || id.Email != "medico@hospital.org" || !id.EmailVerified || id.Nonce != "nonce-test-abc-123" {
		t.Fatalf("identidad inesperada: %+v", id)
	}

	// También acepta iss sin esquema (`accounts.google.com`) y Android Client ID.
	altIssTok := signTestIDToken(t, priv, map[string]any{
		"iss":            "accounts.google.com",
		"aud":            "android-client.apps.googleusercontent.com",
		"sub":            "google-sub-999",
		"email":          "residente@hospital.org",
		"email_verified": true,
		"iat":            now.Add(-10 * time.Second).Unix(),
		"exp":            now.Add(10 * time.Minute).Unix(),
	})
	if _, err := v.Verify(context.Background(), altIssTok); err != nil {
		t.Fatalf("token con accounts.google.com falló: %v", err)
	}

	cases := []struct {
		name    string
		claims  map[string]any
		wantErr error
	}{
		{
			name: "aud inválido",
			claims: map[string]any{
				"iss": "https://accounts.google.com", "aud": "otro-client-id",
				"sub": "s1", "email": "a@b.co", "email_verified": true,
				"iat": now.Unix(), "exp": now.Add(time.Hour).Unix(),
			},
			wantErr: ErrInvalidOAuthToken,
		},
		{
			name: "iss inválido",
			claims: map[string]any{
				"iss": "https://evil.example.com", "aud": "web-client.apps.googleusercontent.com",
				"sub": "s1", "email": "a@b.co", "email_verified": true,
				"iat": now.Unix(), "exp": now.Add(time.Hour).Unix(),
			},
			wantErr: ErrInvalidOAuthToken,
		},
		{
			name: "exp expirado",
			claims: map[string]any{
				"iss": "https://accounts.google.com", "aud": "web-client.apps.googleusercontent.com",
				"sub": "s1", "email": "a@b.co", "email_verified": true,
				"iat": now.Add(-2 * time.Hour).Unix(), "exp": now.Add(-1 * time.Minute).Unix(),
			},
			wantErr: ErrInvalidOAuthToken,
		},
		{
			name: "iat futuro",
			claims: map[string]any{
				"iss": "https://accounts.google.com", "aud": "web-client.apps.googleusercontent.com",
				"sub": "s1", "email": "a@b.co", "email_verified": true,
				"iat": now.Add(5 * time.Minute).Unix(), "exp": now.Add(time.Hour).Unix(),
			},
			wantErr: ErrInvalidOAuthToken,
		},
		{
			name: "sub vacío",
			claims: map[string]any{
				"iss": "https://accounts.google.com", "aud": "web-client.apps.googleusercontent.com",
				"sub": "", "email": "a@b.co", "email_verified": true,
				"iat": now.Unix(), "exp": now.Add(time.Hour).Unix(),
			},
			wantErr: ErrInvalidOAuthToken,
		},
		{
			name: "email no verificado",
			claims: map[string]any{
				"iss": "https://accounts.google.com", "aud": "web-client.apps.googleusercontent.com",
				"sub": "s1", "email": "a@b.co", "email_verified": false,
				"iat": now.Unix(), "exp": now.Add(time.Hour).Unix(),
			},
			wantErr: ErrEmailNotVerified,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			tok := signTestIDToken(t, priv, tc.claims)
			_, err := v.Verify(context.Background(), tok)
			if !errors.Is(err, tc.wantErr) {
				t.Fatalf("esperado %v, got %v", tc.wantErr, err)
			}
		})
	}
}

func TestVerifyNonceAndPKCE(t *testing.T) {
	rawNonce := "random-cryptographic-nonce-xyz"
	if err := VerifyNonce(rawNonce, rawNonce); err != nil {
		t.Fatalf("nonce exacto debía aceptarse: %v", err)
	}
	sum := sha256.Sum256([]byte(rawNonce))
	if err := VerifyNonce(hex.EncodeToString(sum[:]), rawNonce); err != nil {
		t.Fatalf("nonce SHA-256 hex debía aceptarse: %v", err)
	}
	if err := VerifyNonce("", rawNonce); !errors.Is(err, ErrInvalidNonce) {
		t.Fatalf("token sin nonce debía fallar con ErrInvalidNonce, got %v", err)
	}
	if err := VerifyNonce("otro-nonce", rawNonce); !errors.Is(err, ErrInvalidNonce) {
		t.Fatalf("nonce ajeno debía fallar con ErrInvalidNonce, got %v", err)
	}

	verifier := strings.Repeat("aB3-", 12) // 48 chars (RFC 7636: 43..128)
	vSum := sha256.Sum256([]byte(verifier))
	challenge := base64.RawURLEncoding.EncodeToString(vSum[:])
	if err := VerifyPKCE(verifier, challenge); err != nil {
		t.Fatalf("PKCE S256 válido debía aceptarse: %v", err)
	}
	if err := VerifyPKCE("short", challenge); !errors.Is(err, ErrInvalidPKCE) {
		t.Fatalf("PKCE verifier corto debía rechazarse: %v", err)
	}
	if err := VerifyPKCE(strings.Repeat("x", 48), challenge); !errors.Is(err, ErrInvalidPKCE) {
		t.Fatalf("PKCE verifier incorrecto debía rechazarse: %v", err)
	}
}
