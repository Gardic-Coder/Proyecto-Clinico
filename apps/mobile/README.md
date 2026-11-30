# MedNexo Mobile (Flutter)

Aplicación móvil Android para capturar imágenes (cámara o galería) y audio (grabación en vivo o archivo existente), enviarlos al backend MedNexo y visualizar la transcripción anonimizada.

## Requisitos

- Flutter SDK (`3.44+`)
- Android SDK (`cmdline-tools`, `platform-tools`, `platforms;android-*`, `build-tools`)

## Pruebas

```bash
flutter pub get
flutter analyze
flutter test
```

## Compilar APK para dispositivo físico

Conecta el teléfono y el PC a la misma red Wi-Fi y compila con la IP LAN del servidor (también puedes editarla y probar la conexión directamente dentro de la app desde **Configurar servidor**):

```bash
flutter build apk --release --dart-define=API_BASE_URL=http://<IP-LAN-PC>:8080
```

El APK resultante queda en `build/app/outputs/flutter-apk/app-release.apk`.
