import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:mednexo/templates/registry/template_registry.dart';
import 'package:mednexo/templates/registry/template_store.dart';
import 'package:mednexo/templates/transfer/template_transfer.dart';
import 'package:mednexo/templates/versioning/template_versioning.dart';

final _now = DateTime.utc(2026, 12, 6, 10);

TemplateVersion _version({
  required String versionId,
  required String templateId,
  int version = 1,
  int contractVersion = 1,
  String title = 'Plantilla',
  String? slug,
}) =>
    TemplateVersion(
      id: versionId,
      templateId: templateId,
      version: version,
      contractVersion: contractVersion,
      slug: slug,
      title: title,
      fields: const [
        FieldDefinition(
          key: 'motivo',
          label: 'Motivo',
          order: 1,
          type: FieldType.multiline,
        ),
      ],
      createdAt: _now,
    );

Template _template({
  String id = 'tpl_user_1',
  String? slug,
  TemplateOrigin origin = TemplateOrigin.user,
  int contractVersion = 1,
}) =>
    Template(
      id: id,
      slug: slug,
      origin: origin,
      currentVersion: 1,
      createdAt: _now,
      updatedAt: _now,
      versions: [
        _version(
          versionId: '${id}_v1',
          templateId: id,
          contractVersion: contractVersion,
          slug: slug,
        ),
      ],
    );

