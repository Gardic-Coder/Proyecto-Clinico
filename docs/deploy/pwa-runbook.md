# Runbook de despliegue PWA, headers HTTPS y Service Worker — MedNexo (#249)

## 1. Compilación de producción

```bash
cd apps/mobile
flutter build web --release
```

Salida desplegable: `apps/mobile/build/web/`.

## 2. Despliegue HTTPS y cabeceras obligatorias

Dos configuraciones versionadas listas para producción:
- **Caddy TLS directo:** [infra/deploy/Caddyfile.pwa.example](../../infra/deploy/Caddyfile.pwa.example)
- **Hosting estático / Cloudflare Pages:** [apps/mobile/web/_headers](../../apps/mobile/web/_headers)

Cabeceras mínimas verificadas por test:
- `Strict-Transport-Security: max-age=63072000; includeSubDomains; preload`
- `Content-Security-Policy`: `default-src 'self'`, `object-src 'none'`, `frame-ancestors 'none'`, `upgrade-insecure-requests`
- `Permissions-Policy`: restringe `geolocation`, `payment`, `usb`; habilita `camera=(self)` y `microphone=(self)`
- `Cross-Origin-Resource-Policy: same-origin`
- `Cache-Control: no-store, no-cache, must-revalidate, private` en `/v1/*`

## 3. Política de Service Worker (`apps/mobile/web/sw.js`)

- Cachea **exclusivamente** el app shell (`SHELL_ASSETS`: `index.html`, `manifest.json`, iconos).
- **Bypass estricto (network-only, `cache: 'no-store'`):**
  - Cualquier ruta `/v1/*` o `/api/*`,
  - Cualquier petición con cabecera `Authorization`,
  - Cualquier método distinto de `GET`,
  - Cualquier respuesta con `Cache-Control: no-store` o `private`.
- Al incrementar `SHELL_CACHE_VERSION`, `activate` elimina automáticamente versiones previas del caché.
- Al cerrar sesión, la app puede enviar `{ type: 'CLEAR_ALL_CACHES' }` al Service Worker.

## 4. Rollback rápido

1. Revertir el bundle estático en el servidor/CDN al artefacto de la release previa (o redesplegar el tag anterior).
2. `sw.js` y `index.html` se sirven con `Cache-Control: no-cache`, por lo que los clientes detectan la actualización en el siguiente arranque.
3. En caso de emergencia con un SW defectuoso, desplegar un `sw.js` kill-switch que ejecute `self.registration.unregister()` y limpie `caches.keys()`.

## 5. Checklist de Smoke Test en Safari iOS (PWA instalada)

1. Abrir la URL HTTPS en Safari iOS → botón Compartir → **Añadir a pantalla de inicio**.
2. Verificar icono `apple-touch-icon.png` (180×180), nombre `MedNexo` y apertura en modo `standalone` sin barra de URL.
3. Verificar safe areas (`env(safe-area-inset-*)`) en iPhone con notch / Dynamic Island y rotación landscape.
4. Activar modo avión: el app shell carga y muestra el aviso explícito de que el contenido clínico requiere nube cifrada.
5. Inspeccionar en Web Inspector que `CacheStorage` y `localStorage` no contienen PHI ni tokens.
