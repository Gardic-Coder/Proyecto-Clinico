# Target iOS nativo y Runbook de Sideloading interno (#257)

> Canal interno para compilar un `.ipa` sin firma en GitHub Actions (`macos-latest`) e instalarlo en un iPhone propio sin cuenta Apple Developer de pago ni Mac local. Para distribución pública futura se migrará a TestFlight / App Store.

## 1. Requisitos y matriz de compatibilidad de plugins (iOS >= 15.0)

| Plugin / Módulo | Soporte iOS 15+ | Notas / Protección |
|---|---|---|
| `sqlite3` (`sqlite3mc` SQLCipher) | Sí | Base de datos local cifrada con protección `NSFileProtectionCompleteUnlessOpen` |
| `flutter_secure_storage` | Sí | Custodia DEK y tokens en **iOS Keychain** (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) |
| `google_mlkit_text_recognition` | Sí (iOS 15.5+ recomendado) | OCR 100 % on-device |
| `google_mlkit_document_scanner` | Solo Android | En iOS hace fallback automático a cámara/selector de fotos (`image_picker`) |
| `sherpa_onnx` | Sí (arm64) | ASR offline en primer plano |
| `record` | Sí (primer plano) | Requiere `NSMicrophoneUsageDescription`; **sin grabación en background** |
| `file_picker` / `image_picker` | Sí | Requieren `NSPhotoLibraryUsageDescription` / `NSCameraUsageDescription` |
| `google_sign_in` | Sí (requiere URL scheme OAuth) | En canal interno sin cuenta Developer usar email/contraseña o configurar Client ID iOS |

## 2. Limitaciones conocidas del canal con Apple ID gratuito

1. **Caducidad de 7 días:** la firma con Apple ID gratuito expira cada 7 días y requiere re-firmar / refrescar vía Sideloadly o AltServer.
2. **Máximo 3 apps firmadas simultáneamente** por dispositivo iOS.
3. **Sin notificaciones push remotas (APNs)** ni capacidades de pago de Apple Developer (Associated Domains / iCloud).
4. **Sin grabación de audio en segundo plano** ni hot reload en builds release.
5. **Seguridad en CI:** el workflow `.github/workflows/ios-unsigned-ipa.yml` **no usa certificados ni secretos de Apple**; produce un `.ipa` sin firmar + `mednexo-ios-unsigned.ipa.sha256`.

## 3. Generación y descarga del `.ipa` sin firmar

1. En GitHub → **Actions** → **iOS Unsigned IPA (Sideloading interno)** → **Run workflow**.
2. Descargar el artefacto `mednexo-ios-unsigned-ipa` y comprobar integridad:
   ```bash
   sha256sum -c mednexo-ios-unsigned.ipa.sha256
   ```

## 4. Instalación en iPhone propio (Sideloadly o AltServer)

### Opción A — Sideloadly (Windows / macOS)
1. Conectar el iPhone por USB y activar **Modo de desarrollador** (*Ajustes → Privacidad y seguridad → Modo de desarrollador*).
2. Abrir **Sideloadly**, arrastrar `mednexo-ios-unsigned.ipa`, introducir el Apple ID gratuito y pulsar **Start**.
3. En el iPhone: *Ajustes → General → VPN y gestión de dispositivos* → confiar en el perfil del Apple ID.

### Opción B — AltServer / AltStore (refresco automático por Wi-Fi)
1. Instalar AltServer en PC/Mac y AltStore en el iPhone.
2. Abrir `mednexo-ios-unsigned.ipa` desde AltStore → el refresco de 7 días se realiza automáticamente en la misma red Wi-Fi.

## 5. Reinstalación y troubleshooting

- **La app deja de abrir al día 8:** re-firmar con Sideloadly/AltStore usando el mismo Apple ID y Bundle ID; los datos cifrados locales en el contenedor de la app y Keychain se conservan si no se desinstala.
- **Error `maximum number of apps reached`:** desactivar/eliminar otra app sideloaded (límite de 3 con Apple ID gratuito).
- **Error de cámara/micrófono:** comprobar permisos en *Ajustes → MedNexo*.
- **Smoke test mínimo en dispositivo:** abrir app → login → crear y guardar nota local cifrada → sincronización ZK → exportar PDF.
