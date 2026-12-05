# ADR 0012 — OAuth con Google, Allowlist y Demo Cerrada

- **Estado:** Aceptado (MVP — Ola 1)
- **Issue:** [#55](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/55) *(nota: originalmente referenciado como ADR 0009 en el backlog antes de asignar 0009–0011 a los spikes de BD local, OCR on-device y calculadoras)*
- **Relacionado con:** [#53](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/53) (OAuth backend), [#54](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/54) (login Google en app), [#103](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/103) (firma estable CI y manejo explícito de errores Credential Manager), [ADR 0005](0005-local-first-cifrado.md) y [ADR 0007](0007-telemetria-pii-free.md).

---

## 1. Contexto

Durante la beta cerrada de MedNexo queremos ofrecer acceso rápido con cuenta de Google además de correo + contraseña, manteniendo tres garantías estrictas:

1. **Control de acceso en beta cerrada (`DEMO_MODE`):** únicamente profesionales e invitados autorizados pueden crear o abrir sesión en el servidor público (`https://mednexo-api.gardic-coder.dev`).
2. **Privacidad estricta (ADR 0005 y ADR 0007):** el servidor solo gestiona identidad de cuenta y telemetría técnica agregada, nunca datos clínicos ni PII en logs.
3. **Arquitectura simple y auditable:** sin redirecciones OAuth web complejas ni sesiones de terceros persistidas en el servidor.

---

## 2. Decisión

### 2.1 Flujo de ID Token nativo (sin Authorization Code ni Redirect URI)

En el MVP Android se utiliza el flujo nativo de **ID Token OIDC** mediante `google_sign_in` 7.x (Android Credential Manager) y verificación directa en `apps/api`:

```text
App Android (Flutter + google_sign_in 7.x / Credential Manager)
  1. GET /v1/auth/providers  ──>  { password, google, password_reset, demo_mode }
  2. GoogleSignIn.instance.initialize(serverClientId: WEB_CLIENT_ID)
  3. authenticate()  ──>  Google Play Services valida (applicationId + SHA-1) y devuelve id_token OIDC
  4. POST /v1/auth/oauth/google { "id_token": "<JWT de Google>" }
         │
         ▼
Backend Go (apps/api)
  5. Descarga/cachea claves públicas JWKS de Google (https://www.googleapis.com/oauth2/v3/certs)
  6. Verifica firma RS256, iss, aud ∈ GOOGLE_OAUTH_CLIENT_IDS, exp, iat y email_verified == true
  7. Evalúa allowlist si DEMO_MODE=true (email exacto o dominio permitido)
  8. Resuelve identidad en `user_identities(provider='google', provider_subject=sub)` (SIN auto-link)
  9. Emite tokens propios de MedNexo (access JWT 15 min + refresh rotatorio 30 d) y descarta el id_token
```

**Por qué no usamos Authorization Code + PKCE + Redirect URI en el MVP:**
- Solo necesitamos **autenticación** (identidad `sub` + `email` verificado), **no** acceso a APIs de Google (Drive, Calendar, Gmail).
- El flujo nativo con Credential Manager evita navegadores externos, custom schemes y gestión de `client_secret` en el servidor.

---

### 2.2 Verificación en backend y emisión de JWT propios

El endpoint `POST /v1/auth/oauth/google` aplica las siguientes validaciones obligatorias (fail-closed):

| Validación | Regla aplicada | Error HTTP si falla |
|---|---|---|
| Proveedor activo | `GOOGLE_OAUTH_CLIENT_IDS` no vacío | `503 provider_disabled` |
| Firma criptográfica | RS256 contra JWKS oficial de Google (con caché y refresco ante `kid` desconocido) | `401 invalid_token` |
| Emisor (`iss`) | Exactamente `https://accounts.google.com` o `accounts.google.com` | `401 invalid_token` |
| Audiencia (`aud`) | Debe coincidir con un valor de `GOOGLE_OAUTH_CLIENT_IDS` (Web Client ID) | `401 invalid_token` |
| Vigencia (`exp`, `iat`) | No expirado y `iat` razonable (con tolerancia de reloj acotada) | `401 invalid_token` |
| Correo verificado | `email_verified == true` y `sub` no vacío | `401 email_not_verified` |
| Allowlist beta cerrada | Si `DEMO_MODE=true`, el correo o su dominio debe estar autorizado | `403 not_invited` |

Tras validar, `apps/api` emite **exclusivamente tokens propios** (`access_token` HS256 de 15 min + `refresh_token` opaco con rotación transaccional de 30 días). La app almacena únicamente esos tokens propios en Android Keystore (`SecureKeyValueStore`).

---

### 2.3 Política de allowlist (`DEMO_MODE`) y evolución al crecer

La beta cerrada se controla por variables de entorno en `/opt/mednexo/.env`:

- `DEMO_MODE=true|false`
- `DEMO_ALLOWED_EMAILS`: lista separada por comas de correos exactos (normalizados a minúsculas).
- `DEMO_ALLOWED_DOMAINS`: lista separada por comas de dominios permitidos (ej. `hospital.edu.ve`).
- **Fail-closed al arranque:** si `DEMO_MODE=true` y tanto `DEMO_ALLOWED_EMAILS` como `DEMO_ALLOWED_DOMAINS` están vacíos, `apps/api` rechaza arrancar para evitar una beta accidentalmente abierta o bloqueada por error.
- La allowlist se aplica tanto a `POST /v1/auth/register` como a `POST /v1/auth/oauth/google`.

**Qué pasa al crecer más allá de la beta cerrada:**
1. **Fase 1 (0–100 testers):** mantener `DEMO_MODE=true` con emails/dominios en `.env` (cambio en segundos reiniciando solo `api`).
2. **Fase 2 (100–500 usuarios / cohortes institucionales):** migrar la allowlist a una tabla Postgres `invitations(code_hash, email, domain, expires_at, used_at)` gestionable sin reiniciar el contenedor.
3. **Fase 3 (apertura pública):** desactivar `DEMO_MODE=false` (manteniendo rate limits y verificación de correo).

---

### 2.4 Regla de NO auto-link con cuentas de contraseña

Si un usuario inicia sesión con Google usando un correo `X` que **ya existe** en `users` con contraseña local (`has_password = true`) y sin fila previa en `user_identities(provider='google')`:

- El backend **NO** vincula automáticamente ambas cuentas.
- Devuelve `409 Conflict` (`code: "account_exists"`).
- La app muestra un mensaje claro indicando que esa cuenta ya existe con correo y contraseña y debe iniciar sesión con su contraseña.

**Motivo de seguridad:** evita ataques de *pre-hijacking* y *account takeover* (por ejemplo, si un atacante registró previamente un correo no verificado o si un proveedor externo reasigna un correo corporativo). En el futuro, la vinculación de métodos múltiples solo podrá hacerse **explícitamente desde una sesión autenticada** dentro de *Ajustes → Cuenta*.

---

### 2.5 Logout, revocación y borrado de cuenta

- **Logout (`POST /v1/auth/logout`):** revoca el `refresh_token` actual en Postgres, borra los tokens locales del Keystore y ejecuta `GoogleSignIn.signOut()` (tolerante a fallos) para que el usuario pueda elegir otra cuenta la próxima vez. **No** borra la base de datos clínica local.
- **Cambio de contraseña (`POST /v1/auth/change-password`):** bloqueado con `409 Conflict` en cuentas OAuth-only (`has_password = false`); la app oculta esa opción en *Cuenta*.
- **Borrado de cuenta (`DELETE /v1/me`):**
  - Cuentas con contraseña (`has_password = true`): exigen la contraseña actual.
  - Cuentas OAuth-only (`has_password = false`): exigen confirmación explícita `{"confirm": "DELETE"}` y que el `access_token` haya sido emitido recientemente (re-autenticación fresca ≤ 15 min).
  - En Postgres se eliminan `users`, `user_identities` y `refresh_tokens` en cascada.
  - En el dispositivo, la app ofrece una casilla activada por defecto para ejecutar también `wipeAllLocalData()` (crypto-shredding de la DEK y borrado de `.db`/`-wal`/`-shm`).

---

### 2.6 Datos que NO se guardan ni se registran

Por cumplimiento estricto de privacidad:
- **Nunca se persiste** el `id_token` de Google (ni en Postgres, ni en discos temporales, ni en el Keystore del teléfono).
- **Nunca se solicitan ni guardan** `access_token` o `refresh_token` de Google (no pedimos scopes de Google Workspace).
- **Nunca se registran correos, nombres, tokens ni `sub`** en logs estructurados (`slog`) ni en `audit_log` (solo `user_id` opaco y tipo de evento técnico).
- **No se almacena foto de perfil** ni metadatos innecesarios del perfil de Google.

---

### 2.7 Límites de Google OAuth en modo Testing y verificación futura

- En Google Cloud Console → *OAuth consent screen*, una app en modo **Testing** admite hasta **100 usuarios de prueba** añadidos manualmente.
- Como MedNexo solo solicita los scopes básicos no sensibles (`openid`, `email`, `profile`), **no requiere auditoría de seguridad CASA ni verificación de scopes restringidos**.
- **Cuándo pasar a modo Production:** al superar los 100 usuarios o publicar en Google Play (Open/Production). Al publicar en modo Production solo con `openid email profile`, Google únicamente exige dominio verificado y URL pública de política de privacidad (`/privacy`, ya servida por `apps/api`), con una revisión ligera de marca si se sube logotipo personalizado.

---

### 2.8 Relación con ADR 0005 y ADR 0007

- **[ADR 0005 (Local-first cifrado)](0005-local-first-cifrado.md):** la autenticación remota (contraseña o Google) es **independiente** de la clave de cifrado local (DEK en Android Keystore). Un cambio de sesión, revocación o desconexión temporal de red nunca impide leer las notas cifradas locales, y el borrado de datos locales es siempre una acción explícita del usuario.
- **[ADR 0007 (Telemetría PII-free)](0007-telemetria-pii-free.md):** los eventos de autenticación y errores técnicos nunca incluyen `email`, `id_token` ni mensajes crudos de excepción que puedan contener identificadores personales. La conexión a Google Play Services / Credential Manager es estrictamente para autenticación iniciada por el usuario al pulsar *«Continuar con Google»*.

---

## 3. Checklist externo de despliegue y auditoría

Antes de liberar una compilación con Google Sign-In a testers:

- [ ] **Google Cloud Console — Consent Screen:** tipo *External*, nombre *MedNexo*, correo de soporte, enlace de privacidad `https://mednexo-api.gardic-coder.dev/privacy`, scopes solo `openid`, `email`, `profile`. Si está en *Testing*, los correos de testers agregados en *Test users*.
- [ ] **Google Cloud Console — Cliente Web:** crear credencial tipo *Aplicación web* y copiar su **Web Client ID** (`...apps.googleusercontent.com`).
- [ ] **Google Cloud Console — Clientes Android:** crear credencial(es) tipo *Android* con paquete `com.proyectoclinico.mednexo` y la huella **SHA-1** del keystore usado en CI (`ANDROID_KEYSTORE_BASE64`) y, si aplica, del keystore debug local.
- [ ] **GitHub Secrets (`build-apk.yml`):**
  - `GOOGLE_SERVER_CLIENT_ID_DEBUG` y `GOOGLE_SERVER_CLIENT_ID_RELEASE` con el **Web Client ID** (nunca el Android Client ID).
  - `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` y `ANDROID_KEY_PASSWORD` configurados para garantizar SHA-1 estable tanto en `develop` como en `master` (`#103`). En `master` son obligatorios: el build release falla sin ellos (`#125`).
  - Variable `ANDROID_CERT_SHA256` con el SHA-256 del certificado de release; el workflow la compara antes de publicar el APK (`#125`).
- [ ] **VPS (`/opt/mednexo/.env`):**
  - `GOOGLE_OAUTH_CLIENT_IDS=<WEB_CLIENT_ID>`
  - `DEMO_MODE=true` + `DEMO_ALLOWED_EMAILS` / `DEMO_ALLOWED_DOMAINS`
  - Verificación pública: `curl -s https://mednexo-api.gardic-coder.dev/v1/auth/providers` devuelve `"google": true`.

---

## 4. Extensibilidad: qué cambia al añadir Apple o Microsoft

El modelo actual está diseñado para soportar múltiples proveedores OIDC sin reescribir la base ni migrar cuentas existentes:

1. **Base de datos (sin cambios de esquema):** `user_identities(id, user_id, provider, provider_subject, created_at)` ya tiene clave única `(provider, provider_subject)`. Solo se insertan filas con `provider = 'apple'` o `provider = 'microsoft'`.
2. **Backend (`apps/api`):**
   - Añadir verificador JWKS del proveedor (Apple `https://appleid.apple.com/auth/keys`; Microsoft `https://login.microsoftonline.com/common/discovery/v2.0/keys`) y sus variables de entorno (`APPLE_OAUTH_CLIENT_IDS`, `MICROSOFT_OAUTH_CLIENT_IDS`).
   - Registrar `POST /v1/auth/oauth/apple` y/o `POST /v1/auth/oauth/microsoft` reutilizando la misma lógica de allowlist, regla de no auto-link y emisión de JWT propios.
   - Exponer `"apple": bool` / `"microsoft": bool` en `GET /v1/auth/providers`.
   - Considerar *Apple Private Relay* (`@privaterelay.appleid.com`) en la política de allowlist si se usa `DEMO_ALLOWED_DOMAINS`.
3. **App móvil (`apps/mobile`):**
   - Implementar un cliente equivalente a `GoogleAuthClient` (`AppleAuthClient` / `MicrosoftAuthClient`) y mostrar el botón en `LoginScreen` según `AuthProviders`.
   - `Session`, Keystore, `DELETE /v1/me` y la regla `hasPassword = false` ya son agnósticos al proveedor y no requieren cambios.
