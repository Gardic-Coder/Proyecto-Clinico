import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../app/state/app_scope.dart';
import '../../../templates/models/template_models.dart';
import '../../../templates/registry/template_registry.dart';
import '../../ocr/box_editor/box_editor_store.dart';
import '../../ocr/box_editor/box_target.dart';
import '../../ocr/box_editor/editable_box.dart';
import '../../ocr/box_editor/ocr_box_editor_screen.dart';
import '../template_editor_helpers.dart';
import 'template_builder.dart';
import 'template_ocr_provider.dart';
import 'template_reference_models.dart';

enum _ReferenceMode { image, text }

/// Creador visual de plantillas desde una foto o un texto de referencia (#206).
///
/// Flujo: metadatos y secciones → asignación de recuadros OCR → vista previa y
/// guardado en el registro de plantillas de usuario.
class VisualTemplateCreatorScreen extends StatefulWidget {
  const VisualTemplateCreatorScreen({
    super.key,
    this.registry,
    this.ocrProvider,
    this.pickImage,
    this.boxStore,
    this.onCreated,
  });

  final TemplateRegistry? registry;
  final TemplateOcrProvider? ocrProvider;
  final Future<Uint8List?> Function()? pickImage;
  final BoxEditorStore? boxStore;
  final ValueChanged<Template>? onCreated;

  @override
  State<VisualTemplateCreatorScreen> createState() =>
      _VisualTemplateCreatorScreenState();
}

