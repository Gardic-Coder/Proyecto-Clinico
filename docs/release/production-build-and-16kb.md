# Build de Producción, Firma Release y Verificación 16 KB (#37)

> Procedimiento reproducible para generar y verificar releases de MedNexo en Android (con/sin DLC), Web/PWA e iOS interno (`#257`).

## 1. Firma release persistente (Android)

`apps/mobile/android/app/build.gradle.kts` exige en modo **fail-closed** las 4 variables de entorno para cualquier tarea `assembleRelease` / `bundleRelease` / `packageRelease` (sin fallback a la clave debug):

- `KEYSTORE_PATH`
- `KEYSTORE_PASSWORD`
- `KEY_ALIAS`
- `KEY_PASSWORD`

El keystore de producción se custodia cifrado fuera del repositorio (GitHub Secret `ANDROID_KEYSTORE_BASE64` + bóveda offline del responsable).

## 2. Build reproducible: con/sin DLC y PWA

### 2.1 Android base (≤ 80 MB · sin pesos DLC embebidos)
Los pesos de modelos Offline Plus (ONNX + índice RAG) **nunca** se empaquetan dentro del APK/AAB base: se descargan bajo demanda tras la compra/activación (`#236` / `#244`), manteniendo el APK base ≤ 80 MB.

```bash
cd apps/mobile
flutter pub get --enforce-lockfile
flutter build appbundle --release \
  --dart-define=API_BASE_URL=https://mednexo-api.gardic-coder.dev
flutter build apk --release --split-per-abi \
  --dart-define=API_BASE_URL=https://mednexo-api.gardic-coder.dev
```

### 2.2 Verificación obligatoria de páginas de 16 KB, tamaño y firma (incluyendo libs ONNX/DLC)
```bash
python scripts/release/verify_apk_release.py \
  apps/mobile/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk \
  --max-size-mb 80

# Auto-verificación del script en CI (sin requerir APK previo)
python scripts/release/verify_apk_release.py --selftest
```

El verificador inspecciona los encabezados ELF64 `PT_LOAD` de todas las librerías nativas (`libsherpa-onnx*.so`, `libonnxruntime*.so`, `libsqlite3*.so`, ML Kit) garantizando `p_align >= 16384`, alineación ZIP de 16 KB para librerías almacenadas sin compresión, tamaño base ≤ 80 MB y firma release válida (no debug).

### 2.3 Web / PWA release
```bash
cd apps/mobile
flutter build web --release
```
Ver runbook completo de despliegue HTTPS, headers y Service Worker en [docs/deploy/pwa-runbook.md](../deploy/pwa-runbook.md).

### 2.4 iOS interno (`.ipa` sin firma / sideloading)
Ver [docs/ios/sideloading-runbook.md](../ios/sideloading-runbook.md) (`#257`) y el workflow `.github/workflows/ios-unsigned-ipa.yml`.
