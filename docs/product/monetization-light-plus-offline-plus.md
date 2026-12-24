# Decisión de producto: Monetización Light, Plus y Offline Plus (#42)

> **Estado:** Decisión v1 lista para validación de disposición a pagar (WTP) antes de construir paywall.
> **Coherencia técnica:** [ADR 0018](../adr/0018-pwa-ios-nube-zero-knowledge.md) (PWA/ZK), [ADR 0019](../adr/0019-ia-servidor-seudonimizada-tee-cuotas.md) (IA servidor/TEE/cuotas), [ADR 0020](../adr/0020-rag-clinico-licencias-dlc.md) (RAG/DLC), `#231` (cuotas), `#244` (compra/restore Offline Plus) y `#253` (storage/sync ZK).

---

## 1. Comparativa de modelos de negocio evaluados

| Modelo | Ventajas | Riesgos / Contras | Decisión |
|---|---|---|---|
| **Solo freemium con suscripción** | Ingreso recurrente (MRR) cubre coste variable de IA en servidor (TEE/ZDR) y almacenamiento ZK. | Rechazo en médicos que trabajan sin conectividad (guardias/zonas rurales) y no quieren pagar mes a mes por uso local. | **Adoptado parcialmente** para **Plus** (cubre costes variables recurrentes). |
| **Solo pago único** | Alta conversión inicial; percepción justa para herramientas locales. | Insostenible para IA en servidor (coste por token/TEE) y storage cloud a largo plazo. | **Adoptado únicamente** para **Offline Plus (DLC)**, cuyo coste marginal post-descarga es ~0. |
| **B2B / Clínicas** | Mayor ticket medio y contratos anuales. | Ciclo de venta largo, requisitos de facturación/SSO/DPA institucional que retrasan el MVP. | **Diferido a Ola 5** (post-PMF individual). |

### Decisión final
Se adopta un **modelo híbrido de tres capas comerciales** (+ cuota gratuita base para probar IA/sync):
1. **Light (Gratis, 100 % offline en nativo):** utilidad clínica completa sin barrera de pago ni dependencia de red.
2. **Plus (Suscripción mensual/anual):** cubre costes recurrentes de **IA de servidor (TEE/ZDR + RAG pesado)** y **almacenamiento cifrado ZK ampliado**. Es el plan de pago aplicable a **Android, iOS y PWA**.
3. **Offline Plus (Pago único DLC — solo Android/iOS nativo):** desbloquea **RAG ligero y embeddings ONNX on-device** con licencia firmada validable sin red (`#244`). **No aplica ni se ofrece en PWA.**

---

## 2. Matriz de funcionalidades, precios orientativos y cuotas

| Capacidad | Light (Gratis · Offline) | Base (Cuenta gratuita) | Plus (Suscripción) | Offline Plus (Pago único DLC) |
|---|---|---|---|---|
| **Precio orientativo (validar en entrevistas)** | \$0 | \$0 | \$7.99 / mes o \$69 / año | \$24.99 pago único |
| **Plataformas** | Android, iOS | Android, iOS, PWA | Android, iOS, PWA | **Solo Android / iOS nativo (NO PWA)** |
| **Notas, plantillas, libreta, calculadoras, PDF/DOCX** | Completo | Completo | Completo | Completo |
| **Backup cifrado local `.mnx` y SQLCipher** | Completo (nativo) | Completo (nativo) | Completo (nativo) | Completo (nativo) |
| **IA local base (OCR, ASR, mapeo heurístico)** | Sí (nativo) | Sí (nativo) | Sí (nativo) | Sí (nativo) |
| **DLC Offline Plus (ONNX + RAG ligero sin red)** | No | No | Opcional (compra aparte o bundle futuro) | **Sí (licencia offline firmada, `#244`)** |
| **IA de servidor seudonimizada (mapeo + RAG pesado TEE)** | No (0 req/día) | Limitada: **20 req/día** (`#231`) | **Fair use: 300 req/día** + tope mensual coste | No (0 req/día; usa DLC local) |
| **Nube cifrada ZK y sincronización multi-dispositivo (`#253`/`#254`)** | Opcional desactivada (local-first) | Incluida básica: **25 MB / 500 blobs** (permite PWA) | **Incluida ampliada: 500 MB / 10,000 blobs** | Opcional (comparte cuota Base si activa sync) |
| **Fallback al agotar cuota / sin red** | 100 % local | `429` → local/heurístico (nunca bloquea notas) | `429` → local/heurístico | 100 % local con DLC |

