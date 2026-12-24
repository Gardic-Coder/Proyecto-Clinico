# Plan de Closed Testing, Canal de Feedback y Priorización Beta (#41)

## 1. Canales de distribución de la Beta Cerrada

| Canal | Público | Distribución | IA / DLC | Notas operativas |
|---|---|---|---|---|
| **Android APK** | Testers Android invitados (`DEMO_MODE` allowlist) | Google Play Closed Testing / APK firmado | Local + server-AI opcional (solo tras gate `#136`/`#142`) | Incluye libreta con colores, tren de fotos, importación, recuadros y exportación PDF/DOCX |
| **PWA (Safari iOS / Chrome)** | Testers iOS invitados y escritorio | `https://app.<dominio>` (mismo eTLD+1 que API) | Solo server-AI efímero + nube ZK; **sin IA local ni DLC** | Permite validar con médicos en iOS sin requerir Apple Developer ni TestFlight |
| **iOS nativo** | **Solo equipo interno** | Compilación interna local | Completo | **TestFlight / App Store** se habilitan en fase posterior tras activar cuenta Apple Developer |

## 2. Guía rápida para testers iOS (PWA en Safari)

1. Abrir la URL de la beta en **Safari iOS** (iOS 17+).
2. Pulsar **Compartir → Añadir a pantalla de inicio** y abrir desde el icono instalado.
3. Iniciar sesión (cookie `HttpOnly; Secure; SameSite` gestionada por el servidor; sin tokens en `localStorage`).
4. **Límites conocidos de Safari iOS:**
   - Si no se abre la PWA durante varios días, Safari puede purgar la caché local: los datos se recuperan automáticamente desde la nube Zero-Knowledge al reautenticarse.
   - El dictado envía audio `MP4/AAC` efímero solo si el tester otorga consentimiento explícito; la PWA no descarga el paquete Offline Plus (DLC).

## 3. Checklist de flujos incluidos en la Beta

- [ ] Libreta inteligente con colores, reasignación rápida y guardado cifrado.
- [ ] Tren de fotos e importación de documentos (`.pdf`, `.docx`).
- [ ] Editor de recuadros (mover, redimensionar, etiquetar) y vista documento → exportar/compartir PDF/DOCX.
- [ ] Feedback estructurado de precisión percibida de mapeo y sugerencias de plantillas.
- [ ] Telemetría estrictamente PII-free (`android`, `ios`, `web`) y consentimiento explícito antes de usar server-AI.
- [ ] Gate obligatorio: no se habilita `SERVER_AI_ENABLED=true` sin `#136` (DPIA) y `#142` (SEC-21) verificados.

## 4. Canal de feedback (cero PHI) y tablero de priorización

- **Canal oficial:** formulario estructurado [`.github/ISSUE_TEMPLATE/beta-feedback.yml`](../../.github/ISSUE_TEMPLATE/beta-feedback.yml) (exige confirmación explícita de cero texto clínico real y recoge plataforma, flujo y precisión percibida).
- **Reglas de triaje semanal con datos (panel `#35` + reportes beta):**

| Prioridad | Criterio | SLA de resolución |
|---|---|---|
| **P0 (Bloqueante)** | Fuga potencial de PII, pérdida de nota, fallo de login/sync ZK, crash recurrente (> 2 % sesiones) | Corrección inmediata antes del siguiente corte |
| **P1 (Alta)** | Precisión de mapeo `< 75 %` en un escenario clave, fallo de exportación PDF/DOCX o fricción grave en Safari iOS | Siguiente iteración semanal |
| **P2 (Media)** | Nuevas plantillas clínicas solicitadas, mejoras cosméticas o atajos de libreta | Backlog priorizado por frecuencia de solicitud |

## 5. Criterio de corte (Exit Criteria — Closed Beta → Open Beta)

1. `0` incidentes **P0** abiertos (0 fugas PII en telemetría/logs, 0 pérdidas de datos en sync ZK).
2. Crash-free sessions `>= 99.0 %` en Android y PWA durante 7 días consecutivos (verificado en `/v1/ops/dashboard`).
3. Precisión percibida de mapeo calificada como *Buena* o *Excelente* en `>= 80 %` de los reportes válidos.
4. Revisión legal externa del corpus comercial `#288` firmada antes de abrir consulta RAG comercial.
