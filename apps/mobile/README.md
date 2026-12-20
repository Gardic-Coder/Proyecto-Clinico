# MedNexo Mobile (Flutter — Android)

Aplicación móvil **local-first** de MedNexo para médicos y estudiantes de medicina. Implementa persistencia local cifrada (SQLCipher v4), gestión de plantillas clínicas (con protección de plantillas base), notas médicas y pacientes con timeline local, OCR on-device multipágina, mapeo heurístico de campos, filtro PII determinista, importación de `.pdf`/`.docx`, calculadoras clínicas y autenticación.

## Capacidades Actuales

- **Conexión al servidor con HTTPS obligatorio:** la URL base solo acepta `https` contra `mednexo-api.gardic-coder.dev`; en builds debug se permite `http` únicamente contra `localhost`, `127.0.0.1`, `::1` y `10.0.2.2` (emulador). El selector manual de URL existe solo en debug (`ALLOW_SERVER_OVERRIDE` + `kDebugMode`) y la URL persistida se valida al restaurar la sesión (#124).
- **Autenticación y gestión de cuenta (`lib/features/auth/` y `lib/features/account/`):**
  - **Acceso, registro y recuperación:** `LoginScreen` (incluye **«Continuar con Google»** dinámico según `GET /v1/auth/providers` y `--dart-define=GOOGLE_SERVER_CLIENT_ID=<Web Client ID>`, manejando `403 not_invited`, `409 account_exists` y cancelación), `RegisterScreen` con confirmación y reglas en vivo, y `PasswordRecoveryScreen` alineada al contrato `packages/contracts/schemas/auth-password-recovery.v1.schema.json` (el backend `#97` y `ApiClient` ya implementan `/v1/auth/password-reset/{request,confirm}`; se habilita en la app con `--dart-define=ENABLE_PASSWORD_RECOVERY=true`).
  - **Gestión de cuenta (`Ajustes → Cuenta`):** perfil (`has_password`, fecha de alta), cambio de contraseña (`POST /v1/auth/change-password`) con rotación y persistencia inmediata de tokens en Keystore, y eliminación permanente de cuenta (`DELETE /v1/me`) con verificación de identidad, confirmación explícita y borrado opcional (*crypto-shredding*) de los datos locales cifrados.
- **Plantillas clínicas (`lib/templates/` y `lib/features/templates/`):**
  - 4 plantillas oficiales base (`SOAP`, `Evolución`, `Ingreso`, `Laboratorio`) protegidas contra edición y eliminación en UI, registro y almacenamiento (se personalizan mediante **Duplicar y personalizar**).
  - CRUD completo de plantillas de usuario, versionado *Copy-on-Write* (editar no altera notas previas), búsqueda sin tildes, archivo/eliminación e importación/exportación JSON v2 (`#207`).
- **Persistencia local-first cifrada (`lib/storage/`), pacientes (`lib/patients/`) y notas (`lib/features/notes/`):**
  - `NotesScreen`, `NoteEditorScreen` y `NoteDetailScreen`: creación y edición dinámica sobre los 8 `FieldType`, estados **Borrador / Finalizada**, validación completa, autoguardado cifrado (`note_autosave_draft`) con recuperación ante cierre, búsqueda *full-text* sin tildes (`FTS5`), importación de `.pdf`/`.docx` con fallback OCR local (`#212`), paciente activo y `PatientTimelineScreen` (`#208`).
  - Base de datos SQLite única (`mednexo_clinical.db` en `ApplicationSupportDirectory`) cifrada con **`Drift` + `SQLite3MultipleCiphers` (`sqlite3mc`) en modo SQLCipher v4** (AES-256-CBC + HMAC-SHA512), con `notes_fts` y `patients_fts`.
  - Clave de cifrado **DEK aleatoria de 256 bits** custodiada en **Android Keystore** vía `flutter_secure_storage` (AES-GCM + RSA OAEP, `resetOnError: false`).
  - **Esquema `v4` y migraciones *forward-only*:** `templates`, `template_versions` (columnas v2: `anchors_json`, `layout_json`, `source_image_ref`, `source_text`), `patients`, `encounters`, `notes`, `note_field_values`, `note_fragments`, `notes_fts`, `patients_fts`, `user_calculators` y `note_autosave_draft` (con `fragments_json`). Ver [`docs/database-migrations.md`](../../docs/database-migrations.md).
  - **Exclusión de backups Android:** `android:allowBackup="false"` más `res/xml/data_extraction_rules.xml` y `res/xml/backup_rules.xml`.
  - **Recuperación segura ante fallo de Keystore:** `StorageRecoveryScreen` conserva intacto el `.db` y exige confirmación explícita antes de reiniciar.
- **Pipeline de ingesta y IA on-device (`lib/ai/` y `lib/notes/services/`):**
  - **OCR on-device (`LocalOcrService` + `PageTrainScreen`):** `google_mlkit_text_recognition` (Latin, 100 % offline, ~363 ms p50) con tren multipágina de hasta 10 páginas, ordenamiento, reintento y cancelación (`#27`, `#211`).
  - **Orquestador de ingesta y mapeo heurístico (`IngestionOrchestrator`, `HeuristicFieldMapBackend`, `NoteFragmentService`):** convierte bloques OCR/documento/texto en `NoteFragment`s deterministas y sugiere campos de plantilla en local (`#29`, `#204`, `#213`). *Pendiente de conectar en la UI del editor de notas como siguiente paso hacia la beta cerrada.*
  - **Filtro PII determinista fail-closed (`PiiFilter` / `PiiGateway`, `#210`):** 2 capas locales (paciente activo + regex/números dictados) con 0 fugas en el corpus adversarial (`#214`) y contrato único de tokens en `packages/contracts/schemas/pii-tokens.v1.schema.json`.
  - **Dictado / ASR (`lib/ai/local_asr_service.dart`, `#28`):** dictado nativo del teclado Android en campos de texto; Whisper local (`sherpa_onnx`) y captura remota permanecen detrás de `ENABLE_AI_CAPTURE=false`.
- **Ajustes de privacidad, almacenamiento y sistema de diseño (`lib/features/settings/`, `lib/design_system/`, tema v2 `#154`):**
  - `PrivacySettingsScreen` (política `/privacy` + toggles opt-in de telemetría PII-free) y `StorageSettingsScreen` (uso real y borrado seguro).
  - **Tokens v2 (`package:mednexo/design_system/design_system.dart`):** `AppSpacing`, `AppRadius`, `AppElevation`, `AppMotion`, `AppPlatformTokens` (paridad Android/iOS/PWA sin `kIsWeb`), `AppTypography` (cifras tabulares), `AppFieldPalette` (paleta categórica WCAG AA), `MedNexoPalette` (5 paletas AA claro/oscuro) y `MedNexoSemanticColors`.
  - **Componentes base y goldens:** `AppIconBadge`, `AppSectionCard`/`AppSectionHeader`, `AppEmptyState`, `AppErrorState`, `AppInlineBanner`, `AppLoadingState` y `ThemeAppearancePicker`; golden tests claro/oscuro en `test/design_system/design_system_v2_test.dart` (`flutter test --update-goldens test/design_system/design_system_v2_test.dart`).
- **Calculadoras clínicas (`lib/calculators/` y `lib/features/calculators/`):**
  - Motor declarativo JSON `v1` 100 % offline (ADR 0011) con 7 calculadoras oficiales (`imc`, `superficie_corporal`, `cockcroft_gault`, `ckd_epi_2021`, `dosis_peso`, `edad_gestacional`, `sodio_corregido`), búsqueda sin tildes y favoritos.
- **Base futura (en pausa para beta Android):** primitivas criptográficas Zero-Knowledge (`lib/security/`, `#251`) y shell inicial web/PWA con soporte claro/oscuro (`lib/web/web_shell.dart`, `#248`, `#154`).

## Pruebas

```bash
flutter pub get
flutter analyze
flutter test
```

## Compilación de APK y Versionado Automático

### En la nube (recomendado — GitHub Actions)
Por política de ahorro de minutos (`#262`, ver [`CONTRIBUTING.md`](../../CONTRIBUTING.md)), `.github/workflows/build-apk.yml` se dispara manualmente vía **`workflow_dispatch`** sobre `master` (no automáticamente en cada merge). Al ejecutarse:
1. Incrementa automáticamente `version:` en `pubspec.yaml` (`MAJOR.MINOR.PATCH+BUILD_NUMBER`).
2. Ejecuta `flutter analyze` y `flutter test`.
3. Compila `app-arm64-v8a-release.apk` (`--split-per-abi`) con la URL fija de producción.
4. Verifica que el APK esté firmado con el certificado esperado (`ANDROID_CERT_SHA256`).
5. Publica el APK como **GitHub Release** (`vX.Y.Z`) y como Artifact.

> **Firma release obligatoria (#125):** el build `--release` falla si no están definidos `KEYSTORE_PATH`, `KEYSTORE_PASSWORD`, `KEY_ALIAS` y `KEY_PASSWORD`. Ya **no** se usa la clave debug como fallback.
>
> En GitHub configura los secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` y `ANDROID_KEY_PASSWORD`, y la variable `ANDROID_CERT_SHA256` con el SHA-256 del certificado de firma. El workflow no permite inyectar una URL de API desde `workflow_dispatch`; el release siempre apunta a `https://mednexo-api.gardic-coder.dev`.

#### Obtener el SHA-256 del certificado

```bash
keytool -list -v \
  -keystore /ruta/a/mednexo-release.jks \
  -alias "$ANDROID_KEY_ALIAS" \
  -storepass "$ANDROID_KEYSTORE_PASSWORD" \
  | grep -i 'SHA256:'
```

Copia el valor sin `:` y en minúsculas en **Settings → Secrets and variables → Actions → Variables → `ANDROID_CERT_SHA256`**. Si rotas el keystore, actualiza también el SHA-1 en Google Cloud y este SHA-256.

El workflow verifica la firma dos veces: antes de subir el artifact y de nuevo antes de publicar el Release. Para comprobarla manualmente:

```bash
bash scripts/check-apk-signature.sh \
  apps/mobile/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk \
  "$ANDROID_CERT_SHA256"
```

### En local (consumo reducido de RAM)
Detén Docker (`make down`) antes de compilar en equipos de 8 GB RAM. El build release exige el keystore de release en el entorno:

```bash
export KEYSTORE_PATH=/ruta/a/mednexo-release.jks
export KEYSTORE_PASSWORD='...'
export KEY_ALIAS='...'
export KEY_PASSWORD='...'

flutter build apk --release \
  --target-platform android-arm64 \
  --split-per-abi \
  --dart-define=API_BASE_URL=https://mednexo-api.gardic-coder.dev
```

El APK queda en `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`. Sin esas variables el comando falla con un mensaje explícito.

> **Release solo habla HTTPS con el dominio oficial.** Un `--dart-define` con
> `http://` u otro host se ignora y se usa el default de producción (#124).
>
> Para probar contra la API local usa un build **debug**:
>
> ```bash
> # Emulador Android
> flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080
>
> # Dispositivo físico por USB
> adb reverse tcp:8080 tcp:8080
> flutter run --dart-define=API_BASE_URL=http://127.0.0.1:8080
> ```
>
> El tráfico claro está permitido en Android solo en debug y solo para esos
> hosts (`android/app/src/debug/res/xml/network_security_config.xml`). Las IPs
> LAN (`192.168.x.x`) ya no están permitidas; el flujo soportado es `adb reverse`.
