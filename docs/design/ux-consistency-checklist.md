# Checklist de consistencia UX por pantalla y plataforma (#158)

> Guía operativa para mantener jerarquía visual, interacción y componentes compartidos uniformes en todos los flujos clínicos de MedNexo (Android, iOS y PWA).

## 1. Componentes base compartidos (`lib/design_system/`)

| Componente | Archivo | Uso obligatorio |
|---|---|---|
| `AppPageHeader` | `widgets/app_page_header.dart` | Encabezado de pantalla con título, subtítulo/badge y **máximo una acción primaria** |
| `AppSectionCard` / `AppSectionHeader` | `widgets/app_section_card.dart` | Agrupación de bloques con borde sutil y elevación consistente |
| `AppSectionTile` | `widgets/app_section_tile.dart` | Listado homogéneo con área táctil ≥ 48 dp, `AppIconBadge` y chip opcional |
| `showAppActionSheet` / `AppSheetAction` | `widgets/app_action_sheet.dart` | Acciones secundarias agrupadas en una sola hoja modal |
| `showAppConfirmDialog` | `widgets/app_confirm_dialog.dart` | Confirmaciones de acciones destructivas o reversibles (archivar/eliminar/descartar) |
| `AppStatusChip` / `AppFilterChipBar` | `widgets/app_status_chip.dart` | Estados con icono + texto (borrador, archivada, cifrado) y barra de filtros |
| `AppEmptyState` / `AppErrorState` / `AppLoadingState` / `AppInlineBanner` | `widgets/app_*_state.dart` | Estados de lista vacía, error con reintento, carga y avisos contextuales |

## 2. Checklist de consistencia por flujo clínico

| Pantalla / Flujo | Acción primaria única | Filtros / búsqueda | Estados / badges | Acciones secundarias agrupadas |
|---|---|---|---|---|
| **Notas (lista)** | Nueva nota / libreta | Búsqueda + chips de estado/filtro | `AppStatusChip` para borrador / archivada / paciente | Hoja de acciones por nota (`showAppActionSheet`) |
| **Nota (detalle y editor)** | Guardar / Editar nota | N/A | Indicador claro de autoguardado/borrador | Exportar / duplicar / eliminar agrupados, sin duplicar botones entre detalle y editor |
| **Plantillas (galería + preview)** | Usar plantilla / Nueva plantilla | Búsqueda + `AppFilterChipBar` (Todas, Base, Propias, Archivadas) | Origen (Base/Propia) + estado archivado | Preview, editar recuadros, duplicar y archivar/eliminar vía confirmación |
| **Calculadoras (lista + detalle)** | Calcular / Copiar resultado | Búsqueda sin tildes + chips de categoría y favoritos/recientes | Favorito + categoría + cifra tabular (`AppTypography.tabularFigures`) | Copiar resultado / limpiar en detalle |
| **Libreta estructurada (`NotebookScreen`)** | Guardar / Insertar en documento | Selector de campos por color + etiqueta textual | Badge de campo + fuente (local/servidor) | Agrupación de captura foto/audio/texto |
| **Vista documento (`NotepadDocumentPreview`)** | Exportar / Compartir documento | N/A | Estado de plantilla y campos completados | Copiar texto, exportar PDF/DOCX |
| **Editor de recuadros (`TemplateFormatClassifier`)** | Guardar clasificación | Filtro de campos de plantilla | Indicador de campo asignado con color + etiqueta | Deshacer / reasignar / vista previa |
| **Contexto de paciente (`PatientTimelineScreen`)** | Nueva nota para este paciente | Búsqueda en timeline | Contador de notas y último encuentro | Editar alias/documento o cambiar paciente activo |
| **Ajustes DLC (`AiProDlcScreen`)** | Descargar / Activar modelo | N/A | Estado (Instalado, Verificando SHA-256, Disponible) | Eliminar pack con `showAppConfirmDialog` |

## 3. Matriz de diferencias documentadas por plataforma

| Capacidad | Android (Nativo) | iOS (Nativo) | Web / PWA |
|---|---|---|---|
| **Exportar / Compartir PDF/DOCX** | Hoja nativa Android (`ShareService`) | Hoja nativa iOS (`UIActivityViewController`) | Descarga directa de Blob en navegador (`Download`) con aviso explícito |
| **Selector de archivos** | SAF / FilePicker nativo | Document Picker nativo | `<input type="file">` del navegador |
| **Cámara / Escaneo** | Cámara nativa + ML Kit Document Scanner | Cámara nativa | `<input accept="image/*" capture="environment">` / `getUserMedia` |
| **IA / OCR / ASR** | On-device (ML Kit / Sherpa / llama.cpp) + opcional servidor | On-device / servidor según perfil | Solo servidor con consentimiento granular (`CapabilityRegistry`) |
| **Almacenamiento** | SQLCipher local offline-first | SQLCipher local offline-first | Nube ZK obligatoria + caché cifrada IndexedDB |
