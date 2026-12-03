import 'package:flutter/services.dart';

import '../models/calculator_definition.dart';

/// Fuente de calculadoras oficiales empaquetadas con la aplicación.
abstract interface class OfficialCalculatorSource {
  Future<List<CalculatorDefinition>> loadOfficialCalculators();
}

/// Descubre y carga automáticamente todos los archivos JSON ubicados bajo
/// `assets/calculators/` usando [AssetManifest].
///
/// Agregar una calculadora oficial nueva solo requiere colocar su `.json` en
/// `apps/mobile/assets/calculators/` (y sus tests), sin editar código Dart.
class AssetCalculatorSource implements OfficialCalculatorSource {
  AssetCalculatorSource({
    AssetBundle? bundle,
    this.assetPrefix = 'assets/calculators/',
  }) : _bundle = bundle ?? rootBundle;

  final AssetBundle _bundle;
  final String assetPrefix;

  @override
  Future<List<CalculatorDefinition>> loadOfficialCalculators() async {
    final manifest = await AssetManifest.loadFromAssetBundle(_bundle);
    final paths = manifest
        .listAssets()
        .where((p) => p.startsWith(assetPrefix) && p.endsWith('.json'))
        .toList()
      ..sort();

    final definitions = <CalculatorDefinition>[];
    for (final path in paths) {
      final raw = await _bundle.loadString(path);
      final parsed = CalculatorDefinition.fromJsonString(raw);
      definitions.add(parsed.copyWith(origin: CalculatorOrigin.official));
    }
    return definitions;
  }
}

/// Fuente estática en memoria útil para pruebas unitarias sin `AssetBundle`.
class InMemoryOfficialCalculatorSource implements OfficialCalculatorSource {
  const InMemoryOfficialCalculatorSource(this._definitions);

  final List<CalculatorDefinition> _definitions;

  @override
  Future<List<CalculatorDefinition>> loadOfficialCalculators() async => [
        for (final def in _definitions)
          def.copyWith(origin: CalculatorOrigin.official),
      ];
}
