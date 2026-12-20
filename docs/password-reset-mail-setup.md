# Configuración de correo para recuperación de contraseña (#97)

El backend de MedNexo (`apps/api`) soporta **dos proveedores de envío de correo** usando únicamente la librería estándar de Go (cero dependencias externas):

1. **Resend HTTP API** *(recomendado en VPS)*: envía por HTTPS (puerto `443`), por lo que funciona incluso si tu proveedor de VPS bloquea los puertos SMTP (`25`/`465`/`587`). Tiene plan gratuito de hasta 3 000 correos/mes.
2. **SMTP estándar**: compatible con **Gmail (Contraseña de aplicación)**, **Brevo**, **Mailgun**, **Amazon SES** o cualquier servidor SMTP con STARTTLS (`587`) o TLS implícito (`465`).

Además, **puedes dejar ambos configurados al mismo tiempo** en `/opt/mednexo/.env` y alternar entre ellos en cualquier momento cambiando una sola variable (`MAIL_PROVIDER`) y reiniciando el contenedor `api`.

---

## Cómo funciona la seguridad del flujo

- El usuario solicita recuperación en la app (`POST /v1/auth/password-reset/request`).
- El servidor **nunca revela** si el correo existe o si la cuenta es solo de Google (siempre responde `202 Accepted` con el mismo mensaje genérico).
- Si la cuenta existe y tiene contraseña local (`has_password = true`), se genera un **token criptográfico de 256 bits** (base64url, 43 caracteres) válido por **30 minutos** (`PASSWORD_RESET_TTL=30m`), de **un solo uso**.
- En PostgreSQL **nunca se guarda el token en claro**, sino su `HMAC-SHA256` derivado de `JWT_SECRET`.
- El token admite **5 intentos fallidos**; al quinto se invalida y se audita `user.password_reset_locked`. La confirmación también tiene un tope de **10 fallos por cuenta cada 15 minutos**, además de **5 solicitudes por cuenta cada 15 minutos**. La respuesta al usuario es siempre `400 invalid_or_expired_token`, sin revelar si el token existía o quedó bloqueado.
- Al confirmar (`POST /v1/auth/password-reset/confirm`), se actualiza el hash Argon2id y se **revocan todos los `refresh_tokens` activos** en otros dispositivos.
- En los logs del servidor y en `audit_log` **no se registran correos ni tokens** (cero PII).
- Si ningún proveedor está configurado (o `MAIL_PROVIDER=disabled`), la API arranca normalmente, reporta `"password_reset": false` en `GET /v1/auth/providers` y la app muestra automáticamente el aviso de *«Disponible próximamente»*. En cuanto habilitas un proveedor y reinicias `api`, la app detecta `"password_reset": true` **sin necesidad de recompilar la APK**.

---

## Opción A — Configurar Resend HTTP API (recomendado)

Ideal para producción con tu dominio propio (`gardic-coder.dev`) en Cloudflare.

