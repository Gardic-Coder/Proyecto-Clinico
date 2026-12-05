# Guía de Configuración de Google OAuth (Google Cloud Console)

Esta guía cubre los pasos manuales en **Google Cloud Console** necesarios para habilitar «Continuar con Google» en el backend (`#53`) y la app Android (`#54`).

> **Costo:** 100 % gratuito (no requiere habilitar facturación ni tarjeta). Toma ~5–8 minutos una sola vez.

---

## 1. Crear el proyecto en Google Cloud

1. Entra en [console.cloud.google.com](https://console.cloud.google.com).
2. Crea un proyecto nuevo (por ejemplo `MedNexo`) y selecciónalo.

---

## 2. Configurar Google Auth Platform (Pantalla de consentimiento)

En el menú izquierdo abre **Google Auth Platform** (o busca *Google Auth Platform* en la barra superior):

1. **Branding (Marca):**
   - **App name:** `MedNexo`
   - **User support email:** tu correo electrónico
   - **Authorized domains:** `gardic-coder.dev`
   - **Application privacy policy link:** `https://mednexo-api.gardic-coder.dev/privacy`
   - **Developer contact email:** tu correo electrónico
2. **Audience (Audiencia):**
   - **User type:** `External`
   - **Publishing status:** déjalo en **`Testing`** (permite hasta 100 testers invitados gratis sin revisión de verificación de Google).
   - En **Test users**, agrega tu correo y los correos de los testers de la beta cerrada.
3. **Data Access (Scopes):**
   - Asegúrate de incluir únicamente los scopes estándar no sensibles: `openid`, `email`, `profile`.

---

## 3. Crear los Clientes OAuth 2.0

En **Google Auth Platform → Clients → Create Client**:

### 3.1 Cliente Web *(obligatorio — `serverClientId` de Android y `aud` del backend)*
- **Application type:** `Web application`
- **Name:** `MedNexo Backend / Android ServerClient`
- No necesitas agregar *Authorized redirect URIs* para el flujo Android ID Token.
- Pulsa **Create** y guarda el **Client ID** (`XXXX.apps.googleusercontent.com`).
  - Este valor es el que va en `GOOGLE_OAUTH_CLIENT_IDS` (backend) y en `GOOGLE_SERVER_CLIENT_ID` (Flutter `#54`).

### 3.2 Cliente Android *(obligatorio — autoriza a Google Play Services en el teléfono)*
- **Application type:** `Android`
- **Name:** `MedNexo Android (Debug)`
- **Package name:** `com.proyectoclinico.mednexo`
- **SHA-1 certificate fingerprint:** obtén el SHA-1 de tu keystore de debug en tu PC local:
  ```bash
  keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android -keypass android | grep SHA1
  ```
- Crea un **segundo cliente Android** (`MedNexo Android (Release)`) con el mismo `Package name` y el **SHA-1 de tu keystore de release** (el que uses en `ANDROID_KEYSTORE_BASE64` en GitHub Actions):
  ```bash
  keytool -list -v -keystore /ruta/a/mednexo-release.jks -alias mednexo | grep SHA1
  ```
- *(Cuando publiques en Google Play)*: crea un tercer cliente Android con el **SHA-1 de Play App Signing** que te entrega Play Console.

---

## 4. Activar OAuth y la Allowlist en la VPS

En `/opt/mednexo/.env` de tu VPS:

```dotenv
# Client ID Web (puedes añadir otros separados por coma si hace falta)
GOOGLE_OAUTH_CLIENT_IDS=XXXX.apps.googleusercontent.com

# Beta cerrada: si DEMO_MODE=true, al menos una de las dos listas debe tener valores
# (si ambas están vacías, la API rechaza arrancar por seguridad).
DEMO_MODE=true
DEMO_ALLOWED_EMAILS=tu-correo@gmail.com,tester1@gmail.com
DEMO_ALLOWED_DOMAINS=
```

Aplica los cambios en 1 comando:

```bash
cd /opt/mednexo && ./deploy.sh
```

Verifica que quedó activo:

```bash
curl -s https://mednexo-api.gardic-coder.dev/v1/auth/providers
# Esperado: {"demo_mode":true,"google":true,"password":true,"password_reset":true}
```

## 5. GitHub Actions (`build-apk.yml`)

- En **Settings → Secrets and variables → Actions**, tanto `GOOGLE_SERVER_CLIENT_ID_DEBUG` (usado en `develop`) como `GOOGLE_SERVER_CLIENT_ID_RELEASE` (usado en `master`) deben almacenar el **Web Client ID** (tipo *Aplicación web*), **nunca** el Android Client ID.
- El Android Client ID no se configura en el código ni en Secrets: Android Credential Manager lo resuelve automáticamente a partir del `applicationId` (`com.proyectoclinico.mednexo`) y el `SHA-1` del certificado con el que está firmada la APK.
- **La firma release es obligatoria (#125):** los secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` y `ANDROID_KEY_PASSWORD` deben existir para publicar en `master`. El build `--release` falla si faltan; ya no se usa la clave debug como fallback.
- Configura además la variable `ANDROID_CERT_SHA256` con el SHA-256 del certificado de release (sin `:` y en minúsculas). El workflow compara ese valor con el certificado del APK antes de publicar:
  ```bash
  keytool -list -v -keystore /ruta/a/mednexo-release.jks -alias "$ANDROID_KEY_ALIAS" \
    -storepass "$ANDROID_KEYSTORE_PASSWORD" | grep -i 'SHA256:'
  ```
  Al rotar el keystore actualiza el SHA-1 en Google Cloud y el SHA-256 en GitHub antes del siguiente release.
