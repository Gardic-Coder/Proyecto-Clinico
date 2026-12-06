import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../calculators/calculators.dart';
import '../../design_system/design_system.dart';
import '../../platform/storage/clinical_storage.dart';
import 'calculator_category_metadata.dart';
import 'calculator_favorites_controller.dart';

/// Pantalla principal de Calculadoras clínicas (#21): listado, búsqueda sin
/// tildes, filtro por categorías, favoritos persistentes y acceso al formulario
/// dinámico de cada fórmula.
class CalculatorsScreen extends StatefulWidget {
  const CalculatorsScreen({
    super.key,
    this.registry,
    this.favorites,
    this.officialSource,
  });

  final CalculatorRegistry? registry;
  final CalculatorFavoritesController? favorites;
  final OfficialCalculatorSource? officialSource;

  @override
  State<CalculatorsScreen> createState() => _CalculatorsScreenState();
}

class _CalculatorsScreenState extends State<CalculatorsScreen> {
  final _searchController = TextEditingController();

  late final CalculatorFavoritesController _favorites;
  late final bool _ownsFavorites;

  ClinicalStorage? _attachedStorage;
  CalculatorRegistry? _fallbackRegistry;
  bool _loadingFallback = false;
  String? _loadError;

  bool _onlyFavorites = false;
  String? _selectedCategory;

  @override
  void initState() {
    super.initState();
    _ownsFavorites = widget.favorites == null;
    _favorites = widget.favorites ?? CalculatorFavoritesController();
    _favorites.load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.registry != null) return;

    final storage = StorageScope.maybeOf(context);
    if (_attachedStorage != storage) {
      _attachedStorage?.removeListener(_onStorageChanged);
      _attachedStorage = storage;
      _attachedStorage?.addListener(_onStorageChanged);
    }

    if (_activeRegistry == null && !_loadingFallback && _loadError == null) {
      _loadFallbackOfficialCalculators();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _attachedStorage?.removeListener(_onStorageChanged);
    if (_ownsFavorites) {
      _favorites.dispose();
    }
    super.dispose();
  }

  CalculatorRegistry? get _activeRegistry {
    if (widget.registry != null) return widget.registry;
    final storageReg = _attachedStorage?.calculatorRegistry;
    if (storageReg != null) return storageReg;
    return _fallbackRegistry;
  }

  void _onStorageChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _loadFallbackOfficialCalculators() async {
    setState(() {
      _loadingFallback = true;
      _loadError = null;
    });
    try {
      final reg = CalculatorRegistry(
        officialSource: widget.officialSource ?? AssetCalculatorSource(),
      );
      await reg.loadAll();
      if (!mounted) return;
      setState(() {
        _fallbackRegistry = reg;
        _loadingFallback = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = 'No se pudieron cargar las calculadoras: $e';
        _loadingFallback = false;
      });
    }
  }

