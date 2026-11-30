# Benchmark Fase 1 — MedNexo

Fecha de ejecución: 2026-11-30  
Entorno: CPU-only, Docker Compose con presupuesto 4 GB (`ai-ocr` 1 GB, `ai-asr` 1.5 GB).  
Modelos: Tesseract 5.5.0 (`spa+eng`, PSM 6), `faster-whisper` 1.2.1 con `Systran/faster-whisper-small` int8, spaCy `es_core_news_md` + reglas estructurales.

## Resumen

| Componente | Métrica | Resultado | Criterio | Estado |
|---|---:|---:|---:|---:|
| DeID sintético | fugas / recall | 0 / 1.0000 | 0 fugas, recall ≥ 0.98 | OK |
| DeID adversarial (held-out) | fugas / recall | 0 / 1.0000 | 0 fugas | OK |
| OCR | CER medio / mediana / p90 | 0.0781 / 0.0654 / 0.1066 | informativo | medido |
| OCR | recall términos clínicos | 93.68% | informativo | medido |
| ASR | WER medio / mediana | 0.4186 / 0.3719 | informativo | medido |
| ASR | CER medio | 0.1325 | informativo | medido |
| ASR | RTF medio / máx. | 0.241 / 0.285 | < 1 en CPU | OK |
| E2E | registro→OCR/ASR→DeID→borrado | 0 fugas en GT | sin fugas | OK |

## 1. Anonimización (DeID)

La anonimización es la puerta de aceptación de la fase. Se evaluó con `POST /v1/deid/scan` contra el servicio real, en modo `display` y `egress`, midiendo fugas por coincidencia exacta del valor sensible en la salida.

### 1.1 Corpus sintético

- Casos: 260
- Peticiones: 520 (display + egress)
- Spans ground truth: 3731
- **Fugas: 0**
- **Recall: 1.0000**
- Preservación clínica: 1.0000
- Latencia p50/p95: 34 / 77 ms

| Tipo | GT | Fugas | Detectados | FP |
|---|---:|---:|---:|---:|
| CEDULA | 374 | 0 | 374 | 0 |
| DIRECCION | 372 | 0 | 372 | 0 |
| EMAIL | 372 | 0 | 372 | 0 |
| FECHA | 227 | 0 | 227 | 0 |
| ID | 80 | 0 | 80 | 0 |
| ORG | 520 | 0 | 520 | 0 |
| PERSON | 1266 | 0 | 1266 | 0 |
| TELEFONO | 520 | 0 | 520 | 0 |

Artefacto: `bench/results/deid-20261130-151139.json`.

### 1.2 Suite adversarial held-out

Casos escritos a mano, no usados para ajustar reglas: OCR ruidoso, cédulas sin letra, teléfonos con espacios, nombres en mayúsculas, direcciones sin prefijo, etc.

- Casos: 29
- Peticiones: 58
- Spans ground truth: 85
- **Fugas: 0**
- **Recall: 1.0000**
- Preservación clínica: 1.0000
- Latencia p50/p95: 13 / 29 ms
- Falsos positivos: 2 (ORG), aceptables; no hay pérdida clínica.

Artefacto: `bench/results/hard/deid-20261130-151140.json`.

### 1.3 Criterio de aceptación

El gate de DeID se considera **aprobado**: 0 fugas y recall ≥ 0.98 en identificadores directos, en corpus sintético y adversarial.

## 2. OCR

- Fixtures: 40 imágenes PNG sintéticas de reportes de laboratorio (Pillow), ground truth en JSON.
- Configuración: `lang=spa+eng`, PSM comparado 3/4/6; se selecciona PSM 6.

| PSM | CER medio | Mediana | P90 | Recall clínico | p50 latencia |
|---:|---:|---:|---:|---:|---:|
| 6 | 0.0781 | 0.0654 | 0.1066 | 93.68% | 3606 ms |
| 4 | 0.0787 | 0.0658 | 0.1087 | 93.68% | 3713 ms |
| 3 | 0.0787 | 0.0658 | 0.1087 | 93.68% | 3785 ms |

Artefactos: `bench/results/ocr-psm6-20261130-150145.json`, `ocr-psm4-20261130-150427.json`, `ocr-psm3-20261130-151005.json`.

