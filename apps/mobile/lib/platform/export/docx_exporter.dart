import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../../templates/models/field_type.dart';
import 'document_section_entry.dart';
import 'export_transport.dart';

/// Exportador offline de notas clínicas a formato `.docx` (OOXML) en Dart puro.
///
/// Funciona sin red en Android (compartir vía `FileProvider`) y en Web/PWA
/// (descarga directa en cliente sin caché de PHI).
class DocxExporter {
  const DocxExporter._();

  static const String mimeType =
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document';

  static bool get isSupported => isAndroidNative || isWebExport;

  /// Genera los bytes de un archivo `.docx` válido respetando el orden de
  /// secciones y estilos de la plantilla (`narrative`, `bullets`, `table`).
  static Uint8List buildDocxBytes({
    required String title,
    required String subtitle,
    required List<DocumentSectionEntry> sections,
  }) {
    final safeTitle = title.trim().isEmpty ? 'Nota clínica' : title.trim();
    final safeSubtitle = subtitle.trim();

    final archive = Archive()
      ..addFile(_utf8File('[Content_Types].xml', _buildContentTypesXml()))
      ..addFile(_utf8File('_rels/.rels', _buildRootRelsXml()))
      ..addFile(
        _utf8File('word/_rels/document.xml.rels', _buildDocumentRelsXml()),
      )
      ..addFile(_utf8File('word/styles.xml', _buildStylesXml()))
      ..addFile(
        _utf8File(
          'word/document.xml',
          _buildDocumentXml(
            title: safeTitle,
            subtitle: safeSubtitle,
            sections: sections,
          ),
        ),
      );

    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  /// Genera el `.docx` y lo comparte (Android) o descarga (Web/PWA).
  static Future<String?> exportAndShare({
    required String title,
    required String subtitle,
    required List<DocumentSectionEntry> sections,
    required String fileName,
  }) async {
    if (!isSupported) {
      throw UnsupportedError(
        'La exportación a DOCX está disponible en Android y en la PWA.',
      );
    }
    final normalizedName = _sanitizeFileName(fileName, '.docx');
    final bytes = buildDocxBytes(
      title: title,
      subtitle: subtitle,
      sections: sections,
    );
    return shareOrDownloadBytes(
      bytes: bytes,
      fileName: normalizedName,
      mimeType: mimeType,
      title: title,
      chooserTitle: 'Exportar nota en DOCX',
    );
  }

  static ArchiveFile _utf8File(String name, String content) {
    final bytes = utf8.encode(content);
    return ArchiveFile(name, bytes.length, bytes);
  }

  static String _sanitizeFileName(String raw, String ext) {
    final trimmed = raw.trim().isEmpty ? 'nota_clinica$ext' : raw.trim();
    final withExt = trimmed.toLowerCase().endsWith(ext) ? trimmed : '$trimmed$ext';
    return withExt.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  }

  static String _buildContentTypesXml() {
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
    builder.element(
      'Types',
      attributes: {
        'xmlns': 'http://schemas.openxmlformats.org/package/2006/content-types',
      },
      nest: () {
        builder.element(
          'Default',
          attributes: {
            'Extension': 'rels',
            'ContentType':
                'application/vnd.openxmlformats-package.relationships+xml',
          },
        );
        builder.element(
          'Default',
          attributes: {'Extension': 'xml', 'ContentType': 'application/xml'},
        );
        builder.element(
          'Override',
          attributes: {
            'PartName': '/word/document.xml',
            'ContentType':
                'application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml',
          },
        );
        builder.element(
          'Override',
          attributes: {
            'PartName': '/word/styles.xml',
            'ContentType':
                'application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml',
          },
        );
      },
    );
    return builder.buildDocument().toXmlString();
  }

  static String _buildRootRelsXml() {
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
    builder.element(
      'Relationships',
      attributes: {
        'xmlns': 'http://schemas.openxmlformats.org/package/2006/relationships',
      },
      nest: () {
        builder.element(
          'Relationship',
          attributes: {
            'Id': 'rId1',
            'Type':
                'http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument',
            'Target': 'word/document.xml',
          },
        );
      },
    );
    return builder.buildDocument().toXmlString();
  }

  static String _buildDocumentRelsXml() {
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
    builder.element(
      'Relationships',
      attributes: {
        'xmlns': 'http://schemas.openxmlformats.org/package/2006/relationships',
      },
      nest: () {
        builder.element(
          'Relationship',
          attributes: {
            'Id': 'rId1',
            'Type':
                'http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles',
            'Target': 'styles.xml',
          },
        );
      },
    );
    return builder.buildDocument().toXmlString();
  }

  static String _buildStylesXml() {
    const wNs = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
    builder.element(
      'w:styles',
      attributes: {'xmlns:w': wNs},
      nest: () {
        builder.element(
          'w:docDefaults',
          nest: () {
            builder.element(
              'w:rPrDefault',
              nest: () {
                builder.element(
                  'w:rPr',
                  nest: () {
                    builder.element(
                      'w:rFonts',
                      attributes: {
                        'w:ascii': 'Calibri',
                        'w:hAnsi': 'Calibri',
                        'w:cs': 'Calibri',
                      },
                    );
                    builder.element('w:sz', attributes: {'w:val': '22'});
                    builder.element('w:szCs', attributes: {'w:val': '22'});
                    builder.element('w:color', attributes: {'w:val': '1E232A'});
                  },
                );
              },
            );
          },
        );
        _addParagraphStyle(
          builder,
          styleId: 'Normal',
          name: 'Normal',
          fontSizeHalfPt: '22',
          colorHex: '1E232A',
          isDefault: true,
        );
        _addParagraphStyle(
          builder,
          styleId: 'DocTitle',
          name: 'DocTitle',
          fontSizeHalfPt: '36',
          colorHex: '12263F',
          bold: true,
          spaceAfter: '80',
        );
        _addParagraphStyle(
          builder,
          styleId: 'DocSubtitle',
          name: 'DocSubtitle',
          fontSizeHalfPt: '20',
          colorHex: '5A6676',
          spaceAfter: '160',
        );
        _addParagraphStyle(
          builder,
          styleId: 'SectionGroup',
          name: 'SectionGroup',
          fontSizeHalfPt: '24',
          colorHex: '12263F',
          bold: true,
          spaceBefore: '180',
          spaceAfter: '100',
        );
        _addParagraphStyle(
          builder,
          styleId: 'FieldLabel',
          name: 'FieldLabel',
          fontSizeHalfPt: '21',
          colorHex: '0F62FE',
          bold: true,
          spaceBefore: '100',
          spaceAfter: '40',
        );
      },
    );
    return builder.buildDocument().toXmlString();
  }

  static void _addParagraphStyle(
    XmlBuilder builder, {
    required String styleId,
    required String name,
    required String fontSizeHalfPt,
    required String colorHex,
    bool bold = false,
    bool isDefault = false,
    String? spaceBefore,
    String? spaceAfter,
  }) {
    builder.element(
      'w:style',
      attributes: {
        'w:type': 'paragraph',
        'w:styleId': styleId,
        if (isDefault) 'w:default': '1',
      },
      nest: () {
        builder.element('w:name', attributes: {'w:val': name});
        builder.element(
          'w:pPr',
          nest: () {
            if (spaceBefore != null || spaceAfter != null) {
              builder.element(
                'w:spacing',
                attributes: {
                  'w:before': ?spaceBefore,
                  'w:after': ?spaceAfter,
                  'w:line': '276',
                  'w:lineRule': 'auto',
                },
              );
            }
          },
        );
        builder.element(
          'w:rPr',
          nest: () {
            if (bold) builder.element('w:b');
            builder.element('w:color', attributes: {'w:val': colorHex});
            builder.element('w:sz', attributes: {'w:val': fontSizeHalfPt});
            builder.element('w:szCs', attributes: {'w:val': fontSizeHalfPt});
          },
        );
      },
    );
  }

  static String _buildDocumentXml({
    required String title,
    required String subtitle,
    required List<DocumentSectionEntry> sections,
  }) {
    const wNs = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
    builder.element(
      'w:document',
      attributes: {'xmlns:w': wNs},
      nest: () {
        builder.element(
          'w:body',
          nest: () {
            _writeParagraph(builder, title, styleId: 'DocTitle');
            if (subtitle.isNotEmpty) {
              _writeParagraph(builder, subtitle, styleId: 'DocSubtitle');
            }
            _writeDividerParagraph(builder);

            String? lastGroup;
            for (final entry in sections) {
              final label = entry.label.trim();
              final body = entry.body.trim();
              if (label.isEmpty && body.isEmpty) continue;

              final group = entry.sectionTitle?.trim();
              if (group != null && group.isNotEmpty && group != lastGroup) {
                _writeGroupHeader(builder, group.toUpperCase());
                lastGroup = group;
              }

              switch (entry.style) {
                case SectionStyle.table:
                  _writeTableRow(builder, label: label, body: body);
                  break;
                case SectionStyle.bullets:
                  if (label.isNotEmpty) {
                    _writeParagraph(builder, label, styleId: 'FieldLabel');
                  }
                  final lines = body
                      .split('\n')
                      .map((l) => l.trim())
                      .where((l) => l.isNotEmpty);
                  for (final line in lines) {
                    _writeParagraph(builder, '•  $line', indentLeft: '360');
                  }
                  break;
                case SectionStyle.narrative:
                  if (label.isNotEmpty) {
                    _writeParagraph(
                      builder,
                      label.toUpperCase(),
                      styleId: 'FieldLabel',
                    );
                  }
                  if (body.isNotEmpty) {
                    for (final line in body.split('\n')) {
                      _writeParagraph(builder, line.trimRight());
                    }
                  }
                  break;
              }
            }

            // Configuración de página A4 (11906 x 16838 twips) y márgenes 2 cm.
            builder.element(
              'w:sectPr',
              nest: () {
                builder.element(
                  'w:pgSz',
                  attributes: {'w:w': '11906', 'w:h': '16838'},
                );
                builder.element(
                  'w:pgMar',
                  attributes: {
                    'w:top': '1134',
                    'w:right': '1134',
                    'w:bottom': '1134',
                    'w:left': '1134',
                    'w:header': '708',
                    'w:footer': '708',
                    'w:gutter': '0',
                  },
                );
              },
            );
          },
        );
      },
    );
    return builder.buildDocument().toXmlString();
  }

  static void _writeParagraph(
    XmlBuilder builder,
    String text, {
    String? styleId,
    String? indentLeft,
    bool bold = false,
    String? colorHex,
  }) {
    builder.element(
      'w:p',
      nest: () {
        if (styleId != null || indentLeft != null) {
          builder.element(
            'w:pPr',
            nest: () {
              if (styleId != null) {
                builder.element('w:pStyle', attributes: {'w:val': styleId});
              }
              if (indentLeft != null) {
                builder.element('w:ind', attributes: {'w:left': indentLeft});
              }
            },
          );
        }
        builder.element(
          'w:r',
          nest: () {
            if (bold || colorHex != null) {
              builder.element(
                'w:rPr',
                nest: () {
                  if (bold) builder.element('w:b');
                  if (colorHex != null) {
                    builder.element('w:color', attributes: {'w:val': colorHex});
                  }
                },
              );
            }
            builder.element(
              'w:t',
              attributes: {'xml:space': 'preserve'},
              nest: text,
            );
          },
        );
      },
    );
  }

  static void _writeDividerParagraph(XmlBuilder builder) {
    builder.element(
      'w:p',
      nest: () {
        builder.element(
          'w:pPr',
          nest: () {
            builder.element(
              'w:pBdr',
              nest: () {
                builder.element(
                  'w:bottom',
                  attributes: {
                    'w:val': 'single',
                    'w:sz': '6',
                    'w:space': '4',
                    'w:color': 'D7DEE8',
                  },
                );
              },
            );
            builder.element('w:spacing', attributes: {'w:after': '160'});
          },
        );
      },
    );
  }

  static void _writeGroupHeader(XmlBuilder builder, String title) {
    builder.element(
      'w:p',
      nest: () {
        builder.element(
          'w:pPr',
          nest: () {
            builder.element('w:pStyle', attributes: {'w:val': 'SectionGroup'});
            builder.element('w:keepNext');
            builder.element(
              'w:pBdr',
              nest: () {
                builder.element(
                  'w:bottom',
                  attributes: {
                    'w:val': 'single',
                    'w:sz': '8',
                    'w:space': '4',
                    'w:color': '0F62FE',
                  },
                );
              },
            );
          },
        );
        builder.element(
          'w:r',
          nest: () {
            builder.element(
              'w:t',
              attributes: {'xml:space': 'preserve'},
              nest: title,
            );
          },
        );
      },
    );
  }

  static void _writeTableRow(
    XmlBuilder builder, {
    required String label,
    required String body,
  }) {
    builder.element(
      'w:tbl',
      nest: () {
        builder.element(
          'w:tblPr',
          nest: () {
            builder.element(
              'w:tblW',
              attributes: {'w:w': '9638', 'w:type': 'dxa'},
            );
            builder.element(
              'w:tblBorders',
              nest: () {
                for (final side in [
                  'top',
                  'left',
                  'bottom',
                  'right',
                  'insideH',
                  'insideV',
                ]) {
                  builder.element(
                    'w:$side',
                    attributes: {
                      'w:val': 'single',
                      'w:sz': '4',
                      'w:space': '0',
                      'w:color': 'D7DEE8',
                    },
                  );
                }
              },
            );
          },
        );
        builder.element(
          'w:tr',
          nest: () {
            _writeTableCell(
              builder,
              widthDxa: '2800',
              text: label,
              bold: true,
              colorHex: '0F62FE',
              fillHex: 'F7F9FC',
            );
            _writeTableCell(
              builder,
              widthDxa: '6838',
              text: body,
              fillHex: 'FFFFFF',
            );
          },
        );
      },
    );
    // Pequeño espaciado entre filas/bloques en Word.
    builder.element(
      'w:p',
      nest: () {
        builder.element(
          'w:pPr',
          nest: () {
            builder.element('w:spacing', attributes: {'w:after': '60'});
          },
        );
      },
    );
  }

  static void _writeTableCell(
    XmlBuilder builder, {
    required String widthDxa,
    required String text,
    required String fillHex,
    bool bold = false,
    String? colorHex,
  }) {
    builder.element(
      'w:tc',
      nest: () {
        builder.element(
          'w:tcPr',
          nest: () {
            builder.element(
              'w:tcW',
              attributes: {'w:w': widthDxa, 'w:type': 'dxa'},
            );
            builder.element(
              'w:shd',
              attributes: {'w:val': 'clear', 'w:color': 'auto', 'w:fill': fillHex},
            );
          },
        );
        for (final line in text.split('\n')) {
          _writeParagraph(
            builder,
            line.trimRight(),
            bold: bold,
            colorHex: colorHex,
          );
        }
      },
    );
  }
}