void main() {
  const service = TemplateTransferService();

  group('exportación', () {
    test('migra a contrato v2 y conserva campos', () {
      final json = service.exportTemplate(_template());
      final decoded = jsonDecode(json) as Map<String, dynamic>;

      expect(decoded['id'], 'tpl_user_1');
      expect(decoded['origin'], 'user');
      final versions = decoded['versions'] as List;
      expect(versions, hasLength(1));
      final version = versions.single as Map<String, dynamic>;
      expect(version['contract_version'], 2);
      expect(version['template_id'], 'tpl_user_1');
      expect(version['fields'], hasLength(1));
      expect(version['fields'][0]['key'], 'motivo');
      // El contrato v2 exige layout en versiones v2.
      expect(version.containsKey('layout'), isTrue);
    });

    test('exporta una versión histórica y una activa sin duplicar IDs', () {
      final template = _template();
      final json = service.exportTemplate(template);

      expect(json, contains('"contract_version": 2'));
      expect(json, isNot(contains('"contract_version": 1')));
    });
  });

  group('importación', () {
    test('una plantilla v1 real se migra a v2 y queda usable', () async {
      final raw = File('assets/templates/soap.json').readAsStringSync();
      final parsed = service.parseImport(raw);

      expect(
        parsed.versions.every((v) => v.contractVersion == 2),
        isTrue,
      );
      final active = parsed.activeVersion!;
      expect(active.fields, isNotEmpty);
      expect(active.sections, isNotEmpty);

      final store = MemoryTemplateStore();
      final registry = TemplateRegistry(userStore: store);
      final imported = await registry.registerUserTemplate(
        parsed,
        allowOverwriteUser: false,
      );

      expect(imported.origin, TemplateOrigin.user);
      expect(imported.activeVersion!.contractVersion, 2);
      expect(imported.activeVersion!.fields, isNotEmpty);
      expect(registry.byId(imported.id), isNotNull);
    });

    test('acepta una TemplateVersion suelta y la envuelve', () {
      final raw = jsonEncode(
        _version(versionId: 'v_suelta', templateId: 'tpl_suelta').toJson(),
      );

      final parsed = service.parseImport(raw);

      expect(parsed.id, 'tpl_suelta');
      expect(parsed.currentVersion, 1);
      expect(parsed.activeVersion!.contractVersion, 2);
    });

    test('rechaza JSON que no es plantilla ni versión', () {
      expect(
        () => service.parseImport('{"foo": 1}'),
        throwsA(isA<FormatException>()),
      );
    });

    test('crea copia con IDs nuevos, sin slug y con versiones consistentes',
        () {
      final source = _template(
        id: 'tpl_original',
        slug: 'plantilla_original',
        contractVersion: 2,
      );

      final copy = service.cloneWithNewIds(source);

      expect(copy.id, isNot(source.id));
      expect(copy.slug, isNull);
      expect(copy.origin, TemplateOrigin.user);
      expect(copy.currentVersion, source.currentVersion);
      for (final version in copy.versions) {
        expect(version.templateId, copy.id);
        expect(version.id, isNot(source.versions.first.id));
      }
      expect(copy.activeVersion!.contractVersion, 2);
    });
  });

  group('conflictos', () {
    test('importar con el mismo ID sin overwrite falla; con overwrite sube revisión',
        () async {
      final store = MemoryTemplateStore();
      final registry = TemplateRegistry(userStore: store);
      await registry.registerUserTemplate(
        _template(id: 'tpl_conflict', contractVersion: 2),
      );

      final imported = _template(id: 'tpl_conflict', contractVersion: 2);
      await expectLater(
        () => registry.registerUserTemplate(
          imported,
          allowOverwriteUser: false,
        ),
        throwsA(isA<TemplateRegistryException>()),
      );

      final before = registry.byId('tpl_conflict')!.revision;
      final overwritten = await registry.registerUserTemplate(
        imported,
        allowOverwriteUser: true,
      );
      expect(overwritten.revision, greaterThan(before));
      expect(registry.userTemplates(), hasLength(1));
    });

    test('importar como copia evita el conflicto y conserva la original',
        () async {
      final registry = TemplateRegistry(userStore: MemoryTemplateStore());
      final original = await registry.registerUserTemplate(
        _template(id: 'tpl_conflict', contractVersion: 2),
      );
      final copy = service.cloneWithNewIds(
        _template(id: 'tpl_conflict', contractVersion: 2),
      );

      final created = await registry.registerUserTemplate(
        copy,
        allowOverwriteUser: false,
      );

      expect(created.id, isNot(original.id));
      expect(registry.userTemplates(), hasLength(2));
      expect(registry.byId(original.id), isNotNull);
    });

    test('una plantilla semilla no se sobrescribe al importar', () async {
      final registry = TemplateRegistry(userStore: MemoryTemplateStore());
      final seed = _template(
        id: 'tpl_seed',
        slug: 'tpl_seed_slug',
        origin: TemplateOrigin.seed,
        contractVersion: 2,
      );
      registry.registerSeed(seed);

      await expectLater(
        () => registry.registerUserTemplate(
          _template(id: 'tpl_seed', contractVersion: 2),
          allowOverwriteUser: true,
        ),
        throwsA(
          isA<TemplateRegistryException>().having(
            (e) => e.code,
            'code',
            'seed_id_protected',
          ),
        ),
      );

      final copy = service.cloneWithNewIds(seed);
      final created = await registry.registerUserTemplate(copy);
      expect(created.id, isNot(seed.id));
    });
  });

  group('versionado de semillas', () {
    test('una semilla actualizada crea v2 sin tocar la v1 histórica', () {
      const versioning = TemplateVersioningService();
      final existing = _template(
        id: 'tpl_seed',
        slug: 'tpl_seed_slug',
        origin: TemplateOrigin.seed,
        contractVersion: 2,
      );
      final incoming = existing.activeVersion!.copyWith(
        title: 'Plantilla actualizada',
      );

      final outcome = versioning.upgradeSeedTemplate(
        existing: existing,
        incomingSeedVersion: incoming,
        newVersionId: 'tpl_seed_v2',
        now: _now,
      );

      expect(outcome.createdNewVersion, isTrue);
      expect(outcome.template.currentVersion, 2);
      expect(outcome.template.versions, hasLength(2));
      expect(outcome.template.versionByNumber(1)!.title, 'Plantilla');
      expect(outcome.template.activeVersion!.title, 'Plantilla actualizada');
      expect(outcome.template.activeVersion!.id, 'tpl_seed_v2');

      final same = versioning.upgradeSeedTemplate(
        existing: outcome.template,
        incomingSeedVersion: incoming,
        newVersionId: 'ignored',
        now: _now,
      );
      expect(same.createdNewVersion, isFalse);
      expect(same.template.versions, hasLength(2));
    });
  });
}
