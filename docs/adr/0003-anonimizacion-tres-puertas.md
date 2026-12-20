# ADR 0003 — Anonimización en tres puertas

> **Estado en MVP:** Requisito previo obligatorio para cualquier procesamiento remoto de IA. Durante el MVP local-first estricto ([ADR 0005](0005-local-first-cifrado.md) y [ADR 0007](0007-telemetria-pii-free.md)), los endpoints de IA en servidor permanecen deshabilitados; si se reactivan post-MVP, deberán cumplir íntegramente estas tres puertas.

## Decisión

1. **Ingreso**: el esquema de la API no admite campos de identidad; `DisallowUnknownFields`
   en Go y `extra="forbid"` en Python. Cualquier intento se rechaza y se audita.
2. **Redacción reversible**: el texto se devuelve con tokens (`[PACIENTE_1]`) y un mapeo
   cifrado AES-256-GCM con TTL 1 h, guardado en `job_mappings`. El mapeo nunca se registra
   en logs ni se envía al servicio de IA.
3. **Egress**: modo irreversible, sin mapeo, con escaneo final y *fail-closed*.

## Motivos

- El médico necesita leer el texto con tokens, pero el sistema no debe acumular PII.
- El mapeo reversible es en sí mismo dato sensible: se cifra, caduca y no se replica.
- La puerta de egress se puede probar sin proveedor externo con un eco simulado.

## Consecuencias

- El OCR captura el membrete del laboratorio; hay reglas estructurales además del NER.
- Si el escáner de egress falla o expira, la llamada se bloquea (no hay degradación silenciosa).
- El corpus de evaluación debe incluir nombres dentro de narrativa y apellidos compuestos.

## Garantía fail-closed en texto, bloques y segmentos (SEC-05 / #126)

La redacción no se limita al texto agregado:

1. El worker envía al motor DeID, en una sola llamada (`/v1/deid/scan-multi`),
   el texto completo y **cada bloque de OCR y segmento de ASR**. El motor
   devuelve un texto redactado por entrada con un registro de tokens
   compartido, de modo que la misma entidad recibe el mismo token en todos.
2. Cada texto pasa por el pipeline completo (regex, NER y escaneo residual con
   reintento). El motor normaliza espacios y saltos de línea antes de escanear
   y traslada los spans a los offsets originales, por lo que detecta nombres
   partidos entre líneas, casing mixto (`mArÍa`, `MARÍA`) y espaciado irregular
   de OCR.
3. El worker aplica una segunda verificación independiente en Go: ningún valor
   original del mapping puede aparecer en ninguno de los textos redactados,
   comparando en minúsculas y con espacios colapsados.
4. Si el motor detecta PII residual o la verificación en Go encuentra una
   variante, el job **falla sin persistir `result`**, con el código estable
   `deid_residual_pii`; no se guarda mapping ni `deid_events` y se borra el
   artefacto. Si el lote devuelto no coincide con el enviado, el código es
   `deid_invalid_response`.
5. Si el servicio de IA no expone el endpoint batch (versión antigua), el job
   también falla cerrado; nunca se cae a un reemplazo exacto por `strings.ReplaceAll`.

Los fixtures `nombre-partido-linea`, `nombre-casing-mixto`,
`nombre-ocr-espaciado` y `nombre-inline-mayusculas` de
`bench/fixtures/deid_hard/` cubren estos casos en `make bench-deid-hard`.