  void _openCalculator(CalculatorDefinition definition) {
    Navigator.of(context).pushNamed(
      AppRoutes.calculatorDetail,
      arguments: CalculatorDetailRouteArgs(
        definition: definition,
        favorites: _favorites,
      ),
    );
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _onlyFavorites = false;
      _selectedCategory = null;
    });
  }

  List<CalculatorDefinition> _filteredCalculators(CalculatorRegistry registry) {
    final query = _searchController.text.trim();
    var list = query.isEmpty ? registry.all : registry.search(query);

    if (_onlyFavorites) {
      list = list
          .where((def) => _favorites.isFavorite(def.id))
          .toList(growable: false);
    }

    if (_selectedCategory != null) {
      list = list
          .where((def) => def.category == _selectedCategory)
          .toList(growable: false);
    }

    if (query.isEmpty && !_onlyFavorites && _selectedCategory == null) {
      final sorted = [...list]..sort((a, b) {
          final favA = _favorites.isFavorite(a.id);
          final favB = _favorites.isFavorite(b.id);
          if (favA != favB) return favA ? -1 : 1;
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
      return sorted;
    }

    return list;
  }

  @override
  Widget build(BuildContext context) {
    final registry = _activeRegistry;

    if (_loadError != null && registry == null) {
      return AppErrorState(
        icon: Icons.calculate_outlined,
        title: 'No se pudo cargar el catálogo',
        message: _loadError!,
        retryLabel: 'Reintentar',
        onRetry: _loadFallbackOfficialCalculators,
      );
    }

    if (registry == null) {
      if (_attachedStorage?.status == StorageStatus.initializing) {
        return const AppLoadingState(
          useSkeleton: true,
          message: 'Cargando calculadoras clínicas...',
        );
      }
      return const AppEmptyState(
        icon: Icons.calculate_outlined,
        badgeText: 'Disponibles sin conexión',
        title: 'Calculadoras médicas',
        description: 'Cálculos clínicos rápidos sin conexión con rangos y '
            'referencias verificadas en cada guardia.',
      );
    }

    return ListenableBuilder(
      listenable: _favorites,
      builder: (context, _) {
        final categories = registry.categories;
        final items = _filteredCalculators(registry);
        final hasActiveFilter = _searchController.text.trim().isNotEmpty ||
            _onlyFavorites ||
            _selectedCategory != null;

        return SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppSpacing.contentMaxWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      AppSpacing.sm,
                      AppSpacing.md,
                      AppSpacing.xs,
                    ),
                    child: _buildSearchField(context),
                  ),
                  _buildFilterBar(context, categories),
                  const SizedBox(height: AppSpacing.xs),
                  Expanded(
                    child: items.isEmpty
                        ? _buildEmptyResult(hasActiveFilter)
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.md,
                              AppSpacing.xs,
                              AppSpacing.md,
                              AppSpacing.xl,
                            ),
                            itemCount: items.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: AppSpacing.sm),
                            itemBuilder: (context, index) => _CalculatorCard(
                              definition: items[index],
                              isFavorite:
                                  _favorites.isFavorite(items[index].id),
                              onTap: () => _openCalculator(items[index]),
                              onToggleFavorite: () =>
                                  _favorites.toggle(items[index].id),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSearchField(BuildContext context) {
    final query = _searchController.text;
    return TextField(
      key: const ValueKey('calculators-search-field'),
      controller: _searchController,
      textInputAction: TextInputAction.search,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        hintText: 'Buscar calculadora (IMC, creatinina, dosis...)',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: query.isNotEmpty
            ? IconButton(
                tooltip: 'Limpiar búsqueda',
                icon: const Icon(Icons.close),
                onPressed: () {
                  _searchController.clear();
                  setState(() {});
                },
              )
            : null,
      ),
    );
  }

  Widget _buildFilterBar(BuildContext context, List<String> categories) {
    final favCount = _favorites.count;
    final allSelected = !_onlyFavorites && _selectedCategory == null;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: AppSpacing.screenHorizontal,
      child: Row(
        children: [
          FilterChip(
            key: const ValueKey('calc-filter-all'),
            label: const Text('Todas'),
            selected: allSelected,
            onSelected: (_) {
              setState(() {
                _onlyFavorites = false;
                _selectedCategory = null;
              });
            },
          ),
          const SizedBox(width: AppSpacing.xs),
          FilterChip(
            key: const ValueKey('calc-filter-favorites'),
            avatar: Icon(
              _onlyFavorites ? Icons.star : Icons.star_border,
              size: 16,
            ),
            label: Text(favCount > 0 ? 'Favoritos ($favCount)' : 'Favoritos'),
            selected: _onlyFavorites,
            onSelected: (selected) {
              setState(() {
                _onlyFavorites = selected;
                if (selected) _selectedCategory = null;
              });
            },
          ),
          for (final category in categories) ...[
            const SizedBox(width: AppSpacing.xs),
            FilterChip(
              key: ValueKey('calc-filter-cat-$category'),
              label: Text(CalculatorCategoryMetadata.labelFor(category)),
              selected: _selectedCategory == category,
              onSelected: (selected) {
                setState(() {
                  _selectedCategory = selected ? category : null;
                  if (selected) _onlyFavorites = false;
                });
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyResult(bool hasActiveFilter) {
    if (_onlyFavorites && _searchController.text.trim().isEmpty) {
      return AppEmptyState(
        icon: Icons.star_border,
        title: 'Aún no tienes favoritos',
        description:
            'Toca la estrella en cualquier calculadora para tenerla siempre a mano al inicio de la lista.',
        actionLabel: 'Ver todas las calculadoras',
        onAction: _clearFilters,
      );
    }

    if (hasActiveFilter) {
      return AppEmptyState(
        icon: Icons.search_off_outlined,
        title: 'Sin coincidencias',
        description:
            'No encontramos calculadoras que coincidan con tu búsqueda o filtro actual.',
        actionLabel: 'Limpiar filtros',
        onAction: _clearFilters,
      );
    }

    return const AppEmptyState(
      icon: Icons.calculate_outlined,
      badgeText: 'Disponibles sin conexión',
      title: 'Calculadoras médicas',
      description: 'No hay calculadoras disponibles en el catálogo.',
    );
  }
}

class _CalculatorCard extends StatelessWidget {
  const _CalculatorCard({
    required this.definition,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
  });

  final CalculatorDefinition definition;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final categoryLabel =
        CalculatorCategoryMetadata.labelFor(definition.category);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return AppSectionCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        key: ValueKey('calc-card-${definition.id}'),
        borderRadius: AppRadius.mdAll,
        onTap: onTap,
        child: Padding(
          padding: AppSpacing.cardPadding,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppIconBadge(
                icon: CalculatorCategoryMetadata.iconFor(definition.category),
                size: 46,
                iconSize: 22,
                borderRadius: const BorderRadius.all(Radius.circular(12)),
                useGradient: true,
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      definition.title,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: AppSpacing.xxs + 2),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer.withValues(alpha: 0.65),
                        borderRadius: AppRadius.pillAll,
                      ),
                      child: Text(
                        categoryLabel,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onPrimaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (definition.description.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        definition.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
                      ),
                    ],
                  ],
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: ValueKey('calc-fav-${definition.id}'),
                    tooltip: isFavorite
                        ? 'Quitar de favoritos'
                        : 'Añadir a favoritos',
                    icon: AnimatedScale(
                      scale: isFavorite ? 1.12 : 1.0,
                      duration: disableAnimations
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      child: Icon(
                        isFavorite ? Icons.star : Icons.star_border,
                        color: isFavorite
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                    onPressed: onToggleFavorite,
                  ),
                  Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
