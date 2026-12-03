package authn

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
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

	// Token válido con Web Client ID.
	validTok := signTestIDToken(t, priv, map[string]any{
		"iss":            "https://accounts.google.com",
		"aud":            "web-client.apps.googleusercontent.com",
		"sub":            "google-sub-12345",
		"email":          "Medico@Hospital.org",
		"email_verified": true,
		"iat":            now.Add(-30 * time.Second).Unix(),
		"exp":            now.Add(10 * time.Minute).Unix(),
	})
	id, err := v.Verify(context.Background(), validTok)
	if err != nil {
		t.Fatalf("token válido falló: %v", err)
	}
	if id.Provider != "google" || id.Subject != "google-sub-12345" || id.Email != "medico@hospital.org" || !id.EmailVerified {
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
