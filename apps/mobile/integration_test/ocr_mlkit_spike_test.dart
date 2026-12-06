import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mednexo/ai/heuristic_field_mapper.dart';
import 'package:mednexo/ai/local_ocr_service.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const List<String> _clinicalTerms = [
  'hemoglobina',
  'hematocrito',
  'leucocitos',
  'plaquetas',
  'glicemia',
  'creatinina',
  'urea',
  'sodio',
  'potasio',
  'colesterol',
  'trigliceridos',
  'bilirrubina',
  'tsh',
  'hba1c',
  'pcr',
  'resultados',
];

String _normForCer(String text) =>
    HeuristicFieldMapper.normalize(text).replaceAll(RegExp(r'\s+'), ' ').trim();

int _levenshtein(String a, String b) {
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var prev = List<int>.generate(b.length + 1, (j) => j);
  var curr = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    curr[0] = i;
    final ca = a.codeUnitAt(i - 1);
    for (var j = 1; j <= b.length; j++) {
      final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
      curr[j] = math.min(
        math.min(curr[j - 1] + 1, prev[j] + 1),
        prev[j - 1] + cost,
      );
    }
    final tmp = prev;
    prev = curr;
    curr = tmp;
  }
  return prev[b.length];
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Spike #9 on-device ML Kit OCR + mapeo heurístico sobre fixtures', (
    tester,
  ) async {
    final docsDir = await getApplicationDocumentsDirectory();
    final extDir = await getExternalStorageDirectory();
    final candidates = [
      Directory(p.join(docsDir.path, 'spike')),
      if (extDir != null) Directory(p.join(extDir.path, 'spike')),
    ];
    final spikeDir = candidates.firstWhere(
      (d) => d.existsSync(),
      orElse: () => candidates.first,
    );
    expect(
      spikeDir.existsSync(),
      isTrue,
      reason: 'Empuja los fixtures antes de correr el test en ${candidates.first.path}',
    );

    final jsonFiles = spikeDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    expect(jsonFiles, isNotEmpty, reason: 'No se encontraron archivos .json en ${spikeDir.path}');

    final ocrService = LocalOcrService();
    const mapper = HeuristicFieldMapper();

    final analyteRe = <String, RegExp>{
      'hemoglobina': RegExp(r'^Hemoglobina\s+(\d+(?:\.\d+)?)', multiLine: true),
      'hematocrito': RegExp(r'^Hematocrito\s+(\d+(?:\.\d+)?)', multiLine: true),
      'leucocitos': RegExp(r'^Leucocitos\s+(\d+(?:\.\d+)?)', multiLine: true),
      'plaquetas': RegExp(r'^Plaquetas\s+(\d+(?:\.\d+)?)', multiLine: true),
      'glicemia': RegExp(r'^Glicemia en ayunas\s+(\d+(?:\.\d+)?)', multiLine: true),
      'creatinina': RegExp(r'^Creatinina\s+(\d+(?:\.\d+)?)', multiLine: true),
      'urea': RegExp(r'^Urea\s+(\d+(?:\.\d+)?)', multiLine: true),
      'sodio': RegExp(r'^Sodio\s+(\d+(?:\.\d+)?)', multiLine: true),
      'potasio': RegExp(r'^Potasio\s+(\d+(?:\.\d+)?)', multiLine: true),
      'cloro': RegExp(r'^Cloro\s+(\d+(?:\.\d+)?)', multiLine: true),
      'hba1c': RegExp(r'^HbA1c\s+(\d+(?:\.\d+)?)', multiLine: true),
      'tsh': RegExp(r'^TSH\s+(\d+(?:\.\d+)?)', multiLine: true),
      'pcr': RegExp(r'^PCR\s+(\d+(?:\.\d+)?)', multiLine: true),
      'trigliceridos': RegExp(r'^Triglicéridos\s+(\d+(?:\.\d+)?)', multiLine: true),
      'bilirrubina_total': RegExp(r'^Bilirrubina total\s+(\d+(?:\.\d+)?)', multiLine: true),
    };

    final cers = <double>[];
    final ocrMsList = <int>[];
    final prepMsList = <int>[];
    final totalMsList = <int>[];
    final mapUsList = <int>[];
    var termTotal = 0;
    var termOk = 0;
    var mapTp = 0;
    var mapFp = 0;
    var mapFn = 0;

    try {
      for (final jsonFile in jsonFiles) {
        final data = jsonDecode(jsonFile.readAsStringSync()) as Map<String, dynamic>;
        final imgFile = File(p.join(spikeDir.path, '${data['image']}'));
        if (!imgFile.existsSync()) continue;

        final ocr = await ocrService.recognizeFile(
          imgFile,
          config: const LocalOcrConfig(
            maxDimensionPx: 2048,
            bakeOrientation: true,
            enhanceContrast: false,
            reconstructRowsByGeometry: true,
          ),
        );
        final mapping = mapper.mapText(
          text: ocr.text,
          template: SpikeTemplates.laboratorio,
        );

        final refText = '${data['text'] ?? ''}';
        final refNorm = _normForCer(refText);
        final hypNorm = _normForCer(ocr.text);
        final cer = _levenshtein(refNorm, hypNorm) / math.max(refNorm.length, 1);

        cers.add(cer);
        ocrMsList.add(ocr.ocrMs);
        prepMsList.add(ocr.preprocessMs);
        totalMsList.add(ocr.totalMs);
        mapUsList.add(mapping.latencyUs);

        for (final term in _clinicalTerms) {
          if (refNorm.contains(term)) {
            termTotal++;
            if (hypNorm.contains(term)) termOk++;
          }
        }

        for (final entry in analyteRe.entries) {
          final m = entry.value.firstMatch(refText);
          if (m == null) continue;
          final token = m.group(1)!;
          final expectedVal = RegExp(r'^\d{1,3}\.\d{3}$').hasMatch(token)
              ? int.parse(token.replaceAll('.', ''))
              : num.parse(token);
          final got = mapping.suggestions[entry.key];
          if (got != null &&
              got.value is num &&
              ((got.value as num).toDouble() - expectedVal.toDouble()).abs() < 1e-6) {
            mapTp++;
          } else {
            mapFn++;
            if (got != null) mapFp++;
          }
        }

        debugPrint(
          '[MedNexoSpikeBench] id=${data['id']} cer=${cer.toStringAsFixed(4)} '
          'prep_ms=${ocr.preprocessMs} ocr_ms=${ocr.ocrMs} total_ms=${ocr.totalMs} '
          'map_ms=${mapping.latencyMs.toStringAsFixed(2)} lines=${ocr.lineCount}',
        );
      }
    } finally {
      await ocrService.dispose();
    }

    expect(cers, isNotEmpty);
    cers.sort();
    ocrMsList.sort();
    prepMsList.sort();
    totalMsList.sort();
    mapUsList.sort();

    double mean(List<double> xs) => xs.reduce((a, b) => a + b) / xs.length;
    T pct<T>(List<T> sorted, double q) =>
        sorted[(sorted.length * q).floor().clamp(0, sorted.length - 1)];

    final precision = (mapTp + mapFp) == 0 ? 1.0 : mapTp / (mapTp + mapFp);
    final recall = (mapTp + mapFn) == 0 ? 1.0 : mapTp / (mapTp + mapFn);
    final f1 = (precision + recall) == 0
        ? 0.0
        : 2 * precision * recall / (precision + recall);
    final termRecall = termTotal == 0 ? 1.0 : termOk / termTotal;

    final summary = <String, Object>{
      'cases': cers.length,
      'cer_mean': double.parse(mean(cers).toStringAsFixed(4)),
      'cer_median': double.parse(pct(cers, 0.5).toStringAsFixed(4)),
      'cer_p90': double.parse(pct(cers, 0.9).toStringAsFixed(4)),
      'clinical_term_recall': double.parse(termRecall.toStringAsFixed(4)),
      'prep_ms_p50': pct(prepMsList, 0.5),
      'ocr_ms_p50': pct(ocrMsList, 0.5),
      'ocr_ms_p90': pct(ocrMsList, 0.9),
      'total_ms_p50': pct(totalMsList, 0.5),
      'total_ms_p90': pct(totalMsList, 0.9),
      'map_ms_p50': double.parse((pct(mapUsList, 0.5) / 1000.0).toStringAsFixed(3)),
      'map_exact_tp': mapTp,
      'map_exact_fp': mapFp,
      'map_exact_fn': mapFn,
      'map_exact_f1': double.parse(f1.toStringAsFixed(4)),
    };

    debugPrint('[MedNexoSpikeSummary] ${jsonEncode(summary)}');

    expect(termRecall, greaterThanOrEqualTo(0.80));
    expect(f1, greaterThanOrEqualTo(0.75));
  });
}
