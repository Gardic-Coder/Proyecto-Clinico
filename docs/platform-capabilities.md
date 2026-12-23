# Plataforma y capacidades — #248

> Documento de trabajo de la Épica 7 (#258). Describe el acoplamiento nativo actual, la matriz de capacidades y el plan de slices de #248. No sustituye al [ADR 0018](adr/0018-pwa-ios-nube-zero-knowledge.md).

## 1. Objetivo

Aislar los servicios dependientes de plataforma para que Flutter Web compile sin arrastrar `dart:io`, ML Kit, `sherpa_onnx`, `sqlite3mc`, Keystore ni plugins exclusivos de Android/iOS, manteniendo Android e iOS sin regresión.

## 2. Estado de la primera slice (#248a)

Implementado:

- Target `web/` creado con `flutter create --platforms web`.
- `lib/main.dart` usa un bootstrap condicional:
  - Nativo: `lib/bootstrap/app_bootstrap_native.dart` → `MedNexoApp`.
  - Web: `lib/bootstrap/app_bootstrap_web.dart` → `MedNexoWebShell`.
- La condición es `dart.library.js_interop`, no `kIsWeb` disperso por la UI.
- `lib/web/web_shell.dart` es un shell mínimo sin Drift/ML Kit/sherpa/`dart:io`.
- `lib/platform/platform_capabilities.dart` define la matriz de capacidades.
- Test de shell web y matriz en `test/platform/web_shell_test.dart`.

Pendiente en #248b–#248d:

- Mover storage, secure storage, AI, recorder y file picker detrás de interfaces.
- Conectar la UI compartida a la PWA.
- Implementar el storage web cifrado y la nube ZK.

## 2.1. Slice de abstracción de plataforma (#248b)

Implementado en esta rama:

- `lib/platform/storage/clinical_storage.dart` define los contratos neutrales:
  `ClinicalStorage`, `NoteRepository`, `NoteDraftStore`, `StorageUsage`,
  `StorageUsageSnapshot`, `NoteAutosaveDraft`, `NoteSortOrder` y `StorageStatus`.
- `lib/platform/secure/secure_store.dart` define `SecretKeyValueStore`
  (`SecureKeyValueStore` como alias) y `SecureStore`.
- `lib/platform/platform_backend.dart` agrupa las implementaciones resueltas.
- Fábricas con importación condicional (`dart.library.js_interop`):
  - `storage_factory.dart` → `NativeClinicalStorage` (Drift/SQLCipher) o
    `WebClinicalStorage` (sin persistencia local todavía).
  - `secure_store_factory.dart` → Keystore/Keychain o almacén efímero web.
  - `platform_info.dart` → `isWebPlatform` resuelto en compilación.
- `LocalStorageController`, `DriftNoteRepository` y `DriftNoteDraftStore`
  implementan los contratos; la UI ya no importa Drift ni
  `LocalStorageController`.
- Token de sesión y DEK se resuelven con `createSecretKeyValueStore()`; en web
  no se persiste nada en `localStorage` (la sesión web segura llega en #256).
- `lib/platform/storage/file_store.dart` y `lib/platform/storage/database_factory.dart` completan los contratos de **#266 (`PlatformStorage`, `FileStore`, `SecureStore`, `DatabaseFactory`)**:
  - Nativo: `NativeFileStore` (`dart:io` + `path_provider`) y `NativeDatabaseFactory` (`LocalStorageController` + SQLCipher v4).
  - Web: `WebFileStore` (memoria efímera sin `dart:io`) y `WebDatabaseFactory` (`WebClinicalStorage`, nunca abre SQLite ni importa Drift).
- `lib/storage/storage.dart` usa exportación condicional (`dart.library.js_interop`) para nunca arrastrar implementaciones nativas al grafo web.
- Tests: `test/platform/storage_abstraction_test.dart` y `test/platform/platform_storage_files_test.dart` cubren selección nativo/web, aislamiento de imports, `FileStore`, `DatabaseFactory`, fallback y round-trip de `SecureStore`.

## 3. Inventario de acoplamiento

| Dependencia | Archivos principales | Uso | Destino |
|---|---|---|---|
| `dart:io` | `api/api_client.dart`, `ai/local_ocr_service.dart`, `ai/local_asr_service.dart`, `features/capture/*`, `storage/local_storage_controller.dart`, `storage/mednexo_database.dart`, `storage/storage_usage_service.dart` | `File`, `Directory`, `SocketException` | Interfaces `FileStore`, `HttpTransport`, `PlatformStorage`; web usa bytes/Blob. |
| `google_mlkit_text_recognition` | `ai/local_ocr_service.dart` | OCR on-device | `OcrBackend` nativo; web `ServerOcrBackend`. |
| `google_mlkit_document_scanner` | `spike_ocr_main.dart`, `features/capture/image_capture_tab.dart` | Escáner de documentos | `DocumentScanner` nativo; web file/camera input. |
| `sherpa_onnx` | `ai/local_asr_service.dart` | ASR Whisper local | `AsrBackend` nativo; web `ServerAsrBackend`. |
| `sqlite3` + `drift/native` + `sqlite3mc` | `storage/mednexo_database.dart`, repositorios Drift, `storage_usage_service.dart` | SQLCipher local | `DatabaseFactory` nativo; web storage cifrado en IndexedDB/OPFS. |
| `flutter_secure_storage` | `storage/secure_key_value_store.dart`, `app/state/session.dart` | Keystore/Keychain | `SecureStore` nativo; web cookies/WebCrypto. |
| `path_provider` | `ai/local_asr_service.dart`, `features/capture/*`, `storage/local_storage_controller.dart`, `storage/storage_usage_service.dart` | Directorios de app | `PlatformStorage`; web no aplica. |
| `record` | `features/capture/audio_capture_tab.dart` | Grabación de audio | `Recorder` nativo; web MediaRecorder (MP4/AAC o WebM/Opus). |
| `file_picker` / `image_picker` | `features/capture/audio_capture_tab.dart`, `features/capture/image_capture_tab.dart`, `spike_ocr_main.dart` | Archivos/cámara | `FilePicker`/`Camera`; web input file + getUserMedia. |

> `lib/app/router/app_routes.dart` tenía un `dart:io` sin uso; se eliminó en esta slice.

## 4. Matriz de capacidades

| Capacidad | Android | iOS | PWA/Web |
|---|---|---|---|
| IA local (OCR/ASR/embeddings/campos) | Sí | Sí, validando plugins | **No** |
| IA de servidor | Sí, opt-in | Sí, opt-in | **Obligatoria** |
| BD local cifrada | SQLCipher | SQLCipher | **No**; caché IndexedDB/OPFS cifrado |
| Sync cifrada | Opt-in | Opt-in | **Obligatoria** |
| DLC / Offline Plus | Sí | Sí | **No** |
| Grabación en background | Sí | Limitada por iOS | **No** |
| Compartir nativo | Sí | Sí | Web Share API si está disponible |

La fuente de verdad en código es `PlatformCapabilities` (`lib/platform/platform_capabilities.dart`). El bootstrap elige `native` o `web`; la UI no consulta `kIsWeb`.

## 5. Plan de slices de #248

| Slice | Alcance | Criterio |
|---|---|---|
| **#248a** | Web target, bootstrap condicional, shell mínimo, matriz, test | `flutter build web --release` compila y shell web carga. **Mergeado.** |
| **#248b** | `PlatformStorage`, `ClinicalStorage`, `FileStore`, `SecureStore`, `DatabaseFactory`, `StorageUsage`; storage nativo detrás de interfaces; web sin Drift | **Completado (#266).** UI compartida compila en web sin Drift/`dart:io`; backend IndexedDB/OPFS queda en #250. |
| **#248c** | `Recorder`, `PlatformFilePicker`, `Camera`, `NotificationService`, `ShareService`; implementaciones nativo/web (`MediaRecorder` MP4/WebM, `<input file>`, sin background en PWA) | **Completado (#267).** Captura/archivos aislados detrás de `PlatformMediaBundle` con selección condicional (`dart.library.js_interop`). |
| **#248d** | `OcrBackend`, `AsrBackend`, `FieldMapBackend`, `RagBackend`; `CapabilityRegistry`; selección por plataforma y telemetría PII-free | **Completado (#268).** Web usa server/heurístico y bloquea modelos locales; nativo usa local/DLC con fallback. |

## 6. Estrategia de storage web (para #248b/#250)

- No se usa SQLCipher en web.
- Caché cifrada en IndexedDB/OPFS; la nube es la fuente de verdad.
- Sin texto plano ni tokens en `localStorage`.
- Service worker solo app shell; nunca cachea respuestas con PHI.
- La UI compartida recibe una implementación de storage web que puede estar vacía y mostrar “requiere nube”.

## 7. Verificación

```bash
cd apps/mobile
flutter analyze
flutter test
flutter build web --release
```

Resultados de esta rama (Linux x64):

- `flutter analyze`: **No issues found**.
- `flutter test`: **218 tests verdes**.
- `flutter build web --release`: **✓ Built build/web**, sin Drift, `sqlite3`,
  `dart:ffi`, `flutter_secure_storage` ni plugins de captura en el grafo web.

Android/iOS:

```bash
flutter build apk --debug
# iOS requiere macOS/Xcode; se valida en #257.
```

## 8. Riesgos

- El shell web actual no es la PWA final; evita arrastrar dependencias nativas, pero la UI compartida aún no corre en web.
- `flutter_secure_storage` y `drift` tienen soporte web distinto; no se asume que la implementación nativa funcione en web.
- Safari iOS puede expulsar IndexedDB/OPFS; la nube ZK es obligatoria (#250/#253).
- La media de OCR/ASR en web expone PHI transitoria; requiere consentimiento y TTL (#255).
- El target `web/` creado por Flutter trae iconos por defecto; #249 los sustituye por la identidad de marca.
