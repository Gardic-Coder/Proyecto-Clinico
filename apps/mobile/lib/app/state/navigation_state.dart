import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Destinos principales del shell MVP.
enum AppTab {
  notes('Notas', 'notes'),
  templates('Plantillas', 'templates'),
  calculators('Calculadoras', 'calculators'),
  settings('Ajustes', 'settings');

  const AppTab(this.label, this.storageKey);

  final String label;
  final String storageKey;

  static AppTab? fromStorageKey(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    for (final tab in values) {
      if (tab.storageKey == raw) return tab;
    }
    return null;
  }
}

/// Estado compartido de navegación entre las secciones principales de la app.
///
/// Gestiona:
/// - Pestaña activa y persistencia del último tab usado (#156).
/// - Historial de tabs para un comportamiento de botón Atrás predecible en
///   Android y PWA (evita salidas accidentales).
/// - Claves de `NavigatorState` por tab y almacén ligero de filtros/scroll
///   por tab para preservar contexto al cambiar de sección.
class NavigationState extends ChangeNotifier {
  NavigationState({
    AppTab initialTab = AppTab.notes,
    this.persistLastTab = true,
  }) : _currentTab = initialTab;

  static const String lastTabPrefsKey = 'mednexo.navigation.last_tab';

  final bool persistLastTab;

  AppTab _currentTab;
  bool _loaded = false;
  final List<AppTab> _tabHistory = <AppTab>[];
  final Map<AppTab, GlobalKey<NavigatorState>> _tabNavigatorKeys = {
    for (final tab in AppTab.values)
      tab: GlobalKey<NavigatorState>(debugLabel: 'tab_nav_${tab.storageKey}'),
  };
  final Map<AppTab, String> _tabSearchQueries = <AppTab, String>{};
  final Map<AppTab, double> _tabScrollOffsets = <AppTab, double>{};

  AppTab get currentTab => _currentTab;
  int get currentIndex => _currentTab.index;
  bool get isLoaded => _loaded;
  List<AppTab> get tabHistory => List<AppTab>.unmodifiable(_tabHistory);

  /// Clave del `Navigator` anidado correspondiente a [tab].
  GlobalKey<NavigatorState> navigatorKeyFor(AppTab tab) =>
      _tabNavigatorKeys[tab]!;

  /// Devuelve el último query de búsqueda/filtro preservado para [tab].
  String searchQueryFor(AppTab tab) => _tabSearchQueries[tab] ?? '';

  /// Guarda el query de búsqueda/filtro de [tab] para preservarlo al cambiar.
  void setSearchQueryFor(AppTab tab, String query) {
    if (_tabSearchQueries[tab] == query) return;
    _tabSearchQueries[tab] = query;
    notifyListeners();
  }

  /// Devuelve el offset de scroll recordado para [tab].
  double scrollOffsetFor(AppTab tab) => _tabScrollOffsets[tab] ?? 0.0;

  /// Guarda el offset de scroll de [tab].
  void setScrollOffsetFor(AppTab tab, double offset) {
    _tabScrollOffsets[tab] = offset < 0 ? 0.0 : offset;
  }

  /// Carga el último tab persistido desde `SharedPreferences`.
  Future<void> load() async {
    if (!persistLastTab) {
      _loaded = true;
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = AppTab.fromStorageKey(prefs.getString(lastTabPrefsKey));
      if (saved != null && saved != _currentTab) {
        _currentTab = saved;
      }
    } catch (_) {
      // Sin persistencia disponible en entornos aislados: conserva default.
    } finally {
      _loaded = true;
      notifyListeners();
    }
  }

  Future<void> _persistTab(AppTab tab) async {
    if (!persistLastTab) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(lastTabPrefsKey, tab.storageKey);
    } catch (_) {
      // No-op seguro.
    }
  }

  void selectTab(AppTab tab, {bool recordHistory = true}) {
    if (_currentTab == tab) {
      // Re-tocar el tab activo vuelve a la raíz de su stack anidado si existe.
      final nested = _tabNavigatorKeys[tab]?.currentState;
      if (nested != null && nested.canPop()) {
        nested.popUntil((route) => route.isFirst);
      }
      return;
    }
    if (recordHistory) {
      _tabHistory.remove(_currentTab);
      _tabHistory.add(_currentTab);
    }
    _currentTab = tab;
    _persistTab(tab);
    notifyListeners();
  }

  void selectIndex(int index) {
    if (index < 0 || index >= AppTab.values.length) return;
    selectTab(AppTab.values[index]);
  }

  /// Índice efectivo dentro de un subconjunto de pestañas visibles.
  /// Si la pestaña activa no está visible (p. ej. Calculadoras ocultas),
  /// devuelve `0` (`AppTab.notes`).
  int visibleIndexFor(List<AppTab> visibleTabs) {
    final idx = visibleTabs.indexOf(_currentTab);
    return idx >= 0 ? idx : 0;
  }

  /// Selecciona una pestaña a partir de su índice dentro de [visibleTabs].
  void selectVisibleIndex(int index, List<AppTab> visibleTabs) {
    if (index < 0 || index >= visibleTabs.length) return;
    selectTab(visibleTabs[index]);
  }

  /// Maneja la acción Atrás de Android/navegador dentro del shell.
  ///
  /// Orden predecible (#156):
  /// 1. Si el tab activo tiene un `Navigator` anidado con rutas apiladas, hace
  ///    `pop()` en ese stack y devuelve `true`.
  /// 2. Si existe historial previo de tabs, vuelve al tab anterior y devuelve
  ///    `true`.
  /// 3. Si el usuario está en un tab distinto de [AppTab.notes], regresa a
  ///    [AppTab.notes] y devuelve `true`.
  /// 4. Solo si ya está en la raíz de [AppTab.notes] devuelve `false`.
  bool handleBack({List<AppTab>? visibleTabs}) {
    final nested = _tabNavigatorKeys[_currentTab]?.currentState;
    if (nested != null && nested.canPop()) {
      nested.pop();
      return true;
    }

    while (_tabHistory.isNotEmpty) {
      final previous = _tabHistory.removeLast();
      if (previous == _currentTab) continue;
      if (visibleTabs != null && !visibleTabs.contains(previous)) continue;
      _currentTab = previous;
      _persistTab(previous);
      notifyListeners();
      return true;
    }

    if (_currentTab != AppTab.notes) {
      _currentTab = AppTab.notes;
      _persistTab(AppTab.notes);
      notifyListeners();
      return true;
    }

    return false;
  }

  void reset() {
    _tabHistory.clear();
    _tabSearchQueries.clear();
    _tabScrollOffsets.clear();
    for (final key in _tabNavigatorKeys.values) {
      final state = key.currentState;
      if (state != null && state.canPop()) {
        state.popUntil((route) => route.isFirst);
      }
    }
    selectTab(AppTab.notes, recordHistory: false);
  }
}
