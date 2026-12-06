import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image_picker/image_picker.dart';

import 'ai/heuristic_field_mapper.dart';
import 'ai/local_ocr_service.dart';

/// Entrypoint aislado del spike #9 (100 % offline, sin login ni backend).
///
/// Ejecutar en teléfono Android:
///   flutter run -t lib/spike_ocr_main.dart
/// Compilar APK standalone:
///   flutter build apk --debug -t lib/spike_ocr_main.dart
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const OcrSpikeApp());
}

class OcrSpikeApp extends StatelessWidget {
  const OcrSpikeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MedNexo — Spike OCR On-Device (#9)',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF0E6BA8),
        useMaterial3: true,
      ),
      home: const OcrSpikeHomeScreen(),
    );
  }
}

class _CaptureMetricRecord {
  const _CaptureMetricRecord({
    required this.index,
    required this.source,
    required this.templateTitle,
    required this.enhanceContrast,
    required this.imageWidth,
    required this.imageHeight,
    required this.lineCount,
    required this.charCount,
    required this.preprocessMs,
    required this.ocrMs,
    required this.mappingMs,
    required this.mappedCount,
    required this.totalFields,
    required this.avgConfidence,
  });

  final int index;
  final String source;
  final String templateTitle;
  final bool enhanceContrast;
  final int imageWidth;
  final int imageHeight;
  final int lineCount;
  final int charCount;
  final int preprocessMs;
  final int ocrMs;
  final double mappingMs;
  final int mappedCount;
  final int totalFields;
  final double? avgConfidence;

  String toMarkdownRow() {
    final conf = avgConfidence == null
        ? '-'
        : '${(avgConfidence! * 100).toStringAsFixed(0)}%';
    return '| #$index | $source | $templateTitle | ${imageWidth}x$imageHeight '
        '| $lineCount | ${preprocessMs}ms | ${ocrMs}ms '
        '| ${mappingMs.toStringAsFixed(2)}ms | $mappedCount/$totalFields | $conf |';
  }
}

class OcrSpikeHomeScreen extends StatefulWidget {
  const OcrSpikeHomeScreen({super.key});

  @override
  State<OcrSpikeHomeScreen> createState() => _OcrSpikeHomeScreenState();
}

class _OcrSpikeHomeScreenState extends State<OcrSpikeHomeScreen> {
  final _picker = ImagePicker();
  final _ocrService = LocalOcrService();
  final _mapper = const HeuristicFieldMapper();

  TemplateSpec _selectedTemplate = SpikeTemplates.soap;
  bool _enhanceContrast = false;
  bool _reconstructRows = true;
  bool _busy = false;
  String? _error;

  LocalOcrResult? _lastOcr;
  HeuristicMappingResult? _lastMapping;
  final List<_CaptureMetricRecord> _history = [];

  @override
  void dispose() {
    _ocrService.dispose();
    super.dispose();
  }

