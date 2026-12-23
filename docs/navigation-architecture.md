# Arquitectura y mapa de navegación — MedNexo

> Referencia de arquitectura de navegación multiplataforma (Android, iOS y PWA). Cumple con el alcance de `#156` (tabs, preservación de estado, back predecible, deep links y pantallas de Épica 3/6).

## 1. Mapa de pestañas principales (`AppShell`)

| Tab | Etiqueta | Destino raíz | Acción primaria única | Estado preservado |
|---|---|---|---|---|
| `AppTab.notes` | Notas | `NotesScreen` | Crear / capturar nota | `PageStorage`, scroll y filtro/búsqueda |
| `AppTab.templates` | Plantillas | `TemplatesScreen` | Nueva plantilla / usar plantilla | `PageStorage`, scroll y búsqueda |
| `AppTab.calculators`* | Calculadoras | `CalculatorsScreen` | Abrir calculadora | `PageStorage`, categoría y favoritos |
| `AppTab.settings` | Ajustes | `SettingsScreen` | Gestión de cuenta, privacidad y DLC | `PageStorage` y scroll |

\* Oculta en beta cuando `AppConfig.enableCalculators == false`.

## 2. Alcanzabilidad ≤ 2 toques (incluye Épica 3/6)

| Pantalla | Origen | Toques | Ruta canónica |
|---|---|---|---|
| Libreta estructurada (Notebook) | Tab Notas → Nueva libreta / nota | 1–2 | `AppRoutes.notebook` (`/notes/notebook`) |
| Smart Notepad / vista documento | Tab Notas → Bloc inteligente / vista previa | 1–2 | `AppRoutes.smartNotepad` (`/notes/smart-notepad`) |
| Editor de recuadros de formato | Tab Plantillas → Plantilla → Recuadros | 2 | `AppRoutes.templateFormatClassifier` (`/templates/format-classifier`) |
| Contexto / Timeline de paciente | Tab Notas / Búsqueda → Paciente | 1–2 | `AppRoutes.patientTimeline` (`/patients/timeline`) |
| Ajustes de IA Pro / DLC | Tab Ajustes → Modo IA local / IA Pro | 1–2 | `AppRoutes.aiProDlc` (`/settings/ai-pro`) |
| Búsqueda global | AppBar del shell → lupa | 1 | `AppRoutes.globalSearch` (`/search`) |
| Privacidad y almacenamiento | Tab Ajustes → Privacidad / Almacenamiento | 1 | `AppRoutes.privacySettings`, `AppRoutes.storageSettings` |

## 3. Deep links y argumentos tipados (`AppRouter.parseDeepLink`)

| Deep link / URL | Ruta interna | Argumentos tipados |
|---|---|---|
| `/notes/<id>` | `AppRoutes.noteDetail` | `NoteDetailRouteArgs(noteId: id)` |
| `/notes/<id>/edit` | `AppRoutes.noteEditor` | `NoteEditorRouteArgs(noteId: id)` |
| `/notes/<id>/notebook` | `AppRoutes.notebook` | `NotebookRouteArgs(noteId: id)` |
| `/patients/<id>` | `AppRoutes.patientTimeline` | `PatientTimelineRouteArgs(patientId: id)` |
| `/templates/<id>` | `AppRoutes.templatePreview` | `TemplatePreviewRouteArgs(templateId: id)` |
| `/templates/<id>/edit` | `AppRoutes.templateEditor` | `TemplateEditorRouteArgs(templateId: id)` |
| `/templates/<id>/boxes` | `AppRoutes.templateFormatClassifier` | `TemplateFormatClassifierRouteArgs(templateId: id)` |
| `/settings/dlc` | `AppRoutes.aiProDlc` | — |
| `/search` | `AppRoutes.globalSearch` | — |
| `/tab/<notes\|templates\|calculators\|settings>` | `AppRoutes.shell` | Selecciona el `AppTab` correspondiente |
| Cualquier ruta desconocida | Fallback `_RouteErrorScreen` | Muestra error seguro y botón Volver |

## 4. Preservación de estado y persistencia del último tab

- `AppShell` mantiene todos los tabs montados mediante `IndexedStack` envuelto en `PageStorage(bucket: _bucket)` con `PageStorageKey` por tab.
- `NavigationState` persiste el último tab usado en `SharedPreferences` (`mednexo.navigation.last_tab`) y conserva en memoria los queries de filtro (`searchQueryFor`) y offsets de scroll (`scrollOffsetFor`) por tab.
- Al cerrar sesión (`navigation.reset()`), se limpia el historial de tabs, filtros y se retorna a `AppTab.notes`.

## 5. Comportamiento de Atrás (Android, iOS y PWA)

`AppShell` usa `PopScope` + `NavigationState.handleBack()`:
1. Si hay una ruta push sobre el `Navigator` raíz o sobre el `Navigator` anidado del tab activo, realiza `pop()`.
2. Si existe historial de tabs previos (`tabHistory`), regresa al tab anterior.
3. Si el usuario está en un tab distinto de `AppTab.notes`, vuelve a `AppTab.notes` en lugar de cerrar la app o abandonar la PWA.
4. Solo en la raíz de `AppTab.notes` sin historial previo permite que el sistema salga.
5. En iOS, `MaterialPageRoute` conserva el gesto nativo swipe-back y las `SafeArea` del shell.
