# Plantillas clínicas — Contrato v2

> Referencia: [ADR 0017](adr/0017-modelo-v2-paciente-fragmento-ancla.md) y
> [ADR 0006](adr/0006-modelo-plantilla-nota-campo.md) (base v1).

## 1. Qué añade v2

El contrato v2 mantiene la estructura `Template → TemplateVersion → Section/Field`
y añade:

- **Anclas espaciales y semánticas** (`anchors`) para plantillas creadas desde
  fotos o documentos.
- **Layout de documento** (`layout`): página, orientación, márgenes, colores
  por campo y orden de secciones.
- **Referencias de origen** (`source_image_ref`, `source_text`) para el creador
  visual.
- **Metadata de sincronización** (`revision`, `deleted_at`) en `Template`.

Las notas existentes siguen funcionando: el contrato v1 se lee y se migra en
memoria a v2 sin pérdida.

## 2. Esquema

- `packages/contracts/schemas/template.v2.schema.json`
- Fixture canónico: `packages/contracts/fixtures/template-v2-example.json`
- Fixture legacy: `packages/contracts/fixtures/template-v1-legacy.json`

Validación:

```bash
make contracts-check
# o
python3 packages/contracts/validate_schemas.py
```

## 3. `TemplateAnchor`

```json
{
  "id": "anchor_ta",
  "field_key": "ta_sistolica",
  "bbox": { "x": 0.12, "y": 0.34, "w": 0.2, "h": 0.04 },
  "page": 1,
  "example_text": "TA: 145/90 mmHg",
  "vector_ref": "embedding:template_anchor:anchor_ta",
  "order": 1
}
```

Reglas:

- Exactamente uno de `field_key` o `section_key`.
- `field_key`/`section_key` deben existir en la versión.
- `bbox` normalizado `0..1`; `w/h > 0`; `x+w <= 1`; `y+h <= 1`.
- `page >= 1`; `order >= 0`; `id` único.
- `example_text` máx. 4.000 caracteres.
- `vector_ref` es opaco y opcional hasta que el DLC esté instalado.

## 4. Layout y colores

```json
{
  "page": { "size": "a4", "orientation": "portrait", "margins_mm": 15 },
  "field_colors": { "ta_sistolica": "verde", "plan_manejo": "violeta" },
  "section_order": ["signos", "plan"]
}
```

Tokens de color permitidos: `azul`, `verde`, `violeta`, `ambar`, `rojo`,
`cian`, `rosa`, `gris`. La UI resuelve el token al color real del tema; el
contrato nunca guarda hexadecimales.

Si `section_order` no está vacío, debe contener exactamente las secciones
declaradas, sin duplicados.

## 5. Privacidad de `source_*`

- `source_image_ref` es una referencia local opaca (`sha256:...`), nunca una
  URL, ruta o nombre de archivo.
- `source_text` puede contener PHI. Se cifra dentro del blob local y no se envía
  al servidor.
- El contrato no define el formato de sincronización cifrada; eso queda en el
  ADR 0018 (#247).

## 6. Migración v1 → v2

- `TemplateVersion.fromJson` acepta `contract_version` 1 y 2.
- `migratedToV2()` añade `anchors: []`, `layout` por defecto y deja
  `source_image_ref`/`source_text` nulos.
- `TemplateRegistry.loadAll()` normaliza semillas y plantillas de usuario v1 a
  v2 en memoria.
- Al editar una plantilla v1, el editor guarda v2.
- La migración de base de datos v2 → v3 (columnas `anchors_json`, `layout_json`,
  `source_image_ref`, `source_text`, pacientes y notas) se implementa en #203
  (`SchemaV3`); #205 cubre backup, rollback y pruebas de upgrade.

## 7. Versionado

`TemplateVersion` sigue siendo inmutable una vez referenciada por una nota. Los
cambios de anclas, layout o `source_*` se consideran estructurales y aplican
Copy-on-Write si la plantilla ya tiene notas.

## 8. Importación/exportación y conflictos (#207)

La pantalla de plantillas ofrece:

- **Exportar JSON v2** en el menú de cada tarjeta. Copia el JSON al
  portapapeles y lo muestra en un diálogo seleccionable. Sirve igual en Android,
  iOS y PWA.
- **Importar JSON v2** junto a la búsqueda: acepta una plantilla completa o una
  `TemplateVersion` suelta en el portapapeles.

`TemplateTransferService`:

- `exportTemplate` migra a contrato v2 antes de serializar, aunque la plantilla
  sea v1.
- `parseImport` valida y migra todas las versiones v1 → v2; si recibe una
  versión suelta la envuelve en una `Template` de usuario.
- `cloneWithNewIds` genera IDs nuevos de plantilla y de versión, elimina el slug
  y valida el resultado.

Conflictos:

| Caso | Comportamiento |
|---|---|
| ID libre | Importa directamente. |
| Mismo ID de usuario | Ofrece **Importar como copia** o **Reemplazar** (revisión monótona). |
| Mismo ID de semilla | Solo permite copia; las semillas no se sobrescriben. |
| Mismo slug con otro ID | Ofrece copia con slug nuevo. |

Las semillas actualizadas siguen el flujo ya existente de
`DriftTemplateStore.syncSeedTemplates`: si el asset cambia se añade
`version + 1` con `TemplateVersioningService.upgradeSeedTemplate`, conservando
las versiones históricas que referencian las notas.

No se registran ni exportan logs con PHI; el JSON puede contener `source_text`
clínico y se trata como dato cifrado en tránsito local.
