import 'document_importer.dart';
import 'document_importer_factory_native.dart'
    if (dart.library.js_interop) 'document_importer_factory_web.dart' as impl;

DocumentImporter createDocumentImporter() => impl.createDocumentImporter();