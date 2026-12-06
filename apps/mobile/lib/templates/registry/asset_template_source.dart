import 'package:flutter/services.dart';

import '../models/template_models.dart';

/// Fuente de plantillas semilla oficiales empaquetadas con la aplicación.
abstract interface class OfficialTemplateSource {
  Future<List<Template>> loadSeedTemplates();
}

/// Descubre y carga automáticamente todos los archivos JSON ubicados bajo
/// `assets/templates/` usando [AssetManifest].
///
/// Agregar una plantilla semilla nueva (#22) solo requiere colocar su `.json`
/// en `apps/mobile/assets/templates/` (y tests), sin editar código Dart.
class AssetTemplateSource implements OfficialTemplateSource {
  AssetTemplateSource({
    AssetBundle? bundle,
    this.assetPrefix = 'assets/templates/',
  }) : _bundle = bundle ?? rootBundle;

  final AssetBundle _bundle;
  final String assetPrefix;

  @override
  Future<List<Template>> loadSeedTemplates() async {
    final manifest = await AssetManifest.loadFromAssetBundle(_bundle);
    final paths = manifest
        .listAssets()
        .where((p) => p.startsWith(assetPrefix) && p.endsWith('.json'))
        .toList()
      ..sort();

    final templates = <Template>[];
    for (final path in paths) {
      final raw = await _bundle.loadString(path);
      final parsed = Template.fromJsonString(raw);
      templates.add(parsed.copyWith(origin: TemplateOrigin.seed));
    }
    return templates;
  }
}

/// Fuente estática en memoria útil para pruebas unitarias sin `AssetBundle`.
class InMemoryOfficialTemplateSource implements OfficialTemplateSource {
  const InMemoryOfficialTemplateSource(this._templates);

  final List<Template> _templates;

  @override
  Future<List<Template>> loadSeedTemplates() async => [
        for (final tpl in _templates) tpl.copyWith(origin: TemplateOrigin.seed),
      ];
}
