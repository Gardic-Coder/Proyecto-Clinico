# Backup y restauración local cifrada `.mnx` (#39)

## Propósito y relación con la nube ZK

- **Android/iOS local-first:** el archivo `.mnx` permite exportar y restaurar
  toda la base clínica cifrada al cambiar de teléfono sin depender de servidores.
- **PWA / nube ZK (ADR 0018):** la sincronización cifrada es complementaria en
  nativo y obligatoria en PWA; la PWA no utiliza backups locales `.mnx`.
- **Sin contradicción:** un archivo `.mnx` es una copia portátil protegida con
  contraseña elegida por el usuario y **nunca** incluye la frase de recuperación
  de 24 palabras, ni la DEK local, ni la MK en claro.

## Formato criptográfico `.mnx`

- **Derivación de clave:** Argon2id v1 (`m=64 MiB, t=3, p=1`, salt aleatorio de 16 B).
- **Cifrado autenticado:** AES-256-GCM (IV de 12 B, auth tag de 16 B) con AAD
  canónica (`mednexo-backup-mnx|<contract_version>|<key_version>|<kdf_alg>|<kdf_ver>`).
- **Integridad interna:** payload JSON v2 comprimido con gzip y verificado con
  checksum SHA-256 tras el descifrado.

## Contenido incluido y excluido

- **Incluye:** `patients`, `encounters`, `templates`, `template_versions` (con
  anclas y layout v2), `notes`, `note_field_values`, `note_fragments`,
  `user_calculators` y `user_anchors`.
- **Excluye:** vectores regenerables (RAG ligero, embeddings ONNX), modelos
  Whisper/DLC, DEK, MK y frase de recuperación.

## Compatibilidad de versiones

- Backups `contract_version: 1` (legacy sin `patients` ni `note_fragments`) se
  migran automáticamente a v2 durante la restauración asignando el paciente
  placeholder y generando fragmentos desde `note_field_values`.
- Versiones futuras desconocidas, contraseñas erróneas o archivos alterados
  fallan en modo *fail-closed* sin modificar la base de datos existente.
