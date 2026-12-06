import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'document_import_models.dart';

/// Extrae el texto de un `.docx` sin red y sin dependencias nativas.
///
/// Un `.docx` es un ZIP OOXML: se lee `word/document.xml` y se recorren los
/// párrafos (`w:p`) en orden, conservando tabuladores y saltos. Las tablas se
/// aplanan a texto por filas, que es lo que necesita el editor de notas.
class DocxTextExtractor {
  const DocxTextExtractor();

  static const _documentEntry = 'word/document.xml';

  ImportedDocumentPage extract(Uint8List bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0xD0 &&
        bytes[1] == 0xCF &&
        bytes[2] == 0x11 &&
        bytes[3] == 0xE0) {
      throw DocumentImportException.docxProtected;
    }

    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: true);
    } catch (_) {
      throw DocumentImportException.corruptDocx;
    }

    ArchiveFile? entry;
    for (final file in archive.files) {
      if (file.name == _documentEntry && file.isFile) {
        entry = file;
        break;
      }
    }
    if (entry == null) {
      throw DocumentImportException.corruptDocx;
    }

    final String xmlText;
    try {
      xmlText = utf8.decode(entry.content as List<int>, allowMalformed: true);
    } catch (_) {
      throw DocumentImportException.corruptDocx;
    }

    final XmlDocument document;
    try {
      document = XmlDocument.parse(xmlText);
    } catch (_) {
      throw DocumentImportException.corruptDocx;
    }

    final buffer = StringBuffer();
    for (final paragraph in document.descendants
        .whereType<XmlElement>()
        .where((e) => e.name.local == 'p')) {
      final paragraphStart = buffer.length;
      for (final node in paragraph.descendants.whereType<XmlElement>()) {
        switch (node.name.local) {
          case 't':
            buffer.write(node.innerText);
          case 'tab':
            buffer.write('\t');
          case 'br':
          case 'cr':
            buffer.write('\n');
        }
      }
      final added = buffer.length > paragraphStart;
      if (added) {
        buffer.write('\n');
      }
    }

    final text = _clean(buffer.toString());
    return ImportedDocumentPage(page: 0, text: text, usedOcr: false);
  }

  static String _clean(String raw) {
    return raw
        .replaceAll('\r\n', '\n')
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }
}
