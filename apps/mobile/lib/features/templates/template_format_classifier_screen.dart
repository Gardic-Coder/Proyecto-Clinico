import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../ai/field_mapping.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/template_models.dart';
import '../import/document_import_models.dart';
import '../import/document_import_sheet.dart';
import '../import/document_importer_factory.dart';
import '../notebook/smart_notepad_controller.dart';

/// Clave especial para clasificar bloques inmutables (encabezados, logos,
/// membretes y espacio de firma/sello) que no deben modificarse al exportar.
const String kTemplateFixedFieldKey = '__fixed__';

/// Vista de edición de plantilla basada en el mismo modelo visual que la
/// Libreta Inteligente, pero en modo solo clasificación (no permite escribir
/// texto nuevo): el médico carga una nota propia (`.docx`/`.pdf`), clasifica
/// cada bloque con los campos de la plantilla o como **Fijo / Inmutable** y
/// guarda la relación en la plantilla sin crear una nota médica.
///
/// TODO(backlog): En una iteración posterior, el exportador DOCX/PDF usará el
/// archivo base y estos rangos clasificados para reemplazar únicamente el texto
/// variable preservando tablas, logos y estilos XML originales del documento.
class TemplateFormatClassifierScreen extends StatefulWidget {
  const TemplateFormatClassifierScreen({
    super.key,
    required this.templateId,
    this.onImportDocument,
  });

  final String templateId;
  final Future<ImportedDocument?> Function(BuildContext context)?
      onImportDocument;

  @override
  State<TemplateFormatClassifierScreen> createState() =>
      _TemplateFormatClassifierScreenState();
}

