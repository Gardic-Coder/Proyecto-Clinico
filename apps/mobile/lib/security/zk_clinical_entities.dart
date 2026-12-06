import '../patients/models/encounter.dart';
import '../patients/models/patient.dart';
import '../templates/models/note_fragment.dart';
import '../templates/models/note_models.dart';
import '../templates/models/template_anchor.dart';
import '../templates/models/template_models.dart';
import 'zk_entity_cipher.dart';
import 'zk_entity_type.dart';
import 'zk_exceptions.dart';

/// Cifra/descifra las seis entidades clínicas sincronizables (ADR 0018 §2.4).
///
/// La app sigue usando los modelos de dominio; este codec solo transforma
/// `toJson()` en [EncryptedEntity] y viceversa. La versión monotónica se pasa
/// explícitamente porque los modelos locales no la persisten todavía (#253).
class ZkClinicalEntityCodec {
  const ZkClinicalEntityCodec(this.cipher);

  final ZkEntityCipher cipher;

  Future<EncryptedEntity> encryptPatient(
    Patient patient, {
    required int version,
    DateTime? updatedAt,
  }) =>
      cipher.encrypt(
        entityType: ZkEntityType.patient,
        entityId: patient.id,
        version: version,
        payload: patient.toJson(),
        updatedAt: updatedAt ?? patient.updatedAt,
        deletedAt: patient.deletedAt,
      );

  Future<Patient> decryptPatient(EncryptedEntity blob) async {
    _ensureType(blob, ZkEntityType.patient);
    final patient = Patient.fromJson(await cipher.decrypt(blob));
    _ensureId(patient.id, blob.entityId);
    return patient;
  }

  Future<EncryptedEntity> encryptEncounter(
    Encounter encounter, {
    required int version,
    DateTime? updatedAt,
  }) =>
      cipher.encrypt(
        entityType: ZkEntityType.encounter,
        entityId: encounter.id,
        version: version,
        payload: encounter.toJson(),
        updatedAt: updatedAt ?? encounter.updatedAt,
        deletedAt: encounter.deletedAt,
      );

  Future<Encounter> decryptEncounter(EncryptedEntity blob) async {
    _ensureType(blob, ZkEntityType.encounter);
    final encounter = Encounter.fromJson(await cipher.decrypt(blob));
    _ensureId(encounter.id, blob.entityId);
    return encounter;
  }

  Future<EncryptedEntity> encryptNote(
    Note note, {
    required int version,
    DateTime? updatedAt,
  }) =>
      cipher.encrypt(
        entityType: ZkEntityType.note,
        entityId: note.id,
        version: version,
        payload: note.toJson(),
        updatedAt: updatedAt ?? note.updatedAt,
        deletedAt: note.deletedAt,
      );

  Future<Note> decryptNote(EncryptedEntity blob) async {
    _ensureType(blob, ZkEntityType.note);
    final note = Note.fromJson(await cipher.decrypt(blob));
    _ensureId(note.id, blob.entityId);
    return note;
  }

  Future<EncryptedEntity> encryptNoteFragment(
    NoteFragment fragment, {
    required int version,
    DateTime? updatedAt,
  }) =>
      cipher.encrypt(
        entityType: ZkEntityType.fragment,
        entityId: fragment.id,
        version: version,
        payload: fragment.toJson(),
        updatedAt: updatedAt ?? fragment.updatedAt,
        deletedAt: fragment.deletedAt,
      );

  Future<NoteFragment> decryptNoteFragment(EncryptedEntity blob) async {
    _ensureType(blob, ZkEntityType.fragment);
    final fragment = NoteFragment.fromJson(await cipher.decrypt(blob));
    _ensureId(fragment.id, blob.entityId);
    return fragment;
  }

  Future<EncryptedEntity> encryptTemplate(
    Template template, {
    required int version,
    DateTime? updatedAt,
  }) =>
      cipher.encrypt(
        entityType: ZkEntityType.template,
        entityId: template.id,
        version: version,
        payload: template.toJson(),
        updatedAt: updatedAt ?? template.updatedAt,
        deletedAt: template.deletedAt,
      );

  Future<Template> decryptTemplate(EncryptedEntity blob) async {
    _ensureType(blob, ZkEntityType.template);
    final template = Template.fromJson(await cipher.decrypt(blob));
    _ensureId(template.id, blob.entityId);
    return template;
  }

  Future<EncryptedEntity> encryptTemplateAnchor(
    TemplateAnchor anchor, {
    required int version,
    DateTime? updatedAt,
  }) =>
      cipher.encrypt(
        entityType: ZkEntityType.anchor,
        entityId: anchor.id,
        version: version,
        payload: anchor.toJson(),
        updatedAt: updatedAt ?? DateTime.now(),
      );

  Future<TemplateAnchor> decryptTemplateAnchor(EncryptedEntity blob) async {
    _ensureType(blob, ZkEntityType.anchor);
    final anchor = TemplateAnchor.fromJson(await cipher.decrypt(blob));
    _ensureId(anchor.id, blob.entityId);
    return anchor;
  }

  void _ensureType(EncryptedEntity blob, ZkEntityType expected) {
    if (blob.entityType != expected) {
      throw ZkFormatException(
        'Se esperaba ${expected.wireName} y llegó '
        '${blob.entityType.wireName}.',
      );
    }
  }

  void _ensureId(String actual, String expected) {
    if (actual != expected) {
      throw ZkFormatException(
        'El id descifrado no coincide con entity_id del blob.',
      );
    }
  }
}
