# Onboarding local-first y ajustes de privacidad (#36)

## Flujo de 3 pasos (`PrivacyOnboardingScreen`)

1. **Dónde viven tus datos:**
   - **Android/iOS:** BD local cifrada SQLCipher v4 + Keystore/Keychain, nube ZK
     opt-in y detalle de qué nunca sale sin cifrar (DEK/MK, frase de 24 palabras,
     mappings PII, notas en claro).
   - **PWA/Web:** aviso explícito de límites de Safari iOS (expulsión ~7 días),
     nube ZK obligatoria, caché descartable y ausencia de IA local.
2. **Niveles Light, Plus y Offline Plus + consentimientos separados:**
   - Explica **Light** (100 % offline), **Plus** (IA de servidor con cuota,
     seudonimización local y TEE/ZDR) y **Offline Plus** (DLC local de pago único).
   - Dos interruptores opt-in desactivados por defecto y revocables:
     - `serverAiTextConsent` (texto seudonimizado).
     - `serverAiMediaConsent` (media transitoria OCR/ASR con TTL ≤ 15 min).
3. **Recuperación y control total:**
   - Explica la frase de 24 palabras (#252), el backup `.mnx` (#39) y que perder
     dispositivo/contraseña y frase/backup produce pérdida irreversible.
   - Exige confirmación explícita y ofrece accesos directos a **Privacidad y
     datos** y **Almacenamiento local**.
