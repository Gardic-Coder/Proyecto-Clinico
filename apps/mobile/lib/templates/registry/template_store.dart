import '../models/template_models.dart';

/// Persistencia desacoplada para plantillas personalizadas de usuario.
///
/// En #17 se entrega [MemoryTemplateStore]; en #15 se conectará una
/// implementación respaldada por Drift + SQLCipher sin cambiar la API.
abstract interface class TemplateStore {
  Future<List<Template>> loadUserTemplates();

  Future<void> saveUserTemplate(Template template);

  Future<bool> deleteUserTemplate(String id);
}

/// Implementación en memoria de [TemplateStore] (respaldo JSON en RAM).
class MemoryTemplateStore implements TemplateStore {
  MemoryTemplateStore({Iterable<Template> initial = const []}) {
    for (final tpl in initial) {
      _items[tpl.id] = tpl.copyWith(origin: TemplateOrigin.user);
    }
  }

  final Map<String, Template> _items = {};

  @override
  Future<List<Template>> loadUserTemplates() async =>
      List.unmodifiable(_items.values);

  @override
  Future<void> saveUserTemplate(Template template) async {
    _items[template.id] = template.copyWith(origin: TemplateOrigin.user);
  }

  @override
  Future<bool> deleteUserTemplate(String id) async =>
      _items.remove(id) != null;
}
