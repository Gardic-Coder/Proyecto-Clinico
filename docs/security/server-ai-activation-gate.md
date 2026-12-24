# Gate de Activación por Fases de IA de Servidor (#142 / SEC-21)

## 1. Decisión arquitectónica (ADR 0016, ADR 0018, ADR 0019)

La IA de servidor **se conserva y se activa por fases bajo fail-closed explícito**:
- En MVP (`SERVER_AI_ENABLED=false`), las rutas `/v1/jobs`, `/v1/deid/scan` no se montan (404), `/v1/capabilities` devuelve todos los módulos de servidor en `enabled: false` y `/readyz` reporta `mode: "mvp"`.
- Con `SERVER_AI_ENABLED=true` fuera de `dev`, `config.Load()` **impide el arranque** si falta cualquiera de las puertas obligatorias:
  1. `ALLOW_SERVER_AI=true`
  2. `DPIA_APPROVED=true` (`docs/legal/dpia.md` actualizada y aprobada)
  3. `OPENROUTER_API_KEY` (>= 16 bytes de alta entropía), `TEE_ZDR_REQUIRED=true`, `TEE_ALLOWED_PROVIDERS` no vacío y `OPENROUTER_BASE_URL` en `TEE_EGRESS_ALLOWLIST` (HTTPS obligatorio)
  4. `MAPPING_KEY` (hex 64 chars independiente de `JWT_SECRET`), `AI_TOKEN` (>= 32 bytes)
  5. `POSTGRES_URL` con `sslmode=require|verify-ca|verify-full`
  6. `REDIS_PASSWORD` (>= 16 bytes) + `REDIS_TLS=true`
  7. `S3_SECRET_KEY` (`MINIO_SECRET_KEY`, >= 16 bytes) + `S3_USE_SSL=true`

## 2. Kill Switch remoto y degradación segura

- Variable `SERVER_AI_KILL_SWITCH=true` o invocación en tiempo de ejecución (`Server.SetServerAIKillSwitch(true)`) desactiva al instante el tráfico hacia IA de servidor sin reiniciar ni romper la app nativa ni la PWA.
- Al activarse, la PWA y el cliente nativo degradan automáticamente a modo **solo nube ZK + heurístico local**.

## 3. Checklist obligatorio previo a la primera activación en producción

| Área | Issues cerradas / vinculadas | Estado |
|---|---|---|
| Privacidad, DPIA y Threat Model | `#136` (DPIA/LFPDPPP/GDPR), `#139` (Threat Model), `#151` (`privacy.html`) | Verificado |
| Hardening API y secretos | `#131` (CORS/headers/no-store), `#132` (HKDF + rotación), `#133` (OAuth nonce/PKCE), `#137` (TLS interno + Docker secrets), `#167` (SeaweedFS S3), `#141` (CI supply chain) | Verificado |
| Capa Zero-Knowledge y PWA | `#247` (ADR 0018), `#251` (cifrado ZK), `#253` (almacén blobs ZK), `#256` (sesión PWA HttpOnly+CSRF) | Verificado |
| Pipeline PII, TEE, cuotas y kill switch | `#210` (filtro PII), `#229` (gateway fail-closed), `#226`/`#227` (TEE/ZDR OpenRouter), `#231` (cuotas), `#232` (coste + kill switch) | En despliegue Grupo 3 |

## 4. Verificación en CI
```bash
cd apps/api
go test -v ./internal/config/... -run "TestLoadProdServerAIGate|TestLoadProdEnforcesInternalTLS"
go test -v ./internal/httpapi/... -run "TestMVPRouterDisablesClinicalRoutes|TestServerAIKillSwitch"
```
