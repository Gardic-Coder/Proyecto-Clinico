package httpapi

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"

	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
)

func TestChangePasswordFlowAndRevokesOtherSessions(t *testing.T) {
	_, fake, h := newTestAuthServer(t)

	// Registro (sesión 1).
	reg := doJSON(h, http.MethodPost, "/v1/auth/register", "", map[string]string{
		"email":    "cambio@mednexo.local",
		"password": "clave-inicial-1234",
	})
	if reg.Code != http.StatusCreated {
		t.Fatalf("register esperado 201, got %d", reg.Code)
	}
	var sess1 struct {
		User   domain.User `json:"user"`
		Tokens tokenPair   `json:"tokens"`
	}
	_ = json.Unmarshal(reg.Body.Bytes(), &sess1)

	// Segundo inicio de sesión (otro dispositivo).
	log2 := doJSON(h, http.MethodPost, "/v1/auth/login", "", map[string]string{
		"email":    "cambio@mednexo.local",
		"password": "clave-inicial-1234",
	})
	if log2.Code != http.StatusOK {
		t.Fatalf("login2 esperado 200, got %d", log2.Code)
	}
	var sess2 struct {
		Tokens tokenPair `json:"tokens"`
	}
	_ = json.Unmarshal(log2.Body.Bytes(), &sess2)

	if active := fake.activeTokenCount(sess1.User.ID); active != 2 {
		t.Fatalf("esperados 2 refresh tokens activos antes del cambio, got %d", active)
	}

	// Cambiar contraseña desde sesión 1.
	chg := doJSON(h, http.MethodPost, "/v1/auth/change-password", sess1.Tokens.AccessToken, map[string]string{
		"current_password": "clave-inicial-1234",
		"new_password":     "clave-nueva-567890",
	})
	if chg.Code != http.StatusOK {
		t.Fatalf("change-password esperado 200, got %d (%s)", chg.Code, chg.Body.String())
	}
	var chgResp struct {
		Tokens tokenPair `json:"tokens"`
	}
	if err := json.Unmarshal(chg.Body.Bytes(), &chgResp); err != nil {
		t.Fatalf("decode change-password: %v", err)
	}
	if chgResp.Tokens.AccessToken == "" || chgResp.Tokens.RefreshToken == "" {
		t.Fatalf("se esperaba nuevo par de tokens: %+v", chgResp.Tokens)
	}

	// Solo debe quedar 1 refresh token activo (el nuevo emitido a sesión 1).
	if active := fake.activeTokenCount(sess1.User.ID); active != 1 {
		t.Fatalf("esperado 1 refresh token activo tras cambio, got %d", active)
	}

	// El refresh token de la sesión 2 (otro dispositivo) debe quedar revocado.
	ref2 := doJSON(h, http.MethodPost, "/v1/auth/refresh", "", map[string]string{
		"refresh_token": sess2.Tokens.RefreshToken,
	})
	if ref2.Code != http.StatusUnauthorized {
		t.Fatalf("refresh de otro dispositivo debía fallar (401), got %d", ref2.Code)
	}

	// Login con contraseña anterior falla; con nueva contraseña funciona.
	oldLogin := doJSON(h, http.MethodPost, "/v1/auth/login", "", map[string]string{
		"email":    "cambio@mednexo.local",
		"password": "clave-inicial-1234",
	})
	if oldLogin.Code != http.StatusUnauthorized {
		t.Fatalf("login con contraseña anterior debía fallar (401), got %d", oldLogin.Code)
	}
	newLogin := doJSON(h, http.MethodPost, "/v1/auth/login", "", map[string]string{
		"email":    "cambio@mednexo.local",
		"password": "clave-nueva-567890",
	})
	if newLogin.Code != http.StatusOK {
		t.Fatalf("login con nueva contraseña debía responder 200, got %d (%s)", newLogin.Code, newLogin.Body.String())
	}

	// Auditoría user.password_changed sin PII.
	found := false
	for _, ev := range fake.audits {
		if ev.action == "user.password_changed" && ev.actorID == sess1.User.ID {
			found = true
			rawDetail, _ := json.Marshal(ev.detail)
			if strings.Contains(string(rawDetail), "clave-") || strings.Contains(string(rawDetail), "mednexo.local") {
				t.Fatalf("auditoría filtró PII: %s", string(rawDetail))
			}
		}
	}
	if !found {
		t.Fatal("se esperaba evento user.password_changed en audit_log")
	}
}

