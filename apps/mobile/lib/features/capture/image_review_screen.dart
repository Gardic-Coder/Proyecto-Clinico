import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../../design_system/design_system.dart';

enum ImageFilterPreset {
  original('Original'),
  highContrast('Alto contraste'),
  documentBw('Documento B&N'),
  sharpen('Nitidez');

  const ImageFilterPreset(this.label);
  final String label;
}

class ImageReviewResult {
  const ImageReviewResult({
    required this.file,
    required this.filename,
    required this.engine,
    required this.preprocessMode,
  });

  final File file;
  final String filename;
  final String engine;
  final String preprocessMode;
}

class ImageReviewScreen extends StatefulWidget {
  const ImageReviewScreen({
    super.key,
    required this.sourceFile,
    required this.filename,
  });

  final File sourceFile;
  final String filename;

  @override
  State<ImageReviewScreen> createState() => _ImageReviewScreenState();
}

class _ImageReviewScreenState extends State<ImageReviewScreen> {
  Uint8List? _sourceBytes;
  Uint8List? _previewBytes;
  ImageFilterPreset _preset = ImageFilterPreset.original;
  double _intensity = 1.4; // contraste (0.8..2.5) o umbral B&N (80..210)
  int _quarterTurns = 0;
  String _engine = 'rapidocr';
  bool _processing = false;

  @override
  void initState() {
    super.initState();
    _loadSource();
  }

  Future<void> _loadSource() async {
    final bytes = await widget.sourceFile.readAsBytes();
    if (!mounted) return;
    setState(() {
      _sourceBytes = bytes;
      _previewBytes = bytes;
    });
  }

  Future<void> _applyFilter() async {
    final src = _sourceBytes;
    if (src == null) return;

    if (_preset == ImageFilterPreset.original && _quarterTurns == 0) {
      setState(() => _previewBytes = src);
      return;
    }

    setState(() => _processing = true);
    try {
      final out = await compute(
        _processImageIsolate,
        _FilterTask(
          bytes: src,
          presetIndex: _preset.index,
          intensity: _intensity,
          quarterTurns: _quarterTurns,
        ),
      );
      if (mounted) {
        setState(() => _previewBytes = out);
      }
    } finally {
      if (mounted) {
        setState(() => _processing = false);
      }
    }
  }

  void _selectPreset(ImageFilterPreset preset) {
    setState(() {
      _preset = preset;
      if (preset == ImageFilterPreset.documentBw) {
        _intensity = 145;
      } else if (preset == ImageFilterPreset.highContrast) {
        _intensity = 1.45;
      }
    });
    _applyFilter();
  }

  void _rotate90() {
    setState(() => _quarterTurns = (_quarterTurns + 1) % 4);
    _applyFilter();
  }

