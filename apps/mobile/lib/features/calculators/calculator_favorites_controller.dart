import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Controlador persistente de calculadoras favoritas del profesional (#21).
///
/// Solo almacena identificadores de catálogo (cero PII) en [SharedPreferences].
class CalculatorFavoritesController extends ChangeNotifier {
  CalculatorFavoritesController({
    Set<String>? initialFavorites,
    Future<SharedPreferences> Function()? preferencesProvider,
  })  : _favorites = {...?initialFavorites},
        _preferencesProvider =
            preferencesProvider ?? SharedPreferences.getInstance;

  static const String storageKey = 'mednexo.calculators.favorites';

  final Future<SharedPreferences> Function() _preferencesProvider;
  final Set<String> _favorites;
  bool _loaded = false;

  Set<String> get favoriteIds => Set.unmodifiable(_favorites);
  int get count => _favorites.length;
  bool get isLoaded => _loaded;

  bool isFavorite(String calculatorId) => _favorites.contains(calculatorId);

  /// Carga la lista persistida de favoritos desde [SharedPreferences].
  Future<void> load() async {
    try {
      final prefs = await _preferencesProvider();
      final saved = prefs.getStringList(storageKey);
      if (saved != null) {
        _favorites
          ..clear()
          ..addAll(saved.where((id) => id.trim().isNotEmpty));
      }
    } catch (_) {
      // Silencioso: si SharedPreferences no está disponible conserva el estado actual.
    } finally {
      _loaded = true;
      notifyListeners();
    }
  }

  /// Alterna el estado favorito de [calculatorId] y persiste el cambio.
  Future<bool> toggle(String calculatorId) async {
    final added = !_favorites.contains(calculatorId);
    if (added) {
      _favorites.add(calculatorId);
    } else {
      _favorites.remove(calculatorId);
    }
    notifyListeners();
    await _persist();
    return added;
  }

  Future<void> _persist() async {
    try {
      final prefs = await _preferencesProvider();
      final sorted = _favorites.toList()..sort();
      await prefs.setStringList(storageKey, sorted);
    } catch (_) {
      // Silencioso si SharedPreferences falla en entornos de prueba restringidos.
    }
  }
}
