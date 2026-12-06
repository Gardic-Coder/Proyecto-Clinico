import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../geometry/normalized_bbox.dart';
import 'editable_box.dart';

/// Estado y operaciones del editor visual de recuadros (#202).
///
/// Mantiene las cajas normalizadas, la selección y un historial acotado de
/// undo/redo. No depende de widgets para poder probarse de forma determinista.
class BoxEditorController extends ChangeNotifier {
  BoxEditorController({List<EditableBox> initial = const []})
      : _boxes = List<EditableBox>.of(initial);

  static const double minBoxSize = 0.02;
  static const int maxHistory = 50;

  final List<EditableBox> _boxes;
  final List<List<EditableBox>> _undoStack = [];
  final List<List<EditableBox>> _redoStack = [];
  String? _selectedId;
  bool _gestureOpen = false;

  List<EditableBox> get boxes => List<EditableBox>.unmodifiable(_boxes);
  String? get selectedId => _selectedId;
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  EditableBox? get selected {
    final id = _selectedId;
    if (id == null) return null;
    for (final box in _boxes) {
      if (box.id == id) return box;
    }
    return null;
  }

  int get selectedIndex =>
      _selectedId == null ? -1 : _boxes.indexWhere((b) => b.id == _selectedId);

  void select(String? id) {
    if (_selectedId == id) return;
    _selectedId = id;
    notifyListeners();
  }

  void selectNext() => _cycleSelection(1);

  void selectPrevious() => _cycleSelection(-1);

  void _cycleSelection(int delta) {
    if (_boxes.isEmpty) return;
    final current = selectedIndex;
    final next = current < 0
        ? (delta > 0 ? 0 : _boxes.length - 1)
        : (current + delta) % _boxes.length;
    select(_boxes[next].id);
  }

  void replaceAll(List<EditableBox> boxes) {
    _pushUndo();
    _boxes
      ..clear()
      ..addAll(boxes);
    if (!_boxes.any((b) => b.id == _selectedId)) {
      _selectedId = _boxes.isEmpty ? null : _boxes.first.id;
    }
    notifyListeners();
  }

  /// Carga un estado persistido sin dejar el snapshot previo en el historial.
  void loadPersisted(List<EditableBox> boxes) {
    _boxes
      ..clear()
      ..addAll(boxes);
    _undoStack.clear();
    _redoStack.clear();
    _gestureOpen = false;
    _selectedId = _boxes.isEmpty ? null : _boxes.first.id;
    notifyListeners();
  }

  /// Abre un gesto continuo (arrastre/redimensionado) y guarda su snapshot una
  /// sola vez para que undo deshaga todo el gesto, no cada frame.
  void beginGesture() {
    if (_gestureOpen) return;
    _pushUndo();
    _gestureOpen = true;
  }

  void endGesture() {
    _gestureOpen = false;
  }

  void moveBy(String id, double dx, double dy, {bool record = true}) {
    final index = _boxes.indexWhere((b) => b.id == id);
    if (index < 0) return;
    final box = _boxes[index];
    final bbox = box.bbox;
    final maxX = math.max(0.0, 1.0 - bbox.w);
    final maxY = math.max(0.0, 1.0 - bbox.h);
    final x = (bbox.x + dx).clamp(0.0, maxX);
    final y = (bbox.y + dy).clamp(0.0, maxY);
    if (x == bbox.x && y == bbox.y) return;
    if (record) _pushUndo();
    _boxes[index] = box.copyWith(
      bbox: bbox.copyWith(x: x, y: y),
    );
    notifyListeners();
  }

  void moveSelectedBy(double dx, double dy, {bool record = true}) {
    final id = _selectedId;
    if (id == null) return;
    moveBy(id, dx, dy, record: record);
  }

  void resizeSelected(
    BoxResizeCorner corner,
    double dx,
    double dy, {
    bool record = true,
  }) {
    final index = selectedIndex;
    if (index < 0) return;
    final box = _boxes[index];
    final resized = _resize(box.bbox, corner, dx, dy);
    if (resized == box.bbox) return;
    if (record) _pushUndo();
    _boxes[index] = box.copyWith(bbox: resized);
    notifyListeners();
  }

  static NormalizedBBox _resize(
    NormalizedBBox bbox,
    BoxResizeCorner corner,
    double dx,
    double dy,
  ) {
    var left = bbox.x;
    var top = bbox.y;
    var right = bbox.x + bbox.w;
    var bottom = bbox.y + bbox.h;

    switch (corner) {
      case BoxResizeCorner.topLeft:
        left += dx;
        top += dy;
      case BoxResizeCorner.topRight:
        right += dx;
        top += dy;
      case BoxResizeCorner.bottomLeft:
        left += dx;
        bottom += dy;
      case BoxResizeCorner.bottomRight:
        right += dx;
        bottom += dy;
    }

    switch (corner) {
      case BoxResizeCorner.topLeft:
        left = left.clamp(0.0, right - minBoxSize);
        top = top.clamp(0.0, bottom - minBoxSize);
      case BoxResizeCorner.topRight:
        right = right.clamp(left + minBoxSize, 1.0);
        top = top.clamp(0.0, bottom - minBoxSize);
      case BoxResizeCorner.bottomLeft:
        left = left.clamp(0.0, right - minBoxSize);
        bottom = bottom.clamp(top + minBoxSize, 1.0);
      case BoxResizeCorner.bottomRight:
        right = right.clamp(left + minBoxSize, 1.0);
        bottom = bottom.clamp(top + minBoxSize, 1.0);
    }

    return NormalizedBBox(
      x: left,
      y: top,
      w: right - left,
      h: bottom - top,
    );
  }