func TestChangePasswordValidationAndOAuthOnly(t *testing.T) {
	srv, fake, h := newTestAuthServer(t)

	// Cuenta OAuth-only (sin password_hash, futuro #53) -> 409 password_not_set.
	oauthID := "00000000-0000-0000-0000-000000000101"
	fake.seedUser(domain.User{
		ID:          oauthID,
		Email:       "googleuser@mednexo.local",
		HasPassword: false,
		CreatedAt:   time.Now().UTC(),
	})
	oauthToken, _ := authn.Issue(srv.cfg.JWTSecret, oauthID, 15*time.Minute)
	recOAuth := doJSON(h, http.MethodPost, "/v1/auth/change-password", oauthToken, map[string]string{
		"current_password": "cualquiera-1234",
		"new_password":     "nueva-clave-1234",
	})
	if recOAuth.Code != http.StatusConflict || !strings.Contains(recOAuth.Body.String(), "password_not_set") {
		t.Fatalf("cuenta OAuth-only debía responder 409 password_not_set, got %d (%s)", recOAuth.Code, recOAuth.Body.String())
	}

	// Cuenta normal con contraseña.
	reg := doJSON(h, http.MethodPost, "/v1/auth/register", "", map[string]string{
		"email":    "val@mednexo.local",
		"password": "clave-inicial-1234",
	})
	var created struct {
		Tokens tokenPair `json:"tokens"`
	}
	_ = json.Unmarshal(reg.Body.Bytes(), &created)

	cases := []struct {
		name   string
		body   map[string]string
		status int
		code   string
	}{
		{"actual incorrecta", map[string]string{"current_password": "equivocada-1234", "new_password": "otra-clave-segura"}, http.StatusUnauthorized, "invalid_credentials"},
		{"nueva corta", map[string]string{"current_password": "clave-inicial-1234", "new_password": "corta"}, http.StatusBadRequest, "weak_password"},
		{"nueva excesiva", map[string]string{"current_password": "clave-inicial-1234", "new_password": strings.Repeat("x", 129)}, http.StatusBadRequest, "password_too_long"},
		{"igual a actual", map[string]string{"current_password": "clave-inicial-1234", "new_password": "clave-inicial-1234"}, http.StatusBadRequest, "same_password"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			rec := doJSON(h, http.MethodPost, "/v1/auth/change-password", created.Tokens.AccessToken, tc.body)
			if rec.Code != tc.status || !strings.Contains(rec.Body.String(), tc.code) {
				t.Fatalf("esperado %d/%s, got %d (%s)", tc.status, tc.code, rec.Code, rec.Body.String())
			}
		})
	}
}

func TestDeleteAccountWithPassword(t *testing.T) {
	_, fake, h := newTestAuthServer(t)

	reg := doJSON(h, http.MethodPost, "/v1/auth/register", "", map[string]string{
		"email":    "borrar@mednexo.local",
		"password": "clave-borrar-1234",
	})
	var created struct {
		User   domain.User `json:"user"`
		Tokens tokenPair   `json:"tokens"`
	}
	_ = json.Unmarshal(reg.Body.Bytes(), &created)

	// Sin contraseña o incorrecta -> 401.
	bad := doJSON(h, http.MethodDelete, "/v1/me", created.Tokens.AccessToken, map[string]string{
		"password": "incorrecta-1234",
	})
	if bad.Code != http.StatusUnauthorized {
		t.Fatalf("borrado con contraseña errónea debía devolver 401, got %d", bad.Code)
	}

	// Borrado válido -> 204 No Content.
	del := doJSON(h, http.MethodDelete, "/v1/me", created.Tokens.AccessToken, map[string]string{
		"password": "clave-borrar-1234",
	})
	if del.Code != http.StatusNoContent {
		t.Fatalf("esperado 204 en DELETE /v1/me, got %d (%s)", del.Code, del.Body.String())
	}

	// Token de acceso previo, refresh previo y login deben fallar inmediatamente con 401.
	if r := doJSON(h, http.MethodGet, "/v1/me", created.Tokens.AccessToken, nil); r.Code != http.StatusUnauthorized {
		t.Fatalf("/v1/me tras borrado debía responder 401, got %d", r.Code)
	}
	if r := doJSON(h, http.MethodPost, "/v1/auth/refresh", "", map[string]string{"refresh_token": created.Tokens.RefreshToken}); r.Code != http.StatusUnauthorized {
		t.Fatalf("/v1/auth/refresh tras borrado debía responder 401, got %d", r.Code)
	}
	if r := doJSON(h, http.MethodPost, "/v1/auth/login", "", map[string]string{"email": "borrar@mednexo.local", "password": "clave-borrar-1234"}); r.Code != http.StatusUnauthorized {
		t.Fatalf("/v1/auth/login tras borrado debía responder 401, got %d", r.Code)
	}

	// Ningún evento en audit_log debe conservar el actor_id del usuario borrado,
	// y debe existir user.account_deleted con auth_type=password y sin IP cruda.
	foundDeleted := false
	for _, ev := range fake.audits {
		if ev.actorID == created.User.ID {
			t.Fatalf("evento %q conservó actor_id tras borrado de cuenta", ev.action)
		}
		if ev.action == "user.account_deleted" {
			foundDeleted = true
			if ev.detail["auth_type"] != "password" {
				t.Fatalf("auth_type inesperado: %+v", ev.detail)
			}
			if ev.ipHash == "" || strings.Contains(ev.ipHash, "203.0.113") {
				t.Fatalf("ip_hash inválido en borrado: %q", ev.ipHash)
			}
		}
	}
	if !foundDeleted {
		t.Fatal("falta evento user.account_deleted en auditoría")
	}
}

