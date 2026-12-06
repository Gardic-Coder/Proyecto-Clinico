import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/ai/asr_policy.dart';
import 'package:mednexo/ai/local_asr_service.dart';
import 'package:mednexo/features/notes/note_field_widgets.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('AsrPolicy (#28)', () {
    test('usa Whisper local solo si está activado, soportado y descargado', () {
      expect(
        AsrPolicy.resolve(
          localRequested: true,
          localSupported: true,
          modelDownloaded: true,
          serverAvailable: true,
        ),
        AsrPlan.localWhisper,
      );
    });

    test('hace fallback al servidor si el modelo local falta', () {
      final plan = AsrPolicy.resolve(
        localRequested: true,
        localSupported: true,
        modelDownloaded: false,
        serverAvailable: true,
      );
      expect(plan, AsrPlan.server);
      expect(
        AsrPolicy.fallbackReason(
          localRequested: true,
          localSupported: true,
          modelDownloaded: false,
        ),
        contains('no está descargado'),
      );
    });

    test('en web no intenta cargar modelos y cae al servidor', () {
      final plan = AsrPolicy.resolve(
        localRequested: true,
        localSupported: false,
        modelDownloaded: false,
        serverAvailable: true,
      );
      expect(plan, AsrPlan.server);
      expect(
        AsrPolicy.fallbackReason(
          localRequested: true,
          localSupported: false,
          modelDownloaded: false,
        ),
        contains('no está disponible en esta plataforma'),
      );
    });

    test('sin servidor ni modelo, recomienda dictado nativo', () {
      expect(
        AsrPolicy.resolve(
          localRequested: false,
          localSupported: false,
          modelDownloaded: false,
          serverAvailable: false,
        ),
        AsrPlan.nativeDictation,
      );
      expect(
        AsrPolicy.fallbackReason(
          localRequested: false,
          localSupported: false,
          modelDownloaded: false,
        ),
        isNull,
      );
    });
  });

  group('AiSettings toggle (#28)', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('el ASR local está desactivado y no descarga por defecto', () async {
      final settings = AiSettings();
      addTearDown(settings.dispose);
      await settings.load();

      expect(settings.useLocalAsr, isFalse);
      expect(settings.localModel, LocalWhisperModel.small);
      expect(settings.showOriginalsByDefault, isTrue);
    });

    test('persiste el toggle y el modelo elegido', () async {
      final first = AiSettings();
      addTearDown(first.dispose);
      await first.setUseLocalAsr(true);
      await first.setLocalModel(LocalWhisperModel.base);

      final second = AiSettings();
      addTearDown(second.dispose);
      await second.load();

      expect(second.useLocalAsr, isTrue);
      expect(second.localModel, LocalWhisperModel.base);

      await second.setUseLocalAsr(false);
      final third = AiSettings();
      addTearDown(third.dispose);
      await third.load();
      expect(third.useLocalAsr, isFalse);
    });
  });

  group('Dictado en campos de nota (#28)', () {
    testWidgets('los campos multilínea mantienen dictado/sugerencias activos',
        (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NoteFieldInput(
              field: const FieldDefinition(
                key: 'subjetivo',
                label: 'Subjetivo',
                order: 1,
                type: FieldType.multiline,
              ),
              value: null,
              textController: controller,
              enforceRequired: false,
              onChanged: (_) {},
            ),
          ),
        ),
      );

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.enableSuggestions, isTrue);
      expect(field.autocorrect, isTrue);
      expect(field.keyboardType, TextInputType.multiline);
    });
  });
}
