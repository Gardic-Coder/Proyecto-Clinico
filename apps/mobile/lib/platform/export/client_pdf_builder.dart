import 'dart:convert';
import 'dart:typed_data';

import '../../templates/models/field_type.dart';
import 'document_section_entry.dart';

/// Generador PDF 1.4 A4 multipágina en Dart puro para exportación en cliente (PWA/Web).
///
/// Usa fuentes estándar Type1 (`Helvetica` / `Helvetica-Bold`) con `WinAnsiEncoding`
/// sin dependencias externas ni llamadas de red.
class ClientPdfBuilder {
  const ClientPdfBuilder._();

  static const double _pageWidth = 595;
  static const double _pageHeight = 842;
  static const double _marginX = 48;
  static const double _marginTop = 52;
  static const double _marginBottom = 48;

  static Uint8List buildPdfBytes({
    required String title,
    required String subtitle,
    required List<DocumentSectionEntry> sections,
  }) {
    final safeTitle = title.trim().isEmpty ? 'Nota clínica' : title.trim();
    final safeSubtitle = subtitle.trim();

    final pages = <StringBuffer>[StringBuffer()];
    var y = _pageHeight - _marginTop;

    void newPage() {
      pages.add(StringBuffer());
      y = _pageHeight - _marginTop;
    }

    StringBuffer current() => pages.last;

    void drawLine(double x1, double yPos, double x2, String rgb, double width) {
      current().writeln('q $rgb RG $width w $x1 $yPos m $x2 $yPos l S Q');
    }

    void drawRect(
      double x,
      double yBottom,
      double w,
      double h,
      String fillRgb,
      String strokeRgb,
    ) {
      current().writeln(
        'q $fillRgb rg $strokeRgb RG 0.6 w $x $yBottom $w $h re B Q',
      );
    }

    void drawTextLine(
      String text, {
      required double x,
      required double yPos,
      required String font,
      required double size,
      required String rgb,
    }) {
      final escaped = _escapePdfWinAnsi(text);
      current().writeln(
        'BT /$font $size Tf $rgb rg 1 0 0 1 $x $yPos Tm ($escaped) Tj ET',
      );
    }

    void drawWrapped(
      String text, {
      required double x,
      required double maxWidth,
      required String font,
      required double size,
      required String rgb,
      required double lineHeight,
      double extraBottom = 0,
    }) {
      final lines = _wrapText(text, maxWidth: maxWidth, fontSize: size);
      for (final line in lines) {
        if (y - lineHeight < _marginBottom) {
          newPage();
        }
        drawTextLine(
          line,
          x: x,
          yPos: y,
          font: font,
          size: size,
          rgb: rgb,
        );
        y -= lineHeight;
      }
      y -= extraBottom;
    }

    const contentWidth = _pageWidth - (_marginX * 2);

    // Título y subtítulo.
    drawWrapped(
      safeTitle,
      x: _marginX,
      maxWidth: contentWidth,
      font: 'F2',
      size: 18,
      rgb: '0.07 0.15 0.25',
      lineHeight: 22,
      extraBottom: 4,
    );
    if (safeSubtitle.isNotEmpty) {
      drawWrapped(
        safeSubtitle,
        x: _marginX,
        maxWidth: contentWidth,
        font: 'F1',
        size: 10.5,
        rgb: '0.35 0.40 0.46',
        lineHeight: 14,
        extraBottom: 8,
      );
    }
    drawLine(_marginX, y, _pageWidth - _marginX, '0.84 0.87 0.91', 1);
    y -= 18;

    String? lastGroup;
    for (final sec in sections) {
      final label = sec.label.trim();
      final body = sec.body.trim();
      if (label.isEmpty && body.isEmpty) continue;

      final group = sec.sectionTitle?.trim();
      if (group != null && group.isNotEmpty && group != lastGroup) {
        if (y - 36 < _marginBottom) newPage();
        drawWrapped(
          group.toUpperCase(),
          x: _marginX,
          maxWidth: contentWidth,
          font: 'F2',
          size: 11,
          rgb: '0.07 0.15 0.25',
          lineHeight: 15,
          extraBottom: 2,
        );
        drawLine(_marginX, y + 2, _pageWidth - _marginX, '0.06 0.38 0.99', 1.2);
        y -= 12;
        lastGroup = group;
      }

      if (y - 32 < _marginBottom) newPage();

      switch (sec.style) {
        case SectionStyle.table:
          const labelColW = 120.0;
          const gap = 12.0;
          final bodyColW = contentWidth - labelColW - gap - 16;
          final labelLines =
              _wrapText(label, maxWidth: labelColW, fontSize: 10);
          final bodyLines =
              _wrapText(body, maxWidth: bodyColW, fontSize: 10.5);
          final rowLines = labelLines.length > bodyLines.length
              ? labelLines.length
              : bodyLines.length;
          final boxH = (rowLines * 14.0) + 14.0;
          if (y - boxH < _marginBottom) newPage();
          drawRect(
            _marginX,
            y - boxH + 10,
            contentWidth,
            boxH,
            '0.97 0.98 0.99',
            '0.84 0.87 0.91',
          );
          var ly = y - 4;
          for (final l in labelLines) {
            drawTextLine(
              l,
              x: _marginX + 8,
              yPos: ly,
              font: 'F2',
              size: 10,
              rgb: '0.06 0.38 0.99',
            );
            ly -= 14;
          }
          var by = y - 4;
          for (final b in bodyLines) {
            drawTextLine(
              b,
              x: _marginX + 8 + labelColW + gap,
              yPos: by,
              font: 'F1',
              size: 10.5,
              rgb: '0.12 0.14 0.16',
            );
            by -= 14;
          }
          y -= boxH + 6;
          break;

        case SectionStyle.bullets:
          if (label.isNotEmpty) {
            drawWrapped(
              label,
              x: _marginX,
              maxWidth: contentWidth,
              font: 'F2',
              size: 11,
              rgb: '0.06 0.38 0.99',
              lineHeight: 15,
              extraBottom: 2,
            );
          }
          final bulletLines = body
              .split('\n')
              .map((l) => l.trim())
              .where((l) => l.isNotEmpty);
          for (final line in bulletLines) {
            drawWrapped(
              '•  $line',
              x: _marginX + 10,
              maxWidth: contentWidth - 10,
              font: 'F1',
              size: 11,
              rgb: '0.12 0.14 0.16',
              lineHeight: 15,
              extraBottom: 2,
            );
          }
          y -= 8;
          break;

        case SectionStyle.narrative:
          if (label.isNotEmpty) {
            drawWrapped(
              label.toUpperCase(),
              x: _marginX,
              maxWidth: contentWidth,
              font: 'F2',
              size: 10.5,
              rgb: '0.06 0.38 0.99',
              lineHeight: 14,
              extraBottom: 2,
            );
          }
          if (body.isNotEmpty) {
            drawWrapped(
              body,
              x: _marginX,
              maxWidth: contentWidth,
              font: 'F1',
              size: 11,
              rgb: '0.12 0.14 0.16',
              lineHeight: 15.5,
              extraBottom: 10,
            );
          }
          break;
      }
    }

    // Añadir pie de página en cada página.
    for (var i = 0; i < pages.length; i++) {
      final escaped = _escapePdfWinAnsi('MedNexo · Página ${i + 1}');
      pages[i].writeln(
        'BT /F1 9 Tf 0.51 0.55 0.60 rg 1 0 0 1 $_marginX 24 Tm ($escaped) Tj ET',
      );
    }

    return _assemblePdf(pages.map((b) => b.toString()).toList(growable: false));
  }

