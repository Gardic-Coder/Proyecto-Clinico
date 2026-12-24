# Ficha de tienda — Google Play & App Store / PWA Listing (#38)

## 1. Metadatos principales (Español — primario)

- **Título (≤ 30 caracteres):** `MedNexo — Notas Clínicas` *(24 caracteres)*
- **Descripción corta (≤ 80 caracteres):** `Documentación clínica local-first, plantillas, libreta y cifrado extremo.` *(73 caracteres)*
- **Categoría:** Medicina / Productividad médica
- **Política de privacidad:** `https://mednexo-api.gardic-coder.dev/privacy`
- **Contacto de soporte:** `soporte@mednexo.gardic-coder.dev`

### Descripción completa (ES)
MedNexo es un asistente de documentación clínica diseñado para médicos y profesionales de la salud que necesitan redactar notas estructuradas con rapidez, precisión y privacidad verificable.

**Funciones principales**
- **Notas y plantillas clínicas estructuradas:** crea, personaliza y reutiliza plantillas SOAP, evolución, ingreso o consulta externa y exporta documentos fieles en **PDF** y **DOCX**.
- **Libreta inteligente y recuadros de formato:** captura texto o dictado, clasifica fragmentos por sección clínica con indicadores accesibles y genera el documento final en segundos.
- **Calculadoras clínicas validadas:** acceso rápido con búsqueda sin tildes, favoritos y resultados con formato numérico tabular.
- **Local-first y cifrado real:** en Android e iOS tus notas se guardan cifradas localmente con SQLCipher y clave protegida por Keystore/Keychain; funcionan sin conexión.
- **Sincronización Zero-Knowledge (opcional en móvil, obligatoria en PWA):** sincroniza entre dispositivos mediante blobs cifrados de extremo a extremo que el servidor no puede leer.
- **IA asistiva seudonimizada (opt-in y revocable):** antes de cualquier consulta opcional a IA de servidor, el filtro local reemplaza identificadores personales por tokens opacos cuyo mapa permanece solo en memoria del dispositivo.

**Aviso importante:** MedNexo es una herramienta de apoyo administrativo para documentación clínica. No es un dispositivo médico ni sustituye el criterio diagnóstico o terapéutico del profesional de la salud.

---

## 2. Metadatos secundarios (English)

- **Title (≤ 30 chars):** `MedNexo — Clinical Notes` *(24 chars)*
- **Short description (≤ 80 chars):** `Local-first clinical documentation with templates, calculators & E2E encryption.` *(78 chars)*

---

## 3. Checklist de assets gráficos de tienda

| Asset | Especificación | Ruta / Estado |
|---|---|---|
| Icono de aplicación 512×512 PNG (sin alfa) | 512×512 px RGB | [`apps/mobile/assets/branding/play_store_512.png`](../../apps/mobile/assets/branding/play_store_512.png) (generado y verificado) |
| Icono iOS App Store 1024×1024 PNG | 1024×1024 px RGB | [`apps/mobile/ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png`](../../apps/mobile/ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png) |
| Gráfico de funciones (Feature Graphic) | 1024×500 px PNG/JPG | Generar a partir de `docs/design/assets/mednexo-wordmark-negative.svg` sobre fondo `#0A5A61` antes de envío final |
| Capturas móvil (mín. 4–6, solo datos sintéticos) | 1080×1920 px (claro y oscuro) | Capturar tras smoke test en dispositivo físico (Notas, Libreta, Plantillas, Vista Documento, Calculadoras, Privacidad) |
