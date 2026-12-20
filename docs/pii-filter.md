# Filtro PII determinista (#210)

> Implementación: [`apps/mobile/lib/ai/pii_filter.dart`](../apps/mobile/lib/ai/pii_filter.dart).
> Decisión de capa 3: [ADR 0021](adr/0021-mlkit-entity-extraction-pii.md) (no-go de ML Kit Entity Extraction).

## 1. Capas

| Capa | Fuente | Qué cubre |
|---|---|---|
| 1 | Paciente activo (#203/#208) | Nombre, nombres, apellidos, documento, teléfono, email y dirección, con matching directo/fuzzy. |
| 2 | `LocalDeid.detect` + regex propias | Cédula/RIF, teléfono, email, dirección, historia clínica, fechas exactas, números dictados y organizaciones con contexto. |
| 3 | **No aplica** | ML Kit Entity Extraction se descartó por cobertura insuficiente (ADR 0021). |
| Segunda puerta | Servidor (#229) | Reescaneo independiente antes de la IA remota. |

La PWA usa capa 1 + capa 2; no hay ML Kit ni modelos en el grafo web.

## 2. Tokens y mapping

Contrato canónico compartido con `apps/api` y `services/ai`: [`packages/contracts/schemas/pii-tokens.v1.schema.json`](../packages/contracts/schemas/pii-tokens.v1.schema.json) (alineado con [ADR 0019](adr/0019-ia-servidor-seudonimizada-tee-cuotas.md)).

Tipos de token:

- `[PACIENTE_n]` — nombres del paciente o personas detectadas.
- `[DOC_n]` — cédula, RIF, historia clínica u otro identificador.
- `[TEL_n]`, `[EMAIL_n]`, `[DIRECCION_n]`, `[FECHA_n]`, `[ORG_n]`.

Reglas:

- El mismo valor para el mismo texto y paciente produce el mismo token en la
  misma ejecución (contadores deterministas por tipo).
- `PiiRedaction.mapping` vive **solo en RAM**; `PiiFilter` no tiene caches
  estáticos ni escribe en disco.
- `PiiRedaction.restore` permite recuperar la respuesta del servidor sin
  persistir el mapping.
- El texto redactado nunca incluye los identificadores conocidos del paciente:
  si quedara alguno, el filtro lanza `PiiFilterException`.

## 3. Fail-closed

- Cualquier excepción de una capa se convierte en `PiiFilterException`.
- `PiiGateway.send` redacta antes de invocar `remote`; si la redacción falla,
  **no se ejecuta la llamada remota**.
- El servidor debe reescanear el texto (segunda puerta #229); este filtro no
  sustituye esa comprobación.

## 4. Integración

```dart
final gateway = PiiGateway();
final result = await gateway.send(
  text: textoLibre,
  patient: activePatient.patient,
  remote: (redacted) => api.rag(redacted),
);
// result.redaction.mapping solo en RAM para restaurar la respuesta.
```

Puntos de integración previstos:

- gateway de IA servidor (#229);
- orquestador de ingesta (#213);
- cascada de anonimización (#216).

Las llamadas que envían solo archivos (OCR/ASR) siguen su propio flujo; el
texto libre y los prompts pasan por este gateway.

## 5. Verificación

```bash
cd apps/mobile
flutter analyze
flutter test test/ai/pii_filter_test.dart
flutter test test/ai/pii_corpus_test.dart
```

Cubre:

- Datos del paciente activo (incluido fuzzy sin tildes/mayúsculas).
- Regex de documento, teléfono, email, dirección, fechas e historia.
- Tokens estables y roundtrip exacto con el mapping.
- Fail-closed de capa y bloqueo del gateway remoto.
- Corpus adversarial #214: 573 casos positivos, 40 negativos, 0 fugas y
  recall 1.0000 (ver [`docs/pii-corpus.md`](pii-corpus.md)).
- Texto clínico sin identificadores no se altera.

Pendiente: segunda puerta real del servidor (#229). El corpus #214 ya cubre
Android/iOS/PWA a nivel de Dart puro y compilación web.
