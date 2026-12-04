import 'package:flutter/material.dart';

import '../../config.dart';
import '../../design_system/design_system.dart';
import '../../features/calculators/calculators_screen.dart';
import '../../features/notes/notes_screen.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/templates/templates_screen.dart';
import '../state/app_scope.dart';

/// Contenedor principal de la aplicación autenticada con las 4 secciones base
/// del MVP: Notas, Plantillas, Calculadoras y Ajustes.
class AppShell extends StatelessWidget {
  const AppShell({
    super.key,
    this.enableAiCapture = AppConfig.enableAiCapture,
  });

  final bool enableAiCapture;

  @override
  Widget build(BuildContext context) {
    final navigation = NavigationScope.of(context);
    final semantic = MedNexoSemanticColors.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(navigation.currentTab.label),
      ),
      body: IndexedStack(
        index: navigation.currentIndex,
        children: [
          NotesScreen(enableAiCapture: enableAiCapture),
          const TemplatesScreen(),
          const CalculatorsScreen(),
          SettingsScreen(enableAiCapture: enableAiCapture),
        ],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: semantic.borderSubtle)),
        ),
        child: NavigationBar(
          selectedIndex: navigation.currentIndex,
          onDestinationSelected: navigation.selectIndex,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.description_outlined),
              selectedIcon: Icon(Icons.description),
              label: 'Notas',
            ),
            NavigationDestination(
              icon: Icon(Icons.view_list_outlined),
              selectedIcon: Icon(Icons.view_list),
              label: 'Plantillas',
            ),
            NavigationDestination(
              icon: Icon(Icons.calculate_outlined),
              selectedIcon: Icon(Icons.calculate),
              label: 'Calculadoras',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: 'Ajustes',
            ),
          ],
        ),
      ),
    );
  }
}
