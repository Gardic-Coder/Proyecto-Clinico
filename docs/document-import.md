# Importación de documentos (.docx / .pdf) — #212

> Importa historias y notas existentes como una nota editable, con extracción
> de texto nativa y fallback OCR para PDF escaneado. Todo ocurre en el
> dispositivo; no se sube el archivo a ningún servidor.

## 1. Flujo

1. En **Notas**, pulsa el icono de importar (`upload_file_outlined`).
2. El selector admite `.docx` y `.pdf` (y `.doc` solo para mostrar un error
   accionable de formato legacy).
3. El importador valida extensión, firma del archivo y tamaño máximo (25 MB).
4. Extrae el texto en orden de página:
   - `.docx`: ZIP OOXML → `word/document.xml` → párrafos (`w:p`), tabuladores y
     saltos. Las tablas se aplanan a texto por filas.
   - `.pdf` con capa de texto: pdfrx/PDFium lee cada página.
   - `.pdf` escaneado o página sin texto: se renderiza a ~150 dpi y se pasa por
     ML Kit OCR (una página a la vez).
5. El texto se coloca en el primer campo multilínea (o de texto) de la
   plantilla elegida, con título `Importado: <archivo>` y fuente
   `pdf_import`/`ocr`. El médico revisa, asigna campos y guarda.

La cancelación detiene el tren entre páginas y no consolida un resultado
parcial. Las imágenes OCR se escriben en un temporal propio y se borran en
`finally`; el PDF se cierra siempre.

## 2. Errores accionables

| Código | Cuándo | Mensaje |
|---|---|---|
| `legacy_doc` | `.doc` antiguo | Guardar como `.docx` o PDF. |
| `docx_protected` | `.docx` cifrado (contenedor OLE) | Quitar contraseña y reexportar. |
| `pdf_protected` | PDF con contraseña | Desbloquearlo. |
| `corrupt_docx` / `corrupt_pdf` | Firma o estructura inválida | Archivo dañado. |
| `too_large` | > 25 MB | Comprimir o dividir. |
| `empty_document` | Sin texto extraíble | Revisar el archivo. |
| `ocr_failed` | Página escaneada ilegible | Probar con mejor resolución. |

## 3. Plataformas

- **Android/iOS:** extracción pdfrx + OCR ML Kit local.
- **Web:** `.docx` y PDF **con capa de texto** funcionan con extracción cliente
  (archive/xml + pdfrx web). El PDF escaneado queda a la espera del pipeline
  server-AI de #255: el importador acepta un `PdfPageOcr` inyectable para
  conectarlo sin cambiar validación, orden ni cancelación.

## 4. Verificación

```bash
cd apps/mobile
flutter analyze
flutter test test/features/import
flutter test test/notes/note_editor_import_test.dart
```

Fixtures reales en `test/fixtures/import/`:

- `sample.docx`: párrafos, tabla y acentos.
- `sample.pdf`: PDF con capa de texto.
- `scanned.pdf`: página renderizada como imagen, sin capa de texto.

Los tests cubren orden de páginas, mezcla texto/OCR, cancelación, archivos
corruptos, protegidos, legacy y demasiado grandes, además del guardado como
nota con fuente `pdf_import`.
