# Identidad visual y guía de marca v1 — MedNexo (#153)

Guía normativa de diseño visual, marca y tokens de interfaz para **Android**,
**iOS** y **PWA/Web**. Todos los assets y tipografías son **100 % offline**
(sin dependencias de red ni CDN externos).

---

## 1. Brief de marca

### Personalidad
- **Confianza clínica:** precisión visual, jerarquía sobria, cero ornamento superfluo.
- **Rapidez:** legibilidad instantánea en consulta y guardias, acciones primarias claras.
- **Privacidad:** sobriedad técnica que comunica resguardo local-first y cifrado real.
- **Calma:** contraste equilibrado para consulta diurna y modo oscuro nocturno sin fatiga visual.

### Principios de diseño
1. **Contenido clínico primero:** los datos del paciente y la nota dominan la jerarquía visual.
2. **Cero dependencia del color único:** todo estado, alerta o categoría de campo se apoya además en icono, etiqueta o forma.
3. **Respeto por las capacidades del SO:** escala de texto hasta 200 %, `disableAnimations`, áreas seguras y modo oscuro real.
4. **Offline-first total:** ni la tipografía ni los iconos ni los assets de marca descargan recursos externos.

### Tono de voz
- Directo, respetuoso y conciso en español clínico neutro.
- Transparencia explícita sobre privacidad (qué queda local, qué se cifra y qué es irreversible).
- Nunca promete diagnóstico ni sustituye el criterio profesional.

---

## 2. Logotipo, isotipo y wordmark

### Archivos vectoriales maestros (SVG)
- Isotipo positivo: [`assets/mednexo-mark-positive.svg`](assets/mednexo-mark-positive.svg)
- Isotipo negativo (modo oscuro): [`assets/mednexo-mark-negative.svg`](assets/mednexo-mark-negative.svg)
- Isotipo monocromo (Android 13+ themed icon / una tinta): [`assets/mednexo-mark-monochrome.svg`](assets/mednexo-mark-monochrome.svg)
- Wordmark positivo: [`assets/mednexo-wordmark-positive.svg`](assets/mednexo-wordmark-positive.svg)
- Wordmark negativo: [`assets/mednexo-wordmark-negative.svg`](assets/mednexo-wordmark-negative.svg)

### Reglas de construcción
- **Concepto:** cruz clínica conectada por nodos diagonales ("nexo") inscrita en una silueta protectora que representa cifrado local-first.
- **Área de respeto mínima:** `0.25 × ancho del isotipo` libre alrededor de los 4 lados.
- **Tamaños mínimos:**
  - Isotipo aislado: `24 dp` (UI) / `16 px` (favicon).
  - Wordmark completo: `96 dp` de ancho mínimo.
- **Usos incorrectos:**
  - No deformar proporciones ni rotar la cruz.
  - No aplicar sombras difusas intensas ni degradados fuera de las paletas autorizadas.
  - No usar el isotipo positivo sobre fondos oscuros sin contenedor de contraste AA.
  - No sustituir por el icono genérico de Flutter en ninguna plataforma.

---

## 3. Decisión de paleta y tokens de color

**Decisión:** se conservan las **5 paletas personalizables** en `MedNexoPalette`,
con **`clinicalTeal` (`#0E7C86` claro / `#4FD1DB` oscuro)** como **paleta firma
por defecto**. Los colores semánticos (`MedNexoSemanticColors`) y la familia de
neutros pizarra (`AppNeutralColors`) son **invariantes** para mantener coherencia
clínica independientemente de la paleta elegida.

### Paleta firma y alternativas (`apps/mobile/lib/design_system/tokens/app_colors.dart`)

| Token (`MedNexoPalette`) | Primario Claro | Primario Oscuro | Rol |
|---|---|---|---|
| `clinicalTeal` *(firma por defecto)* | `#0E7C86` | `#4FD1DB` | Identidad principal MedNexo |
| `hospitalBlue` | `#1D56B8` | `#79AEFF` | Alternativa hospitalaria |
| `surgicalEmerald` | `#147A5B` | `#4FD5A9` | Alternativa quirúrgica |
| `neutralGraphite` | `#334155` | `#CBD5E1` | Alternativa sobria de alto contraste |
| `cardioBurgundy` | `#9F1D45` | `#F47FA1` | Alternativa cardiología |

