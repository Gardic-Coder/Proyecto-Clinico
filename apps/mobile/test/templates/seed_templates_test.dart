import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/asset_template_source.dart';
import 'package:mednexo/templates/registry/template_registry.dart';
import 'package:mednexo/templates/validation/template_validator.dart';

class _DiskAssetTemplatesSource implements OfficialTemplateSource {
  @override
  Future<List<Template>> loadSeedTemplates() async {
    final dir = Directory('assets/templates');
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    return [
      for (final f in files) Template.fromJsonString(await f.readAsString()),
    ];
  }
}

void main() {
  test(
      'Las plantillas semilla oficiales (SOAP, Evolución, Ingreso, Laboratorio) cargan y validan sin errores (#22)',
      () async {
    final registry = TemplateRegistry(
      officialSource: _DiskAssetTemplatesSource(),
    );
    await registry.loadAll();

    const validator = TemplateValidator();
    final seeds = registry.seeds;
    final slugs = seeds.map((t) => t.slug).toSet();

    expect(
      slugs,
      containsAll({'soap', 'evolucion', 'ingreso', 'laboratorio'}),
    );
    expect(seeds.length, greaterThanOrEqualTo(4));

    for (final seed in seeds) {
      expect(seed.origin, TemplateOrigin.seed);
      expect(seed.activeVersion, isNotNull);
      expect(seed.activeVersion!.fields, isNotEmpty);
      expect(validator.validateTemplate(seed), isEmpty);
    }

    // Duplicar una semilla (ej. evolución) debe producir una plantilla editable de usuario.
    final evolucion = registry.bySlug('evolucion')!;
    final copy = await registry.duplicateAsUserTemplate(
      sourceTemplateId: evolucion.id,
      newTemplateId: 'tpl_user_evolucion_copy',
      newVersionId: 'tpl_user_evolucion_copy_v1',
    );
    expect(copy.origin, TemplateOrigin.user);
    expect(copy.activeVersion!.fields.length, evolucion.activeVersion!.fields.length);
  });
}
