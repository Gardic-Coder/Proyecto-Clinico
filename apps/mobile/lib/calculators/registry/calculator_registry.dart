import '../models/calculator_definition.dart';
import '../validation/calculator_validator.dart';
import 'asset_calculator_source.dart';
import 'calculator_store.dart';

/// Error operativo del registro de calculadoras (colisiones, protección oficial).
class CalculatorRegistryException implements Exception {
  const CalculatorRegistryException({
    required this.code,
    required this.message,
  });

  final String code;
  final String message;

  @override
  String toString() => 'CalculatorRegistryException($code: $message)';
}

/// Registro declarativo unificado de calculadoras oficiales y de usuario.
///
/// Permite descubrir calculadoras oficiales desde assets JSON, registrar o
/// importar calculadoras personalizadas con exactamente el mismo formato JSON,
/// validarlas estáticamente y consultarlas por categoría o búsqueda textual.
class CalculatorRegistry {
  CalculatorRegistry({
    this.officialSource,
    CalculatorStore? userStore,
    CalculatorValidator? validator,
  })  : _userStore = userStore ?? MemoryCalculatorStore(),
        _validator = validator ?? CalculatorValidator();

  final OfficialCalculatorSource? officialSource;
  final CalculatorStore _userStore;
  final CalculatorValidator _validator;

  final Map<String, CalculatorDefinition> _official = {};
  final Map<String, CalculatorDefinition> _user = {};

  /// Carga y valida calculadoras oficiales (si hay fuente) y personalizadas.
  Future<void> loadAll() async {
    if (officialSource != null) {
      final loadedOfficial = await officialSource!.loadOfficialCalculators();
      final nextOfficial = <String, CalculatorDefinition>{};
      for (final def in loadedOfficial) {
        final officialDef = def.copyWith(origin: CalculatorOrigin.official);
        _validator.validateOrThrow(officialDef);
        if (nextOfficial.containsKey(officialDef.id)) {
          throw CalculatorRegistryException(
            code: 'duplicate_official_id',
            message: 'ID oficial duplicado: "${officialDef.id}".',
          );
        }
        nextOfficial[officialDef.id] = officialDef;
      }
      _official
        ..clear()
        ..addAll(nextOfficial);
    }

    final loadedUser = await _userStore.loadUserCalculators();
    final nextUser = <String, CalculatorDefinition>{};
    for (final def in loadedUser) {
      final userDef = def.copyWith(origin: CalculatorOrigin.user);
      _validator.validateOrThrow(userDef);
      if (_official.containsKey(userDef.id)) {
        throw CalculatorRegistryException(
          code: 'official_id_collision',
          message:
              'La calculadora de usuario "${userDef.id}" colisiona con una calculadora oficial.',
        );
      }
      nextUser[userDef.id] = userDef;
    }
    _user
      ..clear()
      ..addAll(nextUser);
  }

  /// Registra una calculadora oficial en memoria tras validarla.
  void registerOfficial(CalculatorDefinition definition) {
    final officialDef = definition.copyWith(origin: CalculatorOrigin.official);
    _validator.validateOrThrow(officialDef);
    if (_user.containsKey(officialDef.id)) {
      throw CalculatorRegistryException(
        code: 'id_collision',
        message:
            'No se puede registrar oficial "${officialDef.id}": existe una calculadora de usuario con el mismo ID.',
      );
    }
    _official[officialDef.id] = officialDef;
  }

  /// Valida, persiste y registra una calculadora personalizada de usuario.
  Future<CalculatorDefinition> registerUserCalculator(
    CalculatorDefinition definition, {
    bool allowOverwriteUser = true,
  }) async {
    final userDef = definition.copyWith(origin: CalculatorOrigin.user);
    _validator.validateOrThrow(userDef);

    if (_official.containsKey(userDef.id)) {
      throw CalculatorRegistryException(
        code: 'official_id_protected',
        message:
            'El ID "${userDef.id}" pertenece a una calculadora oficial. Usa otro ID para tu versión personalizada.',
      );
    }
    if (!allowOverwriteUser && _user.containsKey(userDef.id)) {
      throw CalculatorRegistryException(
        code: 'duplicate_user_id',
        message: 'Ya existe una calculadora personalizada con ID "${userDef.id}".',
      );
    }

    await _userStore.saveUserCalculator(userDef);
    _user[userDef.id] = userDef;
    return userDef;
  }