Observaciones:

- Los errores son mayormente de OCR clásico: confusión `l/I/1`, `0/O`, acentos, y formato de rangos (`4.0 - 5.7` → `4,0-5.7`).
- El recall clínico 93.68% indica que la mayoría de términos de laboratorio sobreviven; los fallos típicos son variantes como `HbA1c` → `HbAlc`.
- La latencia ~3.6 s por imagen en CPU es alta para UX interactiva; aceptable para MVP asíncrono. Mejoras futuras: preprocesado (deskew/binarize), PaddleOCR, o GPU.

## 3. ASR

- Fixtures: 6 audios WAV sintéticos generados con edge-tts a partir de narrativas clínicas con identificadores.
- Modelo: `small` int8 (`faster-whisper`), CPU, `language=es`.
- Normalización antes de WER/CER: minúsculas, sin puntuación, fechas habladas normalizadas a `dd/mm/yyyy`.

| Caso | Duración | WER | CER | RTF |
|---|---:|---:|---:|---:|
| asr-000 | 68.6 s | 0.5211 | 0.1631 | 0.243 |
| asr-001 | 60.9 s | 0.3239 | 0.0897 | 0.285 |
| asr-002 | 57.6 s | 0.5846 | 0.2058 | 0.249 |
| asr-003 | 69.6 s | 0.4000 | 0.1305 | 0.215 |
| asr-004 | 58.9 s | 0.3380 | 0.0858 | 0.186 |
| asr-005 | 54.6 s | 0.3438 | 0.1197 | 0.270 |
| **Media** | 61.7 s | **0.4186** | **0.1325** | **0.241** |

Artefacto: `bench/results/asr-20261130-151236.json`.

Observaciones:

- **RTF 0.24 < 1**: procesa más rápido que tiempo real en CPU dentro del contenedor de 1.5 GB.
- El WER es alto para uso clínico directo. Causas observadas: el TTS produce prosodia artificial; el modelo escribe números/fechas en forma hablada (“7 de enero de 2025”); hay errores léxicos (“omeprazol” → “iniciaron me plazó el”). La normalización de fechas reduce parte del sesgo, pero no lo elimina.
- El CER 13.25% es mucho menor que el WER, lo que sugiere que el contenido fonético se preserva parcialmente aunque la tokenización de palabras falle.
- Recall de términos clínicos: 68.75% en esta muestra pequeña; **no es concluyente**. Antes de usar ASR en flujo clínico real se requiere corpus con audio humano, diccionario médico y/o modelo mayor o fine-tuned.

## 4. Prueba extremo a extremo

`scripts/e2e.sh` ejecuta contra el stack Docker:

1. Registro de usuario.
2. Login y rotación de refresh token.
3. `GET /v1/me`.
4. Subida de imagen PNG → job OCR → polling → resultado con texto anonimizado, 0 fugas de identificadores del ground truth, mapeo reversible presente.
5. Subida de audio WAV → job ASR → polling → resultado anonimizado, 0 fugas.
6. Borrado del job y verificación 404.

Resultado: **E2E OK**.

## 5. Limitaciones y siguientes pasos

- **Fixtures sintéticos**: validan el pipeline y regresiones; no sustituyen evaluación con datos clínicos reales anonimizados bajo protocolo aprobado.
- **ASR**: muestra de 6 clips TTS; el WER no es representativo de audio clínico real. Prioridad: recolectar/generar corpus de audio humano y evaluar `medium`/modelo médico si hay RAM.
- **OCR**: bueno para texto impreso limpio; falta evaluar fotos reales, sombras, inclinación y compresión móvil.
- **Android SDK ausente** en este entorno: `flutter analyze` y `flutter test` pasan, pero no se generó APK. Instalar Android SDK/cmdline-tools y ejecutar `flutter build apk`.
- **Swap/host**: el presupuesto 4 GB se respeta por contenedor; confirmar que no haya presión de memoria bajo carga concurrente.
- **Producción**: mover refresh token a `flutter_secure_storage`, TLS, secretos fuera de `.env`, rotación de `MAPPING_KEY`, observabilidad y política de retención auditada.
