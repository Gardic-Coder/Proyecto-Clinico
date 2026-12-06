import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../platform/platforms.dart';
import 'box_editor_controller.dart';
import 'box_editor_store.dart';
import 'box_target.dart';
import 'editable_box.dart';

/// Editor visual de recuadros OCR (#202).
///
/// Muestra la imagen con las cajas detectadas y permite moverlas,
/// redimensionarlas, fusionarlas, dividirlas y asignarlas a un campo o sección
/// de la plantilla. Las coordenadas se guardan normalizadas 0..1 en el almacén
/// seguro de la plataforma.
class OcrBoxEditorScreen extends StatefulWidget {
  const OcrBoxEditorScreen({
    super.key,
    required this.documentId,
    required this.imageBytes,
    required this.imageWidth,
    required this.imageHeight,
    this.initialBoxes = const [],
    this.page = 0,
    this.targets = const [],
    this.store,
    this.onSaved,
    this.title = 'Ajustar recuadros',
  });

  final String documentId;
  final Uint8List imageBytes;
  final int imageWidth;
  final int imageHeight;
  final List<EditableBox> initialBoxes;
  final int page;
  final List<BoxTargetOption> targets;
  final BoxEditorStore? store;
  final ValueChanged<List<EditableBox>>? onSaved;
  final String title;

  @override
  State<OcrBoxEditorScreen> createState() => _OcrBoxEditorScreenState();
}

class _OcrBoxEditorScreenState extends State<OcrBoxEditorScreen> {
  late final BoxEditorController _controller;
  late final BoxEditorStore _store;
  final _focusNode = FocusNode(debugLabel: 'ocr-box-editor');

  double _zoom = 1;
  Offset _pan = Offset.zero;
  double _navStartZoom = 1;
  Offset _navStartPan = Offset.zero;
  Offset _navStartFocal = Offset.zero;

  bool _loading = true;
  bool _saving = false;
  bool _imageNavigation = false;

  @override
  void initState() {
    super.initState();
    _store = widget.store ?? SecureBoxEditorStore(createSecretKeyValueStore());
    _controller = BoxEditorController(initial: widget.initialBoxes);
    _loading = widget.initialBoxes.isEmpty;
    if (!_loading) {
      _selectFirst();
    } else {
      _loadPersisted();
    }
  }

  void _selectFirst() {
    final boxes = _controller.boxes;
    if (boxes.isNotEmpty) {
      _controller.select(boxes.first.id);
    }
  }

