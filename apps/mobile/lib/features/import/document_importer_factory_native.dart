import 'document_importer.dart';
import 'local_pdf_ocr.dart';
import 'pdfrx_pdf_source.dart';

DocumentImporter createDocumentImporter() => DocumentImporter(
      pdfSourceFactory: const PdfrxPdfSourceFactory(),
      pdfOcr: LocalPdfPageOcr(),
    );
