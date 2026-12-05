# MedNexo Mobile (Flutter — Android)

Aplicación móvil **local-first** de MedNexo para médicos y estudiantes de medicina. Actualmente implementa autenticación, transcripción de voz (on-device o servidor), escaneo/OCR de documentos clínicos y validación visual de anonimización (DeID).

## Capacidades Actuales

- **Conexión al servidor con HTTPS obligatorio:** la URL base solo acepta `https` contra `mednexo-api.gardic-coder.dev`; en builds debug se permite `http` únicamente contra `localhost`, `127.0.0.1`, `::1` y `10.0.2.2` (emulador). El selector manual de URL existe solo en debug (`ALLOW_SERVER_OVERRIDE` + `kDebugMode`) y la URL persistida se valida al restaurar la sesión (#124).
- **Autenticación y gestión de cuenta (`lib/features/auth/` y `lib/features/account/`):**
  - **Acceso, registro y recuperación:** `LoginScreen` (incluye **«Continuar con Google»** dinámico según `GET /v1/auth/providers` y `--dart-define=GOOGLE_SERVER_CLIENT_ID=<Web Client ID>`, manejando `403 not_invited`, `409 account_exists` y cancelación), `RegisterScreen` con confirmación y reglas en vivo, y `PasswordRecoveryScreen` alineada al contrato `packages/contracts/schemas/auth-password-recovery.v1.schema.json` (presentada como *próximamente* hasta activar `ENABLE_PASSWORD_RECOVERY=true` cuando aterrice `#97` en el backend).
  - **Gestión de cuenta (`Ajustes → Cuenta`):** perfil (`has_password`, fecha de alta), cambio de contraseña (`POST /v1/auth/change-password`) con rotación y persistencia inmediata de tokens en Keystore, y eliminación permanente de cuenta (`DELETE /v1/me`) con verificación de identidad, confirmación explícita y borrado opcional (*crypto-shredding*) de los datos locales cifrados.
- **Ajustes de privacidad y almacenamiento (`lib/features/settings/`):**
  - **Privacidad y datos (`PrivacySettingsScreen` + `PrivacySettings`):** detalla el modelo *local-first* (qué permanece cifrado en el teléfono vs. qué viaja al servidor), permite copiar la URL pública `/privacy` y expone los interruptores **opt-in** independientes de telemetría *PII-free* (métricas anónimas y reportes de errores, apagados por defecto según ADR 0007).
  - **Almacenamiento local (`StorageSettingsScreen` + `StorageUsageService`):** muestra el tamaño real de la base de datos cifrada SQLCipher v4, caché temporal, modelos locales y conteos de registros; permite limpiar la caché temporal o borrar todos los datos locales tras confirmar escribiendo `BORRAR`.
- **Audio → Texto híbrido (Local ↔ Servidor):**
  - **Local (on-device):** Whisper cuantizado (`sherpa_onnx`, `arm64-v8a`) con descarga bajo demanda de `Whisper Base (~62 MB)` o `Whisper Small (~250 MB)` desde **Ajustes de IA** (icono superior derecho).
  - **Decodificador nativo Android:** convierte cualquier archivo (`.mp3`, `.m4a`, `.ogg`, `.opus`, `.aac`, `.flac`, `.wav`) a WAV 16 kHz mono usando `MediaExtractor` + `MediaCodec` sin dependencias pesadas.
  - **Servidor:** envía el audio al backend cuando el modo local está desactivado.
- **Imagen → Texto (OCR):**
  - **Escáner de documentos** (`google_mlkit_document_scanner`) con detección y ajuste manual de los 4 bordes y corrección de perspectiva.
  - **Pantalla de ajuste previa al envío** (`ImageReviewScreen`): zoom, rotación 90°, filtros previsualizables (**Original**, **Alto contraste**, **Documento B&N**, **Nitidez**), deslizador de intensidad y selector de motor (`RapidOCR` / `Tesseract`).
- **Persistencia local-first cifrada (`lib/storage/`) y CRUD de notas (`lib/features/notes/`):**
  - `NotesScreen`, `NoteEditorScreen` y `NoteDetailScreen`: creación, edición dinámica sobre los 8 `FieldType` de las plantillas (`SOAP`, `Evolución`, `Ingreso`, `Laboratorio` y personalizadas), estados **Borrador / Finalizada**, validación completa (`required`, `min`/`max`, `integer`, `maxLength`, `pattern`), autoguardado cifrado en copia temporal única (`note_autosave_draft`, esquema `v2`) con recuperación ante cierre de la app, protección de salida (`PopScope`), búsqueda *full-text* sin tildes (`FTS5`), filtros, ordenación y borrado con **Deshacer**.
  - Base de datos SQLite única (`mednexo_clinical.db` en `ApplicationSupportDirectory`) cifrada con **`Drift` + `SQLite3MultipleCiphers` (`sqlite3mc`) en modo SQLCipher v4** (AES-256-CBC + HMAC-SHA512), incluyendo el índice de búsqueda `notes_fts` (`FTS5 unicode61 remove_diacritics 2`).
  - Clave de cifrado **DEK aleatoria de 256 bits** custodiada en **Android Keystore** vía `flutter_secure_storage` (AES-GCM + RSA OAEP, `resetOnError: false`). Los tokens de sesión (`access_token`, `refresh_token`) también se custodian en Keystore con migración automática desde `SharedPreferences`.
  - **Esquema `v2` y migraciones *forward-only*:** `templates`, `template_versions`, `notes`, `note_field_values`, `notes_fts`, `user_calculators` y `note_autosave_draft` (slot único `id = 1`). Para evolucionar el esquema, incrementar `kCurrentDbSchemaVersion` y registrar el paso `vN` en `DatabaseMigrationPlan.production` (`lib/storage/migrations/database_migrations.dart`), añadiendo test de migración en `test/storage/encrypted_database_and_migrations_test.dart`.
  - **Exclusión de backups Android:** `android:allowBackup="false"` más `res/xml/data_extraction_rules.xml` (API 31+, cloud + D2D) y `res/xml/backup_rules.xml` (API ≤ 30).
  - **Recuperación segura ante fallo de Keystore:** ante cualquier error de descifrado, la app conserva intacto el archivo `.db` y muestra `StorageRecoveryScreen` exigiendo confirmación explícita antes de reiniciar.
- **Sistema de diseño y temas personalizables (`lib/design_system/`):**
  - Import único vía `package:mednexo/design_system/design_system.dart`.
  - **Tokens:** espaciado (`AppSpacing`), radios (`AppRadius`), tipografía clínica con soporte de cifras tabulares (`AppTypography`) y colores neutros + extensión semántica (`MedNexoSemanticColors`: `success`, `warning`, `info`).
  - **Apariencia personalizable (`ThemeController` + `ThemeScope`):** 5 paletas seleccionables (mostradas únicamente por su muestra de color en **Ajustes → Apariencia**) combinables con modo **Sistema**, **Claro** y **Oscuro** (calibrado para guardias nocturnas) con persistencia en `SharedPreferences`.
  - **Componentes base reutilizables:** `AppEmptyState`, `AppLoadingState` (indicador y modo `skeleton` con `AppSkeletonBox`/`AppSkeletonList`), `AppErrorState`, `AppInlineBanner` y `AppSectionCard`/`AppSectionHeader`.
- **Motor y catálogo de calculadoras clínicas (`lib/calculators/` y `assets/calculators/`):**
  - Motor declarativo JSON `v1` 100 % offline con conversión de unidades, validación de rangos y redondeo determinista (ADR 0011).
  - **Catálogo oficial inicial (7 calculadoras):** IMC (`imc`), Superficie Corporal Mosteller/Du Bois (`superficie_corporal`), Aclaramiento de Creatinina Cockcroft-Gault (`cockcroft_gault`), TFG CKD-EPI 2021 (`ckd_epi_2021`), Dosis por Peso (`dosis_peso`), Edad Gestacional y FPP FUM/Naegele (`edad_gestacional`) y Sodio Corregido Katz/Hillier (`sodio_corregido`), cubiertas con tests de valores clínicos de referencia.
- **UI de calculadoras clínicas (`lib/features/calculators/`):**
  - `CalculatorsScreen`: catálogo offline con búsqueda sin tildes, filtros por categoría y favoritos persistentes (`CalculatorFavoritesController` en `SharedPreferences`).
  - `CalculatorDetailScreen`: formulario dinámico dirigido por `CalculatorDefinition` (`number` con unidades, `select`, `boolean`, `date`), resultados con unidades intercambiables, interpretaciones semánticas, alertas no bloqueantes, copia al portapapeles y panel desplegable de pasos y conversiones.
- **Privacidad y validación DeID:**
  - Muestra el texto íntegro en local por defecto, con interruptor **«Vista anonimizada (validar DeID)»** para verificar qué identificadores detecta el motor local (`local_deid.dart`) y botón opcional para validar también contra `spaCy` del servidor sin guardar el texto.

## Pruebas

```bash
flutter pub get
flutter analyze
flutter test
```

## Compilación de APK y Versionado Automático

### En la nube (recomendado — GitHub Actions)
Al aceptar (mergear) una Pull Request hacia `master`, el workflow `.github/workflows/build-apk.yml`:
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