  /// Fusiona la caja seleccionada con la siguiente de la misma página.
  bool mergeSelectedWithNext() {
    final index = selectedIndex;
    if (index < 0 || index + 1 >= _boxes.length) return false;
    final first = _boxes[index];
    final second = _boxes[index + 1];
    if (first.page != second.page) return false;

    final left = math.min(first.bbox.x, second.bbox.x);
    final top = math.min(first.bbox.y, second.bbox.y);
    final right = math.max(
      first.bbox.x + first.bbox.w,
      second.bbox.x + second.bbox.w,
    );
    final bottom = math.max(
      first.bbox.y + first.bbox.h,
      second.bbox.y + second.bbox.h,
    );
    final sameTarget = first.fieldKey == second.fieldKey &&
        first.sectionKey == second.sectionKey;
    final text = [first.text.trim(), second.text.trim()]
        .where((part) => part.isNotEmpty)
        .join(' ');
    final label = first.label.trim().isNotEmpty
        ? first.label
        : second.label.trim().isNotEmpty
            ? second.label
            : '';

    _pushUndo();
    _boxes[index] = first.copyWith(
      text: text,
      label: label,
      bbox: NormalizedBBox(
        x: left,
        y: top,
        w: right - left,
        h: bottom - top,
      ),
      clearFieldKey: !sameTarget,
      clearSectionKey: !sameTarget,
    );
    _boxes.removeAt(index + 1);
    notifyListeners();
    return true;
  }

  /// Divide la caja seleccionada por su eje mayor y reparte el texto por palabras.
  bool splitSelected() {
    final index = selectedIndex;
    if (index < 0) return false;
    final box = _boxes[index];
    final bbox = box.bbox;
    final vertical = bbox.w >= bbox.h;
    final firstBBox = vertical
        ? NormalizedBBox(
            x: bbox.x,
            y: bbox.y,
            w: bbox.w / 2,
            h: bbox.h,
          )
        : NormalizedBBox(
            x: bbox.x,
            y: bbox.y,
            w: bbox.w,
            h: bbox.h / 2,
          );
    final secondBBox = vertical
        ? NormalizedBBox(
            x: bbox.x + bbox.w / 2,
            y: bbox.y,
            w: bbox.w / 2,
            h: bbox.h,
          )
        : NormalizedBBox(
            x: bbox.x,
            y: bbox.y + bbox.h / 2,
            w: bbox.w,
            h: bbox.h / 2,
          );

    final words = box.text
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList(growable: false);
    var firstText = box.text;
    var secondText = '';
    if (words.length > 1) {
      final cut = (words.length / 2).ceil();
      firstText = words.take(cut).join(' ');
      secondText = words.skip(cut).join(' ');
    }

    final secondId = _uniqueId('${box.id}-split');
    final label = box.label.trim();

    _pushUndo();
    _boxes[index] = box.copyWith(
      text: firstText,
      bbox: firstBBox,
    );
    _boxes.insert(
      index + 1,
      EditableBox(
        id: secondId,
        text: secondText,
        bbox: secondBBox,
        page: box.page,
        label: label.isEmpty ? '' : '$label 2',
        confidence: box.confidence,
      ),
    );
    _selectedId = secondId;
    notifyListeners();
    return true;
  }

  String _uniqueId(String base) {
    var candidate = base;
    var counter = 2;
    while (_boxes.any((b) => b.id == candidate)) {
      candidate = '$base-$counter';
      counter++;
    }
    return candidate;
  }

  void relabelSelected({
    required String label,
    String? fieldKey,
    String? sectionKey,
  }) {
    final index = selectedIndex;
    if (index < 0) return;
    final box = _boxes[index];
    final fk = (fieldKey ?? '').trim();
    final sk = (sectionKey ?? '').trim();
    _pushUndo();
    _boxes[index] = box.copyWith(
      label: label.trim(),
      fieldKey: fk.isEmpty ? null : fk,
      sectionKey: sk.isEmpty ? null : sk,
      clearFieldKey: fk.isEmpty,
      clearSectionKey: sk.isEmpty,
    );
    notifyListeners();
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(List<EditableBox>.of(_boxes));
    _restore(_undoStack.removeLast());
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(List<EditableBox>.of(_boxes));
    _restore(_redoStack.removeLast());
  }

  void _restore(List<EditableBox> snapshot) {
    _boxes
      ..clear()
      ..addAll(snapshot);
    if (!_boxes.any((b) => b.id == _selectedId)) {
      _selectedId = _boxes.isEmpty ? null : _boxes.first.id;
    }
    notifyListeners();
  }

  void _pushUndo() {
    if (_gestureOpen) return;
    _undoStack.add(List<EditableBox>.of(_boxes));
    if (_undoStack.length > maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }
}