### Neutros y semánticos (WCAG AA)
- **Superficies claras (`AppNeutralColors`):** `lightCanvas #F3F6FA`, `lightSurface #FFFFFF`, `lightTextPrimary #0F172A`, `lightTextSecondary #475569`, `lightError #C62828`.
- **Superficies oscuras (`AppNeutralColors`):** `darkCanvas #0B1017`, `darkSurface #141B24`, `darkTextPrimary #E6EDF3`, `darkTextSecondary #9AA8BA`, `darkError #F87171`.
- **Semánticos (`MedNexoSemanticColors`):** `success #157347 / #4ADE80`, `warning #B45309 / #FBBF24`, `info #1D4ED8 / #60A5FA`.
- **Campos de libreta (`AppFieldPalette`):** 8 tintes accesibles diferenciados en claro y oscuro, siempre acompañados por etiqueta textual e icono.

---

## 4. Decisión tipográfica

**Decisión:** **tipografía nativa del sistema 100 % offline** (Roboto en Android,
SF Pro en iOS, system-ui/Segoe UI en PWA/web). Cero descargas de Google Fonts
en tiempo de ejecución para preservar privacidad y arranque rápido.

- **Escala (`AppTypography`):** `headlineMedium` (28 sp), `headlineSmall` (23 sp),
  `titleLarge` (20 sp), `titleMedium` (16 sp), `titleSmall` (14 sp), `bodyLarge`
  (16 sp), `bodyMedium` (14.5 sp), `bodySmall` (12.5 sp), `labelLarge` (14 sp),
  `labelMedium` (12.5 sp), `labelSmall` (11.5 sp).
- **Cifras tabulares obligatorias:** usar `AppTypography.tabular(style)` en
  dosis, resultados de calculadoras, contadores y tamaños de almacenamiento.

---

## 5. Iconografía, movimiento y accesibilidad

- **Iconografía:** Material Symbols / Material Icons Rounded/Outlined (`Icons.*`),
  empaquetados con tree-shaking offline (`uses-material-design: true`).
- **Espaciado y radios:** escala cerrada en `AppSpacing` (`4, 8, 12, 16, 20, 24, 32 dp`,
  `contentMaxWidth = 560 dp`) y `AppRadius` (`sm`, `md`, `lg`, `pill`).
- **Movimiento (`AppMotion`):** `fast 160 ms`, `normal 220 ms`, `slow 320 ms`,
  siempre resueltos vía `AppMotion.durationOf(context, ...)` para devolver
  `Duration.zero` cuando el usuario activa reducción de movimiento.
- **Accesibilidad:** contraste AA mínimo `4.5:1` en texto normal y `3.0:1` en UI/grande,
  objetivos táctiles `≥ 48 × 48 dp` y soporte de `textScaler` `0.85–2.0`.

---

## 6. Presencia multiplataforma y pipeline offline (#155 / #249)

| Plataforma | Assets obligatorios | Especificación |
|---|---|---|
| **Android** | Adaptive icon (`foreground`, `background`, `monochrome`), mipmaps legacy (`mdpi`–`xxxhdpi`), splash claro/oscuro, icono `512 × 512 px` Play Store | `apps/mobile/android/app/src/main/res/` + `assets/branding/` |
| **PWA / Web** | `favicon.png`, `icons/Icon-192.png`, `icons/Icon-512.png`, `icons/Icon-maskable-192.png`, `icons/Icon-maskable-512.png`, `apple-touch-icon.png` (`180 × 180`), `manifest.json` (`#0E7C86` / `#0B1017`) | `apps/mobile/web/` |
| **iOS** | `AppIcon` (`1024 × 1024` sin canal alfa) y LaunchScreen claro/oscuro | `docs/design/assets/` + pipeline reproducible en `scripts/generate_brand_assets.py` (#155) |

Todos los assets raster se regeneran de forma determinista y sin red a partir
de los vectores/parámetros de esta guía (ver #155).
