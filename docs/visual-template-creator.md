# Creador visual de plantillas desde foto o texto (#206)

> Implementación en
> [`apps/mobile/lib/features/templates/visual_creator/`](../apps/mobile/lib/features/templates/visual_creator/).
> Reutiliza el [editor de recuadros](../apps/mobile/lib/features/ocr/box_editor/) de #202 y el OCR de #27.

## 1. Flujo

1. **Referencia**: título, descripción y al menos 3 secciones.
   - **Foto**: `image_picker` → OCR on-device (ML Kit) → cajas normalizadas.
   - **Texto**: texto de referencia libre (sin anclas espaciales).
2. **Recuadros** (solo foto): cada línea detectada se asigna a una sección.
   - «Asignar en orden» reparte las cajas entre secciones.
   - «Ajustar recuadros» abre el editor de #202 para mover, redimensionar,
     fusionar, dividir o reetiquetar antes de continuar.
3. **Vista previa**: secciones, campos y anclas con su texto de ejemplo.
4. **Guardar**: valida y registra la plantilla de usuario en el
   `TemplateRegistry` (Drift + SQLCipher en producción).

Al terminar, la plantilla aparece en la lista y puede usarse para crear una
nota como cualquier plantilla personalizada.

## 2. Plantilla generada

`buildTemplateFromVisualReference` construye:

- Una `SectionDefinition` por sección (orden estable).
- Un `FieldDefinition` `multiline` por sección para que la plantilla sea
  inmediatamente utilizable en una nota.
- Una `TemplateAnchor` por caja asignada:
  - `bbox`: normalizado 0..1.
  - `page`: 1-based (el editor y el OCR usan 0-based internamente).
  - `exampleText`: el texto OCR de la caja.
  - `sectionKey`: la sección elegida.
- `sourceText` cuando la referencia es texto.

Se validan al menos 3 secciones, claves únicas, título y que **cada sección**
tenga al menos una caja cuando el origen es una foto.

## 3. OCR por plataforma

`TemplateOcrProvider` se resuelve con importación condicional:

| Plataforma | Implementación |
|---|---|
| Android/iOS | `MlKitTemplateOcrProvider` (ML Kit offline, temporales borrados). |
| PWA/Web | `ServerTemplateOcrProvider`, que lanza `UnsupportedError` hasta #255. |

La pantalla en sí no importa ML Kit: recibe `TemplateOcrProvider` inyectable, de
modo que la PWA podrá usar el OCR server-side sin tocar el creador.

## 4. Persistencia y cifrado

Las anclas viven en `TemplateVersion.anchors` dentro de la base local cifrada
(SQLCipher/Drift). No se guardan imágenes ni texto OCR en preferencias planas.
La sincronización cifrada de la plantilla llega con #253/#254.

## 5. Integración

- Entrada: FAB secundario «Crear desde foto o texto» en la pantalla de
  plantillas.
- Se puede invocar directamente:

```dart
final template = await Navigator.of(context).push<Template>(
  MaterialPageRoute(builder: (_) => const VisualTemplateCreatorScreen()),
);
```

- `registry`, `ocrProvider`, `pickImage` y `boxStore` son inyectables para tests
  y para sustituir el OCR en PWA.

## 6. Límites conocidos

- La edición posterior de anclas conserva las existentes al editar la
  plantilla, pero volver a moverlas requiere la imagen de referencia, que no se
  persiste todavía. El alcance de esta issue cubre creación y reapertura de las
  anclas guardadas.
- En PWA la creación funciona desde texto; desde foto espera #255.
- La validación táctil en pantallas pequeñas queda para pruebas en dispositivo.

## 7. Verificación

```bash
cd apps/mobile
flutter analyze
flutter test test/features/templates/visual_template_creator_test.dart
```

Cubierto:

- Construcción con 3 secciones y anclas normalizadas + texto de ejemplo.
- Rechazo de menos de 3 secciones o secciones sin caja.
- Flujo completo con OCR simulado: foto → asignación → vista previa → guardado.
- Reapertura desde un registro nuevo sobre el mismo almacén: anclas, bbox y
  ejemplos intactos.
- Flujo desde texto: 3 secciones, 0 anclas y `sourceText` asociado.
