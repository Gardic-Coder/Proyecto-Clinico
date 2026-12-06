// ignore_for_file: prefer_initializing_formals

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'page_train_models.dart';

/// Estado y orquestación del tren de fotos multipágina.
///
/// Procesa **una página a la vez** y en el orden actual de la lista para
/// mantener acotado el pico de RAM en equipos de 4 GB (ADR 0004). El resultado
/// solo se consolida cuando todas las páginas terminan correctamente.
class PageTrainController extends ChangeNotifier {
  PageTrainController({
    required PageOcrRunner runner,
    this.maxPages = 10,
    Future<void> Function(PageTrainPage page)? onDiscard,
  })  : _runner = runner,
        _onDiscard = onDiscard;

  final PageOcrRunner _runner;
  final Future<void> Function(PageTrainPage page)? _onDiscard;
  final int maxPages;

  final List<PageTrainItem> _items = [];
  bool _busy = false;
  bool _cancelRequested = false;
  bool _disposed = false;
  int _seq = 0;
  String? _error;
  PageTrainResult? _result;

  List<PageTrainItem> get items => List.unmodifiable(_items);
  bool get busy => _busy;
  bool get cancelRequested => _cancelRequested;
  String? get error => _error;
  PageTrainResult? get result => _result;
  bool get isEmpty => _items.isEmpty;
  bool get isFull => _items.length >= maxPages;
  int get remainingSlots => (maxPages - _items.length).clamp(0, maxPages);

  int get completedCount =>
      _items.where((i) => i.status == PageTrainStatus.done).length;

  int get failedCount =>
      _items.where((i) => i.status == PageTrainStatus.failed).length;

  double get progress => _items.isEmpty ? 0 : completedCount / _items.length;

  bool get canProcess =>
      !_busy && _items.isNotEmpty && _items.any((i) => i.status == PageTrainStatus.pending);

  /// Añade páginas hasta el límite. Devuelve cuántas se aceptaron.
  int addPages(Iterable<PageTrainPage> pages) {
    if (_busy) return 0;
    final candidates = pages.toList(growable: false);
    final available = remainingSlots;
    final acceptedPages = candidates.take(available).toList(growable: false);
    for (final page in acceptedPages) {
      _items.add(PageTrainItem(page: page));
    }
    if (acceptedPages.length < candidates.length) {
      _error = 'El tren admite como máximo $maxPages páginas.';
    } else {
      _error = null;
    }
    if (acceptedPages.isNotEmpty) {
      _result = null;
    }
    _notify();
    return acceptedPages.length;
  }

  /// Crea una página a partir de un archivo ya capturado.
  PageTrainPage newPage({
    required String path,
    required String name,
    bool owned = true,
  }) =>
      PageTrainPage(
        id: 'page-${DateTime.now().microsecondsSinceEpoch}-${_seq++}',
        path: path,
        name: name,
        owned: owned,
      );

  void remove(String id) {
    if (_busy) return;
    final index = _items.indexWhere((i) => i.page.id == id);
    if (index < 0) return;
    final removed = _items.removeAt(index);
    _result = null;
    _error = null;
    _discard(removed.page);
    _consolidateIfComplete();
    _notify();
  }

  /// Reordena con la convención de [ReorderableListView] (`newIndex` puede ser
  /// el índice posterior al elemento movido).
  void reorder(int oldIndex, int newIndex) {
    if (_busy) return;
    if (oldIndex < 0 || oldIndex >= _items.length) return;
    var target = newIndex;
    if (target > oldIndex) target--;
    _moveTo(oldIndex, target);
  }

  /// Reordena usando el `newIndex` ya ajustado de `onReorderItem`.
  void move(int oldIndex, int newIndex) {
    if (_busy) return;
    if (oldIndex < 0 || oldIndex >= _items.length) return;
    _moveTo(oldIndex, newIndex);
  }

  void _moveTo(int oldIndex, int newIndex) {
    final target = newIndex.clamp(0, _items.length - 1);
    if (target == oldIndex) return;
    final item = _items.removeAt(oldIndex);
    _items.insert(target, item);
    _result = null;
    _consolidateIfComplete();
    _notify();
  }

