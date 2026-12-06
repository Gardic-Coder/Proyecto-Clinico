import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mednexo/ai/local_ocr_service.dart';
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
  });
}
