# Accesibilidad, adaptabilidad y QA visual — MedNexo (#159)

> Guía y matriz de verificación de accesibilidad (WCAG AA), layouts adaptables, daltonismo, lectores de pantalla y QA visual multiplataforma (Android, iOS y PWA).

## 1. Requisitos de accesibilidad verificados por test

1. **Text scaling `0.85–2.0` sin overflow:**
   - `AppResponsiveLayout` acota el `TextScaler` de forma segura entre `0.85` y `2.0`, manteniendo legibilidad y evitando recortes/overflows en encabezados, tarjetas, estados vacíos, banners y leyendas.
   - Verificado automáticamente en `apps/mobile/test/design_system/accessibility_and_layout_test.dart` sobre viewports de teléfono pequeño (`320×568`), teléfono estándar (`390×844`), landscape (`844×390`) y tablet (`1024×768`).
2. **Contraste WCAG AA (claro y oscuro):**
   - Ratio ≥ `4.5:1` para texto normal y ≥ `3.0:1` para encabezados grandes e iconos en las 5 paletas personalizables, neutros, colores semánticos y `AppFieldPalette`.
   - Verificado en `brand_identity_tokens_test.dart` y `design_system_v2_test.dart`.
3. **Tap targets ≥ 48 dp y etiquetas semánticas:**
   - `AppSectionTile`, `AppAccessibleFieldTag` y acciones primarias garantizan altura/ancho mínimos ≥ 48 dp.
   - Todos los estados y etiquetas de campos exponen `Semantics` descriptivos para TalkBack, VoiceOver y lectores web.
4. **Independencia del color (daltonismo):**
   - `AppAccessibleFieldTag` y `AppFieldLegend` combinan el color de `AppFieldPalette` con una **forma geométrica distinta** (`círculo`, `triángulo`, `cuadrado`, `estrella`, `rombo`, `hexágono`, `marcador`, `bandera`) y un **código alfabético (`A`–`H`)**, permitiendo identificar la clasificación de la libreta y del editor de recuadros incluso en escala de grises o protanopia/deuteranopia/tritanopia.

## 2. Checklist de QA visual (Android, iOS y PWA)

| Escenario | Android (TalkBack) | iOS (VoiceOver / Safari) | PWA (Chrome / teclado) |
|---|---|---|---|
| Zoom / texto 200 % | Sin overflow ni botones truncados | Respeta Dynamic Type + `viewport-fit=cover` | Zoom navegador 200 % sin scroll horizontal |
| Modo claro y oscuro | Contrastes AA + splash claro/oscuro | Contrastes AA + `prefers-color-scheme` | Contrastes AA + paridad con `MedNexoWebShell` |
| Safe areas y orientación | Notch/gestos + landscape fluido | Home indicator + notch (`SafeArea`) | `env(safe-area-inset-*)` en iOS Safari PWA |
| Teclado y lectores | Navegación secuencial completa | VoiceOver en botones/chips/recuadros | `Tab` / `Shift+Tab` / `Enter` / `Esc` |
| Rendimiento / jank | `IndexedStack` evita rebuilds de tabs | `BouncingScrollPhysics` nativo | `const` widgets + sin animaciones cuando `disableAnimations` está activo |
