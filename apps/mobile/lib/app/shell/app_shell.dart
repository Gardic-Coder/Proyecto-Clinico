import 'package:flutter/material.dart';

import '../../config.dart';
import '../../design_system/design_system.dart';
import '../../features/calculators/calculators_screen.dart';
import '../../features/notes/notes_screen.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/templates/templates_screen.dart';
import '../state/app_scope.dart';
import '../state/navigation_state.dart';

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
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final semantic = MedNexoSemanticColors.of(context);

    final tabIcon = switch (navigation.currentTab) {
      AppTab.notes => Icons.description_rounded,
      AppTab.templates => Icons.view_list_rounded,
      AppTab.calculators => Icons.calculate_rounded,
      AppTab.settings => Icons.settings_rounded,
    };

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIconBadge(
              icon: tabIcon,
              size: 32,
              iconSize: 18,
              borderRadius: const BorderRadius.all(Radius.circular(9)),
              useGradient: true,
            ),
            const SizedBox(width: AppSpacing.xs + 2),
            Text(navigation.currentTab.label),
          ],
        ),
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
          boxShadow: isDark
              ? null
              : const [
                  BoxShadow(
                    color: Color(0x0A0F172A),
                    blurRadius: 14,
                    offset: Offset(0, -2),
                  ),
                ],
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
