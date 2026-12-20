# Endurecimiento del edge de Cloudflare (MedNexo)

> Aplicado el 2026-12-05 como parte de la Ola 2.5 (SEC-22 / #143).
> **Alcance:** exclusivamente `mednexo-api.gardic-coder.dev`.

## Por qué está scopeado

La zona `gardic-coder.dev` aloja **otro hostname proxied** ajeno a MedNexo. Los ajustes
*zone-wide* (`always_use_https`, `min_tls_version`, `security_header`) afectarían también
a ese hostname, por lo que **no se modificaron**. Todo el endurecimiento se implementó con
reglas cuya expresión fija el host:

```
(http.host eq "mednexo-api.gardic-coder.dev")
```

Estado *zone-wide* (sin cambios, verificado tras aplicar):

| Ajuste | Valor |
|---|---|
| `always_use_https` | `off` |
| `min_tls_version` | `1.0` |
| `security_header` (HSTS) | deshabilitado |
| `ssl` | `full` |
| `waf` (legacy) | `off` (el **Managed Free Ruleset** sigue activo, 46 reglas) |

## Cambios aplicados

| # | Mecanismo | Configuración | ID |
|---|---|---|---|
| 1 | Page Rule | `mednexo-api.gardic-coder.dev/*` → `always_use_https`, prioridad 1, activa | `b42b6f620cee8195f76b52eed1e9022` |
| 2 | Transform Rule de respuesta (`http_response_headers_transform`) | `Strict-Transport-Security: max-age=31536000; includeSubDomains`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer` | `6cbfdd1ca65244458db5b168fcceeaac` |
| 3 | Transform Rule de petición (`http_request_late_transform`) | elimina `X-Real-IP` y `X-Forwarded-For` aportados por el cliente; el backend solo debe fiarse de `CF-Connecting-IP` | `2977b238557b49cd968ae2dd1772c361` |
| 4 | Custom Firewall Rule (añadida al ruleset existente) | `block` si `cf.tls_version in {"TLSv1.0" "TLSv1.1"}` → equivale a TLS >= 1.2 sin tocar el ajuste de zona | `2716ecc71f8b4ff288507757f84ee784` |
| 5 | Rate Limiting Rule (`http_ratelimit`) | `10` peticiones / `10 s` por `ip.src` en `/v1/auth/*` y `/v1/me`, acción `block`, `mitigation_timeout=10` | `884e242ae231471d945bfb172036489a` |

Se conservó la regla de geo-bloqueo existente `block (ip.src.country ne "VE")`.

## Limitaciones del plan Free

- **`min_tls_version` por hostname** requiere *Advanced Certificate Manager* (la API
  devolvió `401 / code 1450`). Se sustituyó por el punto 4, equivalente y sin impacto
  en otros hostnames.
- **Rate limiting**: el plan Free solo permite `period=10` y `mitigation_timeout=10`,
  y exige `cf.colo.id` en `characteristics`. Por eso el límite es `10/10 s`.
- El ajuste zone-wide `min_tls_version=1.0` sigue vigente para los demás hostnames;
  MedNexo queda protegido por la regla de firewall del punto 4.

## Verificación

- `pageRules_list` → 1 regla activa con `always_use_https`.
- `rulesets_list` → nuevas fases `http_response_headers_transform`,
  `http_request_late_transform` y `http_ratelimit`, todas con `enabled=true`.
- `rulesets_get` del ruleset custom → 2 reglas (geo + TLS 1.0/1.1), sin cambios zone-wide.
- Desde una IP venezolana (la regla de país bloquea el resto):

```bash
curl -sSI http://mednexo-api.gardic-coder.dev/healthz   # 301 -> https
curl -sSI https://mednexo-api.gardic-coder.dev/healthz  # Strict-Transport-Security
```

> Las peticiones desde fuera de VE reciben el 403 de Cloudflare por la regla de país;
> es esperable en la beta cerrada y **no** indica un fallo del edge.

## Relación con otras issues

- #123 (SEC-02): el rate limiting del edge y la limpieza de cabeceras son defensa
  en profundidad. La API ya valida `TRUSTED_PROXIES`, limita por cuenta+IP y por
  token de reset (contadores compartidos en Postgres) y devuelve `Retry-After`
  en los límites; ver `docs/deploy-vps.md` y el
  [ADR 0013](../adr/0013-rate-limiting-postgres-y-redis.md).
- #124 (SEC-03): la app ya exige HTTPS, valida la URL contra una allowlist y
  descarta URLs persistidas inválidas; el edge mantiene HSTS como defensa en
  profundidad. El certificate pinning queda planificado para la Ola 4 (#151).
- #131 (SEC-10): HSTS y cabeceras a nivel de edge.
- #144 (SEC-23): hardening de permisos en la VPS.
