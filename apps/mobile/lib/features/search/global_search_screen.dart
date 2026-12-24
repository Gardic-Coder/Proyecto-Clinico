import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../calculators/models/calculator_definition.dart';
import '../../config.dart';
import '../../design_system/design_system.dart';
import '../../patients/models/patient.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../calculators/calculator_favorites_controller.dart';
import 'global_search_service.dart';

/// Buscador global unificado y accesos rápidos (#157).
///
/// Busca 100 % offline en notas (FTS5), pacientes, plantillas y calculadoras,
/// agrupa resultados y navega directamente a cada destino con su contexto.
class GlobalSearchScreen extends StatefulWidget {
  const GlobalSearchScreen({
    super.key,
    this.searchService,
    this.enableAiCapture = AppConfig.enableAiCapture,
    this.enableCalculators = AppConfig.enableCalculators,
  });

  final GlobalSearchService? searchService;
  final bool enableAiCapture;
  final bool enableCalculators;

  @override
  State<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends State<GlobalSearchScreen> {
  final _queryController = TextEditingController();
  final _favorites = CalculatorFavoritesController();
  Timer? _debounce;

  bool _loading = false;
  bool _initialized = false;
  String? _error;
  GlobalSearchResults? _results;
  List<Note> _recentNotes = const <Note>[];

  @override
  void initState() {
    super.initState();
    unawaited(_favorites.load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      unawaited(_loadRecents());
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _queryController.dispose();
    _favorites.dispose();
    super.dispose();
  }

  GlobalSearchService _resolveService() {
    if (widget.searchService != null) return widget.searchService!;
    final storage = StorageScope.maybeOf(context);
    return GlobalSearchService(storage: storage);
  }

  Future<void> _loadRecents() async {
    try {
      final recents = await _resolveService().loadRecentNotes(limit: 5);
      if (mounted) setState(() => _recentNotes = recents);
    } catch (_) {}
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      setState(() {
        _results = null;
        _error = null;
        _loading = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 120), () {
      unawaited(_runSearch(value));
    });
  }

  Future<void> _runSearch(String query) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await _resolveService().search(query);
      if (!mounted) return;
      setState(() {
        _results = results;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo completar la búsqueda local: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          key: const ValueKey('global_search_input'),
          controller: _queryController,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _onQueryChanged,
          onSubmitted: _runSearch,
          decoration: InputDecoration(
            hintText: 'Buscar notas, pacientes, plantillas o calculadoras…',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            suffixIcon: _queryController.text.isNotEmpty
                ? IconButton(
                    tooltip: 'Limpiar búsqueda',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _queryController.clear();
                      _onQueryChanged('');
                    },
                  )
                : null,
          ),
        ),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppSpacing.contentMaxWidth,
          ),
          child: _buildBody(theme, scheme),
        ),
      ),
    );
  }

  Widget _buildBody(ThemeData theme, ColorScheme scheme) {
    if (_loading) {
      return const AppLoadingState(
        message: 'Buscando en tus registros locales…',
      );
    }

    if (_error != null) {
      return AppErrorState(
        title: 'Error en búsqueda',
        message: _error!,
        onRetry: () => _runSearch(_queryController.text),
      );
    }

    final results = _results;
    if (results == null) {
      return _buildQuickActionsAndRecents(theme, scheme);
    }

    if (results.isEmpty) {
      return AppEmptyState(
        icon: Icons.search_off_outlined,
        title: 'Sin coincidencias',
        description:
            'No encontramos notas, pacientes, plantillas ni calculadoras para '
            '“${results.query}”.',
      );
    }

    return ListView(
      padding: AppSpacing.screenPadding,
      children: [
        if (results.usedInMemoryFallback) ...[
          const AppInlineBanner(
            tone: AppBannerTone.info,
            message:
                'Búsqueda en memoria (PWA): sin índice local en texto plano.',
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (results.patients.isNotEmpty) ...[
          AppSectionHeader(
            title: 'Pacientes (${results.patients.length})',
            icon: Icons.person_outline,
          ),
          AppSectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < results.patients.length; i++) ...[
                  if (i > 0) const Divider(),
                  _buildPatientTile(results.patients[i]),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (results.notes.isNotEmpty) ...[
          AppSectionHeader(
            title: 'Notas (${results.notes.length})',
            icon: Icons.description_outlined,
          ),
          AppSectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < results.notes.length; i++) ...[
                  if (i > 0) const Divider(),
                  _buildNoteTile(
                    results.notes[i],
                    isSemantic: results.semanticNoteIds
                        .contains(results.notes[i].id),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (results.templates.isNotEmpty) ...[
          AppSectionHeader(
            title: 'Plantillas (${results.templates.length})',
            icon: Icons.view_list_outlined,
          ),
          AppSectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < results.templates.length; i++) ...[
                  if (i > 0) const Divider(),
                  _buildTemplateTile(results.templates[i]),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (results.calculators.isNotEmpty) ...[
          AppSectionHeader(
            title: 'Calculadoras (${results.calculators.length})',
            icon: Icons.calculate_outlined,
          ),
          AppSectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < results.calculators.length; i++) ...[
                  if (i > 0) const Divider(),
                  _buildCalculatorTile(results.calculators[i]),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildQuickActionsAndRecents(ThemeData theme, ColorScheme scheme) {
    final storage = StorageScope.maybeOf(context);
    final calcRegistry =
        widget.searchService?.calculatorRegistry ?? storage?.calculatorRegistry;
    final favoriteCalcs = calcRegistry == null
        ? const <CalculatorDefinition>[]
        : calcRegistry.all
            .where((c) => _favorites.isFavorite(c.id))
            .take(5)
            .toList(growable: false);

    return ListView(
      padding: AppSpacing.screenPadding,
      children: [
        const AppSectionHeader(
          title: 'Accesos rápidos',
          icon: Icons.bolt_outlined,
        ),
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          children: [
            ActionChip(
              key: const ValueKey('quick_action_new_note'),
              avatar: const Icon(Icons.note_add_outlined, size: 18),
              label: const Text('Nueva nota'),
              onPressed: () =>
                  Navigator.of(context).pushNamed(AppRoutes.noteEditor),
            ),
            if (widget.enableAiCapture)
              ActionChip(
                key: const ValueKey('quick_action_capture'),
                avatar: const Icon(Icons.document_scanner_outlined, size: 18),
                label: const Text('Capturar'),
                onPressed: () =>
                    Navigator.of(context).pushNamed(AppRoutes.capture),
              ),
            ActionChip(
              key: const ValueKey('quick_action_new_template'),
              avatar: const Icon(Icons.add_box_outlined, size: 18),
              label: const Text('Nueva plantilla'),
              onPressed: () =>
                  Navigator.of(context).pushNamed(AppRoutes.templateEditor),
            ),
            if (widget.enableCalculators &&
                calcRegistry != null &&
                calcRegistry.all.isNotEmpty)
              ActionChip(
                key: const ValueKey('quick_action_calculator'),
                avatar: const Icon(Icons.calculate_outlined, size: 18),
                label: const Text('Calculadora'),
                onPressed: () {
                  final first = calcRegistry.all.first;
                  Navigator.of(context).pushNamed(
                    AppRoutes.calculatorDetail,
                    arguments: CalculatorDetailRouteArgs(
                      definition: first,
                      favorites: _favorites,
                    ),
                  );
                },
              ),
          ],
        ),
        if (favoriteCalcs.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          const AppSectionHeader(
            title: 'Calculadoras favoritas',
            icon: Icons.star_outline,
          ),
          AppSectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < favoriteCalcs.length; i++) ...[
                  if (i > 0) const Divider(),
                  _buildCalculatorTile(favoriteCalcs[i]),
                ],
              ],
            ),
          ),
        ],
        if (_recentNotes.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          const AppSectionHeader(
            title: 'Notas recientes',
            icon: Icons.history,
          ),
          AppSectionCard(
            padding: EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < _recentNotes.length; i++) ...[
                  if (i > 0) const Divider(),
                  _buildNoteTile(_recentNotes[i]),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPatientTile(Patient patient) {
    return ListTile(
      leading: const Icon(Icons.person_outline),
      title: Text(patient.displayName),
      subtitle: patient.documentNumber != null
          ? Text('Doc: ${patient.documentNumber}')
          : null,
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).pushNamed(
        AppRoutes.patientTimeline,
        arguments: PatientTimelineRouteArgs(patientId: patient.id),
      ),
    );
  }

  Widget _buildNoteTile(Note note, {bool isSemantic = false}) {
    return ListTile(
      leading: const Icon(Icons.description_outlined),
      title: Text(note.title.isEmpty ? 'Nota sin título' : note.title),
      subtitle: Text(
        isSemantic ? 'Coincidencia semántica · ${note.status.name}' : note.status.name,
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).pushNamed(
        AppRoutes.noteDetail,
        arguments: NoteDetailRouteArgs(noteId: note.id),
      ),
    );
  }

  Widget _buildTemplateTile(Template template) {
    final version = template.activeVersion;
    return ListTile(
      leading: const Icon(Icons.view_list_outlined),
      title: Text(version?.title ?? template.id),
      subtitle: version?.description != null && version!.description!.isNotEmpty
          ? Text(
              version.description!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : null,
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).pushNamed(
        AppRoutes.templatePreview,
        arguments: TemplatePreviewRouteArgs(templateId: template.id),
      ),
    );
  }

  Widget _buildCalculatorTile(CalculatorDefinition calc) {
    return ListTile(
      leading: const Icon(Icons.calculate_outlined),
      title: Text(calc.title),
      subtitle: Text(calc.category),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).pushNamed(
        AppRoutes.calculatorDetail,
        arguments: CalculatorDetailRouteArgs(
          definition: calc,
          favorites: _favorites,
        ),
      ),
    );
  }
}
