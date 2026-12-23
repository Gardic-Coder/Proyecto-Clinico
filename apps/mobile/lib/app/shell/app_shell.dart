import 'package:flutter/material.dart';

import '../../config.dart';
import '../../design_system/design_system.dart';
import '../../features/calculators/calculators_screen.dart';
import '../../features/notes/notes_screen.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/templates/templates_screen.dart';
import '../router/app_routes.dart';
import '../state/app_scope.dart';
import '../state/navigation_state.dart';

/// Contenedor principal de la aplicación autenticada.
///
/// Preserva el estado de cada tab con `IndexedStack` + `PageStorage`,
/// intercepta el botón Atrás con `PopScope` para evitar salidas accidentales
/// y garantiza una única acción primaria por pantalla (#156).
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.enableAiCapture = AppConfig.enableAiCapture,
    this.enableCalculators = AppConfig.enableCalculators,
  });

  final bool enableAiCapture;
  final bool enableCalculators;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final PageStorageBucket _bucket = PageStorageBucket();

  @override
  Widget build(BuildContext context) {
    final navigation = NavigationScope.of(context);
    final theme = Theme.of(context);
    final semantic = MedNexoSemanticColors.of(context);

    final visibleTabs = <AppTab>[
      AppTab.notes,
      AppTab.templates,
      if (widget.enableCalculators) AppTab.calculators,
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

    Widget screenFor(AppTab tab) => KeyedSubtree(
          key: PageStorageKey<String>('mednexo_tab_${tab.storageKey}'),
          child: switch (tab) {
            AppTab.notes =>
              NotesScreen(enableAiCapture: widget.enableAiCapture),
            AppTab.templates => const TemplatesScreen(),
            AppTab.calculators => const CalculatorsScreen(),
            AppTab.settings =>
              SettingsScreen(enableAiCapture: widget.enableAiCapture),
          },
        );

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

    // Solo permitimos que el sistema cierre/salga si estamos en la raíz del
    // tab principal (Notas) sin historial previo pendiente.
    final canPopShell = activeTab == AppTab.notes &&
        navigation.tabHistory.isEmpty &&
        !(navigation.navigatorKeyFor(activeTab).currentState?.canPop() ??
            false);

    return PopScope(
      canPop: canPopShell,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        navigation.handleBack(visibleTabs: visibleTabs);
      },
      child: PageStorage(
        bucket: _bucket,
        child: Scaffold(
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
              IconButton(
                key: const ValueKey('app_shell_global_search_button'),
                tooltip: 'Búsqueda global',
                icon: const Icon(Icons.search),
                onPressed: () =>
                    Navigator.of(context).pushNamed(AppRoutes.globalSearch),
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
        ),
      ),
    );
  }
}
