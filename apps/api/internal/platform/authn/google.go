package authn

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/coreos/go-oidc/v3/oidc"
)

const (
	googleJWKSURL  = "https://www.googleapis.com/oauth2/v3/certs"
	maxIATSkew     = 60 * time.Second
	googleHTTPWait = 5 * time.Second
)

var (
	ErrInvalidOAuthToken = errors.New("id_token OAuth inválido")
	ErrEmailNotVerified  = errors.New("email de proveedor OAuth no verificado")
	ErrInvalidNonce      = errors.New("nonce OAuth ausente o inválido")
	ErrInvalidPKCE       = errors.New("verificador PKCE inválido")
)

// OAuthIdentity contiene los claims mínimos ya verificados de una identidad federada.
type OAuthIdentity struct {
	Provider      string
	Subject       string
	Email         string
	EmailVerified bool
	Nonce         string
}

// VerifyNonce comprueba en tiempo constante que el claim `nonce` del ID token
// coincide con el nonce emitido para el intento de login (en claro o como
// SHA-256 hex, usado por clientes nativos iOS/Android, #133 / SEC-12).
func VerifyNonce(tokenNonce, expectedNonce string) error {
	tok := strings.TrimSpace(tokenNonce)
	exp := strings.TrimSpace(expectedNonce)
	if tok == "" || exp == "" {
		return ErrInvalidNonce
	}
	if subtle.ConstantTimeCompare([]byte(tok), []byte(exp)) == 1 {
		return nil
	}
	sum := sha256.Sum256([]byte(exp))
	hashed := hex.EncodeToString(sum[:])
	if subtle.ConstantTimeCompare([]byte(strings.ToLower(tok)), []byte(hashed)) == 1 {
		return nil
	}
	return ErrInvalidNonce
}

// VerifyPKCE verifica RFC 7636 S256: BASE64URL(SHA256(verifier)) == challenge.
func VerifyPKCE(codeVerifier, codeChallenge string) error {
	verifier := strings.TrimSpace(codeVerifier)
	challenge := strings.TrimSpace(codeChallenge)
	if len(verifier) < 43 || len(verifier) > 128 || challenge == "" {
		return ErrInvalidPKCE
	}
	sum := sha256.Sum256([]byte(verifier))
	computed := base64.RawURLEncoding.EncodeToString(sum[:])
	if subtle.ConstantTimeCompare([]byte(computed), []byte(challenge)) != 1 {
		return ErrInvalidPKCE
	}
	return nil
}

// OAuthVerifier desacopla la verificación criptográfica del ID token para pruebas sin red.
type OAuthVerifier interface {
	Verify(ctx context.Context, rawIDToken string) (OAuthIdentity, error)
}

// GoogleIDTokenVerifier verifica ID tokens emitidos por Google contra sus claves JWKS.
type GoogleIDTokenVerifier struct {
	verifier   *oidc.IDTokenVerifier
	allowedAud map[string]struct{}
	now        func() time.Time
}

// NewGoogleVerifier construye un verificador de producción con caché JWKS y timeout de 5 s.
func NewGoogleVerifier(clientIDs []string) *GoogleIDTokenVerifier {
	return newGoogleVerifierWithOptions(googleJWKSURL, clientIDs, &http.Client{
		Timeout: googleHTTPWait,
	}, time.Now)
}

func newGoogleVerifierWithOptions(
	jwksURL string,
	clientIDs []string,
	httpClient *http.Client,
	now func() time.Time,
) *GoogleIDTokenVerifier {
	allowed := make(map[string]struct{}, len(clientIDs))
	for _, id := range clientIDs {
		trimmed := strings.TrimSpace(id)
		if trimmed != "" {
			allowed[trimmed] = struct{}{}
		}
	}

	keySetCtx := oidc.ClientContext(context.Background(), httpClient)
	keySet := oidc.NewRemoteKeySet(keySetCtx, jwksURL)

	// Validamos `iss` (acepta https://accounts.google.com y accounts.google.com)
	// y `aud` (lista de Client IDs Web + Android) explícitamente tras verificar firma y exp.
	verifier := oidc.NewVerifier("", keySet, &oidc.Config{
		SkipClientIDCheck: true,
		SkipIssuerCheck:   true,
		Now:               now,
	})

	return &GoogleIDTokenVerifier{
		verifier:   verifier,
		allowedAud: allowed,
		now:        now,
	}
}

// Verify comprueba firma RS256/ES256, iss, aud, exp, iat, sub no vacío y email_verified.
func (g *GoogleIDTokenVerifier) Verify(ctx context.Context, rawIDToken string) (OAuthIdentity, error) {
	if g == nil || len(g.allowedAud) == 0 {
		return OAuthIdentity{}, ErrInvalidOAuthToken
	}
	raw := strings.TrimSpace(rawIDToken)
	if raw == "" {
		return OAuthIdentity{}, ErrInvalidOAuthToken
	}

	idToken, err := g.verifier.Verify(ctx, raw)
	if err != nil {
		return OAuthIdentity{}, ErrInvalidOAuthToken
	}

	if idToken.Issuer != "https://accounts.google.com" && idToken.Issuer != "accounts.google.com" {
		return OAuthIdentity{}, ErrInvalidOAuthToken
	}

	audMatch := false
	for _, aud := range idToken.Audience {
		if _, ok := g.allowedAud[aud]; ok {
			audMatch = true
			break
		}
	}
	if !audMatch {
		return OAuthIdentity{}, ErrInvalidOAuthToken
	}

	now := g.now().UTC()
	if idToken.IssuedAt.IsZero() || idToken.IssuedAt.After(now.Add(maxIATSkew)) {
		return OAuthIdentity{}, ErrInvalidOAuthToken
	}

	sub := strings.TrimSpace(idToken.Subject)
	if sub == "" {
		return OAuthIdentity{}, ErrInvalidOAuthToken
	}

	var claims struct {
		Email         string `json:"email"`
		EmailVerified bool   `json:"email_verified"`
		Nonce         string `json:"nonce"`
	}
	if err := idToken.Claims(&claims); err != nil {
		return OAuthIdentity{}, ErrInvalidOAuthToken
	}

	email := strings.ToLower(strings.TrimSpace(claims.Email))
	if email == "" {
		return OAuthIdentity{}, ErrInvalidOAuthToken
	}
	if !claims.EmailVerified {
		return OAuthIdentity{}, ErrEmailNotVerified
	}

	return OAuthIdentity{
		Provider:      "google",
		Subject:       sub,
		Email:         email,
		EmailVerified: true,
		Nonce:         strings.TrimSpace(claims.Nonce),
	}, nil
}