class _VisualTemplateCreatorScreenState
    extends State<VisualTemplateCreatorScreen> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _sourceText = TextEditingController();
  final List<TextEditingController> _sectionControllers = [
    TextEditingController(text: 'Motivo de consulta'),
    TextEditingController(text: 'Examen físico'),
    TextEditingController(text: 'Plan'),
  ];

  _ReferenceMode _mode = _ReferenceMode.image;
  int _step = 0;
  bool _busy = false;
  String? _error;

  TemplateOcrReference? _ocr;
  Uint8List? _imageBytes;
  List<EditableBox> _boxes = const [];
  List<TemplateSectionDraft> _activeSections = const [];
  Template? _draftTemplate;

  TemplateOcrProvider? _ocrProvider;

  @override
  void initState() {
    super.initState();
    _ocrProvider = widget.ocrProvider;
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _sourceText.dispose();
    for (final controller in _sectionControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  TemplateOcrProvider get _resolvedProvider =>
      _ocrProvider ??= createTemplateOcrProvider();

  List<TemplateSectionDraft> _computeSections() {
    final used = <String>{};
    final drafts = <TemplateSectionDraft>[];
    for (final controller in _sectionControllers) {
      final title = controller.text.trim();
      if (title.isEmpty) continue;
      drafts.add(
        TemplateSectionDraft(
          key: slugifyTemplateKey(
            title,
            existingKeys: used,
            fallbackPrefix: 'seccion',
          ),
          title: title,
        ),
      );
    }
    return drafts;
  }

  void _showError(String message) {
    setState(() => _error = message);
  }

  Future<void> _pickAndRecognize() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await (widget.pickImage ?? _defaultPickImage)();
      if (bytes == null) return;
      final ocr = await _resolvedProvider.recognize(bytes);
      if (ocr.boxes.isEmpty) {
        throw const TemplateBuildException(
          'No se detectó texto en la imagen. Prueba con una foto más nítida.',
        );
      }
      setState(() {
        _imageBytes = bytes;
        _ocr = ocr;
        _boxes = ocr.boxes;
      });
    } catch (e) {
      _showError('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _continueFromReference() {
    setState(() => _error = null);
    if (_title.text.trim().isEmpty) {
      _showError('Escribe un título para la plantilla.');
      return;
    }
    final sections = _computeSections();
    if (sections.length < 3) {
      _showError('Añade al menos 3 secciones con nombre.');
      return;
    }
    _activeSections = sections;

    if (_mode == _ReferenceMode.text) {
      if (_sourceText.text.trim().isEmpty) {
        _showError('Pega el texto de referencia o cambia a modo foto.');
        return;
      }
      _buildAndPreview(requireAnchors: false);
      return;
    }

    if (_ocr == null || _boxes.isEmpty) {
      _showError('Elige una foto y detecta el texto antes de continuar.');
      return;
    }
    setState(() => _step = 1);
  }

  void _autoAssignBoxes() {
    if (_activeSections.isEmpty) return;
    final updated = <EditableBox>[];
    for (var i = 0; i < _boxes.length; i++) {
      updated.add(
        _boxes[i].copyWith(
          sectionKey: _activeSections[i % _activeSections.length].key,
        ),
      );
    }
    setState(() => _boxes = updated);
  }

  void _assignBox(int index, String? sectionKey) {
    final updated = List<EditableBox>.of(_boxes);
    final box = updated[index];
    updated[index] = box.copyWith(
      sectionKey: sectionKey,
      clearSectionKey: sectionKey == null,
    );
    setState(() => _boxes = updated);
  }

  Future<void> _openBoxEditor() async {
    final ocr = _ocr;
    final image = _imageBytes;
    if (ocr == null || image == null) return;
    final targets = [
      for (final section in _activeSections)
        BoxTargetOption(
          key: section.key,
          label: section.title,
          kind: BoxTargetKind.section,
        ),
    ];
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => OcrBoxEditorScreen(
          documentId: 'template-draft-${widget.hashCode}',
          imageBytes: image,
          imageWidth: ocr.imageWidth,
          imageHeight: ocr.imageHeight,
          initialBoxes: _boxes,
          targets: targets,
          store: widget.boxStore,
          onSaved: (boxes) {
            if (mounted) setState(() => _boxes = boxes);
          },
        ),
      ),
    );
  }

  void _continueFromAssignment() {
    _buildAndPreview(requireAnchors: true);
  }

  void _buildAndPreview({required bool requireAnchors}) {
    try {
      final template = buildTemplateFromVisualReference(
        title: _title.text,
        description: _description.text,
        sections: _activeSections,
        boxes: _boxes,
        requireAnchors: requireAnchors,
        sourceText:
            _mode == _ReferenceMode.text ? _sourceText.text : null,
      );
      setState(() {
        _draftTemplate = template;
        _error = null;
        _step = 2;
      });
    } on TemplateBuildException catch (e) {
      _showError(e.message);
    }
  }

  Future<void> _save() async {
    final template = _draftTemplate;
    if (template == null || _busy) return;
    final registry = widget.registry ?? StorageScope.maybeOf(context)?.templateRegistry;
    if (registry == null) {
      _showError('El registro de plantillas no está disponible.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await registry.registerUserTemplate(
        template,
        allowOverwriteUser: false,
      );
      widget.onCreated?.call(created);
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } catch (e) {
      _showError('No se pudo guardar la plantilla: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _back() {
    if (_step == 0) {
      Navigator.of(context).maybePop();
    } else {
      setState(() => _step--);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final version = _draftTemplate?.activeVersion;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Atrás',
          onPressed: _busy ? null : _back,
          icon: const Icon(Icons.arrow_back),
        ),
        title: Text(
          _step == 0
              ? 'Nueva plantilla · referencia'
              : _step == 1
                  ? 'Nueva plantilla · recuadros'
                  : 'Nueva plantilla · vista previa',
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_error != null)
                    Card(
                      color: theme.colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: theme.colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ),
                  if (_step == 0) _buildReferenceStep(),
                  if (_step == 1) _buildAssignmentStep(),
                  if (_step == 2 && version != null) _buildPreviewStep(version),
                ],
              ),
            ),
            if (_step == 1)
              _BottomBar(
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _openBoxEditor,
                    icon: const Icon(Icons.crop_free),
                    label: const Text('Ajustar recuadros'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _autoAssignBoxes,
                    icon: const Icon(Icons.auto_fix_high),
                    label: const Text('Asignar en orden'),
                  ),
                  FilledButton(
                    onPressed: _busy ? null : _continueFromAssignment,
                    child: const Text('Continuar'),
                  ),
                ],
              ),
            if (_step == 0)
              _BottomBar(
                children: [
                  FilledButton(
                    onPressed: _busy ? null : _continueFromReference,
                    child: Text(
                      _mode == _ReferenceMode.image
                          ? 'Ir a recuadros'
                          : 'Generar plantilla',
                    ),
                  ),
                ],
              ),
            if (_step == 2)
              _BottomBar(
                children: [
                  OutlinedButton(
                    onPressed: _busy ? null : () => setState(() => _step = 0),
                    child: const Text('Editar'),
                  ),
                  FilledButton.icon(
                    onPressed: _busy ? null : _save,
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Guardar plantilla'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildReferenceStep() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _title,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'Título de la plantilla',
            hintText: 'Ej. Historia clínica de laboratorio',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _description,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Descripción (opcional)',
          ),
        ),
        const SizedBox(height: 20),
        SegmentedButton<_ReferenceMode>(
          segments: const [
            ButtonSegment(
              value: _ReferenceMode.image,
              icon: Icon(Icons.photo_outlined),
              label: Text('Foto'),
            ),
            ButtonSegment(
              value: _ReferenceMode.text,
              icon: Icon(Icons.notes_outlined),
              label: Text('Texto'),
            ),
          ],
          selected: {_mode},
          onSelectionChanged: (values) => setState(() {
            _mode = values.first;
            _error = null;
          }),
        ),
        const SizedBox(height: 20),
        Text('Secciones', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        for (var i = 0; i < _sectionControllers.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _sectionControllers[i],
                    decoration: InputDecoration(
                      labelText: 'Sección ${i + 1}',
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Quitar sección',
                  onPressed: _sectionControllers.length <= 3
                      ? null
                      : () => setState(() {
                            _sectionControllers.removeAt(i).dispose();
                          }),
                  icon: const Icon(Icons.remove_circle_outline),
                ),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(
              () => _sectionControllers.add(TextEditingController()),
            ),
            icon: const Icon(Icons.add),
            label: const Text('Añadir sección'),
          ),
        ),
        if (_mode == _ReferenceMode.image) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _pickAndRecognize,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.photo_library_outlined),
            label: Text(
              _ocr == null ? 'Elegir foto y detectar texto' : 'Cambiar foto',
            ),
          ),
          if (_ocr != null) ...[
            const SizedBox(height: 8),
            Text(
              '${_ocr!.boxes.length} líneas detectadas · '
              '${_ocr!.imageWidth}×${_ocr!.imageHeight}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ] else ...[
          const SizedBox(height: 12),
          TextField(
            controller: _sourceText,
            minLines: 6,
            maxLines: 12,
            decoration: const InputDecoration(
              labelText: 'Texto de referencia (opcional)',
              alignLabelWithHint: true,
              hintText: 'Pega aquí el texto de la historia del hospital…',
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildAssignmentStep() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Asigna cada recuadro a una sección. Al guardar, el texto detectado '
          'se guarda como ejemplo de la ancla.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < _boxes.length; i++)
          Card(
            child: ListTile(
              title: Text(
                _boxes[i].text.trim().isEmpty
                    ? 'Recuadro ${i + 1}'
                    : _boxes[i].text.trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                'Página ${_boxes[i].page + 1} · '
                '${(_boxes[i].bbox.x * 100).round()}%, '
                '${(_boxes[i].bbox.y * 100).round()}%',
              ),
              trailing: DropdownButton<String?>(
                value: _activeSections.any(
                  (s) => s.key == _boxes[i].sectionKey,
                )
                    ? _boxes[i].sectionKey
                    : null,
                hint: const Text('Sección'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Sin asignar'),
                  ),
                  for (final section in _activeSections)
                    DropdownMenuItem<String?>(
                      value: section.key,
                      child: Text(section.title),
                    ),
                ],
                onChanged: (value) => _assignBox(i, value),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPreviewStep(TemplateVersion version) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(version.title, style: theme.textTheme.headlineSmall),
        if (version.description != null) ...[
          const SizedBox(height: 4),
          Text(
            version.description!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text(
          '${version.sections.length} secciones · '
          '${version.fields.length} campos · '
          '${version.anchors.length} anclas',
          style: theme.textTheme.labelLarge,
        ),
        const SizedBox(height: 12),
        for (final section in version.orderedSections) ...[
          Card(
            child: ListTile(
              title: Text(section.title),
              subtitle: Text(
                _examplesFor(version, section.key).isEmpty
                    ? 'Sin anclas espaciales'
                    : _examplesFor(version, section.key).join(' · '),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Chip(
                label: Text(
                  '${version.anchors.where((a) => a.sectionKey == section.key).length}',
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
        ],
      ],
    );
  }

  List<String> _examplesFor(TemplateVersion version, String sectionKey) => [
        for (final anchor in version.anchors)
          if (anchor.sectionKey == sectionKey &&
              anchor.exampleText != null &&
              anchor.exampleText!.trim().isNotEmpty)
            anchor.exampleText!.trim(),
      ];
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 8,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        child: Row(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: children[i]),
            ],
          ],
        ),
      ),
    );
  }
}

Future<Uint8List?> _defaultPickImage() async {
  final picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 2400,
    imageQuality: 90,
  );
  return picked?.readAsBytes();
}
