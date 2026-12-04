import 'dart:io';
import 'dart:math' as math;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// Configuración de ejecución y preprocesado del OCR 100 % on-device.
class LocalOcrConfig {
  const LocalOcrConfig({
    this.maxDimensionPx = 2048,
    this.bakeOrientation = true,
    this.enhanceContrast = false,
    this.reconstructRowsByGeometry = true,
  });

  /// Límite superior de ancho/alto para mantener el consumo de RAM acotado
  /// en equipos Android de 4 GB (ADR 0004).
  final int maxDimensionPx;

  /// Normaliza la orientación EXIF antes de pasar la imagen a ML Kit.
  final bool bakeOrientation;

  /// Aplica escala de grises + realce suave de contraste (útil en hojas con
  /// iluminación irregular o tinta tenue).
  final bool enhanceContrast;

  /// Reconstruye filas usando coordenadas Y/X de las líneas detectadas para
  /// preservar la relación etiqueta-valor en tablas de laboratorio.
  final bool reconstructRowsByGeometry;
}

/// Línea de texto reconocida junto con su caja delimitadora en píxeles.
class LocalOcrLine {
  const LocalOcrLine({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.confidence,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double? confidence;

  double get height => math.max(1.0, bottom - top);
  double get centerY => (top + bottom) / 2.0;
}

/// Bloque de texto reconocido por ML Kit.
class LocalOcrBlock {
  const LocalOcrBlock({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.lines,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final List<LocalOcrLine> lines;
}

/// Respuesta cruda del motor OCR inyectable (ML Kit en Android/iOS o doble en tests).
class RawOcrOutput {
  const RawOcrOutput({
    required this.text,
    required this.blocks,
    this.engine = 'mlkit_latin_v2',
  });

  final String text;
  final List<LocalOcrBlock> blocks;
  final String engine;
}

/// Contrato del backend OCR para permitir pruebas deterministas en CI Linux.
typedef LocalOcrBackend = Future<RawOcrOutput> Function(String imagePath);

/// Resultado completo del pipeline OCR on-device con telemetría local.
class LocalOcrResult {
  const LocalOcrResult({
    required this.text,
    required this.rawText,
    required this.blocks,
    required this.lineCount,
    required this.preprocessMs,
    required this.ocrMs,
    required this.totalMs,
    required this.imageWidth,
    required this.imageHeight,
    required this.engine,
    this.avgLineConfidence,
  });

  final String text;
  final String rawText;
  final List<LocalOcrBlock> blocks;
  final int lineCount;
  final int preprocessMs;
  final int ocrMs;
  final int totalMs;
  final int imageWidth;
  final int imageHeight;
  final String engine;
  final double? avgLineConfidence;
}

/// Servicio OCR 100 % on-device sobre ML Kit Text Recognition (script Latin).
///
/// No realiza ninguna llamada de red ni almacena imágenes clínicas: cualquier
/// archivo temporal generado por el preprocesado se elimina en `finally`.
class LocalOcrService {
  LocalOcrService({this.backend});

  final LocalOcrBackend? backend;
  TextRecognizer? _recognizer;

  Future<RawOcrOutput> _runMlKit(String imagePath) async {
    _recognizer ??= TextRecognizer(script: TextRecognitionScript.latin);
    final inputImage = InputImage.fromFilePath(imagePath);
    final recognized = await _recognizer!.processImage(inputImage);

    final blocks = recognized.blocks
        .map(
          (b) => LocalOcrBlock(
            text: b.text,
            left: b.boundingBox.left,
            top: b.boundingBox.top,
            right: b.boundingBox.right,
            bottom: b.boundingBox.bottom,
            lines: b.lines
                .map(
                  (l) => LocalOcrLine(
                    text: l.text,
                    left: l.boundingBox.left,
                    top: l.boundingBox.top,
                    right: l.boundingBox.right,
                    bottom: l.boundingBox.bottom,
                    confidence: l.confidence,
                  ),
                )
                .toList(growable: false),
          ),
        )
        .toList(growable: false);

    return RawOcrOutput(
      text: recognized.text,
      blocks: blocks,
      engine: 'mlkit_latin_v2',
    );
  }

  /// Ejecuta preprocesado ligero opcional + OCR on-device sobre [imageFile].
  Future<LocalOcrResult> recognizeFile(
    File imageFile, {
    LocalOcrConfig config = const LocalOcrConfig(),
  }) async {
    if (!await imageFile.exists()) {
      throw ArgumentError.value(
        imageFile.path,
        'imageFile',
        'El archivo de imagen no existe.',
      );
    }

    final totalWatch = Stopwatch()..start();
    final prepWatch = Stopwatch()..start();

    File? tempProcessed;
    var targetPath = imageFile.path;
    var width = 0;
    var height = 0;

    try {
      final prepared = await _preprocessIfNeeded(imageFile, config);
      width = prepared.width;
      height = prepared.height;
      if (prepared.tempFile != null) {
        tempProcessed = prepared.tempFile;
        targetPath = prepared.tempFile!.path;
      }
      prepWatch.stop();

      final ocrWatch = Stopwatch()..start();
      final raw = await (backend ?? _runMlKit)(targetPath);
      ocrWatch.stop();
      totalWatch.stop();

      final allLines = <LocalOcrLine>[
        for (final block in raw.blocks) ...block.lines,
      ];

      final confidences = allLines
          .map((l) => l.confidence)
          .whereType<double>()
          .toList(growable: false);
      final avgConf = confidences.isEmpty
          ? null
          : confidences.reduce((a, b) => a + b) / confidences.length;

      final reconstructed =
          config.reconstructRowsByGeometry && allLines.isNotEmpty
              ? reconstructSpatialText(allLines)
              : raw.text;

      return LocalOcrResult(
        text: reconstructed.trim().isEmpty ? raw.text : reconstructed,
        rawText: raw.text,
        blocks: raw.blocks,
        lineCount: allLines.length,
        preprocessMs: prepWatch.elapsedMilliseconds,
        ocrMs: ocrWatch.elapsedMilliseconds,
        totalMs: totalWatch.elapsedMilliseconds,
        imageWidth: width,
        imageHeight: height,
        engine: raw.engine,
        avgLineConfidence: avgConf,
      );
    } finally {
      if (tempProcessed != null && await tempProcessed.exists()) {
        try {
          await tempProcessed.delete();
        } catch (_) {
          // Mejor esfuerzo al limpiar archivo temporal.
        }
      }
    }
  }

  Future<_PreparedImage> _preprocessIfNeeded(
    File source,
    LocalOcrConfig config,
  ) async {
    final bytes = await source.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return const _PreparedImage(width: 0, height: 0, tempFile: null);
    }

    var working = decoded;
    var modified = false;

    if (config.bakeOrientation && working.exif.imageIfd.hasOrientation) {
      final oriented = img.bakeOrientation(working);
      if (oriented.width != working.width ||
          oriented.height != working.height ||
          working.exif.imageIfd.orientation != 1) {
        working = oriented;
        modified = true;
      }
    }

    final longest = math.max(working.width, working.height);
    if (config.maxDimensionPx > 0 && longest > config.maxDimensionPx) {
      final scale = config.maxDimensionPx / longest;
      working = img.copyResize(
        working,
        width: math.max(1, (working.width * scale).round()),
        height: math.max(1, (working.height * scale).round()),
        interpolation: img.Interpolation.linear,
      );
      modified = true;
    }

    if (config.enhanceContrast) {
      working = img.grayscale(working);
      working = img.adjustColor(working, contrast: 1.25);
      modified = true;
    }

    if (!modified) {
      return _PreparedImage(
        width: working.width,
        height: working.height,
        tempFile: null,
      );
    }

    final tmpPath = p.join(
      Directory.systemTemp.path,
      'mednexo_ocr_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    final tmpFile = File(tmpPath);
    await tmpFile.writeAsBytes(img.encodeJpg(working, quality: 92), flush: true);

    return _PreparedImage(
      width: working.width,
      height: working.height,
      tempFile: tmpFile,
    );
  }

  /// Agrupa líneas por proximidad vertical (misma fila visual) y las ordena de
  /// izquierda a derecha, útil para tablas de laboratorio y encabezados en columnas.
  static String reconstructSpatialText(List<LocalOcrLine> lines) {
    final nonEmpty =
        lines.where((l) => l.text.trim().isNotEmpty).toList(growable: false);
    if (nonEmpty.isEmpty) return '';

    final heights = nonEmpty.map((l) => l.height).toList()..sort();
    final medianHeight = heights[heights.length ~/ 2];
    final rowTolerance = math.max(8.0, medianHeight * 0.6);

    final sorted = [...nonEmpty]..sort((a, b) {
        final dy = a.centerY.compareTo(b.centerY);
        if (dy != 0) return dy;
        return a.left.compareTo(b.left);
      });

    final rows = <List<LocalOcrLine>>[];
    final rowCenters = <double>[];

    for (final line in sorted) {
      var placed = false;
      for (var i = 0; i < rows.length; i++) {
        if ((line.centerY - rowCenters[i]).abs() <= rowTolerance) {
          rows[i].add(line);
          final sumY = rows[i].fold<double>(0.0, (acc, e) => acc + e.centerY);
          rowCenters[i] = sumY / rows[i].length;
          placed = true;
          break;
        }
      }
      if (!placed) {
        rows.add([line]);
        rowCenters.add(line.centerY);
      }
    }

    final buf = StringBuffer();
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i]..sort((a, b) => a.left.compareTo(b.left));
      final rowText = row.map((l) => l.text.trim()).join('    ');
      if (i > 0) buf.writeln();
      buf.write(rowText);
    }
    return buf.toString();
  }

  /// Libera los recursos nativos del reconocedor ML Kit.
  Future<void> dispose() async {
    final rec = _recognizer;
    _recognizer = null;
    if (rec != null) {
      await rec.close();
    }
  }
}

class _PreparedImage {
  const _PreparedImage({
    required this.width,
    required this.height,
    required this.tempFile,
  });

  final int width;
  final int height;
  final File? tempFile;
}