### 1. Crear cuenta y verificar dominio en Resend
1. Crea una cuenta gratuita en [resend.com](https://resend.com).
2. Ve a **Domains → Add Domain** y agrega tu dominio (por ejemplo `gardic-coder.dev` o un subdominio dedicado como `mail.gardic-coder.dev`).
3. Resend te mostrará 3 registros DNS (`MX`, `TXT` SPF y `TXT` DKIM).
4. En tu panel de **Cloudflare → DNS → Records**, crea esos registros (con **Proxy status: DNS only / nube gris**).
5. Pulsa **Verify DNS Records** en Resend hasta que aparezca en estado **Verified**.

### 2. Crear la API Key
1. En Resend ve a **API Keys → Create API Key**.
2. Nombre sugerido: `mednexo-vps-prod`.
3. Permiso: **Sending access** (limitado a tu dominio verificado).
4. Copia el valor que empieza por `re_...` (solo se muestra una vez).

### 3. Configurar `/opt/mednexo/.env` en la VPS
```env
MAIL_PROVIDER=resend
MAIL_FROM="MedNexo <no-reply@gardic-coder.dev>"
RESEND_API_KEY=re_xxxxxxxxxxxxxxxxxxxxxxxxx
PASSWORD_RESET_TTL=30m
```

---

## Opción B — Configurar SMTP estándar

### Caso B1: Gmail con Contraseña de Aplicación (rápido para pruebas / beta cerrada)
> **Nota:** Google exige tener **Verificación en 2 pasos (2FA)** activada en la cuenta de Gmail.

1. Activa la verificación en 2 pasos en [myaccount.google.com/security](https://myaccount.google.com/security).
2. Ve a **Contraseñas de aplicaciones** (`myaccount.google.com/apppasswords`), crea una llamada `MedNexo VPS` y copia la clave de 16 caracteres (sin espacios).
3. En `/opt/mednexo/.env`:
```env
MAIL_PROVIDER=smtp
MAIL_FROM="MedNexo <tu-correo@gmail.com>"
SMTP_HOST=smtp.gmail.com
SMTP_PORT=587
SMTP_USER=tu-correo@gmail.com
SMTP_PASS=abcdefghijklmnop
PASSWORD_RESET_TTL=30m
```
*(Si tu VPS bloquea el puerto `587`, prueba `SMTP_PORT=465`; el cliente detecta automáticamente TLS implícito en `465` y STARTTLS en `587`.)*

### Caso B2: Brevo (Sendinblue) SMTP gratuito (300 correos/día)
1. Crea cuenta en [brevo.com](https://www.brevo.com) y verifica tu remitente o dominio.
2. En **SMTP & API → SMTP**, copia tu usuario SMTP y tu clave SMTP.
3. En `/opt/mednexo/.env`:
```env
MAIL_PROVIDER=smtp
MAIL_FROM="MedNexo <no-reply@gardic-coder.dev>"
SMTP_HOST=smtp-relay.brevo.com
SMTP_PORT=587
SMTP_USER=tu-usuario@smtp-brevo.com
SMTP_PASS=xsmtpsib-xxxxxxxxxxxxxxxxxxxx
PASSWORD_RESET_TTL=30m
```

---

## Tener ambos configurados y alternar con un solo comando

Puedes dejar las credenciales de **Resend** y **SMTP** guardadas a la vez en `/opt/mednexo/.env`:

```env
# Cambia solo esta línea entre: resend | smtp | auto | disabled
MAIL_PROVIDER=resend
MAIL_FROM=MedNexo <no-reply@gardic-coder.dev>
PASSWORD_RESET_TTL=30m

# Resend
RESEND_API_KEY=re_xxxxxxxxxxxxxxxxxxxxxxxxx

# SMTP (respaldo)
SMTP_HOST=smtp-relay.brevo.com
SMTP_PORT=587
SMTP_USER=tu-usuario@smtp-brevo.com
SMTP_PASS=xsmtpsib-xxxxxxxxxxxxxxxxxxxx
```

> **Consejo:** si usas Gmail como SMTP de respaldo, recuerda que Gmail solo permite enviar desde la misma dirección de `SMTP_USER` (por lo que al cambiar a `smtp` conviene ajustar `MAIL_FROM` a tu correo de Gmail, mientras que con Brevo o un dominio verificado en ambos puedes compartir exactamente el mismo `MAIL_FROM`).

### Aplicar el cambio en la VPS (sin bajar Postgres ni Cloudflare)

```bash
cd /opt/mednexo
# Ejemplo: cambiar de resend a smtp en una línea y reiniciar solo la API:
sed -i 's/^MAIL_PROVIDER=.*/MAIL_PROVIDER=smtp/' .env
docker compose -f compose.prod.yaml up -d api
```

Para volver a Resend:
```bash
cd /opt/mednexo
sed -i 's/^MAIL_PROVIDER=.*/MAIL_PROVIDER=resend/' .env
docker compose -f compose.prod.yaml up -d api
```

Para desactivar temporalmente el envío de correos sin borrar tus credenciales:
```bash
cd /opt/mednexo
sed -i 's/^MAIL_PROVIDER=.*/MAIL_PROVIDER=disabled/' .env
docker compose -f compose.prod.yaml up -d api
```

---

## Verificación en producción

1. **Comprobar que el servidor anuncia `password_reset: true`:**
   ```bash
   curl -s https://mednexo-api.gardic-coder.dev/v1/auth/providers
   ```
   Respuesta esperada:
   ```json
   {"password":true,"google":true,"password_reset":true,"demo_mode":false}
   ```

2. **Comprobar qué adaptador quedó activo en los logs (sin PII):**
   ```bash
   cd /opt/mednexo
   docker compose -f compose.prod.yaml logs --tail=30 api
   ```

3. **Probar el flujo real desde la app:**
   - En la pantalla de inicio de sesión pulsa **«¿Olvidaste tu contraseña?»**.
   - El formulario se habilitará automáticamente al detectar `"password_reset": true`.
   - Ingresa un correo registrado con contraseña, revisa tu bandeja de entrada (o Spam), copia el token de recuperación y pégalo en la app; después define una nueva contraseña.
