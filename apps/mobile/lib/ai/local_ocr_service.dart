import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../geometry/normalized_bbox.dart';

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
///
/// Tras el pipeline, [bbox] contiene la misma caja normalizada 0..1 respecto a
/// la imagen procesada y [page] el índice de página (0-based) del tren de fotos.
class LocalOcrLine {
  const LocalOcrLine({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.confidence,
    this.page = 0,
    this.bbox,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double? confidence;
  final int page;
  final NormalizedBBox? bbox;

  double get height => math.max(1.0, bottom - top);
  double get centerY => (top + bottom) / 2.0;

  LocalOcrLine copyWith({
    int? page,
    NormalizedBBox? bbox,
  }) =>
      LocalOcrLine(
        text: text,
        left: left,
        top: top,
        right: right,
        bottom: bottom,
        confidence: confidence,
        page: page ?? this.page,
        bbox: bbox ?? this.bbox,
      );

  /// Contrato estable para el editor de recuadros (#202) y fragmentos (#204).
  Map<String, dynamic> toJson() => {
        'text': text,
        'page': page,
        if (bbox != null) 'bbox': bbox!.toJson(),
        if (confidence != null) 'confidence': confidence,
      };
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
    this.page = 0,
    this.bbox,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final List<LocalOcrLine> lines;
  final int page;
  final NormalizedBBox? bbox;

  LocalOcrBlock copyWith({
    int? page,
    NormalizedBBox? bbox,
    List<LocalOcrLine>? lines,
  }) =>
      LocalOcrBlock(
        text: text,
        left: left,
        top: top,
        right: right,
        bottom: bottom,
        lines: lines ?? this.lines,
        page: page ?? this.page,
        bbox: bbox ?? this.bbox,
      );

  Map<String, dynamic> toJson() => {
        'text': text,
        'page': page,
        if (bbox != null) 'bbox': bbox!.toJson(),
        'lines': lines.map((line) => line.toJson()).toList(growable: false),
      };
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
    this.page = 0,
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

  /// Índice de página 0-based dentro del tren de fotos.
  final int page;

  /// Número de página 1-based para mostrar al usuario.
  int get pageNumber => page + 1;

  /// Todas las líneas con bbox normalizado y página, en orden de lectura.
  List<LocalOcrLine> get lines =>
      [for (final block in blocks) ...block.lines];

  /// Serialización estable que consume el editor de recuadros (#202) y el
  /// pipeline de fragmentos (#204). No incluye rutas ni bytes de la imagen.
  Map<String, dynamic> toJson() => {
        'page': page,
        'page_number': pageNumber,
        'text': text,
        'raw_text': rawText,
        'engine': engine,
        'image_width': imageWidth,
        'image_height': imageHeight,
        'line_count': lineCount,
        if (avgLineConfidence != null)
          'avg_line_confidence': avgLineConfidence,
        'blocks': blocks.map((block) => block.toJson()).toList(growable: false),
        'lines': lines.map((line) => line.toJson()).toList(growable: false),
      };

  String toJsonString() => jsonEncode(toJson());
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
  ///
  /// [page] es el índice 0-based de la página dentro de un tren de fotos. Si la
  /// imagen no se puede decodificar, el resultado se devuelve sin bbox
  /// normalizado (nunca se inventan coordenadas).
  Future<LocalOcrResult> recognizeFile(
    File imageFile, {
    LocalOcrConfig config = const LocalOcrConfig(),
    int page = 0,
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

      final blocks = normalizeBlocks(
        raw.blocks,
        imageWidth: width,
        imageHeight: height,
        page: page,
      );
      final allLines = <LocalOcrLine>[
        for (final block in blocks) ...block.lines,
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
        blocks: blocks,
        lineCount: allLines.length,
        preprocessMs: prepWatch.elapsedMilliseconds,
        ocrMs: ocrWatch.elapsedMilliseconds,
        totalMs: totalWatch.elapsedMilliseconds,
        imageWidth: width,
        imageHeight: height,
        engine: raw.engine,
        avgLineConfidence: avgConf,
        page: page,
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

  /// Procesa un tren de páginas en orden y de forma secuencial.
  ///
  /// Deliberadamente no usa `Future.wait`: decodificar/OCR de varias páginas en
  /// paralelo multiplica el pico de RAM en equipos de 4 GB. Cada página libera
  /// su imagen y sus temporales antes de empezar la siguiente.
  Future<List<LocalOcrResult>> recognizePages(
    List<File> pages, {
    LocalOcrConfig config = const LocalOcrConfig(),
    int firstPage = 0,
    int maxPages = 50,
    void Function(int completed, int total)? onProgress,
  }) async {
    if (pages.isEmpty) return const <LocalOcrResult>[];
    if (pages.length > maxPages) {
      throw ArgumentError.value(
        pages.length,
        'pages',
        'El tren supera el máximo de $maxPages páginas.',
      );
    }

    final results = <LocalOcrResult>[];
    for (var i = 0; i < pages.length; i++) {
      final result = await recognizeFile(
        pages[i],
        config: config,
        page: firstPage + i,
      );
      results.add(result);
      onProgress?.call(i + 1, pages.length);
    }
    return results;
  }

  /// Normaliza la caja de un bloque/línea respecto al tamaño de la imagen.
  ///
  /// Devuelve `null` si las dimensiones son inválidas o la caja no tiene área,
  /// para que el consumidor no reciba coordenadas inventadas.
  static NormalizedBBox? normalizeBBox({
    required double left,
    required double top,
    required double right,
    required double bottom,
    required int imageWidth,
    required int imageHeight,
  }) {
    if (imageWidth <= 0 || imageHeight <= 0) return null;
    final x = (left / imageWidth).clamp(0.0, 1.0);
    final y = (top / imageHeight).clamp(0.0, 1.0);
    final rawW = ((right - left) / imageWidth).clamp(0.0, 1.0);
    final rawH = ((bottom - top) / imageHeight).clamp(0.0, 1.0);
    final w = math.min(rawW, 1.0 - x);
    final h = math.min(rawH, 1.0 - y);
    if (w <= 0 || h <= 0) return null;
    final bbox = NormalizedBBox(x: x, y: y, w: w, h: h);
    return bbox.isValid ? bbox : null;
  }

  /// Copia los bloques crudos añadiendo página y bbox normalizado.
  static List<LocalOcrBlock> normalizeBlocks(
    List<LocalOcrBlock> blocks, {
    required int imageWidth,
    required int imageHeight,
    required int page,
  }) {
    return blocks.map((block) {
      final lines = block.lines
          .map(
            (line) => line.copyWith(
              page: page,
              bbox: normalizeBBox(
                left: line.left,
                top: line.top,
                right: line.right,
                bottom: line.bottom,
                imageWidth: imageWidth,
                imageHeight: imageHeight,
              ),
            ),
          )
          .toList(growable: false);
      return block.copyWith(
        page: page,
        lines: lines,
        bbox: normalizeBBox(
          left: block.left,
          top: block.top,
          right: block.right,
          bottom: block.bottom,
          imageWidth: imageWidth,
          imageHeight: imageHeight,
        ),
      );
    }).toList(growable: false);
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
