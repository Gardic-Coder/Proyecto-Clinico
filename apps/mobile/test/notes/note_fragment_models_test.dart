import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/geometry/normalized_bbox.dart';
import 'package:mednexo/templates/models/note_fragment.dart';

void main() {
  group('NoteFragment', () {
    test('round-trip JSON conserva procedencia, bbox, orden y revisión', () {
      final fragment = NoteFragment(
        id: 'f1',
        noteId: 'n1',
        text: 'TA: 145/90 mmHg',
        startOffset: 10,
        endOffset: 26,
        source: NoteFragmentSource.ocr,
        confidence: 0.92,
        fieldKey: 'ta_sistolica',
        bbox: const NormalizedBBox(x: 0.1, y: 0.2, w: 0.3, h: 0.1),
        page: 1,
        orderIndex: 2,
        revision: 3,
        deletedAt: DateTime.utc(2026, 12, 5),
        createdAt: DateTime.utc(2026, 12, 5),
        updatedAt: DateTime.utc(2026, 12, 6),
      );

      final parsed = NoteFragment.fromJson(fragment.toJson());
      expect(parsed, fragment);
      expect(parsed.source, NoteFragmentSource.ocr);
      expect(parsed.bbox, fragment.bbox);
    });

    test('rechaza source inválido y order_index negativo', () {
      expect(
        () => NoteFragment.fromJson({
          'id': 'f1',
          'note_id': 'n1',
          'text': 'x',
          'source': 'desconocido',
          'order_index': 0,
        }),
        throwsFormatException,
      );
      expect(
        () => NoteFragment.fromJson({
          'id': 'f1',
          'note_id': 'n1',
          'text': 'x',
          'source': 'manual',
          'order_index': -1,
        }),
        throwsFormatException,
      );
    });

    test('copyWith puede limpiar campo, bbox y tombstone', () {
      final fragment = NoteFragment(
        id: 'f1',
        noteId: 'n1',
        text: 'x',
        fieldKey: 'campo',
        bbox: const NormalizedBBox(x: 0, y: 0, w: 1, h: 1),
        orderIndex: 0,
        deletedAt: DateTime.utc(2026, 12, 5),
        createdAt: DateTime.utc(2026, 12, 5),
        updatedAt: DateTime.utc(2026, 12, 5),
      );

      final cleared = fragment.copyWith(
        clearFieldKey: true,
        clearBBox: true,
        clearDeletedAt: true,
      );
      expect(cleared.fieldKey, isNull);
      expect(cleared.bbox, isNull);
      expect(cleared.deletedAt, isNull);
    });
  });

  group('NormalizedBBox', () {
    test('valida límites 0..1', () {
      expect(
        const NormalizedBBox(x: 0.1, y: 0.1, w: 0.2, h: 0.2).isValid,
        isTrue,
      );
      expect(
        const NormalizedBBox(x: 0.9, y: 0.1, w: 0.2, h: 0.2).isValid,
        isFalse,
      );
      expect(
        const NormalizedBBox(x: -0.1, y: 0.1, w: 0.2, h: 0.2).isValid,
        isFalse,
      );
    });
  });
}
