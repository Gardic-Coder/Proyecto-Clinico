# Hardening del dispositivo y borrado de temporales (SEC-17 / #138)

## Matriz por plataforma

| Control | Android | iOS | PWA / Web |
|---|---|---|---|
| Bloqueo de capturas (`FLAG_SECURE`) | Sí (`DeviceSecurityChannel` + `ClinicalScreenSecureGuard`) | Sin equivalente exacto; cortina de privacidad en background | **No disponible** en navegador (documentado en UI) |
| Custodia de claves | Android Keystore (`flutter_secure_storage`) | iOS Keychain | Efímero / WebCrypto (sin `localStorage` para PHI ni tokens) |
| Cortina en segundo plano | Sí (`DeviceHardeningOverlay`) | Sí (`DeviceHardeningOverlay`) | Sí en cambio de pestaña/estado |
| Bloqueo por inactividad | Configurable (1/5/15/30 min) | Configurable (1/5/15/30 min) | Configurable (1/5/15/30 min) |
| Detección root / tamper | Heurísticas (`su`, `test-keys`, Magisk) + degradación segura | N/A en sandbox web | N/A |
| Borrado total (`wipeAllLocalData`) | BD, WAL/SHM, autoguardado, DEK, ZK, ONNX/RAG, temporales | BD, autoguardado, Keychain, temporales | Purga caché web + buffers PII + nube ZK |

## Degradación segura en dispositivos comprometidos

Cuando `DeviceHardeningController.evaluateDeviceIntegrity()` detecta señales de
root/tamper (`su_binary_present`, `test_keys_build`), activa la degradación
segura: fuerza `FLAG_SECURE` y la cortina de privacidad (impide desactivarlos)
y expone un aviso visible en los ajustes de privacidad/seguridad.

## Límites documentados de PWA

- El navegador no puede bloquear capturas de pantalla ni grabaciones del SO.
- Safari iOS puede expulsar almacenamiento local tras ~7 días de inactividad.
- Al cerrar sesión o borrar datos, la PWA purga los buffers efímeros y la caché web.
