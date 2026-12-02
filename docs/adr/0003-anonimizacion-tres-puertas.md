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