  static List<String> _wrapText(
    String text, {
    required double maxWidth,
    required double fontSize,
  }) {
    final approxCharWidth = fontSize * 0.52;
    final maxChars = (maxWidth / approxCharWidth).floor().clamp(12, 200);
    final result = <String>[];
    for (final rawLine in text.split('\n')) {
      final trimmed = rawLine.trimRight();
      if (trimmed.isEmpty) {
        result.add('');
        continue;
      }
      var remaining = trimmed;
      while (remaining.length > maxChars) {
        var cut = remaining.lastIndexOf(' ', maxChars);
        if (cut <= 0) cut = maxChars;
        result.add(remaining.substring(0, cut).trimRight());
        remaining = remaining.substring(cut).trimLeft();
      }
      if (remaining.isNotEmpty) {
        result.add(remaining);
      }
    }
    return result;
  }

  static String _escapePdfWinAnsi(String input) {
    final out = StringBuffer();
    for (final rune in input.runes) {
      switch (rune) {
        case 0x28: // (
          out.write(r'\(');
          break;
        case 0x29: // )
          out.write(r'\)');
          break;
        case 0x5C: // \
          out.write(r'\\');
          break;
        case 0x2022: // • bullet -> \225 en WinAnsi
          out.write(r'\225');
          break;
        case 0x2014: // — em dash -> \227 en WinAnsi
        case 0x2013: // – en dash -> \226 en WinAnsi
          out.write('-');
          break;
        default:
          if (rune >= 0x20 && rune <= 0x7E) {
            out.writeCharCode(rune);
          } else if (rune >= 0xA0 && rune <= 0xFF) {
            final octal = rune.toRadixString(8).padLeft(3, '0');
            out.write('\\$octal');
          } else {
            out.write('?');
          }
      }
    }
    return out.toString();
  }

  static Uint8List _assemblePdf(List<String> pageStreams) {
    // Objetos:
    // 1: Catalog
    // 2: Pages
    // 3: Font F1 (Helvetica)
    // 4: Font F2 (Helvetica-Bold)
    // 5..4+2*N: pares (Page, ContentStream)
    final objects = <String>[];
    objects.add('<< /Type /Catalog /Pages 2 0 R >>');

    final pageIds = <int>[];
    for (var i = 0; i < pageStreams.length; i++) {
      pageIds.add(5 + (i * 2));
    }
    final kids = pageIds.map((id) => '$id 0 R').join(' ');
    objects.add(
      '<< /Type /Pages /Kids [$kids] /Count ${pageStreams.length} >>',
    );
    objects.add(
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>',
    );
    objects.add(
      '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>',
    );

    for (var i = 0; i < pageStreams.length; i++) {
      final pageId = 5 + (i * 2);
      final contentId = pageId + 1;
      final stream = pageStreams[i];
      objects.add(
        '<< /Type /Page /Parent 2 0 R '
        '/MediaBox [0 0 ${_pageWidth.toInt()} ${_pageHeight.toInt()}] '
        '/Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> '
        '/Contents $contentId 0 R >>',
      );
      objects.add(
        '<< /Length ${stream.length} >>\nstream\n${stream}endstream',
      );
    }

    final out = BytesBuilder();
    void writeAscii(String s) => out.add(latin1.encode(s));

    writeAscii('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n');
    final offsets = <int>[0];
    for (var i = 0; i < objects.length; i++) {
      offsets.add(out.length);
      writeAscii('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
    }

    final xrefOffset = out.length;
    writeAscii('xref\n0 ${objects.length + 1}\n');
    writeAscii('0000000000 65535 f \n');
    for (var i = 1; i < offsets.length; i++) {
      final off = offsets[i].toString().padLeft(10, '0');
      writeAscii('$off 00000 n \n');
    }
    writeAscii(
      'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
      'startxref\n$xrefOffset\n%%EOF\n',
    );
    return out.toBytes();
  }
}