  Future<void> _processImage(File file, String sourceLabel) async {
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final ocr = await _ocrService.recognizeFile(
        file,
        config: LocalOcrConfig(
          maxDimensionPx: 2048,
          bakeOrientation: true,
          enhanceContrast: _enhanceContrast,
          reconstructRowsByGeometry: _reconstructRows,
        ),
      );
      final mapping = _mapper.mapText(
        text: ocr.text,
        template: _selectedTemplate,
      );

      final confidences = mapping.suggestions.values
          .map((s) => s.confidence)
          .toList(growable: false);
      final avgConf = confidences.isEmpty
          ? null
          : confidences.reduce((a, b) => a + b) / confidences.length;

      final record = _CaptureMetricRecord(
        index: _history.length + 1,
        source: sourceLabel,
        templateTitle: _selectedTemplate.title,
        enhanceContrast: _enhanceContrast,
        imageWidth: ocr.imageWidth,
        imageHeight: ocr.imageHeight,
        lineCount: ocr.lineCount,
        charCount: ocr.text.length,
        preprocessMs: ocr.preprocessMs,
        ocrMs: ocr.ocrMs,
        mappingMs: mapping.latencyMs,
        mappedCount: mapping.suggestions.length,
        totalFields: _selectedTemplate.fields.length,
        avgConfidence: avgConf,
      );

      // Telemetría estrictamente sin PII para recolección por adb logcat.
      debugPrint(
        '[MedNexoSpike] capture=${record.index} source=${record.source} '
        'template=${_selectedTemplate.id} contrast=$_enhanceContrast '
        'dims=${ocr.imageWidth}x${ocr.imageHeight} lines=${ocr.lineCount} '
        'chars=${ocr.text.length} prep_ms=${ocr.preprocessMs} '
        'ocr_ms=${ocr.ocrMs} total_ms=${ocr.totalMs} '
        'map_ms=${mapping.latencyMs.toStringAsFixed(2)} '
        'mapped=${mapping.suggestions.length}/${_selectedTemplate.fields.length} '
        'ocr_conf=${ocr.avgLineConfidence?.toStringAsFixed(3) ?? "na"}',
      );

      if (!mounted) return;
      setState(() {
        _lastOcr = ocr;
        _lastMapping = mapping;
        _history.add(record);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Error ejecutando OCR local: $e');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _remapCurrentText(TemplateSpec template) {
    setState(() {
      _selectedTemplate = template;
      if (_lastOcr != null) {
        _lastMapping = _mapper.mapText(
          text: _lastOcr!.text,
          template: template,
        );
      }
    });
  }

  Future<void> _scanDocument() async {
    final scanner = DocumentScanner(
      options: DocumentScannerOptions(
        documentFormats: {DocumentFormat.jpeg},
        mode: ScannerMode.full,
        isGalleryImport: true,
        pageLimit: 1,
      ),
    );
    try {
      final result = await scanner.scanDocument();
      final images = result.images;
      if (images == null || images.isEmpty || !mounted) return;
      await _processImage(File(images.first), 'scanner');
    } catch (e) {
      final msg = '$e';
      if (msg.toLowerCase().contains('cancel')) return;
      if (mounted) {
        setState(() => _error = 'Escáner no disponible: ${msg.split('\n').first}');
      }
    } finally {
      await scanner.close();
    }
  }

  Future<void> _pick(ImageSource source, String label) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 2400,
        imageQuality: 92,
      );
      if (picked == null || !mounted) return;
      await _processImage(File(picked.path), label);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'No se pudo obtener imagen: $e');
      }
    }
  }

  Future<void> _copyPiiFreeSummary() async {
    final buf = StringBuffer()
      ..writeln('### Resumen Spike OCR On-Device (#9 — sin PII)')
      ..writeln(
        '| # | Fuente | Plantilla | Resolución | Líneas | Prep | OCR ML Kit | Mapeo | Campos | Confianza |',
      )
      ..writeln('|---|---|---|---|---|---|---|---|---|---|');
    for (final r in _history) {
      buf.writeln(r.toMarkdownRow());
    }
    await Clipboard.setData(ClipboardData(text: buf.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Resumen sin PII copiado al portapapeles')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ocr = _lastOcr;
    final mapping = _lastMapping;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Spike #9 — OCR Offline'),
        actions: [
          if (_history.isNotEmpty)
            IconButton(
              tooltip: 'Copiar resumen sin PII',
              onPressed: _copyPiiFreeSummary,
              icon: const Icon(Icons.copy_all_outlined),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Modo 100 % offline (ML Kit Latin + Mapeo Heurístico)',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Puedes activar Modo Avión. Ningún dato sale del teléfono.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<TemplateSpec>(
                    segments: [
                      for (final t in SpikeTemplates.all)
                        ButtonSegment<TemplateSpec>(
                          value: t,
                          label: Text(
                            t == SpikeTemplates.soap
                                ? 'SOAP'
                                : t == SpikeTemplates.evolucion
                                    ? 'Evol.'
                                    : 'Lab',
                          ),
                        ),
                    ],
                    selected: {_selectedTemplate},
                    onSelectionChanged: (s) => _remapCurrentText(s.first),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Realce de contraste (grises)'),
                    value: _enhanceContrast,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _enhanceContrast = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Reconstruir filas por coordenadas (tablas)'),
                    value: _reconstructRows,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _reconstructRows = v),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _scanDocument,
            icon: const Icon(Icons.document_scanner_outlined),
            label: const Text('Escanear hoja (ML Kit Scanner)'),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _busy
                      ? null
                      : () => _pick(ImageSource.camera, 'camera'),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Cámara'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _busy
                      ? null
                      : () => _pick(ImageSource.gallery, 'gallery'),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Galería'),
                ),
              ),
            ],
          ),
          if (_busy) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Card(
              color: theme.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.onErrorContainer),
                ),
              ),
            ),
          ],
          if (ocr != null && mapping != null) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Chip(label: Text('Prep: ${ocr.preprocessMs} ms')),
                Chip(label: Text('OCR: ${ocr.ocrMs} ms')),
                Chip(
                  label: Text('Mapeo: ${mapping.latencyMs.toStringAsFixed(2)} ms'),
                ),
                Chip(label: Text('Líneas: ${ocr.lineCount}')),
                Chip(
                  label: Text(
                    'Campos: ${mapping.suggestions.length}/${_selectedTemplate.fields.length}',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Campos sugeridos (${_selectedTemplate.title})',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            if (mapping.suggestions.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('No se detectaron campos para esta plantilla.'),
                ),
              )
            else
              for (final field in _selectedTemplate.fields)
                if (mapping.suggestions.containsKey(field.key))
                  _SuggestionTile(
                    field: field,
                    suggestion: mapping.suggestions[field.key]!,
                  ),
            const SizedBox(height: 12),
            Text('Texto OCR reconstruido', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(
                  ocr.text.isEmpty ? '(Sin texto reconocido)' : ocr.text,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
            ),
          ],
          if (_history.isNotEmpty) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _copyPiiFreeSummary,
              icon: const Icon(Icons.copy_outlined),
              label: Text(
                'Copiar resumen de métricas sin PII (${_history.length})',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SuggestionTile extends StatelessWidget {
  const _SuggestionTile({
    required this.field,
    required this.suggestion,
  });

  final TemplateFieldSpec field;
  final FieldSuggestion suggestion;

  @override
  Widget build(BuildContext context) {
    final pct = (suggestion.confidence * 100).round();
    final valueStr = suggestion.value is List
        ? (suggestion.value as List).join(', ')
        : '${suggestion.value}${field.unit != null ? ' ${field.unit}' : ''}';

    return Card(
      child: ListTile(
        title: Text(field.label),
        subtitle: Text('$valueStr\n(${suggestion.strategy})'),
        isThreeLine: true,
        trailing: Chip(
          label: Text(suggestion.needsReview ? '$pct% revisar' : '$pct%'),
        ),
      ),
    );
  }
}
