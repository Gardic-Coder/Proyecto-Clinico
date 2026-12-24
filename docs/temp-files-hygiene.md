# Gestión y limpieza de archivos temporales (#32)

MedNexo adopta higiene estricta de temporales para evitar que queden imágenes,
audios, páginas renderizadas de PDF/DOCX, artefactos parciales o buffers PII
residuales en el dispositivo.

## Contrato y puntos de limpieza

- **Contrato neutral:** `TempFileCleaner` (`apps/mobile/lib/platform/storage/temp_file_cleaner.dart`).
- **Implementación nativa:** `NativeTempFileCleaner` (`apps/mobile/lib/storage/temp_file_cleaner.dart`).
- **Implementación web:** `WebTempFileCleaner` (`apps/mobile/lib/platform/storage/web_clinical_storage.dart`).

### Momentos del ciclo de vida

1. **Al finalizar cada flujo:**
   - Grabación de audio (`AudioCaptureTab`): los archivos `mednexo-*.wav` propios
     se borran en `finally` tras transcribir, al descartar o al cerrar la vista.
   - Revisión/filtro de imagen (`ImageCaptureTab` / `ImageReviewScreen`): las
     copias filtradas `mednexo-filtered-*.jpg` y escaneos temporales se eliminan
     al concluir el envío o cancelar.
   - OCR on-device (`LocalOcrService`) e importación PDF/DOCX (`LocalPdfPageOcr`):
     borran sus temporales en `finally`.
   - Tren multipágina (`PageTrainController` / `PageTrainFileStore`): descarta
     las copias propias al quitar páginas, limpiar o salir.
2. **Al iniciar la app (`cleanOnStartup`):**
   - Vacía el directorio temporal privado (`getTemporaryDirectory`).
   - Borra huérfanos con prefijo propio (`mednexo_ocr_`, `mednexo-`, `mednexo_`,
     `page_train_`) en `Directory.systemTemp` tras un cierre inesperado.
   - Elimina descargas interrumpidas (`*.part` y staging `*.tmp`) en `models/`
     sin tocar modelos ya instalados y verificados.
3. **Al cerrar sesión o borrar cuenta (`cleanOnLogout`):**
   - Ejecuta la misma purga de temporales y además limpia los buffers efímeros
     en memoria registrados (mappings PII de captura) y hooks de caché web.

## Permisos mínimos (Android)

`apps/mobile/android/app/src/main/AndroidManifest.xml` no solicita permisos de
almacenamiento externo amplio (`READ_EXTERNAL_STORAGE`, `WRITE_EXTERNAL_STORAGE`,
`MANAGE_EXTERNAL_STORAGE`) y mantiene `android:allowBackup="false"`.