  void retry(String id) {
    if (_busy) return;
    final index = _items.indexWhere((i) => i.page.id == id);
    if (index < 0) return;
    final item = _items[index];
    if (!item.canRetry) return;
    _items[index] = item.copyWith(
      status: PageTrainStatus.pending,
      clearResult: true,
      clearError: true,
    );
    _result = null;
    _error = null;
    _notify();
  }

  /// Procesa todas las páginas pendientes en orden. Si una página falla, las
  /// siguientes siguen: el usuario puede reintentar solo la fallida.
  Future<void> process() async {
    if (_busy) return;
    final pendingIndexes = [
      for (var i = 0; i < _items.length; i++)
        if (_items[i].status == PageTrainStatus.pending) i,
    ];
    if (pendingIndexes.isEmpty) {
      _consolidateIfComplete();
      _notify();
      return;
    }

    _busy = true;
    _cancelRequested = false;
    _error = null;
    _result = null;
    final started = DateTime.now();
    _notify();

    try {
      for (final index in pendingIndexes) {
        if (_disposed || _cancelRequested) break;
        if (index >= _items.length) break;
        final item = _items[index];
        if (item.status != PageTrainStatus.pending) continue;

        _items[index] = item.copyWith(
          status: PageTrainStatus.processing,
          attempts: item.attempts + 1,
          clearError: true,
        );
        _notify();

        try {
          final pageResult = await _runner.recognize(
            item.page,
            pageIndex: index,
          );
          if (_disposed || index >= _items.length) break;
          if (_cancelRequested) {
            // La inferencia no es cancelable a mitad; se descarta su salida y
            // la página vuelve a quedar pendiente para reintentar entera.
            _items[index] = _items[index].copyWith(
              status: PageTrainStatus.pending,
              clearResult: true,
            );
            break;
          }
          _items[index] = _items[index].copyWith(
            status: PageTrainStatus.done,
            result: pageResult,
            clearError: true,
          );
        } catch (e) {
          if (_disposed || index >= _items.length) break;
          if (_cancelRequested) {
            _items[index] = _items[index].copyWith(
              status: PageTrainStatus.pending,
              clearResult: true,
            );
            break;
          }
          _items[index] = _items[index].copyWith(
            status: PageTrainStatus.failed,
            error: '$e',
            clearResult: true,
          );
        }
        _notify();
      }

      final allDone = !_disposed &&
          !_cancelRequested &&
          _items.isNotEmpty &&
          _items.every((i) => i.status == PageTrainStatus.done);
      if (allDone) {
        _consolidate(elapsedMs: DateTime.now().difference(started).inMilliseconds);
      }
    } finally {
      _busy = false;
      _cancelRequested = false;
      _notify();
    }
  }

  void _consolidateIfComplete() {
    final allDone = _items.isNotEmpty &&
        _items.every((i) => i.status == PageTrainStatus.done);
    if (allDone) _consolidate();
  }

  void _consolidate({int elapsedMs = 0}) {
    final pages = <PageOcrPageResult>[];
    for (var i = 0; i < _items.length; i++) {
      final result = _items[i].result;
      if (result != null) pages.add(result.withPage(i));
    }
    _result = PageTrainResult(pages: pages, elapsedMs: elapsedMs);
  }

  /// Detiene el procesamiento tras la página en curso. Las páginas ya
  /// procesadas se conservan y las pendientes no se tocan.
  void cancel() {
    if (!_busy) return;
    _cancelRequested = true;
    _notify();
  }

  /// Descarta todas las páginas y borra sus copias temporales.
  void clear() {
    if (_busy) {
      cancel();
      return;
    }
    final pages = [for (final item in _items) item.page];
    _items.clear();
    _result = null;
    _error = null;
    for (final page in pages) {
      _discard(page);
    }
    _notify();
  }

  void _discard(PageTrainPage page) {
    final callback = _onDiscard;
    if (callback == null) return;
    unawaited(callback(page));
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _cancelRequested = true;
    _disposed = true;
    final pages = [for (final item in _items) item.page];
    _items.clear();
    for (final page in pages) {
      _discard(page);
    }
    unawaited(_runner.dispose());
    super.dispose();
  }
}
