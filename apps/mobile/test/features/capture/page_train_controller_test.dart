import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/features/capture/page_train/local_page_ocr_runner.dart';
import 'package:mednexo/features/capture/page_train/page_train_controller.dart';
import 'package:mednexo/features/capture/page_train/page_train_models.dart';
import 'package:mednexo/geometry/normalized_bbox.dart';
import 'package:path/path.dart' as p;

class _FakeRunner implements PageOcrRunner {
  _FakeRunner({this.failures = const {}, this.blockFirst = false});

  final Map<String, int> failures;
  final bool blockFirst;
  final calls = <({String path, int pageIndex})>[];
  final _gate = Completer<void>();
  int active = 0;
  int maxActive = 0;
  int disposeCalls = 0;

  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  Future<PageOcrPageResult> recognize(
    PageTrainPage page, {
    required int pageIndex,
  }) async {
    calls.add((path: page.path, pageIndex: pageIndex));
    active++;
    if (active > maxActive) maxActive = active;
    try {
      if (blockFirst) await _gate.future;
      final remaining = failures[page.path] ?? 0;
      if (remaining > 0) {
        failures[page.path] = remaining - 1;
        throw StateError('fallo simulado en ${page.name}');
      }
      return PageOcrPageResult(
        page: pageIndex,
        name: page.name,
        text: 'texto de ${page.name}',
        fragments: [
          PageOcrFragment(
            text: 'fragmento de ${page.name}',
            page: pageIndex,
            bbox: const NormalizedBBox(x: 0.1, y: 0.2, w: 0.3, h: 0.4),
            confidence: 0.9,
          ),
        ],
        latencyMs: 3,
        engine: 'fake',
      );
    } finally {
      active--;
    }
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    release();
  }
}

List<PageTrainPage> _pages(int count, {String prefix = 'p'}) => [
      for (var i = 0; i < count; i++)
        PageTrainPage(
          id: '$prefix-$i',
          path: '/tmp/$prefix-$i.jpg',
          name: '$prefix-${i + 1}.jpg',
        ),
    ];

