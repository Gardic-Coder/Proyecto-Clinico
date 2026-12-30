# Pipeline offline de assets de marca — MedNexo

> Referencia de regeneración reproducible sin red para Android, Play Store, PWA e iOS. Ver identidad visual base en [brand-identity.md](brand-identity.md).

## Fuentes maestras (versionadas en el repositorio)

| Asset | Ruta | Uso |
|---|---|---|
| Icono raster maestro 1024×1024 | `apps/mobile/assets/branding/mednexo_logo.png` | Origen de iconos de tienda, PWA e iOS |
| SVGs maestros (positivo, negativo, monocromo, wordmarks) | `docs/design/assets/mednexo-*.svg` | Documentación, diseño y trazado de vectores |
| Vector monocromo Android 13+ | `apps/mobile/android/app/src/main/res/drawable/ic_launcher_monochrome.xml` | Capa `<monochrome>` del adaptive icon |

## Regeneración reproducible sin red

Requisitos locales: Python 3 + Pillow (`pip install pillow`). **No realiza descargas ni peticiones de red.**

```bash
# Regenerar todos los PNGs de Play Store, PWA e iOS + Contents.json
python scripts/generate_brand_assets.py

# Verificar que todos los assets existen con dimensiones exactas
python scripts/generate_brand_assets.py --check
```

## Inventario de salidas generadas

### Android (8+ y 12+/13+)
- Adaptive icons en `apps/mobile/android/app/src/main/res/mipmap-anydpi-v26/ic_launcher*.xml` con `<background>`, `<foreground>` y `<monochrome>`.
- Mipmaps legacy en `mipmap-mdpi`, `hdpi`, `xhdpi`, `xxhdpi`, `xxxhdpi`.
- Splash claro (`values/colors.xml` `#0A5A61`, `values/styles.xml`, `values-v31/styles.xml`) y splash oscuro (`values-night/colors.xml` `#0B1017`, `values-night/styles.xml`, `values-night-v31/styles.xml`).

### Google Play Store
- `apps/mobile/assets/branding/play_store_512.png` (512×512 RGB sin alfa).

### Web / PWA
- `apps/mobile/web/favicon.png` (48×48).
- `apps/mobile/web/icons/Icon-192.png`, `Icon-512.png` (`purpose: any`).
- `apps/mobile/web/icons/Icon-maskable-192.png`, `Icon-maskable-512.png` (`purpose: maskable`, zona segura 80 % sobre `#0A5A61`).
- `apps/mobile/web/icons/apple-touch-icon.png` (180×180 RGB).
- `apps/mobile/web/manifest.json` (`theme_color: #0E7C86`, `background_color: #F8FAFC`).
- `apps/mobile/web/index.html` con splash inicial claro/oscuro (`#mednexo-splash`) retirado en `flutter-first-frame`.

### iOS
- `apps/mobile/ios/Runner/Assets.xcassets/AppIcon.appiconset/` (18 tamaños incluyendo `1024x1024@1x` RGB sin alfa + `Contents.json`).
- `apps/mobile/ios/Runner/Assets.xcassets/LaunchImage.imageset/` (`1x`, `2x`, `3x` + `Contents.json`).