  /// Importa una calculadora de usuario a partir de una cadena JSON.
  Future<CalculatorDefinition> importUserCalculatorFromJson(
    String rawJson, {
    bool allowOverwriteUser = true,
  }) async {
    final parsed = CalculatorDefinition.fromJsonString(rawJson);
    return registerUserCalculator(
      parsed,
      allowOverwriteUser: allowOverwriteUser,
    );
  }

  /// Exporta cualquier calculadora registrada (oficial o de usuario) a JSON.
  String exportToJson(String id, {bool pretty = true}) {
    final def = byId(id);
    if (def == null) {
      throw CalculatorRegistryException(
        code: 'not_found',
        message: 'No existe ninguna calculadora registrada con ID "$id".',
      );
    }
    return def.toJsonString(pretty: pretty);
  }

  /// Elimina una calculadora de usuario. Protege las oficiales contra borrado.
  Future<bool> removeUserCalculator(String id) async {
    if (_official.containsKey(id)) {
      throw CalculatorRegistryException(
        code: 'official_protected',
        message: 'No se puede eliminar la calculadora oficial "$id".',
      );
    }
    final removed = await _userStore.deleteUserCalculator(id);
    _user.remove(id);
    return removed;
  }

  /// Todas las calculadoras registradas ordenadas por título.
  List<CalculatorDefinition> get all {
    final list = <CalculatorDefinition>[
      ..._official.values,
      ..._user.values,
    ]..sort((a, b) => _normalize(a.title).compareTo(_normalize(b.title)));
    return List.unmodifiable(list);
  }

  /// Calculadoras oficiales empaquetadas.
  List<CalculatorDefinition> get official {
    final list = _official.values.toList()
      ..sort((a, b) => _normalize(a.title).compareTo(_normalize(b.title)));
    return List.unmodifiable(list);
  }

  /// Calculadoras personalizadas creadas o importadas por el usuario.
  List<CalculatorDefinition> get custom {
    final list = _user.values.toList()
      ..sort((a, b) => _normalize(a.title).compareTo(_normalize(b.title)));
    return List.unmodifiable(list);
  }

  /// Busca una calculadora por su ID único.
  CalculatorDefinition? byId(String id) => _official[id] ?? _user[id];

  /// Lista de categorías distintas presentes en el registro.
  List<String> get categories {
    final set = <String>{
      for (final d in _official.values) d.category,
      for (final d in _user.values) d.category,
    };
    final list = set.toList()..sort();
    return List.unmodifiable(list);
  }

  /// Filtra calculadoras por categoría exacta (insensible a mayúsculas/tildes).
  List<CalculatorDefinition> byCategory(String category) {
    final target = _normalize(category);
    return all
        .where((d) => _normalize(d.category) == target)
        .toList(growable: false);
  }

  /// Búsqueda textual insensible a mayúsculas y tildes sobre título, nombre
  /// corto, categoría, etiquetas y descripción.
  List<CalculatorDefinition> search(String query) {
    final normalized = _normalize(query);
    if (normalized.isEmpty) return all;
    final terms = normalized.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);

    return all.where((def) {
      final haystack = _normalize(
        '${def.title} ${def.shortTitle ?? ''} ${def.id} ${def.category} '
        '${def.tags.join(' ')} ${def.description}',
      );
      return terms.every(haystack.contains);
    }).toList(growable: false);
  }

  static String _normalize(String input) {
    const replacements = {
      'á': 'a',
      'é': 'e',
      'í': 'i',
      'ó': 'o',
      'ú': 'u',
      'ü': 'u',
      'ñ': 'n',
    };
    var lower = input.trim().toLowerCase();
    replacements.forEach((k, v) {
      lower = lower.replaceAll(k, v);
    });
    return lower;
  }
}