### Decisión sobre almacenamiento/sync cifrado ZK
- **Incluido en Plus** (no se cobra como add-on separado para reducir fricción de suscripción).
- Las cuentas gratuitas (**Base**) disponen de una cuota básica de sync ZK (25 MB / 500 blobs) suficiente para que la **PWA** (donde la nube ZK es obligatoria) funcione de forma útil desde el primer día y permita evaluar el producto antes de suscribirse a Plus.

---

## 3. Reglas explícitas de plataforma (PWA vs Nativo)

1. **PWA (Chrome / Safari iOS):**
   - **Nunca** muestra ni vende **Offline Plus (DLC)** (bloqueado en `PlanEntitlementMatrix.isAvailableOnPlatform(MedNexoPlanTier.offlinePlus, isWeb: true) == false`).
   - Ofrece cuenta **Base** (nube ZK obligatoria + cuota diaria limitada de IA servidor) y upgrade a **Plus**.
2. **Android (Google Play) / iOS (App Store):**
   - **Light** funciona 100 % offline sin requerir compra ni nube.
   - **Offline Plus** se adquiere como compra integrada no consumible (pago único) con restore y revocación por refund (`#244`).
   - **Plus** se adquiere como suscripción renovable con periodo de prueba o cuota Base previa.

---

## 4. Validación con entrevistas antes de construir paywall

> **Regla de producto:** no implementar paywalls duros ni pantallas de cobro hasta completar al menos **10–15 entrevistas estructuradas** con disposición a pagar real.

### Segmentos objetivo y guion de entrevista
1. **Residentes y médicos de guardia (n = 5):** foco en trabajo offline, velocidad de libreta/plantillas y disposición a pago único (**Offline Plus** \$19–\$29).
2. **Médicos de consulta externa privada (n = 5):** foco en multi-dispositivo (móvil + portátil/PWA), sync ZK y consultas RAG con citas (**Plus** \$6–\$10/mes).
3. **Especialistas con alta carga documental (n = 5):** foco en exportación PDF/DOCX fiel, plantillas personalizadas y valor percibido de IA seudonimizada.

### Registro de evidencia y métricas Go/No-Go para paywall
| Criterio de validación | Umbral Go | Estado actual |
|---|---|---|
| Entrevistas completadas (guion estructurado) | ≥ 12 clínicos | Pendiente de ejecución en beta cerrada (`#41`) |
| Disposición declarada a pagar Plus (\$6–\$10/mes) | ≥ 35 % del segmento consulta/PWA | Por registrar |
| Disposición declarada a pago único Offline Plus (\$19–\$29) | ≥ 40 % del segmento guardia/offline | Por registrar |
| Sensibilidad a privacidad (TEE + ZK como factor decisivo) | Confirmar mensajes en Data Safety (`#38`) | Por registrar |

---

## 5. Riesgos y próximos pasos

| Riesgo | Impacto | Mitigación |
|---|---|---|
| Pico de coste en proveedores TEE/ZDR en plan Plus | Erosión de margen | Cuota diaria fair use (300 req/día), presupuesto mensual global y kill switch (`#231`, `#232`). |
| Comisión de tiendas (15 % Small Business Program / 30 %) | Menor ingreso neto | Modelar precios netos tras 15 % comisión y ofrecer anual con descuento. |
| Confusión entre Plus y Offline Plus | Churn / reembolsos | Matriz visual clara en la ficha del plan y ocultación total de Offline Plus en PWA. |
| Reembolso abusivo tras descargar DLC | Pérdida de ingresos | Licencia firmada con revocación en refund (`#244`) y verificación offline segura. |

### Próximos pasos ordenados
1. Ejecutar entrevistas de WTP durante beta cerrada (`#41`) y ajustar precios finales si procede.
2. Implementar backend de cuotas/entitlements (`#231`) y storage quotas (`#253`) consumiendo los mismos parámetros de esta matriz.
3. Implementar compra/restore/licencia offline de **Offline Plus** solo en nativo (`#244`).
4. Alinear Play Data Safety y política de privacidad (`#38`).
