import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persistencia ligera para preferencias de privacidad y telemetría PII-free.
abstract interface class PrivacyPreferencesStore {
  Future<bool?> readBool(String key);
  Future<void> writeBool(String key, bool value);
}

/// Implementación productiva respaldada por `SharedPreferences`.
class SharedPreferencesPrivacyStore implements PrivacyPreferencesStore {
  const SharedPreferencesPrivacyStore();

  @override
  Future<bool?> readBool(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(key);
  }

  @override
  Future<void> writeBool(String key, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }
}

/// Implementación en memoria para pruebas unitarias y de widgets.
class InMemoryPrivacyPreferencesStore implements PrivacyPreferencesStore {
  InMemoryPrivacyPreferencesStore({Map<String, bool>? initialValues})
      : _values = Map<String, bool>.from(initialValues ?? const {});

  final Map<String, bool> _values;

  @override
  Future<bool?> readBool(String key) async => _values[key];

  @override
  Future<void> writeBool(String key, bool value) async {
    _values[key] = value;
  }
}

/// Estado reactivo de consentimiento granular para telemetría PII-free
/// (ADR 0007 §2.3.2).
///
/// Durante la etapa de pruebas beta cerradas, `analyticsOptIn` inicia en `true`
/// (deshabilitable en cualquier momento desde Ajustes) para recoger preferencias
/// anónimas como la elección de icono sin ningún dato clínico ni PII.
class PrivacySettings extends ChangeNotifier {
  PrivacySettings({
    PrivacyPreferencesStore? store,
    bool initialAnalyticsOptIn = true,
    bool initialCrashReportsOptIn = false,
    bool initialServerAiTextConsent = false,
    bool initialServerAiMediaConsent = false,
    bool initialOnboardingCompleted = false,
    bool initialRecoveryPhraseAcknowledged = false,
  })  : _store = store ?? const SharedPreferencesPrivacyStore(),
        _analyticsOptIn = initialAnalyticsOptIn,
        _crashReportsOptIn = initialCrashReportsOptIn,
        _serverAiTextConsent = initialServerAiTextConsent,
        _serverAiMediaConsent = initialServerAiMediaConsent,
        _onboardingCompleted = initialOnboardingCompleted,
        _recoveryPhraseAcknowledged = initialRecoveryPhraseAcknowledged;

  static const String analyticsOptInKey = 'mednexo.privacy.analytics_opt_in';
  static const String crashReportsOptInKey =
      'mednexo.privacy.crash_reports_opt_in';
  static const String serverAiTextConsentKey =
      'mednexo.privacy.server_ai_text_consent';
  static const String serverAiMediaConsentKey =
      'mednexo.privacy.server_ai_media_consent';
  static const String onboardingCompletedKey =
      'mednexo.privacy.onboarding_completed';
  static const String recoveryPhraseAckKey =
      'mednexo.privacy.recovery_phrase_acknowledged';

  final PrivacyPreferencesStore _store;

  bool _analyticsOptIn;
  bool _crashReportsOptIn;
  bool _serverAiTextConsent;
  bool _serverAiMediaConsent;
  bool _onboardingCompleted;
  bool _recoveryPhraseAcknowledged;
  bool _isLoaded = false;

  bool get analyticsOptIn => _analyticsOptIn;
  bool get crashReportsOptIn => _crashReportsOptIn;
  bool get serverAiTextConsent => _serverAiTextConsent;
  bool get serverAiMediaConsent => _serverAiMediaConsent;
  bool get onboardingCompleted => _onboardingCompleted;
  bool get recoveryPhraseAcknowledged => _recoveryPhraseAcknowledged;
  bool get isLoaded => _isLoaded;

