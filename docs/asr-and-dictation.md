# Dictado por voz y ASR (#28)

> Complementa el [ADR 0010](adr/0010-ocr-on-device-y-mapeo-heuristico.md) y el
> [ADR 0018](adr/0018-pwa-ios-nube-zero-knowledge.md).

## 1. Dictado nativo: opción principal

La vía recomendada para escribir en una nota es el **micrófono del teclado del
sistema**:

- Android/iOS: teclado del SO (Gboard/SwiftKey/Apple), disponible aunque la app
  no tenga modelos de IA.
- PWA: dictado del teclado del navegador o del teclado móvil.

No requiere descargas, no carga modelos en memoria y funciona en cualquier
`TextField`/`TextFormField` con sugerencias activas. La app deja explícitamente
`enableSuggestions`/`autocorrect` en los campos y muestra un aviso «Dictado por
voz» en el editor.

> Privacidad: el dictado del navegador puede usar servicios del proveedor del
> navegador. La app no controla esa ruta; para audio clínico se documenta el
> consentimiento y se prefiere el dictado local del teclado en el dispositivo.

## 2. Whisper local (opcional)

- Desactivado por defecto (`AiSettings.useLocalAsr == false`).
- Solo se ofrece en Android/iOS; en PWA se oculta y no se descargan modelos.
- Los modelos `base`/`small` se descargan explícitamente desde Ajustes y no se
  cargan hasta que el usuario activa el toggle y envía un audio.
- Audios largos se trocean en ventanas de 28 s (`LocalAsrService`).
- Si el modelo elegido no está descargado, no se intenta cargar: se hace
  fallback y se avisa.

`AsrPolicy.resolve` decide:

| Condición | Resultado |
|---|---|
| Local activado + soportado + modelo descargado | `localWhisper` |
| Servidor disponible | `server` |
| Sin servidor ni modelo | `nativeDictation` |

La pantalla de captura muestra el motivo del fallback
(`AsrPolicy.fallbackReason`) y nunca bloquea la app.

## 3. PWA

- No se incluyen modelos ASR ni ML Kit en el grafo web.
- Captura de audio con MediaRecorder (Safari `MP4/AAC`, Chrome `WebM/Opus`) y
  transcripción server-side en #255; sin grabación en background.
- El dictado del teclado sigue funcionando en el navegador sin backend.

## 4. Rendimiento y memoria

- Sin ASR local no se descarga ni se carga ningún modelo.
- Objetivo de medición en dispositivos de 4 GB: latencia y pico de RAM por
  minuto de audio para `base` y `small`. Pendiente de hardware real; el harness
  es el flujo de captura + `LocalAsrService`.
- El modelo se libera al terminar (`Isolate.run` para la transcripción).

## 5. Verificación

```bash
cd apps/mobile
flutter analyze
flutter test test/ai/asr_policy_and_settings_test.dart
```

Cubierto:

- Resolución de estrategia ASR y fallback con/sin modelo o servidor.
- Toggle de ASR local desactivado por defecto y persistencia.
- Campos de nota con dictado/sugerencias activos (`multiline`).

La medición real de RAM/latencia en 4 GB queda como validación de dispositivo.
