# Despliegue en VPS sin clonar el repositorio (GHCR + Cloudflare Tunnel)

Esta guía explica cómo desplegar y actualizar el backend MVP de **MedNexo** (`api` + `postgres` + `cloudflared`, **~768 MB RAM**, cero puertos públicos abiertos) en tu VPS usando imágenes precompiladas de **GitHub Container Registry (GHCR)** y un túnel de **Cloudflare** sobre `gardic-coder.dev`.

---

## 1. Publicación automática de la imagen (`GHCR`)

El workflow [`.github/workflows/publish-api.yml`](../.github/workflows/publish-api.yml) corre automáticamente cada vez que cambia el backend (`apps/api/**` o `infra/docker/api.Dockerfile`):

1. Ejecuta `go vet ./...` y `go test -race ./...`.
2. Compila en cruce nativo Go una imagen minimalista multi-arch (`linux/amd64`, `linux/arm64`) sobre `gcr.io/distroless/static-debian12:nonroot` (~15 MB, solo los binarios `api` y `worker`, sin código fuente ni shell).
3. Publica en **`ghcr.io/gardic-coder/mednexo-api`**:
   - Push/merge a `develop` → `:develop` y `:sha-<commit>` (usado en la VPS de beta cerrada).
   - Push/merge a `master` → `:latest`, `:stable` y `:sha-<commit>`.

---

## 2. Configurar el túnel en Cloudflare (`mednexo-api.gardic-coder.dev`)

> **Importante (Universal SSL gratuito):** usa siempre un subdominio de **1 nivel** (`mednexo-api.gardic-coder.dev`). Un subdominio de 2 niveles (`api.mednexo.gardic-coder.dev`) no queda cubierto por el certificado gratuito de Cloudflare.

1. En el panel de **Cloudflare** (sección **Tunnels** / **Connectors** de tu cuenta), crea un nuevo túnel tipo **Cloudflared** (por ejemplo `mednexo-vps`).
2. Copia el **token del túnel** (`eyJhIjoi...`) que Cloudflare entrega para el comando `cloudflared tunnel run --token ...`.
3. En la pestaña **Public Hostname** del túnel, añade una ruta:
   - **Subdomain:** `mednexo-api`
   - **Domain:** `gardic-coder.dev`
   - **Service Type:** `HTTP`
   - **URL:** `api:8080` *(nombre interno del contenedor en `compose.prod.yaml`)*
4. El endurecimiento del **edge** (HTTPS, HSTS, TLS >= 1.2, cabeceras defensivas, rate limiting y limpieza de cabeceras de IP falsificables) se aplica **solo al hostname de MedNexo** mediante reglas con `http.host eq "mednexo-api.gardic-coder.dev"`. No se modifican los ajustes *zone-wide* porque `gardic-coder.dev` aloja otros hostnames. Detalle, IDs y verificación: [`docs/deploy/cloudflare-edge-hardening.md`](deploy/cloudflare-edge-hardening.md).

---

## 3. Primera instalación en la VPS (sin clonar el repo)

### En tu PC local
Genera el paquete comprimido con los archivos mínimos de `infra/deploy/` y súbelo por SSH:

```bash
make deploy-bundle
scp mednexo-vps-deploy.tar.gz <usuario>@<IP-VPS>:/tmp/
```

### En la VPS
```bash
sudo mkdir -p /opt/mednexo
sudo tar -xzf /tmp/mednexo-vps-deploy.tar.gz -C /opt/mednexo --strip-components=1
rm -f /tmp/mednexo-vps-deploy.tar.gz
cd /opt/mednexo
sudo chmod +x deploy.sh backup-postgres.sh restore-postgres.sh harden-permissions.sh
sudo ./harden-permissions.sh
```

1. **Autenticar Docker en GHCR** (una sola vez, con tu token de solo lectura `read:packages`):
   ```bash
   echo "$GHCR_READ_TOKEN" | docker login ghcr.io -u Gardic-Coder --password-stdin
   ```
2. **Crear `.env` con secretos reales:**
   ```bash
   cp .env.prod.example .env
   chmod 600 .env
   # Generar contraseñas aleatorias para pegar en .env:
   openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 32   # -> POSTGRES_PASSWORD
   openssl rand -hex 32                                       # -> JWT_SECRET
   openssl rand -hex 32                                       # -> MAPPING_KEY (solo con IA activa)
   openssl rand -hex 32                                       # -> AI_TOKEN (solo con IA activa)
   openssl rand -hex 16                                       # -> MINIO_SECRET_KEY (solo con IA activa)
   nano .env   # pegar POSTGRES_PASSWORD, JWT_SECRET y CLOUDFLARE_TUNNEL_TOKEN
   ```

   Deja `MEDNEXO_ENV=production` y `SERVER_AI_ENABLED=false` mientras la IA
   siga dormida. Si activas la IA, `MAPPING_KEY`, `AI_TOKEN` y
   `MINIO_SECRET_KEY` pasan a ser obligatorios: `deploy.sh` y `config.Load()`
   fallan si faltan o siguen siendo placeholders.

   > **Migración de `MAPPING_KEY`:** si ya existieran `job_mappings` cifrados
   > con la clave derivada de `JWT_SECRET`, fija `MAPPING_KEY` al hex de
   > `sha256(JWT_SECRET + "|mapping")` para no perderlos y rótala después. En
   > el MVP actual la IA está dormida, así que lo normal es que no haya datos.

### IP real, rate limiting y proxies de confianza

`TRUSTED_PROXIES` es una lista de IPs/CIDR separada por comas. La API solo
acepta `CF-Connecting-IP`, `X-Real-IP` o `X-Forwarded-For` cuando la conexión
inmediata (`RemoteAddr`) pertenece a esa lista; en cualquier otro caso usa
`RemoteAddr`. Así un cliente no puede falsificar su IP ni envenenar
`audit_log.ip_hash` ni los límites por IP.

