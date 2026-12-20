# ADR 0015 — Validación de uploads y sandbox de OCR/ASR

- **Estado:** Aceptado (Ola 2B — Hardening de seguridad)
- **Issue:** [#129](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/129) (`SEC-08`)
- **Depende de:** [#127](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/127), [#128](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/128)

---

## 1. Contexto

Los uploads de OCR/ASR son la superficie más expuesta del servicio IA: reciben
archivos arbitrarios y los pasan a decodificadores nativos (OpenCV, Tesseract,
PyAV/ffmpeg). Validar solo por extensión y por el `Content-Type` que declara el
cliente permite:

- archivos políglota y bombas de descompresión;
- opciones OCR controladas por el cliente (`lang`, `psm`, `engine`, `preprocess`);
- agotamiento de RAM/CPU por buffers completos o imágenes de dimensiones enormes;
- ejecución de Tesseract con parámetros no previstos.

---

## 2. Decisión

### 2.1 MIME derivado por el servidor

- La API Go identifica el formato por **magic bytes** (`apps/api/internal/uploads`).
- La extensión debe coincidir con el contenido; si no, `415 content_type_mismatch`.
- El `Content-Type` del cliente se ignora. Se persiste y se envía al servicio IA
  el MIME canónico derivado del contenido.
- El servicio IA vuelve a validar de forma independiente: Pillow para imágenes y
  PyAV para audio.

### 2.2 Esquema estricto de opciones

`apps/api/internal/jobopts` valida con `DisallowUnknownFields` y allowlist:

| Campo | Valores |
|---|---|
| `lang` | `spa`, `eng`, `spa+eng` |
| `psm` | `3`, `4`, `6`, `11`, `12`, `13` |
| `engine` | `rapidocr`, `tesseract` |
| `preprocess` | `auto`, `none`, `contrast` (RapidOCR); `auto`, `none`, `binary`, `contrast` (Tesseract) |

ASR no admite opciones. Las opciones inválidas se rechazan con `400 invalid_options`
antes de subir el archivo a MinIO. El servicio IA repite la validación.

### 2.3 Streaming y límites antes de leer

- Go valida `Content-Length` y `header.Size` antes de procesar el archivo.
- El archivo se pasa a MinIO con `bufio.Reader` (sin `io.ReadAll`).
- `aiclient` envía el archivo en streaming con `io.Pipe`, `Content-Length`
  calculado y `X-File-Size`; no usa `bytes.Buffer`.
- El servicio IA exige `Content-Length` y `X-File-Size`, y copia a un temporal
  con cuota en chunks.

### 2.4 Decodificación segura

- Imágenes: Pillow con `MAX_IMAGE_PIXELS`, rechazo de formatos no permitidos,
  multi-frame y bombas de descompresión. Se convierten a píxeles BGR y se
  redimensionan a un máximo de 2400 px; el payload anexado de un políglota se
  descarta al no pasar el archivo original a OpenCV/Tesseract.
- Audio: PyAV valida contenedor, ausencia de video, un único stream de audio,
  códec permitido y duración máxima. Whisper recibe la ruta ya validada.
- OCR/ASR corren en threadpool con timeout por petición.

### 2.5 Sandbox

- Tesseract se ejecuta sin shell, con `OMP_THREAD_LIMIT=1`, timeout y directorio
  temporal propio.
- `cv2.setNumThreads(1)` para evitar sobre-suscripción de CPU.
- Contenedores IA: `read_only`, `pids_limit`, `cap_drop: ALL`,
  `no-new-privileges` y `tmpfs` acotado para `/tmp` y caché.
- Límites por defecto: 16 MP por imagen, 15 min por audio, 60 s OCR, 30 s
  subproceso Tesseract y 20 min ASR.

---

## 3. Consecuencias

- **Positivas:** se elimina la confianza en metadatos del cliente, se acotan
  bombas de descompresión y opciones CLI, y el worker deja de cargar el archivo
  completo en RAM.
- **Trade-offs:** re-decodificar imágenes añade latencia; los límites deben
  ajustarse si aparecen casos clínicos legítimos más grandes.
- **Compatibilidad:** la app móvil ya envía `engine=rapidocr|tesseract` y
  `preprocess=auto|none`, dentro de la allowlist. Las opciones inválidas que
  antes se ignoraban ahora se rechazan.
