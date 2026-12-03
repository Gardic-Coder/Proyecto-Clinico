import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tokens/app_colors.dart';
import 'app_theme.dart';

/// Persistencia ligera para preferencias de apariencia (tema y paleta).
abstract interface class ThemePreferencesStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// Implementación productiva respaldada por `SharedPreferences`.
class SharedPreferencesThemeStore implements ThemePreferencesStore {
  const SharedPreferencesThemeStore();

  @override
  Future<String?> read(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(key);
  }

  @override
  Future<void> write(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }
}

/// Implementación en memoria para pruebas unitarias y de widgets.
class InMemoryThemePreferencesStore implements ThemePreferencesStore {
  InMemoryThemePreferencesStore({Map<String, String>? initialValues})
      : _values = Map<String, String>.from(initialValues ?? const {});

  final Map<String, String> _values;

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }
}

/// Controlador reactivo de apariencia: modo claro/oscuro/sistema y paleta.
class ThemeController extends ChangeNotifier {
  ThemeController({
    ThemePreferencesStore? store,
    ThemeMode initialThemeMode = ThemeMode.system,
    MedNexoPalette initialPalette = MedNexoPalette.clinicalTeal,
  })  : _store = store ?? const SharedPreferencesThemeStore(),
        _themeMode = initialThemeMode,
        _palette = initialPalette;

  static const String themeModeKey = 'mednexo.theme_mode';
  static const String paletteKey = 'mednexo.theme_palette';

  final ThemePreferencesStore _store;

  ThemeMode _themeMode;
  MedNexoPalette _palette;
  bool _isLoaded = false;

  ThemeMode get themeMode => _themeMode;
  MedNexoPalette get palette => _palette;
  bool get isLoaded => _isLoaded;

  ThemeData get lightTheme => AppTheme.build(
        palette: _palette,
        brightness: Brightness.light,
      );

  ThemeData get darkTheme => AppTheme.build(
        palette: _palette,
        brightness: Brightness.dark,
      );

  /// Carga la configuración guardada en el dispositivo.
  ///
  /// Ante claves ausentes o corruptas mantiene los valores por defecto sin
  /// lanzar excepciones.
  Future<void> load() async {
    try {
      final rawMode = await _store.read(themeModeKey);
      final rawPalette = await _store.read(paletteKey);
      _themeMode = _parseThemeMode(rawMode);
      _palette = MedNexoPalette.fromStorageKey(rawPalette);
    } catch (_) {
      // Mantiene los valores seguros por defecto si la lectura falla.
    } finally {
      _isLoaded = true;
      notifyListeners();
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    try {
      await _store.write(themeModeKey, _serializeThemeMode(mode));
    } catch (_) {
      // La preferencia activa se mantiene en memoria aunque falle el disco.
    }
  }

  Future<void> setPalette(MedNexoPalette palette) async {
    if (_palette == palette) return;
    _palette = palette;
    notifyListeners();
    try {
      await _store.write(paletteKey, palette.storageKey);
    } catch (_) {
      // La preferencia activa se mantiene en memoria aunque falle el disco.
    }
  }

  Future<void> reset() async {
    _themeMode = ThemeMode.system;
    _palette = MedNexoPalette.clinicalTeal;
    notifyListeners();
    try {
      await _store.write(themeModeKey, _serializeThemeMode(_themeMode));
      await _store.write(paletteKey, _palette.storageKey);
    } catch (_) {
      // Ignorar fallo transitorio de persistencia.
    }
  }

  static ThemeMode _parseThemeMode(String? raw) {
    return switch (raw) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      'system' => ThemeMode.system,
      _ => ThemeMode.system,
    };
  }

  static String _serializeThemeMode(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
  }
}