void main() {
  group('PageTrainController', () {
    test('procesa 10 páginas en serie, en orden y las consolida', () async {
      final runner = _FakeRunner();
      final controller = PageTrainController(runner: runner);
      expect(controller.addPages(_pages(10)), 10);
      expect(controller.items, hasLength(10));

      await controller.process();

      expect(controller.busy, isFalse);
      expect(controller.result, isNotNull);
      expect(runner.maxActive, 1, reason: 'no debe paralelizar páginas');
      expect(runner.calls.map((c) => c.pageIndex), List.generate(10, (i) => i));
      expect(
        controller.result!.text,
        List.generate(10, (i) => 'texto de p-${i + 1}.jpg').join('\n\n'),
      );
      expect(controller.result!.pages.map((p) => p.page), List.generate(10, (i) => i));
      expect(controller.result!.fragmentCount, 10);
      expect(
        controller.result!.fragments.every((f) => f.bbox != null),
        isTrue,
      );

      final fragments = controller.result!.toNoteFragments(noteId: 'note-1');
      expect(fragments, hasLength(10));
      expect(fragments.first.page, 0);
      expect(fragments.last.page, 9);
      expect(fragments.map((f) => f.orderIndex), List.generate(10, (i) => i));
      expect(fragments.every((f) => f.source.wireName == 'ocr'), isTrue);

      controller.dispose();
      expect(runner.disposeCalls, 1);
    });

    test('reordena y elimina antes de procesar, y respeta el límite', () async {
      final discarded = <String>[];
      final controller = PageTrainController(
        runner: _FakeRunner(),
        maxPages: 10,
        onDiscard: (page) async => discarded.add(page.path),
      );
      expect(controller.addPages(_pages(12)), 10);
      expect(controller.items, hasLength(10));
      expect(controller.error, contains('10 páginas'));
      expect(controller.isFull, isTrue);
      expect(controller.remainingSlots, 0);

      final first = controller.items.first.page.id;
      final second = controller.items[1].page.id;
      controller.reorder(0, 2);
      expect(controller.items[1].page.id, first);
      expect(controller.items[0].page.id, second);

      await controller.process();
      expect(controller.result, isNotNull);
      expect(controller.result!.text.startsWith('texto de p-2.jpg'), isTrue);

      controller.reorder(0, 2);
      expect(controller.result!.pages.first.name, 'p-1.jpg',
          reason: 'el resultado se reindexa al orden actual');

      final removed = controller.items.last.page;
      controller.remove(removed.id);
      expect(controller.items.any((i) => i.page.id == removed.id), isFalse);
      expect(discarded, contains(removed.path));
      expect(controller.result, isNotNull);

      controller.clear();
      expect(controller.items, isEmpty);
      expect(controller.result, isNull);
      expect(discarded.length, greaterThanOrEqualTo(10));

      controller.dispose();
    });

    test('reintenta solo la página fallida y consolida al completar', () async {
      final pages = _pages(3);
      final runner = _FakeRunner(failures: {pages[1].path: 1});
      final controller = PageTrainController(runner: runner);
      controller.addPages(pages);

      await controller.process();
      expect(controller.result, isNull);
      expect(controller.items[1].status, PageTrainStatus.failed);
      expect(controller.items[1].attempts, 1);
      expect(controller.failedCount, 1);
      expect(runner.calls, hasLength(3));

      controller.retry(pages[1].id);
      expect(controller.items[1].status, PageTrainStatus.pending);
      expect(controller.items[1].error, isNull);

      await controller.process();
      expect(controller.result, isNotNull);
      expect(controller.items.map((i) => i.status),
          everyElement(PageTrainStatus.done));
      expect(controller.items[1].attempts, 2);
      expect(runner.calls, hasLength(4));
      expect(runner.calls.last.pageIndex, 1);
      expect(runner.maxActive, 1);

      controller.dispose();
    });

    test('al quitar la única página fallida consolida el resto', () async {
      final pages = _pages(3);
      final controller = PageTrainController(
        runner: _FakeRunner(failures: {pages[2].path: 1}),
      );
      controller.addPages(pages);

      await controller.process();
      expect(controller.result, isNull);
      controller.remove(pages[2].id);

      expect(controller.result, isNotNull);
      expect(controller.result!.pages, hasLength(2));
      expect(controller.result!.pages.map((p) => p.name), ['p-1.jpg', 'p-2.jpg']);

      controller.dispose();
    });

    test('cancelar descarta la página en curso y no consolida nada', () async {
      final runner = _FakeRunner(blockFirst: true);
      final controller = PageTrainController(runner: runner);
      controller.addPages(_pages(3));

      final running = controller.process();
      while (runner.calls.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(controller.busy, isTrue);
      expect(controller.items.first.status, PageTrainStatus.processing);

      controller.cancel();
      expect(controller.cancelRequested, isTrue);
      runner.release();
      await running;

      expect(controller.busy, isFalse);
      expect(controller.result, isNull);
      expect(
        controller.items.map((i) => i.status),
        everyElement(PageTrainStatus.pending),
      );
      expect(controller.completedCount, 0);
      expect(runner.calls, hasLength(1));

      controller.dispose();
    });

    test('cerrar la pantalla durante el proceso no rompe el controlador', () async {
      final runner = _FakeRunner(blockFirst: true);
      final controller = PageTrainController(runner: runner);
      controller.addPages(_pages(2));

      final running = controller.process();
      while (runner.calls.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      controller.dispose();
      runner.release();
      await running;

      expect(controller.busy, isFalse);
      expect(controller.items, isEmpty);
      expect(controller.result, isNull);
    });
  });

  group('PageTrainFileStore', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('mednexo_page_train_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('borra solo las copias propias del tren', () async {
      final store = const PageTrainFileStore();
      final owned = File(p.join(tempDir.path, 'owned.jpg'));
      final external = File(p.join(tempDir.path, 'external.jpg'));
      await owned.writeAsBytes([1, 2, 3]);
      await external.writeAsBytes([1, 2, 3]);

      await store.discard(
        PageTrainPage(id: 'a', path: owned.path, name: 'owned.jpg'),
      );
      expect(await owned.exists(), isFalse);

      await store.discard(
        PageTrainPage(
          id: 'b',
          path: external.path,
          name: 'external.jpg',
          owned: false,
        ),
      );
      expect(await external.exists(), isTrue);
    });
  });
}
