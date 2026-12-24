# Certificate Pinning SPKI con rotación segura (SEC-03b / #151)

> Runbook operativo de pinning TLS para publicación en Google Play Store y Apple TestFlight/App Store. Complementa [ADR 0014](adr/0014-tls-trust-store.md).

## 1. Alcance por plataforma

| Plataforma | Pinning SPKI | Trust store SO | Observaciones |
|---|---|---|---|
| **Android (nativo)** | Activo (`TlsPinEvaluator` + `createPinnedHttpClient`) | Activo (`network_security_config.xml`) | Tráfico claro prohibido en release (`cleartextTrafficPermitted="false"`) |
| **iOS (nativo)** | Activo (`TlsPinEvaluator` + `createPinnedHttpClient`) | Activo (ATS + Keychain) | Misma lógica SPKI SHA-256 con 2+ pins |
| **Web / PWA** | **Fuera de alcance** (`bypassedPlatformPwa`) | Trust store del navegador | Los navegadores no exponen TLS raw al JS; protegido por HTTPS + HSTS preload + CSP |

## 2. Diseño criptográfico (`lib/security/tls_pinning.dart`)

- **Pin por SPKI (SubjectPublicKeyInfo), nunca por certificado leaf:** permite renovar certificados con el mismo par de claves sin romper clientes desplegados.
- **Mínimo 2 pins activos obligatorios:** `TlsPinSet` rechaza cualquier configuración con menos de 2 hashes SHA-256 base64 (primario + backup).
- **Extracción ASN.1 DER:** `TlsPinEvaluator.extractSpkiFromX509Der()` extrae `SubjectPublicKeyInfo` del `TBSCertificate` y calcula su SHA-256 base64 con comparación en tiempo constante.
- **Modo local-first intacto:** el pinning solo interviene en llamadas HTTP; ante rechazo de certificado, las notas clínicas cifradas en SQLCipher siguen 100 % accesibles offline.

## 3. Procedimiento de rotación sin caída (ventana de convivencia)

1. Generar el nuevo par de claves / CSR en el servidor o CA intermedia de respaldo y extraer su SPKI SHA-256:
   ```bash
   openssl x509 -in new-cert.pem -pubkey -noout \
     | openssl pkey -pubin -outform der \
     | openssl dgst -sha256 -binary \
     | openssl enc -base64
   ```
2. Publicar una release de la app con `{ pin_actual, pin_backup_nuevo }` y fecha `expiresAt` a +180 días.
3. Esperar la ventana de adopción (mínimo 30 días o verificación de telemetría de versión mínima).
4. Rotar el certificado en el edge/origen al correspondiente a `pin_backup_nuevo`. Los clientes existentes validan sin interrupción contra el backup pin.
5. En la siguiente release, promover `pin_backup_nuevo` a primario y añadir un nuevo backup.

## 4. Procedimiento de emergencia (rotación imprevista / incidente)

- Si el edge (p. ej. Cloudflare) rota inesperadamente el certificado antes de que los usuarios actualicen:
  1. Activar el **kill switch controlado** (`setKillSwitchDisabled(true)`) o esperar expiración `failOpenOnExpiry: true`.
  2. La app sigue exigiendo **HTTPS obligatorio + allowlist estricta (`mednexo-api.gardic-coder.dev`) + trust store del sistema** (nunca permite hosts no autorizados ni HTTP claro).
  3. Las notas locales cifradas nunca se bloquean en ningún escenario.
  4. Publicar actualización con el nuevo par de pins SPKI.