  Future<void> load() async {
    try {
      _analyticsOptIn = await _store.readBool(analyticsOptInKey) ?? true;
      _crashReportsOptIn =
          await _store.readBool(crashReportsOptInKey) ?? false;
      _serverAiTextConsent =
          await _store.readBool(serverAiTextConsentKey) ?? false;
      _serverAiMediaConsent =
          await _store.readBool(serverAiMediaConsentKey) ?? false;
      _onboardingCompleted =
          await _store.readBool(onboardingCompletedKey) ?? false;
      _recoveryPhraseAcknowledged =
          await _store.readBool(recoveryPhraseAckKey) ?? false;
    } catch (_) {
      // Ante fallo de lectura mantiene los valores por defecto.
    } finally {
      _isLoaded = true;
      notifyListeners();
    }
  }

  Future<void> setAnalyticsOptIn(bool enabled) async {
    if (_analyticsOptIn == enabled) return;
    _analyticsOptIn = enabled;
    notifyListeners();
    try {
      await _store.writeBool(analyticsOptInKey, enabled);
    } catch (_) {
      // Mantiene el estado en memoria aunque falle la escritura en disco.
    }
  }

  Future<void> setCrashReportsOptIn(bool enabled) async {
    if (_crashReportsOptIn == enabled) return;
    _crashReportsOptIn = enabled;
    notifyListeners();
    try {
      await _store.writeBool(crashReportsOptInKey, enabled);
    } catch (_) {
      // Mantiene el estado en memoria aunque falle la escritura en disco.
    }
  }

  Future<void> setServerAiTextConsent(bool enabled) async {
    if (_serverAiTextConsent == enabled) return;
    _serverAiTextConsent = enabled;
    notifyListeners();
    try {
      await _store.writeBool(serverAiTextConsentKey, enabled);
    } catch (_) {}
  }

  Future<void> setServerAiMediaConsent(bool enabled) async {
    if (_serverAiMediaConsent == enabled) return;
    _serverAiMediaConsent = enabled;
    notifyListeners();
    try {
      await _store.writeBool(serverAiMediaConsentKey, enabled);
    } catch (_) {}
  }

  Future<void> setRecoveryPhraseAcknowledged(bool acknowledged) async {
    if (_recoveryPhraseAcknowledged == acknowledged) return;
    _recoveryPhraseAcknowledged = acknowledged;
    notifyListeners();
    try {
      await _store.writeBool(recoveryPhraseAckKey, acknowledged);
    } catch (_) {}
  }

  Future<void> completeOnboarding({
    bool? serverAiTextConsent,
    bool? serverAiMediaConsent,
    bool? recoveryPhraseAcknowledged,
  }) async {
    if (serverAiTextConsent != null) {
      _serverAiTextConsent = serverAiTextConsent;
    }
    if (serverAiMediaConsent != null) {
      _serverAiMediaConsent = serverAiMediaConsent;
    }
    if (recoveryPhraseAcknowledged != null) {
      _recoveryPhraseAcknowledged = recoveryPhraseAcknowledged;
    }
    _onboardingCompleted = true;
    notifyListeners();
    try {
      await _store.writeBool(onboardingCompletedKey, true);
      if (serverAiTextConsent != null) {
        await _store.writeBool(serverAiTextConsentKey, serverAiTextConsent);
      }
      if (serverAiMediaConsent != null) {
        await _store.writeBool(serverAiMediaConsentKey, serverAiMediaConsent);
      }
      if (recoveryPhraseAcknowledged != null) {
        await _store.writeBool(
          recoveryPhraseAckKey,
          recoveryPhraseAcknowledged,
        );
      }
    } catch (_) {}
  }

  Future<void> reset() async {
    _analyticsOptIn = false;
    _crashReportsOptIn = false;
    _serverAiTextConsent = false;
    _serverAiMediaConsent = false;
    _onboardingCompleted = false;
    _recoveryPhraseAcknowledged = false;
    notifyListeners();
    try {
      await _store.writeBool(analyticsOptInKey, false);
      await _store.writeBool(crashReportsOptInKey, false);
      await _store.writeBool(serverAiTextConsentKey, false);
      await _store.writeBool(serverAiMediaConsentKey, false);
      await _store.writeBool(onboardingCompletedKey, false);
      await _store.writeBool(recoveryPhraseAckKey, false);
    } catch (_) {}
  }
}
