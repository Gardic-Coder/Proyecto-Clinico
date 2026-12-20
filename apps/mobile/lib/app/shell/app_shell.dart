import 'package:flutter/material.dart';

import '../../config.dart';
import '../../design_system/design_system.dart';
import '../../features/calculators/calculators_screen.dart';
import '../../features/notes/notes_screen.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/templates/templates_screen.dart';
import '../state/app_scope.dart';
import '../state/navigation_state.dart';

/// Contenedor principal de la aplicación autenticada.
///
/// Muestra Notas, Plantillas y Ajustes; Calculadoras permanece oculta mientras
/// [enableCalculators] sea `false`.
class AppShell extends StatelessWidget {
  const AppShell({
    super.key,
    this.enableAiCapture = AppConfig.enableAiCapture,
    this.enableCalculators = AppConfig.enableCalculators,
  });

  final bool enableAiCapture;
  final bool enableCalculators;

  @override
  Widget build(BuildContext context) {
    final navigation = NavigationScope.of(context);
    final theme = Theme.of(context);
    final semantic = MedNexoSemanticColors.of(context);

    final visibleTabs = <AppTab>[
      AppTab.notes,
      AppTab.templates,
      if (enableCalculators) AppTab.calculators,
      AppTab.settings,
    ];
    final activeIndex = navigation.visibleIndexFor(visibleTabs);
    final activeTab = visibleTabs[activeIndex];

    final tabIcon = switch (activeTab) {
      AppTab.notes => Icons.description_rounded,
      AppTab.templates => Icons.view_list_rounded,
      AppTab.calculators => Icons.calculate_rounded,
      AppTab.settings => Icons.settings_rounded,
    };

    Widget screenFor(AppTab tab) => switch (tab) {
      AppTab.notes => NotesScreen(enableAiCapture: enableAiCapture),
      AppTab.templates => const TemplatesScreen(),
      AppTab.calculators => const CalculatorsScreen(),
      AppTab.settings => SettingsScreen(enableAiCapture: enableAiCapture),
    };

    NavigationDestination destinationFor(AppTab tab) => switch (tab) {
      AppTab.notes => const NavigationDestination(
          icon: Icon(Icons.description_outlined),
          selectedIcon: Icon(Icons.description),
          label: 'Notas',
        ),
      AppTab.templates => const NavigationDestination(
          icon: Icon(Icons.view_list_outlined),
          selectedIcon: Icon(Icons.view_list),
          label: 'Plantillas',
        ),
      AppTab.calculators => const NavigationDestination(
          icon: Icon(Icons.calculate_outlined),
          selectedIcon: Icon(Icons.calculate),
          label: 'Calculadoras',
        ),
      AppTab.settings => const NavigationDestination(
          icon: Icon(Icons.settings_outlined),
          selectedIcon: Icon(Icons.settings),
          label: 'Ajustes',
        ),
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
              borderRadius: AppRadius.smAll,
              useGradient: true,
            ),
            const SizedBox(width: AppSpacing.xs + 2),
            Text(activeTab.label),
          ],
        ),
        actions: [
          if (activeTab == AppTab.notes)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.md),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs + 2,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: semantic.successContainer,
                  borderRadius: AppRadius.pillAll,
                ),
                child: Text(
                  'Cifrado local',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: semantic.onSuccessContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
      body: IndexedStack(
        index: activeIndex,
        children: [for (final tab in visibleTabs) screenFor(tab)],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: semantic.borderSubtle)),
          boxShadow: AppElevation.navBar(theme.brightness),
        ),
        child: NavigationBar(
          selectedIndex: activeIndex,
          onDestinationSelected: (idx) =>
              navigation.selectVisibleIndex(idx, visibleTabs),
          destinations: [for (final tab in visibleTabs) destinationFor(tab)],
        ),
      ),
    );
  }
}