  Future<void> _loadPersisted() async {
    try {
      final saved = await _store.load(widget.documentId);
      if (saved != null && saved.isNotEmpty) {
        _controller.loadPersisted(saved);
      }
    } catch (_) {
      // Un borrador corrupto no debe bloquear el editor; se empieza vacío.
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        _selectFirst();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _store.save(widget.documentId, _controller.boxes);
      widget.onSaved?.call(_controller.boxes);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Coordenadas guardadas.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudieron guardar los recuadros: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _beginGesture() => _controller.beginGesture();

  void _endGesture() => _controller.endGesture();

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    final ctrl = keyboard.isControlPressed || keyboard.isMetaPressed;
    final shift = keyboard.isShiftPressed;
    final key = event.logicalKey;

    if (ctrl && key == LogicalKeyboardKey.keyZ) {
      shift ? _controller.redo() : _controller.undo();
      return KeyEventResult.handled;
    }
    if (ctrl && key == LogicalKeyboardKey.keyY) {
      _controller.redo();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab) {
      shift ? _controller.selectPrevious() : _controller.selectNext();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      _controller.select(null);
      return KeyEventResult.handled;
    }

    const step = 0.01;
    double? dx;
    double? dy;
    if (key == LogicalKeyboardKey.arrowLeft) dx = -step;
    if (key == LogicalKeyboardKey.arrowRight) dx = step;
    if (key == LogicalKeyboardKey.arrowUp) dy = -step;
    if (key == LogicalKeyboardKey.arrowDown) dy = step;
    if (dx == null && dy == null) return KeyEventResult.ignored;

    final box = _controller.selected;
    if (box == null) {
      _controller.selectNext();
      return KeyEventResult.handled;
    }
    if (shift) {
      _controller.resizeSelected(BoxResizeCorner.bottomRight, dx ?? 0, dy ?? 0);
    } else {
      _controller.moveSelectedBy(dx ?? 0, dy ?? 0);
    }
    return KeyEventResult.handled;
  }

  Future<void> _openRelabelDialog() async {
    final box = _controller.selected;
    if (box == null) return;
    final labelController = TextEditingController(text: box.label);
    final currentKey = box.fieldKey ?? box.sectionKey;
    var targetKey = widget.targets.any((t) => t.key == currentKey)
        ? currentKey
        : null;

    final result = await showDialog<_RelabelResult>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          scrollable: true,
          title: const Text('Reetiquetar caja'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: labelController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Etiqueta',
                  hintText: 'Ej. Hemoglobina',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: targetKey,
                decoration: const InputDecoration(
                  labelText: 'Campo o sección de la plantilla',
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Sin destino'),
                  ),
                  for (final target in widget.targets)
                    DropdownMenuItem<String?>(
                      value: target.key,
                      child: Text(
                        '${target.isField ? 'Campo' : 'Sección'}: '
                        '${target.label}',
                      ),
                    ),
                ],
                onChanged: (value) => setDialogState(() => targetKey = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(
                _RelabelResult(
                  label: labelController.text,
                  targetKey: targetKey,
                ),
              ),
              child: const Text('Aplicar'),
            ),
          ],
        ),
      ),
    );

    if (result == null) return;
    BoxTargetOption? target;
    for (final option in widget.targets) {
      if (option.key == result.targetKey) {
        target = option;
        break;
      }
    }
    _controller.relabelSelected(
      label: result.label,
      fieldKey: target?.isField == true ? target!.key : null,
      sectionKey: target?.isSection == true ? target!.key : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final selected = _controller.selected;
        return Focus(
          focusNode: _focusNode,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Scaffold(
            appBar: AppBar(
              title: Text(widget.title),
              actions: [
                IconButton(
                  tooltip: 'Deshacer',
                  onPressed: _controller.canUndo ? _controller.undo : null,
                  icon: const Icon(Icons.undo),
                ),
                IconButton(
                  tooltip: 'Rehacer',
                  onPressed: _controller.canRedo ? _controller.redo : null,
                  icon: const Icon(Icons.redo),
                ),
                IconButton(
                  tooltip: _imageNavigation
                      ? 'Volver a editar cajas'
                      : 'Mover y ampliar imagen',
                  isSelected: _imageNavigation,
                  onPressed: () =>
                      setState(() => _imageNavigation = !_imageNavigation),
                  icon: const Icon(Icons.pan_tool_alt_outlined),
                ),
                IconButton(
                  tooltip: 'Restablecer zoom',
                  onPressed: () => setState(() {
                    _zoom = 1;
                    _pan = Offset.zero;
                  }),
                  icon: const Icon(Icons.zoom_out_map),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: const Text('Guardar'),
                  ),
                ),
              ],
            ),
            body: _loading
                ? const Center(child: CircularProgressIndicator())
                : Column(
                    children: [
                      Expanded(
                        child: ColoredBox(
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final available = Size(
                                constraints.maxWidth,
                                constraints.maxHeight,
                              );
                              final scale = math.min(
                                available.width / widget.imageWidth,
                                available.height / widget.imageHeight,
                              );
                              final displayWidth = widget.imageWidth * scale;
                              final displayHeight = widget.imageHeight * scale;
                              return ClipRect(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onScaleStart: _imageNavigation
                                      ? (details) {
                                          _navStartZoom = _zoom;
                                          _navStartPan = _pan;
                                          _navStartFocal = details.focalPoint;
                                        }
                                      : null,
                                  onScaleUpdate: _imageNavigation
                                      ? (details) {
                                          setState(() {
                                            _zoom =
                                                (_navStartZoom * details.scale)
                                                    .clamp(1.0, 6.0);
                                            _pan =
                                                _navStartPan +
                                                (details.focalPoint -
                                                    _navStartFocal);
                                          });
                                        }
                                      : null,
                                  child: Transform.translate(
                                    offset: _pan,
                                    child: Transform.scale(
                                      scale: _zoom,
                                      child: Center(
                                        child: SizedBox(
                                          width: displayWidth,
                                          height: displayHeight,
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              GestureDetector(
                                                behavior:
                                                    HitTestBehavior.opaque,
                                                onTap: () =>
                                                    _controller.select(null),
                                                child: Image.memory(
                                                  widget.imageBytes,
                                                  fit: BoxFit.fill,
                                                  gaplessPlayback: true,
                                                ),
                                              ),
                                              for (
                                                var i = 0;
                                                i < _controller.boxes.length;
                                                i++
                                              )
                                                _BoxLayer(
                                                  box: _controller.boxes[i],
                                                  index: i,
                                                  interactive:
                                                      !_imageNavigation,
                                                  displayWidth: displayWidth,
                                                  displayHeight: displayHeight,
                                                  selected:
                                                      _controller.boxes[i].id ==
                                                      _controller.selectedId,
                                                  scaleFactor: _zoom,
                                                  onSelect: () {
                                                    _controller.select(
                                                      _controller.boxes[i].id,
                                                    );
                                                    _focusNode.requestFocus();
                                                  },
                                                  onGestureStart: _beginGesture,
                                                  onGestureEnd: _endGesture,
                                                  onMove: (dx, dy) =>
                                                      _controller.moveBy(
                                                        _controller.boxes[i].id,
                                                        dx,
                                                        dy,
                                                        record: false,
                                                      ),
                                                  onResize: (corner, dx, dy) =>
                                                      _controller
                                                          .resizeSelected(
                                                            corner,
                                                            dx,
                                                            dy,
                                                            record: false,
                                                          ),
                                                ),
                                              if (_controller.boxes.isEmpty)
                                                const Center(
                                                  child: Card(
                                                    child: Padding(
                                                      padding: EdgeInsets.all(
                                                        16,
                                                      ),
                                                      child: Text(
                                                        'No hay recuadros para esta '
                                                        'página. Vuelve al OCR para '
                                                        'detectar texto.',
                                                        textAlign:
                                                            TextAlign.center,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      _InspectorPanel(
                        selected: selected,
                        selectedIndex: _controller.selectedIndex,
                        boxCount: _controller.boxes.length,
                        canMerge:
                            _controller.selectedIndex >= 0 &&
                            _controller.selectedIndex <
                                _controller.boxes.length - 1,
                        onMerge: _controller.mergeSelectedWithNext,
                        onSplit: _controller.splitSelected,
                        onRelabel: _openRelabelDialog,
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

class _RelabelResult {
  const _RelabelResult({required this.label, required this.targetKey});

  final String label;
  final String? targetKey;
}

class _BoxLayer extends StatefulWidget {
  const _BoxLayer({
    required this.box,
    required this.index,
    required this.displayWidth,
    required this.displayHeight,
    required this.selected,
    required this.interactive,
    required this.scaleFactor,
    required this.onSelect,
    required this.onGestureStart,
    required this.onGestureEnd,
    required this.onMove,
    required this.onResize,
  });

  final EditableBox box;
  final int index;
  final double displayWidth;
  final double displayHeight;
  final bool selected;
  final bool interactive;
  final double scaleFactor;
  final VoidCallback onSelect;
  final VoidCallback onGestureStart;
  final VoidCallback onGestureEnd;
  final void Function(double dx, double dy) onMove;
  final void Function(BoxResizeCorner corner, double dx, double dy) onResize;

  @override
  State<_BoxLayer> createState() => _BoxLayerState();
}

class _BoxLayerState extends State<_BoxLayer> {
  static const double _handleHitArea = 24;

  BoxResizeCorner? _activeCorner;

  double get _effectiveScale =>
      widget.scaleFactor <= 0 ? 1 : widget.scaleFactor;

  BoxResizeCorner? _cornerFor(Offset local, double width, double height) {
    final nearLeft = local.dx <= _handleHitArea;
    final nearRight = local.dx >= width - _handleHitArea;
    final nearTop = local.dy <= _handleHitArea;
    final nearBottom = local.dy >= height - _handleHitArea;
    if (nearLeft && nearTop) return BoxResizeCorner.topLeft;
    if (nearRight && nearTop) return BoxResizeCorner.topRight;
    if (nearLeft && nearBottom) return BoxResizeCorner.bottomLeft;
    if (nearRight && nearBottom) return BoxResizeCorner.bottomRight;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final box = widget.box;
    final bbox = box.bbox;
    final left = bbox.x * widget.displayWidth;
    final top = bbox.y * widget.displayHeight;
    final width = math.max(bbox.w * widget.displayWidth, 2.0);
    final height = math.max(bbox.h * widget.displayHeight, 2.0);
    String percent(double value) => '${(value * 100).round()}%';

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: IgnorePointer(
        key: ValueKey('ocr-box-${box.id}'),
        ignoring: !widget.interactive,
        child: Semantics(
          container: true,
          selected: widget.selected,
          button: true,
          label:
              'Caja ${widget.index + 1}: ${box.displayLabel}. '
              'Página ${box.page + 1}. '
              'X ${percent(bbox.x)}, Y ${percent(bbox.y)}, '
              'ancho ${percent(bbox.w)}, alto ${percent(bbox.h)}.'
              '${box.fieldKey != null ? ' Campo ${box.fieldKey}.' : ''}'
              '${box.sectionKey != null ? ' Sección ${box.sectionKey}.' : ''}',
          hint:
              'Toca para seleccionar. Arrastra para mover. '
              'Arrastra una esquina para redimensionar.',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onSelect,
            onPanStart: (details) {
              widget.onSelect();
              widget.onGestureStart();
              setState(() {
                _activeCorner = _cornerFor(
                  details.localPosition,
                  width,
                  height,
                );
              });
            },
            onPanUpdate: (details) {
              final dx =
                  details.delta.dx / (widget.displayWidth * _effectiveScale);
              final dy =
                  details.delta.dy / (widget.displayHeight * _effectiveScale);
              final corner = _activeCorner;
              if (corner == null) {
                widget.onMove(dx, dy);
              } else {
                widget.onResize(corner, dx, dy);
              }
            },
            onPanEnd: (_) {
              setState(() => _activeCorner = null);
              widget.onGestureEnd();
            },
            onPanCancel: () {
              setState(() => _activeCorner = null);
              widget.onGestureEnd();
            },
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: widget.selected
                    ? theme.colorScheme.primary.withValues(alpha: 0.12)
                    : theme.colorScheme.primary.withValues(alpha: 0.04),
                border: Border.all(
                  color: theme.colorScheme.primary,
                  width: widget.selected ? 3 : 1.5,
                ),
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    right: 0,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 220),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      color: theme.colorScheme.primary.withValues(alpha: 0.85),
                      child: Text(
                        widget.selected
                            ? '${box.displayLabel} · seleccionada'
                            : box.displayLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onPrimary,
                        ),
                      ),
                    ),
                  ),
                  if (widget.selected) ...[
                    _HandleDot(alignment: Alignment.topLeft),
                    _HandleDot(alignment: Alignment.topRight),
                    _HandleDot(alignment: Alignment.bottomLeft),
                    _HandleDot(alignment: Alignment.bottomRight),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HandleDot extends StatelessWidget {
  const _HandleDot({required this.alignment});

  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Positioned(
      left: alignment.x < 0 ? 0 : null,
      right: alignment.x > 0 ? 0 : null,
      top: alignment.y < 0 ? 0 : null,
      bottom: alignment.y > 0 ? 0 : null,
      child: IgnorePointer(
        child: Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: theme.colorScheme.primary,
            shape: BoxShape.circle,
            border: Border.all(color: theme.colorScheme.onPrimary, width: 2),
          ),
        ),
      ),
    );
  }
}

class _InspectorPanel extends StatelessWidget {
  const _InspectorPanel({
    required this.selected,
    required this.selectedIndex,
    required this.boxCount,
    required this.canMerge,
    required this.onMerge,
    required this.onSplit,
    required this.onRelabel,
  });

  final EditableBox? selected;
  final int selectedIndex;
  final int boxCount;
  final bool canMerge;
  final bool Function() onMerge;
  final bool Function() onSplit;
  final VoidCallback onRelabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final box = selected;

    return Material(
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      box == null
                          ? 'Toca una caja para seleccionarla'
                          : 'Caja ${selectedIndex + 1} de $boxCount · '
                                '${box.displayLabel}',
                      style: theme.textTheme.titleSmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (box != null)
                    Text(
                      '${(box.bbox.x * 100).round()}%, '
                      '${(box.bbox.y * 100).round()}% · '
                      '${(box.bbox.w * 100).round()}×'
                      '${(box.bbox.h * 100).round()}%',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              if (box != null) ...[
                const SizedBox(height: 4),
                Text(
                  box.text.isEmpty ? '(sin texto)' : box.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (box.fieldKey != null)
                      Chip(
                        label: Text('Campo: ${box.fieldKey}'),
                        visualDensity: VisualDensity.compact,
                      ),
                    if (box.sectionKey != null)
                      Chip(
                        label: Text('Sección: ${box.sectionKey}'),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    onPressed: box == null ? null : onRelabel,
                    icon: const Icon(Icons.label_outline, size: 18),
                    label: const Text('Reetiquetar'),
                  ),
                  OutlinedButton.icon(
                    onPressed: canMerge ? () => onMerge() : null,
                    icon: const Icon(Icons.merge_type, size: 18),
                    label: const Text('Combinar con la siguiente'),
                  ),
                  OutlinedButton.icon(
                    onPressed: box == null ? null : () => onSplit(),
                    icon: const Icon(Icons.call_split, size: 18),
                    label: const Text('Dividir'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Arrastra para mover; usa las esquinas para redimensionar. '
                'Flechas mueven, Shift+flechas redimensionan, Tab cambia de '
                'caja y Ctrl+Z deshace. Las coordenadas se guardan '
                'normalizadas (0–1).',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