  Future<void> _confirm() async {
    final bytes = _previewBytes;
    if (bytes == null) return;

    File fileToSend = widget.sourceFile;
    String name = widget.filename;
    if (_preset != ImageFilterPreset.original || _quarterTurns != 0) {
      final dir = await getTemporaryDirectory();
      final outPath =
          '${dir.path}/mednexo-filtered-${DateTime.now().millisecondsSinceEpoch}.jpg';
      fileToSend = await File(outPath).writeAsBytes(bytes, flush: true);
      name = 'documento.jpg';
    }

    if (!mounted) return;
    Navigator.of(context).pop(
      ImageReviewResult(
        file: fileToSend,
        filename: name,
        engine: _engine,
        preprocessMode:
            _preset == ImageFilterPreset.original ? 'auto' : 'none',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final showSlider = _preset == ImageFilterPreset.highContrast ||
        _preset == ImageFilterPreset.documentBw;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Ajustar imagen'),
        actions: [
          IconButton(
            tooltip: 'Rotar 90°',
            icon: const Icon(Icons.rotate_right),
            onPressed: _processing ? null : _rotate90,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Container(
              width: double.infinity,
              color: AppNeutralColors.mediaBackdrop,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (_previewBytes != null)
                    InteractiveViewer(
                      minScale: 0.8,
                      maxScale: 5.0,
                      child: Image.memory(
                        _previewBytes!,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        cacheWidth: 1600,
                      ),
                    )
                  else
                    const CircularProgressIndicator(),
                  if (_processing)
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.sm + 2),
                      decoration: const BoxDecoration(
                        color: AppNeutralColors.mediaOverlay,
                        borderRadius: AppRadius.inputAll,
                      ),
                      child: const CircularProgressIndicator(),
                    ),
                  Positioned(
                    bottom: AppSpacing.xs,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm - 2,
                        vertical: AppSpacing.xxs,
                      ),
                      decoration: const BoxDecoration(
                        color: AppNeutralColors.mediaOverlay,
                        borderRadius: AppRadius.inputAll,
                      ),
                      child: const Text(
                        'Pellizca para hacer zoom y verificar las letras',
                        style: TextStyle(
                          color: AppNeutralColors.mediaOnOverlay,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final preset in ImageFilterPreset.values) ...[
                          ChoiceChip(
                            label: Text(preset.label),
                            selected: _preset == preset,
                            onSelected: _processing
                                ? null
                                : (_) => _selectPreset(preset),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                  if (showSlider) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Text(
                          _preset == ImageFilterPreset.documentBw
                              ? 'Umbral'
                              : 'Contraste',
                          style: theme.textTheme.bodySmall,
                        ),
                        Expanded(
                          child: Slider(
                            value: _intensity,
                            min: _preset == ImageFilterPreset.documentBw
                                ? 70
                                : 0.9,
                            max: _preset == ImageFilterPreset.documentBw
                                ? 215
                                : 2.6,
                            onChanged: _processing
                                ? null
                                : (v) => setState(() => _intensity = v),
                            onChangeEnd: (_) => _applyFilter(),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text('Motor OCR:', style: theme.textTheme.bodySmall),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(
                              value: 'rapidocr',
                              label: Text('RapidOCR'),
                            ),
                            ButtonSegment(
                              value: 'tesseract',
                              label: Text('Tesseract'),
                            ),
                          ],
                          selected: {_engine},
                          onSelectionChanged: (s) =>
                              setState(() => _engine = s.first),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed:
                        (_processing || _previewBytes == null) ? null : _confirm,
                    icon: const Icon(Icons.document_scanner_outlined),
                    label: const Text('Enviar a transcribir'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterTask {
  const _FilterTask({
    required this.bytes,
    required this.presetIndex,
    required this.intensity,
    required this.quarterTurns,
  });

  final Uint8List bytes;
  final int presetIndex;
  final double intensity;
  final int quarterTurns;
}

Uint8List _processImageIsolate(_FilterTask task) {
  var decoded = img.decodeImage(task.bytes);
  if (decoded == null) return task.bytes;

  // Acota resolución máxima a 2000px para rapidez y buena lectura OCR.
  final longest = decoded.width > decoded.height ? decoded.width : decoded.height;
  if (longest > 2000) {
    final scale = 2000 / longest;
    decoded = img.copyResize(
      decoded,
      width: (decoded.width * scale).round(),
      height: (decoded.height * scale).round(),
      interpolation: img.Interpolation.average,
    );
  }

  if (task.quarterTurns > 0) {
    decoded = img.copyRotate(decoded, angle: task.quarterTurns * 90);
  }

  final preset = ImageFilterPreset.values[task.presetIndex];
  switch (preset) {
    case ImageFilterPreset.original:
      break;
    case ImageFilterPreset.highContrast:
      decoded = img.grayscale(decoded);
      decoded = img.adjustColor(
        decoded,
        contrast: task.intensity,
        brightness: 1.05,
      );
      break;
    case ImageFilterPreset.documentBw:
      decoded = img.grayscale(decoded);
      decoded = img.adjustColor(decoded, contrast: 1.35);
      final threshold = task.intensity.round().clamp(50, 230);
      for (final pixel in decoded) {
        final lum = pixel.r;
        final v = lum < threshold ? 0 : 255;
        pixel
          ..r = v
          ..g = v
          ..b = v;
      }
      break;
    case ImageFilterPreset.sharpen:
      decoded = img.convolution(
        decoded,
        filter: [
          0, -1, 0,
          -1, 5, -1,
          0, -1, 0,
        ],
      );
      decoded = img.adjustColor(decoded, contrast: 1.15);
      break;
  }

  return Uint8List.fromList(img.encodeJpg(decoded, quality: 92));
}
