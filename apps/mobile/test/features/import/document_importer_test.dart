import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/features/import/document_import_models.dart';
import 'package:mednexo/features/import/document_importer.dart';
import 'package:mednexo/features/import/pdf_source.dart';

class _FakePdfSource implements PdfSource {
  _FakePdfSource({
    required this.texts,
    this.rendered,
  });

  final List<String> texts;
  final Uint8List? rendered;
  final renderedPages = <int>[];
  var closed = false;

  @override
  int get pageCount => texts.length;

  @override
  Future<String> readText(int page) async => texts[page];

  @override
  Future<Uint8List> renderJpeg(int page, {int maxDimensionPx = 2048}) async {
    renderedPages.add(page);
    if (rendered == null) {
      throw StateError('sin imagen');
    }
    return rendered!;
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _FakeFactory implements PdfSourceFactory {
  _FakeFactory(this.source, {this.error});

  final PdfSource source;
  final Exception? error;
  var opened = 0;

  @override
  Future<PdfSource> open(Uint8List bytes) async {
    opened++;
    if (error != null) throw error!;
    return source;
  }
}

class _FakeOcr implements PdfPageOcr {
  _FakeOcr(this.texts);

  final List<String> texts;
  final pages = <int>[];
  var disposed = false;

  @override
  Future<String> recognize(Uint8List imageBytes, {required int page}) async {
    pages.add(page);
    return texts[page];
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

Future<Uint8List> _fixture(String name) async =>
    File('test/fixtures/import/$name').readAsBytes();

void main() {
  group('DocumentImporter', () {
    test('importa un .docx real conservando párrafos y tablas', () async {
      final importer = DocumentImporter();
      final document = await importer.importDocument(
        fileName: 'sample.docx',
        bytes: await _fixture('sample.docx'),
      );

      expect(document.format, DocumentImportFormat.docx);
      expect(document.pageCount, 1);
      expect(document.usedOcr, isFalse);
      expect(document.text, contains('Historia clínica'));
      expect(document.text, contains('María Fernanda Rojas Peña'));
      expect(document.text, contains('Hemoglobina'));
      expect(document.text, contains('13.2 g/dL'));
    });

    test('muestra un error accionable para .doc legacy', () async {
      final importer = DocumentImporter();
      await expectLater(
        () => importer.importDocument(
          fileName: 'viejo.doc',
          bytes: Uint8List.fromList([1, 2, 3]),
        ),
        throwsA(isA<DocumentImportException>().having(
          (e) => e.code,
          'code',
          'legacy_doc',
        )),
      );
    });

    test('rechaza archivos demasiado grandes y corruptos', () async {
      final importer = DocumentImporter(maxBytes: 8);
      await expectLater(
        () => importer.importDocument(
          fileName: 'x.pdf',
          bytes: Uint8List(9),
        ),
        throwsA(isA<DocumentImportException>().having(
          (e) => e.code,
          'code',
          'too_large',
        )),
      );

      final corrupt = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 1, 2, 3]);
      await expectLater(
        () => importer.importDocument(fileName: 'x.docx', bytes: corrupt),
        throwsA(isA<DocumentImportException>().having(
          (e) => e.code,
          'code',
          'corrupt_docx',
        )),
      );
    });

    test('detecta .docx cifrado (contenedor OLE)', () async {
      final importer = DocumentImporter();
      final ole = Uint8List.fromList([
        0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1,
      ]);
      await expectLater(
        () => importer.importDocument(fileName: 'protegido.docx', bytes: ole),
        throwsA(isA<DocumentImportException>().having(
          (e) => e.code,
          'code',
          'docx_protected',
        )),
      );
    });

    test('PDF de texto usa la capa nativa sin OCR y conserva orden', () async {
      final source = _FakePdfSource(
        texts: ['Primera página con texto', 'Segunda página con texto'],
      );
      final ocr = _FakeOcr(['no', 'no']);
      final importer = DocumentImporter(
        pdfSourceFactory: _FakeFactory(source),
        pdfOcr: ocr,
      );

      final document = await importer.importDocument(
        fileName: 'texto.pdf',
        bytes: await _fixture('sample.pdf'),
      );

      expect(document.format, DocumentImportFormat.pdf);
      expect(document.usedOcr, isFalse);
      expect(document.pages.map((p) => p.page), [0, 1]);
      expect(document.pages.first.text, 'Primera página con texto');
      expect(source.renderedPages, isEmpty);
      expect(ocr.pages, isEmpty);
      expect(document.text,
          'Primera página con texto\n\nSegunda página con texto');
      expect(source.closed, isTrue);
    });

    test('PDF escaneado cae a OCR página a página y conserva orden', () async {
      final source = _FakePdfSource(
        texts: ['', ''],
        rendered: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
      );
      final ocr = _FakeOcr(['OCR página uno', 'OCR página dos']);
      final progress = <int>[];
      final importer = DocumentImporter(
        pdfSourceFactory: _FakeFactory(source),
        pdfOcr: ocr,
      );

      final document = await importer.importDocument(
        fileName: 'escaneado.pdf',
        bytes: await _fixture('scanned.pdf'),
        onProgress: (done, _) => progress.add(done),
      );

      expect(document.usedOcr, isTrue);
      expect(document.pages.map((p) => p.usedOcr), [true, true]);
      expect(document.text, 'OCR página uno\n\nOCR página dos');
      expect(source.renderedPages, [0, 1]);
      expect(ocr.pages, [0, 1]);
      expect(progress, [1, 2]);
      expect(source.closed, isTrue);
    });

    test('mezcla texto nativo y OCR en el mismo PDF', () async {
      final source = _FakePdfSource(
        texts: ['Texto nativo suficiente', ''],
        rendered: Uint8List.fromList([1, 2, 3]),
      );
      final ocr = _FakeOcr(['no', 'Texto por OCR']);
      final importer = DocumentImporter(
        pdfSourceFactory: _FakeFactory(source),
        pdfOcr: ocr,
      );

      final document = await importer.importDocument(
        fileName: 'mixto.pdf',
        bytes: await _fixture('sample.pdf'),
      );

      expect(document.pages.first.usedOcr, isFalse);
      expect(document.pages.last.usedOcr, isTrue);
      expect(source.renderedPages, [1]);
      expect(ocr.pages, [1]);
    });

    test('cancelar detiene el tren y cierra el PDF sin resultado', () async {
      final source = _FakePdfSource(
        texts: ['Uno con texto', 'Dos con texto', 'Tres con texto'],
      );
      final importer = DocumentImporter(
        pdfSourceFactory: _FakeFactory(source),
        pdfOcr: _FakeOcr(const []),
      );
      var cancelled = false;
      final bytes = await _fixture('sample.pdf');

      await expectLater(
        () => importer.importDocument(
          fileName: 'tres.pdf',
          bytes: bytes,
          isCancelled: () => cancelled,
          onProgress: (done, _) {
            if (done == 1) cancelled = true;
          },
        ),
        throwsA(isA<DocumentImportCancelled>()),
      );
      expect(source.closed, isTrue);
    });

    test('PDF protegido y OCR vacío producen errores accionables', () async {
      final importer = DocumentImporter(
        pdfSourceFactory: _FakeFactory(
          _FakePdfSource(texts: const []),
          error: DocumentImportException.pdfProtected,
        ),
        pdfOcr: _FakeOcr(const []),
      );
      final protectedBytes = await _fixture('sample.pdf');
      await expectLater(
        () => importer.importDocument(
          fileName: 'protegido.pdf',
          bytes: protectedBytes,
        ),
        throwsA(isA<DocumentImportException>().having(
          (e) => e.code,
          'code',
          'pdf_protected',
        )),
      );

      final ocrFail = DocumentImporter(
        pdfSourceFactory: _FakeFactory(
          _FakePdfSource(
            texts: [''],
            rendered: Uint8List.fromList([1, 2, 3]),
          ),
        ),
        pdfOcr: _FakeOcr(['']),
      );
      final scannedBytes = await _fixture('scanned.pdf');
      await expectLater(
        () => ocrFail.importDocument(
          fileName: 'vacio.pdf',
          bytes: scannedBytes,
        ),
        throwsA(isA<DocumentImportException>().having(
          (e) => e.code,
          'code',
          'ocr_failed',
        )),
      );
    });
  });
}
