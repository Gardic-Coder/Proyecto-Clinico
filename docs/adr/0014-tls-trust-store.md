# ADR 0014 — Confianza TLS: trust store del sistema, pinning diferido a Ola 4

- **Estado:** Aceptado para la beta cerrada / pinning pendiente (Ola 4, #151)
- **Fecha:** 2026-12-05
- **Contexto:** Issue #124 (SEC-03, Ola 2.5), auditoría externa CWE-319/CWE-295
- **Relacionado:** [ADR 0007](0007-telemetria-pii-free.md), [ADR 0013](0013-rate-limiting-postgres-y-redis.md), issue #151

## Contexto

La app habla con `https://mednexo-api.gardic-coder.dev` a través de Cloudflare
Tunnel. Antes de #124 aceptaba `http`, cualquier host y restauraba una URL
persistida sin validar, lo que permitía interceptar credenciales, refresh
tokens y texto clínico.

#124 cierra ese vector con tres medidas:

1. `usesCleartextTraffic="false"` y `networkSecurityConfig` que solo permite
   tráfico claro hacia hosts locales en builds debug.
2. Validación de la URL base: `https` obligatorio contra una allowlist fija
   (`mednexo-api.gardic-coder.dev`), sin credenciales, query, fragment ni path.
3. `ALLOW_SERVER_OVERRIDE` condicionado a `kDebugMode`, por lo que un
   `--dart-define` no puede activarlo en release.

Queda por decidir si además se fija el certificado del servidor (certificate
pinning). Sin pinning, un atacante con una CA comprometida —o un usuario que
instale una CA propia— podría hacer MITM aunque la URL sea correcta.

## Decisión

Para la beta cerrada se **delega la validación TLS en el trust store del
sistema** (Android/Apple) y se pospone el pinning a la Ola 4, con seguimiento
en **#151**, como requisito previo a publicar en Google Play.

Motivos:

- Cloudflare rota los certificados del edge (Google Trust Services / Let's
  Encrypt, vigencia ~90 días). Un pin fijo sin backup ni plan de rotación deja
  la app inutilizable en la siguiente renovación.
- El APK de la beta se distribuye fuera de Play Store, sin actualización
  forzada ni canal de recuperación remoto.
- El riesgo residual requiere una CA comprometida o una CA instalada por el
  usuario; no es el vector principal de la beta.
- Las mitigaciones actuales ya reducen el impacto: HTTPS obligatorio,
  allowlist estricta, HSTS en el edge (#143) y `audit_log` sin PII.

## Requisitos para revisar la decisión (Ola 4, #151)

Antes de publicar en Play Store hay que implementar o volver a evaluar:

1. Pinning por **SPKI** con al menos dos pins (primario + backup) y rotación
   documentada antes de cada cambio de certificado.
2. Mecanismo de recuperación o kill switch para no bloquear la app si el pin
   falla por una rotación imprevista.
3. Compatibilidad con el modo local-first: el pinning nunca debe impedir el
   acceso a las notas cifradas locales.
4. Tests de pin válido, pin inválido, rotación con backup y host no permitido.
5. Runbook de incidente/rotación y verificación de que el APK release sigue
   sin tráfico claro.

## Consecuencias

- **Positivas:** cero fricción operativa mientras el certificado rote; se evita
  el riesgo de brickear la app por un pin caducado; la beta sigue siendo
  instalable y actualizable.
- **Negativas:** un MITM con CA de confianza no se detecta. Aceptado y
  registrado como riesgo residual hasta #151.
- **Revisión:** al preparar la publicación en Play Store o si se adopta un
  certificado propio con rotación controlada, esta ADR se supersede con la
  estrategia de pinning implementada.

## Actualización Ola 4 (#151 / SEC-03b)

Se implementó pinning por **SPKI SHA-256** (`apps/mobile/lib/security/tls_pinning.dart` y `tls_pinned_client*.dart`) para apps nativas (Android e iOS) con:
- Exigencia estructural de al menos **2 pins activos** (primario + backup).
- **Fail-open controlado** por expiración (`expiresAt`) y **kill switch** operativo únicamente para `mednexo-api.gardic-coder.dev`, sin desactivar jamás HTTPS ni la allowlist de hosts.
- Preservación total del acceso local offline a SQLCipher ante cualquier error de pinning.
- Declaración explícita de que **PWA queda fuera de alcance** (confianza TLS delegada en el navegador).

Ver runbook completo de rotación e incidentes en [docs/tls-certificate-pinning.md](../tls-certificate-pinning.md).
