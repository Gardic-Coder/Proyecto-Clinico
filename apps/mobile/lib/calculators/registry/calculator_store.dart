import '../models/calculator_definition.dart';

/// Persistencia desacoplada para calculadoras personalizadas de usuario.
///
/// En #18 se entrega [MemoryCalculatorStore]; en #15 se conectará una
/// implementación respaldada por Drift + SQLCipher sin cambiar la API.
abstract interface class CalculatorStore {
  Future<List<CalculatorDefinition>> loadUserCalculators();

  Future<void> saveUserCalculator(CalculatorDefinition definition);

  Future<bool> deleteUserCalculator(String id);
}

/// Implementación en memoria de [CalculatorStore] (respaldo JSON en RAM).
class MemoryCalculatorStore implements CalculatorStore {
  MemoryCalculatorStore({Iterable<CalculatorDefinition> initial = const []}) {
    for (final def in initial) {
      _items[def.id] = def.copyWith(origin: CalculatorOrigin.user);
    }
  }

  final Map<String, CalculatorDefinition> _items = {};

  @override
  Future<List<CalculatorDefinition>> loadUserCalculators() async =>
      List.unmodifiable(_items.values);

  @override
  Future<void> saveUserCalculator(CalculatorDefinition definition) async {
    _items[definition.id] = definition.copyWith(origin: CalculatorOrigin.user);
  }

  @override
  Future<bool> deleteUserCalculator(String id) async =>
      _items.remove(id) != null;
}
