# Editor visual de recuadros OCR (#202)

> Componente de [`apps/mobile/lib/features/ocr/box_editor/`](../apps/mobile/lib/features/ocr/box_editor/).
> Consume la salida de [#27](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/27) y alimenta el editor de notas/fragmentos (#204).

## 1. Qué resuelve

Muestra la imagen de una página con las cajas detectadas por OCR y permite
corregirlas antes de distribuir el texto en la plantilla:

- Mover y redimensionar cajas.
- Fusionar la caja seleccionada con la siguiente.
- Dividir una caja por su eje mayor.
- Reetiquetar y asignar la caja a un campo o sección de la plantilla.
- Undo/redo de todas las operaciones.
- Guardado de coordenadas normalizadas 0..1 y reconstrucción al reabrir.

## 2. Modelo

`EditableBox` guarda:

| Campo | Descripción |
|---|---|
| `id` | Identificador estable dentro del documento. |
| `text` | Texto OCR de la línea. |
| `bbox` | `NormalizedBBox(x, y, w, h)` en 0..1. |
| `page` | Página 0-based. |
| `label` | Etiqueta visible/editada por el usuario. |
| `fieldKey`/`sectionKey` | Destino en la plantilla (mutuamente informativos). |
| `confidence` | Confianza OCR opcional. |

`boxesFromOcrResult(LocalOcrResult)` convierte las líneas de #27 y descarta las
que no traen bbox válido. El editor en sí no importa ML Kit: acepta
`List<EditableBox>`, por lo que la PWA puede pasar cajas del OCR servidor (#255).

## 3. Interacción

| Acción | Gesto / teclado |
|---|---|
| Seleccionar | Toca la caja o `Tab` / `Shift+Tab`. |
| Mover | Arrastra la caja o flechas. |
| Redimensionar | Arrastra una esquina o `Shift+flechas`. |
| Undo / Redo | Botones de la barra o `Ctrl/Cmd+Z`, `Ctrl/Cmd+Shift+Z`, `Ctrl+Y`. |
| Quitar selección | `Esc` o toca la imagen. |
| Zoom / pan de imagen | Botón «Mover y ampliar imagen»; luego pellizca/arrastra. |

El arrastre de un dedo se reserva para las cajas; con el modo imagen activo las
cajas quedan en modo lectura y el gesto mueve/amplía la imagen.

## 4. Precisión

Todos los deltas se dividen por el tamaño renderizado de la imagen y por el zoom
actual, y se guardan normalizados. Así el resultado es independiente de la
resolución, el tamaño de pantalla y el nivel de zoom. `BoxEditorController`
recorta los movimientos a 0..1 y exige un tamaño mínimo de `0.02`.

## 5. Undo/redo

El controlador guarda snapshots de la lista completa (máximo 50). Un gesto
continuo de arrastre o redimensionado genera **un solo** paso de undo: se abre
con `beginGesture()` y se cierra con `endGesture()`.

## 6. Persistencia

`SecureBoxEditorStore` serializa las cajas a JSON y las guarda con
`SecretKeyValueStore` (Android Keystore / iOS Keychain), bajo la clave
`mednexo.ocr.boxes.v1.<documentId>`. No usa `SharedPreferences` ni
`localStorage` porque el texto OCR puede ser clínico. En web el almacén por
defecto es efímero hasta #250/#256; el contrato permite sustituirlo sin tocar la
pantalla.

Al abrirse con `initialBoxes` vacío, la pantalla intenta cargar el estado
guardado y reconstruye la selección y las coordenadas. Un borrador corrupto se
ignora sin bloquear el editor.

## 7. Accesibilidad

- Cada caja expone `Semantics` con etiqueta, página, posición, tamaño, campo y
  sección; el estado seleccionado se anuncia y además se muestra como texto
  («· seleccionada»), no solo con color.
- Todas las acciones tienen botones con texto y tooltip.
- Navegación y edición completas por teclado.
- El panel inferior muestra la etiqueta y las coordenadas en texto.

## 8. Integración

```dart
final boxes = boxesFromOcrResult(ocrResult);
await Navigator.of(context).push(
  MaterialPageRoute(
    builder: (_) => OcrBoxEditorScreen(
      documentId: 'nota-$noteId-pagina-${ocrResult.page}',
      imageBytes: await file.readAsBytes(),
      imageWidth: ocrResult.imageWidth,
      imageHeight: ocrResult.imageHeight,
      initialBoxes: boxes,
      page: ocrResult.page,
      targets: [
        BoxTargetOption(
          key: 'hemoglobina',
          label: 'Hemoglobina',
          kind: BoxTargetKind.field,
        ),
      ],
      onSaved: (edited) {
        // Mapear edited -> NoteFragment/valores de plantilla.
      },
    ),
  ),
);
```

En PWA, sustituir `boxesFromOcrResult` por las cajas del pipeline server-AI
(#255); el editor y la persistencia no cambian.

## 9. Verificación

```bash
cd apps/mobile
flutter analyze
flutter test test/features/ocr
```

Cubierto:

- Movimiento con recorte 0..1 y redimensionado con tamaño mínimo.
- Fusión, división y rechazo de páginas distintas.
- Reetiquetado con campo/sección y undo/redo.
- Serialización y persistencia (memoria y almacén seguro, con corrupción).
- Widget: selección, arrastre, redimensionado, teclado, reetiquetado,
  accesibilidad y reconstrucción al reabrir.