| Despliegue | Valor recomendado | Cabecera que se usa |
|---|---|---|
| Cloudflare Tunnel (por defecto) | `172.16.0.0/12` | `CF-Connecting-IP` |
| Caddy en Docker | CIDR de la red interna (p. ej. `172.16.0.0/12`) | `X-Forwarded-For` |
| API expuesta directamente | vacío | `RemoteAddr` |

> Con Caddy, elimina en el proxy las cabeceras `CF-Connecting-IP` y `X-Real-IP`
> que envíe el cliente (`header_up -CF-Connecting-IP` / `header_up -X-Real-IP`),
> porque la API prioriza `CF-Connecting-IP`. Si no lo haces, un cliente podría
> falsificar su IP a través de Caddy.

Con Cloudflare Tunnel, `cloudflared` y `api` comparten la red Docker interna.
La regla de Transform del edge ya elimina `X-Real-IP`/`X-Forwarded-For`
aportados por el cliente, y la API prioriza `CF-Connecting-IP`. Si tu red Docker
usa otro rango, ajusta `TRUSTED_PROXIES` en `.env` (por ejemplo `10.0.0.0/8`).

Límites activos (`429` incluye `Retry-After`):

- Global (en memoria, por proceso): 20 req/s con ráfaga de 40 por IP.
- Compartidos en Postgres (tabla `rate_limit_counters`, claves hasheadas):
  - Login/registro/refresh: 30 peticiones por minuto y por IP.
  - OAuth Google: 20 peticiones por minuto y por IP.
  - Solicitud/confirmación de reset: 20 peticiones cada 15 minutos por IP.
  - Telemetría: 60 peticiones por minuto y por IP.
- Login: 5 fallos por **cuenta + IP** en 15 min → bloqueo temporal de 15 min.
  Además, un tope amplio de 50 fallos por **cuenta** en 15 min frena un ataque
  distribuido sin que un solo atacante pueda bloquear a un usuario legítimo.
- Solicitud de reset: 5 solicitudes por cuenta en 15 min.
- Confirmación de reset: 10 fallos por cuenta en 15 min (además del contador
  por token). Cada token admite 5 intentos fallidos; al quinto se invalida el
  token y se emite `user.password_reset_locked`. La respuesta al usuario es
  siempre `400 invalid_or_expired_token`, sin `Retry-After`, para no revelar que
  el token existía.
- El token de reset es aleatorio de 256 bits (base64url); en BD solo queda su
  HMAC.

> **Varias réplicas:** los límites de autenticación viven en Postgres y se
> comparten entre réplicas. Solo el límite global de 20 req/s es local a cada
> proceso. La tabla se limpia de buckets expirados de forma oportunista.
> Redis se evaluará como evolución en el [ADR 0013](adr/0013-rate-limiting-postgres-y-redis.md);
> la justificación y las señales para abrir esa issue están ahí.

3. **Lanzar el primer despliegue:**
   ```bash
   ./deploy.sh
   ```

---

## 4. Actualizar el backend en la VPS (1 comando)

Cada vez que mergees cambios del backend a `develop` y termine el workflow `Publish API Container (GHCR)`:

```bash
cd /opt/mednexo && ./deploy.sh
```

Qué hace `./deploy.sh` automáticamente:
1. Toma un backup preventivo de Postgres si ya está corriendo.
2. Descarga la última imagen `ghcr.io/gardic-coder/mednexo-api:develop`.
3. Recrea el contenedor `api` conservando el volumen `pgdata`.
4. Verifica `/healthz`, `/readyz` (`mode=mvp`, `postgres=ok`), `/privacy` (`200`), rutas clínicas dormidas (`/v1/jobs` → `404`/`401`) y el endpoint público HTTPS.
5. Limpia imágenes huérfanas para no llenar el disco.

> **Permisos (SEC-23):** los scripts y el `compose.prod.yaml` deben ser propiedad de
> `root` y no escribibles por otros usuarios. `deploy.sh` invoca
> `harden-permissions.sh` cuando corre como root; verificación manual:
> `sudo ./harden-permissions.sh --verify`.

Para hacer **rollback** a un commit anterior concreto:
```bash
./deploy.sh --tag sha-<7chars>
```

---

## 5. Backups automáticos y prueba de Restore

### Programar backup diario (cron)
```bash
crontab -e
```
Añadir:
```cron
0 3 * * * cd /opt/mednexo && ./backup-postgres.sh >> /opt/mednexo/backups/cron.log 2>&1
```

### Probar backup y restore sin afectar producción
```bash
cd /opt/mednexo
./backup-postgres.sh
./restore-postgres.sh --verify-only backups/mednexo-<TIMESTAMP>.dump
```
`--verify-only` comprueba el SHA-256, restaura el dump en una base temporal aislada, audita las tablas clave y borra la base temporal sin tocar `mednexo`.

### Restore completo en caso de incidente
```bash
./restore-postgres.sh --yes backups/mednexo-<TIMESTAMP>.dump
```

---

## 6. Migrar a Caddy TLS directo (opcional futuro)

Si más adelante compras dominio propio o decides exponer `80`/`443` directamente sin Cloudflare Tunnel:
1. En `/opt/mednexo/compose.prod.yaml`, comenta el bloque `cloudflared` y descomenta `caddy` + los volúmenes `caddy_data` y `caddy_config`.
2. Copia `Caddyfile.example` a `Caddyfile` y ajusta `PUBLIC_DOMAIN` en `.env`.
3. Abre `80/tcp` y `443/tcp` en UFW, apunta el registro DNS `A` a la IP de la VPS y ejecuta `./deploy.sh`.
