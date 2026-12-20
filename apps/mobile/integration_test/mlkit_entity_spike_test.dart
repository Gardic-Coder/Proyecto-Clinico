import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_entity_extraction/google_mlkit_entity_extraction.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Arnés de medición del spike #209.
///
/// Ejecuta ML Kit Entity Extraction en español sobre los fixtures de
/// `bench/fixtures/mlkit_entity` y escribe un JSON con precisión, recall y
/// latencias. La decisión del spike fue **no-go** por cobertura (ver
/// `docs/mlkit-entity-extraction-spike.md`); este test solo se usa si el equipo
/// reconsidera la tecnología.
///
/// Uso:
///   adb push bench/fixtures/mlkit_entity \
///     /sdcard/Android/data/com.proyectoclinico.mednexo/files/spike-mlkit-entity
///   flutter test integration_test/mlkit_entity_spike_test.dart -d `<device-id>`
const Map<EntityType, String> _mlkitToLocal = {
  EntityType.address: 'DIRECCION',
  EntityType.dateTime: 'FECHA',
  EntityType.email: 'EMAIL',
  EntityType.phone: 'TELEFONO',
};

class _Counts {
  int tp = 0;
  int fp = 0;
  int fn = 0;

  double get precision => (tp + fp) == 0 ? 0 : tp / (tp + fp);
  double get recall => (tp + fn) == 0 ? 0 : tp / (tp + fn);
  double get f1 =>
      (precision + recall) == 0 ? 0 : 2 * precision * recall / (precision + recall);

  Map<String, Object> toJson() => {
        'tp': tp,
        'fp': fp,
        'fn': fn,
        'precision': double.parse(precision.toStringAsFixed(4)),
        'recall': double.parse(recall.toStringAsFixed(4)),
        'f1': double.parse(f1.toStringAsFixed(4)),
      };
}

List<int> _percentiles(List<int> values) {
  if (values.isEmpty) return [0, 0, 0];
  final sorted = [...values]..sort();
  int at(double q) => sorted[((sorted.length - 1) * q).round()];
  return [at(0.5), at(0.95), sorted.last];
}

bool _overlaps(int aStart, int aEnd, int bStart, int bEnd) =>
    aStart < bEnd && bStart < aEnd;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ML Kit Entity Extraction #209 sobre corpus PII', (tester) async {
    final docsDir = await getApplicationDocumentsDirectory();
    final candidates = [Directory(p.join(docsDir.path, 'spike-mlkit-entity'))];
    final extDir = await getExternalStorageDirectory();
    if (extDir != null) {
      candidates.add(Directory(p.join(extDir.path, 'spike-mlkit-entity')));
    }
    final fixturesDir = candidates.firstWhere(
      (d) => d.existsSync(),
      orElse: () => candidates.first,
    );
    expect(
      fixturesDir.existsSync(),
      isTrue,
      reason: 'Empuja los fixtures a ${fixturesDir.path} antes de correr el test.',
    );

    final files = fixturesDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    expect(files, isNotEmpty);

    final extractor = EntityExtractor(language: EntityExtractorLanguage.spanish);
    final byType = <String, _Counts>{};
    final latencies = <int>[];
    var latenciesBySlice = <String, List<int>>{};
    final cases = <Map<String, Object>>[];

    try {
      // Warmup: descarga el modelo y evita contaminar la primera medición.
      await extractor.annotateText('Fecha 05/12/2026, teléfono 0414-5552211.');

      for (final file in files) {
        final fixture = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        final text = fixture['text'] as String;
        final spans = (fixture['spans'] as List).cast<Map<String, dynamic>>();

        final stopwatch = Stopwatch()..start();
        final annotations = await extractor.annotateText(text);
        stopwatch.stop();
        final elapsed = stopwatch.elapsedMilliseconds;
        latencies.add(elapsed);
        latenciesBySlice
            .putIfAbsent(fixture['kind'] as String? ?? 'otro', () => [])
            .add(elapsed);

        final detected = <({int start, int end, String type})>[];
        for (final annotation in annotations) {
          for (final entity in annotation.entities) {
            final localType = _mlkitToLocal[entity.type];
            if (localType == null) continue;
            detected.add((
              start: annotation.start,
              end: annotation.end,
              type: localType,
            ));
          }
        }

        var caseTp = 0;
        for (final span in spans) {
          final type = span['type'] as String;
          final start = span['start'] as int;
          final end = span['end'] as int;
          final counts = byType.putIfAbsent(type, _Counts.new);
          final hit = detected.any((d) =>
              d.type == type && _overlaps(d.start, d.end, start, end));
          if (hit) {
            counts.tp += 1;
            caseTp += 1;
          } else {
            counts.fn += 1;
          }
        }

        for (final d in detected) {
          final matched = spans.any((span) =>
              span['type'] == d.type &&
              _overlaps(d.start, d.end, span['start'] as int, span['end'] as int));
          if (!matched) byType.putIfAbsent(d.type, _Counts.new).fp += 1;
        }

        cases.add({
          'id': fixture['id'],
          'kind': fixture['kind'],
          'gt_spans': spans.length,
          'tp': caseTp,
          'latency_ms': elapsed,
        });
      }

      final overall = byType.values.fold(_Counts(), (acc, c) {
        acc.tp += c.tp;
        acc.fp += c.fp;
        acc.fn += c.fn;
        return acc;
      });
      final lat = _percentiles(latencies);
      final result = <String, Object>{
        'api': 'google_mlkit_entity_extraction',
        'language': 'spanish',
        'cases': files.length,
        'by_type': {
          for (final entry in byType.entries) entry.key: entry.value.toJson(),
        },
        'overall': overall.toJson(),
        'latency_ms': {
          'p50': lat[0],
          'p95': lat[1],
          'max': lat[2],
          'by_slice': {
            for (final entry in latenciesBySlice.entries)
              entry.key: () {
                final s = _percentiles(entry.value);
                return {'p50': s[0], 'p95': s[1], 'max': s[2]};
              }(),
          },
        },
        'case_metrics': cases,
      };

      final outFile = File(p.join(docsDir.path, 'mlkit-entity-results.json'));
      await outFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(result),
      );
      // Marker para recolectar el resultado desde `flutter test`.
      // ignore: avoid_print
      print('MLKIT_ENTITY_SPIKE_RESULT ${jsonEncode(result)}');
    } finally {
      await extractor.close();
    }
  });
}
