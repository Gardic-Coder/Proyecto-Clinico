import 'package:flutter/foundation.dart';

/// Destinos principales del shell MVP.
enum AppTab {
  notes('Notas'),
  templates('Plantillas'),
  calculators('Calculadoras'),
  settings('Ajustes');

  const AppTab(this.label);

  final String label;
}

/// Estado compartido de navegación entre las secciones principales de la app.
class NavigationState extends ChangeNotifier {
  NavigationState({AppTab initialTab = AppTab.notes}) : _currentTab = initialTab;

  AppTab _currentTab;

  AppTab get currentTab => _currentTab;
  int get currentIndex => _currentTab.index;

  void selectTab(AppTab tab) {
    if (_currentTab == tab) return;
    _currentTab = tab;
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

  void reset() {
    selectTab(AppTab.notes);
  }
}
