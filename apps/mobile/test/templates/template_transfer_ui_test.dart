import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/app/state/app_scope.dart';
import 'package:mednexo/features/templates/templates_screen.dart';
import 'package:mednexo/platform/secure/keystore_secure_store.dart';
import 'package:mednexo/storage/local_storage_controller.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:mednexo/templates/transfer/template_transfer.dart';

class _DiskSeedTemplateSource implements OfficialTemplateSource {
  @override
  Future<List<Template>> loadSeedTemplates() async {
    final files = Directory('assets/templates')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    return [
      for (final file in files)
        Template.fromJsonString(await file.readAsString()),
    ];
  }
}

void main() {
  // UI import/export removida en beta v0.2.2 (9bba3f1); servicio cubierto por template_transfer_test.dart.
  testWidgets(
    'importa conflictos como copia y exporta JSON v2',
    skip: true,
    (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async {
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tempDir = Directory.systemTemp.createTempSync('mednexo_tpl_json_');
    final storage = LocalStorageController(
      directoryProvider: () async => tempDir,
      secureStore: InMemorySecureKeyValueStore(),
      officialTemplateSource: _DiskSeedTemplateSource(),
    );
    addTearDown(() async {
      await storage.close();
      storage.dispose();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    await tester.runAsync(() => storage.initialize());
    final registry = storage.templateRegistry!;
    final seed = registry.seeds.first;
    final user = await tester.runAsync(
      () => registry.duplicateAsUserTemplate(
        sourceTemplateId: seed.id,
        newTemplateId: 'tpl_user_import_ui',
        newVersionId: 'tpl_user_import_ui_v1',
      ),
    );
    expect(user, isNotNull);

    await tester.pumpWidget(
      StorageScope(
        storage: storage,
        child: const MaterialApp(home: TemplatesScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Exportar por menú copia el JSON al portapapeles y muestra el diálogo.
    await tester.tap(find.byTooltip('Acciones de plantilla').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exportar JSON v2'));
    await tester.pumpAndSettle();

    expect(find.text('Plantilla exportada (JSON v2)'), findsOneWidget);
    await tester.tap(find.text('Cerrar'));
    await tester.pumpAndSettle();

    // Importar el mismo ID debe ofrecer copia o reemplazo.
    final json = const TemplateTransferService().exportTemplate(user!);
    await tester.tap(find.byKey(const ValueKey('import_template_json')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, json);
    await tester.tap(find.text('Importar'));
    await tester.pumpAndSettle();

    expect(find.text('La plantilla ya existe'), findsOneWidget);
    await tester.tap(find.text('Importar como copia'));
    await tester.pumpAndSettle();

    final users = registry.userTemplates();
    expect(users, hasLength(2));
    expect(users.map((t) => t.id), contains(user.id));
    expect(
      users.where((t) => t.id != user.id).single.activeVersion!.title,
      user.activeVersion!.title,
    );
  });
}
