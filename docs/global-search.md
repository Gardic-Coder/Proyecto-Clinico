# Búsqueda global unificada y accesos rápidos (#157)

## Arquitectura por plataforma

- **Android/iOS:** busca 100 % offline en menos de 300 ms usando FTS5 dentro de
  SQLCipher para notas (`notes_fts`) y pacientes (`patients_fts`), más búsqueda
  normalizada sin tildes sobre `TemplateRegistry` y `CalculatorRegistry`.
- **Enriquecimiento semántico opcional (DLC):** cuando se inyecta un
  `SemanticNoteSearcher`, combina coincidencias semánticas deduplicadas sin
  bloquear la respuesta base (timeout acotado con fallback a FTS5).
- **PWA/Web:** cuando no hay BD SQLite local, busca sobre entidades ya
  descifradas en RAM (`inMemoryNotes` / `inMemoryPatients`) sin crear índices
  en texto plano en IndexedDB ni `localStorage`.

## Accesos rápidos y navegación directa

Accesible desde el botón de búsqueda en el `AppBar` de `AppShell` (`AppRoutes.globalSearch`):
- Accesos rápidos: **Nueva nota**, **Capturar** (si está habilitada), **Nueva plantilla** y **Calculadora**.
- Secciones agrupadas con navegación directa: **Pacientes** → `PatientTimelineScreen`,
  **Notas** → `NoteDetailScreen`, **Plantillas** → `TemplatePreviewScreen`,
  **Calculadoras** → `CalculatorDetailScreen`.

## Telemetría PII-free

`GlobalSearchTelemetryEvent` emite únicamente conteos por grupo, latencia en ms
y banderas booleanas (`used_semantic`, `used_in_memory_fallback`); nunca
incluye la consulta escrita ni nombres/títulos clínicos.