func TestDeleteAccountOAuthOnly(t *testing.T) {
	srv, fake, h := newTestAuthServer(t)

	oauthID := "00000000-0000-0000-0000-000000000202"
	fake.seedUser(domain.User{
		ID:          oauthID,
		Email:       "tester-oauth@mednexo.local",
		HasPassword: false,
		CreatedAt:   time.Now().UTC(),
	})

	freshToken, _ := authn.Issue(srv.cfg.JWTSecret, oauthID, 15*time.Minute)

	// Sin confirm="DELETE" -> 400 confirmation_required.
	noConfirm := doJSON(h, http.MethodDelete, "/v1/me", freshToken, map[string]string{})
	if noConfirm.Code != http.StatusBadRequest || !strings.Contains(noConfirm.Body.String(), "confirmation_required") {
		t.Fatalf("esperado 400 confirmation_required, got %d (%s)", noConfirm.Code, noConfirm.Body.String())
	}

	// Token antiguo (emitido hace 20 min pero aún no expirado) -> 401 reauth_required.
	staleClaims := authn.Claims{
		Typ: "access",
		RegisteredClaims: jwt.RegisteredClaims{
			ID:        "jti-stale-reauth-test",
			Subject:   oauthID,
			Audience:  jwt.ClaimStrings{authn.DefaultAudience},
			IssuedAt:  jwt.NewNumericDate(time.Now().Add(-20 * time.Minute)),
			ExpiresAt: jwt.NewNumericDate(time.Now().Add(10 * time.Minute)),
			Issuer:    authn.DefaultIssuer,
		},
	}
	signingKey, err := authn.DeriveSigningKey(srv.cfg.JWTSecret)
	if err != nil {
		t.Fatalf("derivar clave de firma: %v", err)
	}
	staleToken, err := jwt.NewWithClaims(jwt.SigningMethodHS256, staleClaims).SignedString(signingKey)
	if err != nil {
		t.Fatalf("emitir stale token: %v", err)
	}
	staleRec := doJSON(h, http.MethodDelete, "/v1/me", staleToken, map[string]string{"confirm": "DELETE"})
	if staleRec.Code != http.StatusUnauthorized || !strings.Contains(staleRec.Body.String(), "reauth_required") {
		t.Fatalf("token antiguo debía exigir reautenticación (401 reauth_required), got %d (%s)", staleRec.Code, staleRec.Body.String())
	}

	// Token reciente + confirm="DELETE" -> 204 No Content.
	okDel := doJSON(h, http.MethodDelete, "/v1/me", freshToken, map[string]string{"confirm": "DELETE"})
	if okDel.Code != http.StatusNoContent {
		t.Fatalf("borrado OAuth-only debía responder 204, got %d (%s)", okDel.Code, okDel.Body.String())
	}
	if r := doJSON(h, http.MethodGet, "/v1/me", freshToken, nil); r.Code != http.StatusUnauthorized {
		t.Fatalf("/v1/me tras borrado OAuth debía responder 401, got %d", r.Code)
	}

	foundOAuthAudit := false
	for _, ev := range fake.audits {
		if ev.action == "user.account_deleted" && ev.detail["auth_type"] == "oauth" && ev.actorID == "" {
			foundOAuthAudit = true
		}
	}
	if !foundOAuthAudit {
		t.Fatal("se esperaba auditoría user.account_deleted con auth_type=oauth y actor_id vacío")
	}
}
