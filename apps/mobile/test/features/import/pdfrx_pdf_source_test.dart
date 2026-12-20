import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/features/import/document_import_models.dart';
import 'package:mednexo/features/import/document_importer.dart';
import 'package:mednexo/features/import/pdfrx_pdf_source.dart';
import 'package:pdfrx/pdfrx.dart';

class _FixedOcr implements PdfPageOcr {
  _FixedOcr(this.text);

  final String text;
  final pages = <int>[];

  @override
  Future<String> recognize(Uint8List imageBytes, {required int page}) async {
    pages.add(page);
    return text;
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pdfrx extrae texto y renderiza un PDF escaneado', () async {
    Pdfrx.cacheDirectoryPath ??= Directory.systemTemp.path;
    final pdfium = _findPdfium();
    if (pdfium == null) {
      markTestSkipped(
        'PDFium no está compilado para flutter test; se valida en dispositivo.',
      );
      return;
    }
    Pdfrx.pdfiumModulePath = pdfium;
    final factory = const PdfrxPdfSourceFactory();

    final textSource = await factory.open(
      await File('test/fixtures/import/sample.pdf').readAsBytes(),
    );
    try {
      expect(textSource.pageCount, 1);
      final text = await textSource.readText(0);
      expect(text, contains('Historia clínica'));
      expect(text, contains('María Fernanda Rojas Peña'));
    } finally {
      await textSource.close();
    }

    final scannedSource = await factory.open(
      await File('test/fixtures/import/scanned.pdf').readAsBytes(),
    );
    try {
      expect(scannedSource.pageCount, 1);
      expect((await scannedSource.readText(0)).trim(), isEmpty);
      final jpeg = await scannedSource.renderJpeg(0);
      expect(jpeg.length, greaterThan(100));
      expect(jpeg[0], 0xFF);
      expect(jpeg[1], 0xD8);
    } finally {
      await scannedSource.close();
    }
  });

  test('importa un PDF real y deriva el escaneado al OCR inyectado', () async {
    final pdfium = _findPdfium();
    if (pdfium == null) {
      markTestSkipped('PDFium no está compilado para flutter test.');
      return;
    }
    Pdfrx.cacheDirectoryPath ??= Directory.systemTemp.path;
    Pdfrx.pdfiumModulePath = pdfium;

    final ocr = _FixedOcr('Texto OCR simulado');
    final importer = DocumentImporter(
      pdfSourceFactory: const PdfrxPdfSourceFactory(),
      pdfOcr: ocr,
    );

    final text = await importer.importDocument(
      fileName: 'sample.pdf',
      bytes: await File('test/fixtures/import/sample.pdf').readAsBytes(),
    );
    expect(text.usedOcr, isFalse);
    expect(text.text, contains('Hemoglobina'));

    final scanned = await importer.importDocument(
      fileName: 'scanned.pdf',
      bytes: await File('test/fixtures/import/scanned.pdf').readAsBytes(),
    );
    expect(scanned.usedOcr, isTrue);
    expect(scanned.text, 'Texto OCR simulado');
    expect(ocr.pages, [0]);
  });
}

String? _findPdfium() {
  final root = Directory('.dart_tool/hooks_runner/shared/pdfium_dart/build');
  if (!root.existsSync()) return null;
  for (final entity in root.listSync(recursive: true)) {
    if (entity is File &&
        entity.path.endsWith('libpdfium.so') &&
        entity.path.contains('linux-x64')) {
      return entity.path;
    }
  }
  return null;
}
