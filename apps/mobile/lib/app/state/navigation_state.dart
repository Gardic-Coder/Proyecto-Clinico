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

  void reset() {
    selectTab(AppTab.notes);
  }
}
