# Sesión Web Segura para PWA (#256 / E7-10)

## 1. Modelo de almacenamiento y resistencia a XSS/CSRF

- **Access token (JWT):** vive **exclusivamente en memoria RAM** (`PwaWebSessionManager`). Prohibido persistirlo en `localStorage`, `sessionStorage`, `IndexedDB` o `CacheStorage`.
- **Refresh token:** emitido por `apps/api` únicamente en la cookie `mednexo_refresh` (`HttpOnly; Secure; SameSite=Lax` o `Strict`, `Path=/v1/auth`) cuando el cliente envía `X-Client-Platform: pwa`. Nunca se incluye `refresh_token` en el JSON de respuesta.
- **Protección CSRF (Double-Submit):** la API emite `mednexo_csrf` (`HttpOnly=false; Secure; SameSite=Lax|Strict; Path=/`). Toda petición mutante PWA (`POST`, `PUT`, `DELETE`, incluyendo `/v1/auth/refresh`, `/v1/auth/logout` y `/v1/auth/logout-all`) exige la cabecera `X-CSRF-Token` igual en tiempo constante a la cookie `mednexo_csrf`.
- **CORS con credenciales:** `CORS_ALLOWED_ORIGINS` lista explícitamente el origen exacto de la PWA (nunca `*`), habilitando `Access-Control-Allow-Credentials: true` y permitiendo `X-CSRF-Token` y `X-Client-Platform`.
- **Rotación y detección de reuso:** `POST /v1/auth/refresh` invalida el refresh anterior en transacción atómica; presentar un refresh ya rotado revoca **todas** las sesiones activas del usuario (`ErrTokenReuse`) y limpia las cookies.
- **Gestión de sesiones y timeout de inactividad:**
  - `GET /v1/auth/sessions`: devuelve metadatos de sesiones activas (sin tokens).
  - `POST /v1/auth/logout`: revoca sesión actual y limpia cookies.
  - `POST /v1/auth/logout-all`: revoca todas las sesiones del usuario y limpia cookies.
  - `WEB_INACTIVITY_TIMEOUT` (default `30m`): informado al cliente como `inactivity_timeout_seconds`.

## 2. Compatibilidad Safari iOS / ITP y Smoke Test

1. **Despliegue Same-Site obligatorio:** servir la PWA y la API bajo el mismo dominio registrable (eTLD+1), por ejemplo `https://app.mednexo.example` y `https://api.mednexo.example`. Con dominios distintos, Safari ITP bloquea cookies cross-site incluso con `SameSite=None`.
2. **Cookies emitidas por servidor (HTTP `Set-Cookie`):** al ser fijadas por respuesta HTTPS del mismo eTLD+1 y no por `document.cookie`, no están sujetas al límite de 7 días de cookies creadas por JavaScript en Safari ITP.
3. **Checklist de Smoke Test en Safari iOS (iOS 17+/18+):**
   - Abrir PWA en Safari iOS y hacer login -> verificar que `document.cookie` NO contiene `mednexo_refresh` y `localStorage.length === 0`.
   - Recargar la pestaña -> `POST /v1/auth/refresh` con `credentials: 'include'` y `X-CSRF-Token` devuelve `200 OK` y regenera el access token en RAM.
   - Enviar `POST /v1/auth/refresh` sin `X-CSRF-Token` -> `403 csrf_invalid`.
   - Cerrar sesión (`POST /v1/auth/logout` o `/logout-all`) -> cookies expiradas (`Max-Age=0`), recargar muestra pantalla de login.
