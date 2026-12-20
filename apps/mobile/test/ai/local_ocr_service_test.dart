import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mednexo/ai/local_ocr_service.dart';
import 'package:mednexo/geometry/normalized_bbox.dart';
import 'package:path/path.dart' as p;

void main() {
  group('LocalOcrService', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('mednexo_ocr_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('reconstructSpatialText agrupa columnas desordenadas en filas legibles', () {
      // Simula salida típica de ML Kit en tablas de laboratorio donde el motor
      // agrupa primero toda la columna izquierda y luego la columna de valores.
      const lines = [
        LocalOcrLine(text: 'Hemoglobina', left: 20, top: 100, right: 180, bottom: 124),
        LocalOcrLine(text: 'Glicemia en ayunas', left: 20, top: 150, right: 240, bottom: 174),
        LocalOcrLine(text: '12.5', left: 320, top: 102, right: 370, bottom: 125),
        LocalOcrLine(text: 'g/dL', left: 420, top: 101, right: 470, bottom: 124),
        LocalOcrLine(text: '92', left: 320, top: 152, right: 350, bottom: 175),
        LocalOcrLine(text: 'mg/dL', left: 420, top: 151, right: 485, bottom: 174),
      ];

      final reconstructed = LocalOcrService.reconstructSpatialText(lines);
      final rows = reconstructed.split('\n');

      expect(rows, hasLength(2));
      expect(rows[0], 'Hemoglobina    12.5    g/dL');
      expect(rows[1], 'Glicemia en ayunas    92    mg/dL');
    });

    test('redimensiona imágenes grandes <= maxDimensionPx y borra el temporal', () async {
      final large = img.Image(width: 2600, height: 1300);
      img.fill(large, color: img.ColorRgb8(255, 255, 255));
      final sourceFile = File(p.join(tempDir.path, 'large_sheet.png'));
      await sourceFile.writeAsBytes(img.encodePng(large), flush: true);

      String? passedPath;
      final service = LocalOcrService(
        backend: (imagePath) async {
          passedPath = imagePath;
          expect(File(imagePath).existsSync(), isTrue);
          return const RawOcrOutput(
            text: 'Hemoglobina 12.5 g/dL',
            blocks: [
              LocalOcrBlock(
                text: 'Hemoglobina 12.5 g/dL',
                left: 10,
                top: 10,
                right: 200,
                bottom: 30,
                lines: [
                  LocalOcrLine(
                    text: 'Hemoglobina 12.5 g/dL',
                    left: 10,
                    top: 10,
                    right: 200,
                    bottom: 30,
                    confidence: 0.94,
                  ),
                ],
              ),
            ],
          );
        },
      );

      final result = await service.recognizeFile(
        sourceFile,
        config: const LocalOcrConfig(
          maxDimensionPx: 1024,
          enhanceContrast: true,
        ),
      );

      expect(result.imageWidth, 1024);
      expect(result.imageHeight, 512);
      expect(result.text, 'Hemoglobina 12.5 g/dL');
      expect(result.lineCount, 1);
      expect(result.avgLineConfidence, closeTo(0.94, 0.001));
      expect(result.preprocessMs, greaterThanOrEqualTo(0));
      expect(result.ocrMs, greaterThanOrEqualTo(0));
      expect(result.totalMs, greaterThanOrEqualTo(0));

      // El archivo temporal de preprocesado debe haberse borrado en `finally`.
      expect(passedPath, isNotNull);
      expect(passedPath, isNot(sourceFile.path));
      expect(File(passedPath!).existsSync(), isFalse);
    });

    test('elimina el archivo temporal incluso cuando el backend OCR falla', () async {
      final sample = img.Image(width: 800, height: 600);
      final sourceFile = File(p.join(tempDir.path, 'failing.png'));
      await sourceFile.writeAsBytes(img.encodePng(sample), flush: true);

      String? tempPathSeen;
      final service = LocalOcrService(
        backend: (imagePath) async {
          tempPathSeen = imagePath;
          throw StateError('Fallo simulado de ML Kit');
        },
      );

      await expectLater(
        () => service.recognizeFile(
          sourceFile,
          config: const LocalOcrConfig(enhanceContrast: true),
        ),
        throwsStateError,
      );

      expect(tempPathSeen, isNotNull);
      expect(File(tempPathSeen!).existsSync(), isFalse);
    });
    test('normaliza bbox por línea/bloque y adjunta la página', () async {
      final sample = img.Image(width: 1000, height: 500);
      img.fill(sample, color: img.ColorRgb8(255, 255, 255));
      final sourceFile = File(p.join(tempDir.path, 'page_3.png'));
      await sourceFile.writeAsBytes(img.encodePng(sample), flush: true);

      final service = LocalOcrService(
        backend: (_) async => const RawOcrOutput(
          text: 'Hemoglobina 12.5',
          blocks: [
            LocalOcrBlock(
              text: 'Hemoglobina 12.5',
              left: 100,
              top: 50,
              right: 300,
              bottom: 100,
              lines: [
                LocalOcrLine(
                  text: 'Hemoglobina',
                  left: 100,
                  top: 50,
                  right: 300,
                  bottom: 100,
                  confidence: 0.9,
                ),
              ],
            ),
          ],
        ),
      );

      final result = await service.recognizeFile(sourceFile, page: 3);

      expect(result.page, 3);
      expect(result.pageNumber, 4);
      expect(result.blocks.single.page, 3);
      expect(result.blocks.single.bbox, const NormalizedBBox(
        x: 0.1,
        y: 0.1,
        w: 0.2,
        h: 0.1,
      ));
      final line = result.blocks.single.lines.single;
      expect(line.page, 3);
      expect(line.bbox, const NormalizedBBox(x: 0.1, y: 0.1, w: 0.2, h: 0.1));

      final json = result.toJson();
      expect(json['page'], 3);
      expect(json['page_number'], 4);
      expect(json['lines'], hasLength(1));
      final lineJson = (json['lines'] as List).single as Map<String, dynamic>;
      expect(lineJson['page'], 3);
      expect(lineJson['bbox'], {'x': 0.1, 'y': 0.1, 'w': 0.2, 'h': 0.1});
      expect(lineJson['confidence'], 0.9);
      expect(lineJson.containsKey('path'), isFalse);
    });

    test('normalizeBBox recorta al rango 0..1 y rechaza cajas sin área', () {
      final clamped = LocalOcrService.normalizeBBox(
        left: -10,
        top: -5,
        right: 1200,
        bottom: 600,
        imageWidth: 1000,
        imageHeight: 500,
      );
      expect(clamped, const NormalizedBBox(x: 0, y: 0, w: 1, h: 1));

      expect(
        LocalOcrService.normalizeBBox(
          left: 10,
          top: 10,
          right: 10,
          bottom: 50,
          imageWidth: 1000,
          imageHeight: 500,
        ),
        isNull,
      );
      expect(
        LocalOcrService.normalizeBBox(
          left: 0,
          top: 0,
          right: 10,
          bottom: 10,
          imageWidth: 0,
          imageHeight: 500,
        ),
        isNull,
      );
    });

    test('recognizePages procesa 10 páginas en orden, con páginas y limpieza',
        () async {
      final files = <File>[];
      for (var i = 0; i < 10; i++) {
        final page = img.Image(width: 300, height: 200);
        img.fill(page, color: img.ColorRgb8(255, 255, 255));
        final file = File(p.join(tempDir.path, 'page_$i.png'));
        await file.writeAsBytes(img.encodePng(page), flush: true);
        files.add(file);
      }

      final seenPaths = <String>[];
      var active = 0;
      var maxActive = 0;
      final progress = <int>[];

      final service = LocalOcrService(
        backend: (imagePath) async {
          active++;
          maxActive = active > maxActive ? active : maxActive;
          seenPaths.add(imagePath);
          await Future<void>.delayed(const Duration(milliseconds: 1));
          active--;
          return const RawOcrOutput(
            text: 'linea',
            blocks: [
              LocalOcrBlock(
                text: 'linea',
                left: 0,
                top: 0,
                right: 150,
                bottom: 50,
                lines: [
                  LocalOcrLine(
                    text: 'linea',
                    left: 0,
                    top: 0,
                    right: 150,
                    bottom: 50,
                  ),
                ],
              ),
            ],
          );
        },
      );

      final results = await service.recognizePages(
        files,
        config: const LocalOcrConfig(maxDimensionPx: 150),
        firstPage: 5,
        onProgress: (completed, total) {
          expect(total, 10);
          progress.add(completed);
        },
      );

      expect(results, hasLength(10));
      expect(progress, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
      expect(maxActive, 1, reason: 'las páginas deben procesarse en serie');
      for (var i = 0; i < results.length; i++) {
        expect(results[i].page, 5 + i);
        expect(results[i].pageNumber, 6 + i);
        expect(results[i].imageWidth, 150);
        expect(results[i].imageHeight, 100);
        expect(results[i].lines.single.bbox, isNotNull);
        expect(results[i].lines.single.bbox!.isValid, isTrue);
      }
      expect(
        seenPaths.every((path) => !File(path).existsSync()),
        isTrue,
        reason: 'los temporales de preprocesado deben borrarse por página',
      );
    });

    test('recognizePages acepta lista vacía y rechaza trenes enormes', () async {
      final service = LocalOcrService(backend: (_) async => const RawOcrOutput(
            text: '',
            blocks: [],
          ));

      expect(await service.recognizePages(const []), isEmpty);

      final files = [
        for (var i = 0; i < 3; i++) File(p.join(tempDir.path, 'p$i.png')),
      ];
      await expectLater(
        () => service.recognizePages(files, maxPages: 2),
        throwsArgumentError,
      );
    });
  });
}