class _TemplateFormatClassifierScreenState
    extends State<TemplateFormatClassifierScreen> {
  static const String _prefPrefix = 'mednexo.template_format.';

  Template? _template;
  SmartNotepadController? _controller;
  String? _loadedFileName;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _controller?.removeListener(_onControllerChanged);
    _controller?.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  TemplateVersion _augmentWithFixedField(TemplateVersion base) {
    final hasFixed = base.fields.any((f) => f.key == kTemplateFixedFieldKey);
    if (hasFixed) return base;
    return TemplateVersion(
      id: base.id,
      templateId: base.templateId,
      version: base.version,
      title: base.title,
      description: base.description,
      sections: base.sections,
      fields: [
        const FieldDefinition(
          key: kTemplateFixedFieldKey,
          label: 'Fijo',
          type: FieldType.multiline,
          order: -1,
        ),
        ...base.fields,
      ],
      createdAt: base.createdAt,
    );
  }

  Future<void> _load() async {
    final storage = StorageScope.maybeOf(context);
    final registry = storage?.templateRegistry;
    if (storage == null || !storage.isReady || registry == null) {
      if (!mounted) return;
      setState(() {
        _error = 'El almacenamiento local no está disponible.';
        _loading = false;
      });
      return;
    }

    final tpl = registry.byId(widget.templateId);
    final active = tpl?.activeVersion;
    if (tpl == null || active == null) {
      if (!mounted) return;
      setState(() {
        _error = 'No se encontró la plantilla seleccionada.';
        _loading = false;
      });
      return;
    }

    String initialText = '';
    String? savedFileName;
    final initialSpans = <HighlightSpan>[];

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_prefPrefix${tpl.id}');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        savedFileName = decoded['fileName'] as String?;
        initialText = (decoded['sampleText'] as String?) ?? '';
        final rawSpans = decoded['spans'] as List<dynamic>? ?? const [];
        for (final entry in rawSpans) {
          if (entry is! Map<String, dynamic>) continue;
          final start = (entry['start'] as num?)?.toInt();
          final end = (entry['end'] as num?)?.toInt();
          final fieldKey = entry['fieldKey'] as String?;
          if (start == null ||
              end == null ||
              fieldKey == null ||
              start < 0 ||
              end > initialText.length ||
              start >= end) {
            continue;
          }
          initialSpans.add(
            HighlightSpan(
              start: start,
              end: end,
              fieldKey: fieldKey,
              isManual: true,
            ),
          );
        }
      }
    } catch (_) {
      // Silencioso si no hay configuración previa guardada.
    }

    final controller = SmartNotepadController(
      template: _augmentWithFixedField(active),
      initialText: initialText,
      initialSpans: initialSpans,
    );
    controller.addListener(_onControllerChanged);

    if (!mounted) {
      controller.dispose();
      return;
    }
    setState(() {
      _template = tpl;
      _controller = controller;
      _loadedFileName = savedFileName;
      _loading = false;
    });
  }

  Future<void> _loadReferenceDocument() async {
    final controller = _controller;
    if (controller == null) return;

    ImportedDocument? document;
    if (widget.onImportDocument != null) {
      document = await widget.onImportDocument!(context);
    } else {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'docx', 'doc'],
      );
      if (picked.isEmpty || !mounted) return;
      final file = picked.first;
      final bytes = await file.readAsBytes();
      if (!mounted) return;

      final importer = createDocumentImporter();
      try {
        document = await showDocumentImportSheet(
          context,
          fileName: file.name,
          bytes: bytes,
          importer: importer,
        );
      } finally {
        await importer.dispose();
      }
    }
    if (document == null || !mounted) return;

    final extracted = document.text.trim();
    if (extracted.isEmpty) {
      _showSnack('El archivo no contiene texto legible.');
      return;
    }

    final active = _template?.activeVersion;
    if (active == null) return;

    final nextController = SmartNotepadController(
      template: _augmentWithFixedField(active),
      initialText: extracted,
    );
    nextController.addListener(_onControllerChanged);

    _controller?.removeListener(_onControllerChanged);
    _controller?.dispose();

    setState(() {
      _controller = nextController;
      _loadedFileName = document!.fileName;
    });

    await _autoClassify();
  }

  Future<void> _autoClassify() async {
    final controller = _controller;
    if (controller == null || controller.text.trim().isEmpty) return;

    final ragEngine = RagEngineScope.maybeOf(context);
    final backend =
        ragEngine?.activeFieldMapBackend() ?? const HeuristicFieldMapBackend();
    await controller.runAutoMap(backend: backend);
    if (!mounted) return;
    _showSnack('Clasificación automática actualizada.');
  }

  Future<void> _onHighlighterTapped(NotepadHighlighter h) async {
    final controller = _controller;
    if (controller == null) return;
    final sel = controller.selection;
    if (sel.isValid && !sel.isCollapsed) {
      await controller.assignSelectionToField(h.fieldKey);
      return;
    }
    controller.setActiveFieldKey(
      controller.activeFieldKey == h.fieldKey ? null : h.fieldKey,
    );
  }

  Future<void> _clearSelectionHighlight() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.assignSelectionToField(null);
  }

  Future<void> _saveMapping() async {
    final tpl = _template;
    final controller = _controller;
    if (tpl == null || controller == null) return;

    setState(() => _saving = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = <String, dynamic>{
        'fileName': _loadedFileName ?? 'Documento de referencia',
        'sampleText': controller.text,
        'updatedAt': DateTime.now().toIso8601String(),
        'spans': [
          for (final s in controller.spans)
            {
              'start': s.start,
              'end': s.end,
              'fieldKey': s.fieldKey,
              'isFixed': s.fieldKey == kTemplateFixedFieldKey,
              'excerpt': controller.text
                  .substring(
                    s.start.clamp(0, controller.text.length),
                    s.end.clamp(0, controller.text.length),
                  )
                  .trim(),
            },
        ],
      };
      await prefs.setString('$_prefPrefix${tpl.id}', jsonEncode(payload));
      if (!mounted) return;
      _showSnack('Relación de formato guardada en la plantilla.');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      _showSnack('No se pudo guardar el formato: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: AppLoadingState(useSkeleton: true));
    }
    final controller = _controller;
    final tpl = _template;
    if (_error != null || controller == null || tpl == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Editar plantilla')),
        body: AppErrorState(
          title: 'No se pudo abrir la plantilla',
          message: _error ?? 'Error desconocido.',
          onRetry: () {
            setState(() => _loading = true);
            _load();
          },
        ),
      );
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasText = controller.text.trim().isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          tpl.activeVersion?.title ?? tpl.id,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (hasText)
            IconButton(
              key: const ValueKey('template_classifier_auto_button'),
              tooltip: 'Auto-clasificar documento',
              onPressed: controller.analyzing ? null : _autoClassify,
              icon: controller.analyzing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_awesome_outlined),
            ),
          FilledButton(
            key: const ValueKey('template_classifier_save_button'),
            onPressed: _saving ? null : _saveMapping,
            child: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Guardar'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          // --- Franja superior: Archivo de referencia (DOCX / PDF) ---
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: 8,
            ),
            decoration: BoxDecoration(
              color: scheme.surface,
              border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.description_outlined,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    _loadedFileName ?? 'Sin archivo de referencia cargado',
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: _loadedFileName != null
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                FilledButton.tonalIcon(
                  key: const ValueKey('template_classifier_load_doc_button'),
                  onPressed: _loadReferenceDocument,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                  ),
                  icon: const Icon(Icons.upload_file_outlined, size: 16),
                  label: Text(
                    _loadedFileName == null
                        ? 'Cargar PDF / DOCX'
                        : 'Cambiar archivo',
                  ),
                ),
              ],
            ),
          ),

          // --- Barra de resaltadores (incluye "Fijo / Inmutable" para encabezados/firma) ---
          TextFieldTapRegion(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                border: Border(
                  bottom: BorderSide(color: scheme.outlineVariant),
                ),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final h in controller.highlighters) ...[
                      Builder(
                        builder: (_) {
                          final isFixed = h.fieldKey == kTemplateFixedFieldKey;
                          final chipColor =
                              isFixed ? const Color(0xFF475569) : h.color;
                          return FilterChip(
                            key: ValueKey('tpl_highlighter_${h.fieldKey}'),
                            selected: controller.activeFieldKey == h.fieldKey,
                            showCheckmark: false,
                            avatar: isFixed
                                ? Icon(
                                    Icons.lock_outline,
                                    size: 15,
                                    color: chipColor,
                                  )
                                : CircleAvatar(
                                    radius: 7,
                                    backgroundColor: chipColor,
                                  ),
                            label: Text(
                              isFixed ? 'Fijo' : h.label,
                              style: theme.textTheme.labelMedium,
                            ),
                            selectedColor: chipColor.withValues(alpha: 0.22),
                            side: BorderSide(
                              color: controller.activeFieldKey == h.fieldKey
                                  ? chipColor
                                  : scheme.outlineVariant,
                            ),
                            onSelected: (_) => _onHighlighterTapped(h),
                          );
                        },
                      ),
                      const SizedBox(width: 6),
                    ],
                    ActionChip(
                      key: const ValueKey('tpl_highlighter_eraser'),
                      avatar: const Icon(Icons.format_clear, size: 16),
                      label: const Text('Quitar'),
                      onPressed: _clearSelectionHighlight,
                    ),
                  ],
                ),
              ),
            ),
          ),

          // --- Cuerpo: Estado vacío o documento importado en modo solo clasificación ---
          Expanded(
            child: !hasText
                ? AppEmptyState(
                    icon: Icons.upload_file_outlined,
                    badgeText: 'Formato propio (.docx / .pdf)',
                    title: 'Carga una nota de ejemplo',
                    description:
                        'Sube un documento Word o PDF con el formato de tu '
                        'consulta u hospital para clasificar sus campos y '
                        'marcar encabezados, logos o firmas como Fijos.',
                    actionLabel: 'Cargar PDF / DOCX',
                    actionIcon: Icons.upload_file_outlined,
                    onAction: _loadReferenceDocument,
                  )
                : Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      AppSpacing.sm,
                      AppSpacing.md,
                      AppSpacing.md,
                    ),
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: theme.brightness == Brightness.dark
                            ? scheme.surface
                            : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: scheme.outlineVariant),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.md,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(
                                  color: scheme.outlineVariant,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.brush_outlined,
                                  size: 15,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Solo clasificación · Selecciona texto y '
                                    'toca un resaltador (usa "Fijo" para '
                                    'encabezados, logos y firmas).',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: scheme.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: TextField(
                              key: const ValueKey('template_classifier_viewer'),
                              controller: controller,
                              readOnly: true,
                              enableInteractiveSelection: true,
                              maxLines: null,
                              expands: true,
                              textAlignVertical: TextAlignVertical.top,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                height: 1.55,
                              ),
                              decoration: const InputDecoration(
                                border: InputBorder.none,
                                contentPadding: EdgeInsets.all(16),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
