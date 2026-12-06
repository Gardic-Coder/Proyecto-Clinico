# Libreta inteligente (#215)

> Pega, escribe o dicta texto libre; la app lo divide en fragmentos, sugiere un
> campo para cada uno y permite reasignarlos tocándolos. Funciona sin conexión
> con el mapeo heurístico local (#29).

## 1. Flujo

1. En **Notas**, pulsa el icono de libreta (`auto_stories_outlined`) o abre una
   nota existente → **Abrir libreta**.
2. Pega el texto en el campo libre. Cada párrafo, línea o frase larga se
   convierte en un fragmento independiente.
3. Pulsa **Analizar**:
   - `NoteFragmentService.addTextFragments` divide el texto en un solo paso de
     undo.
   - `HeuristicFieldMapBackend` mapea los fragmentos a campos de la plantilla.
   - Las sugerencias con confianza ≥ `0.70` se asignan automáticamente; el
     resto queda visible con su confianza y la etiqueta **Revisar**.
4. Toca un fragmento para elegir otro campo (o **Sin asignar**). El documento
   se reconstruye al instante con los valores concatenados.
5. Guarda con el botón superior. La libreta también se autoguarda en la copia
   temporal cifrada y se restaura al volver a abrirla.

## 2. Color, etiqueta e icono

Cada campo recibe una identidad estable (`buildFieldStyles`):

- Color de acento en el borde y el chip.
- Icono según el tipo (`text`, `multiline`, `number`, `date`, `datetime`,
  `boolean`, `select`, `multiselect`).
- Etiqueta textual del campo en el chip y en la leyenda horizontal.

El color nunca es la única señal: la etiqueta, el icono y el `Semantics` del
fragmento describen el campo, la confianza y el estado de revisión. La paleta se
aclara en modo oscuro para mantener contraste.

## 3. Confianza y revisión

| Estado | Señal |
|---|---|
| Asignación automática | Chip **Confianza 92 %** + icono verificado. |
| Baja confianza (< 0.70) | Chip **Revisar 55 %** + icono de revisión. |
| Sin campo | Chip **Sin asignar** + icono de ayuda. |
| Asignación manual | Chip **Confianza 100 %** + icono de edición. |

`needsReview` del servicio también marca campos tipados que no se pudieron
parsear o que tienen varios fragmentos incompatibles.

## 4. Undo/redo, autosave y recuperación

- Cada importación, asignación por lote, reasignación manual, edición,
  reordenación, merge o split pasa por `NoteFragmentService`, con historial
  acotado a 50 pasos.
- Los botones **Deshacer** y **Rehacer** limpian las sugerencias derivadas para
  evitar etiquetas de confianza obsoletas.
- El autosave (`NoteDraftStore`) guarda título, valores y fragmentos. Al abrir
  la libreta se restaura la copia si corresponde a la misma nota o a una nota
  nueva que aún no existe en SQLite.
- Guardar usa `saveNoteWithFragments` en una transacción y limpia el draft.

## 5. Rendimiento

- Lista `ListView.builder` con `RepaintBoundary` por fragmento.
- Sin `IntrinsicHeight` en las tarjetas.
- El mapeo es puro Dart y corre en el isolate principal sin red; los 200
  fragmentos del test se mapean en menos de 3 s en el entorno de CI (el
  heurístico real reporta p95 ≈ 1.6 ms por lote en #29).
- El objetivo de 60 fps se mantiene al virtualizar la lista: solo se construyen
  las tarjetas visibles.

## 6. Plataformas

La pantalla, el controlador y el mapeo no usan `dart:io` ni plugins nativos.
Funcionan en Android, iOS y PWA; en web el clasificador es el mismo heurístico
local, sin DLC ni modelo descargado.

## 7. Verificación

```bash
cd apps/mobile
flutter analyze
flutter test test/features/notebook
flutter test test/notes/note_fragment_service_test.dart
flutter test
```

Cobertura nueva: división de texto, asignación automática por umbral,
confianza/`needsReview`, reasignación y actualización del documento, undo/redo,
borrador con 200 fragmentos y paleta accesible con icono + etiqueta.
