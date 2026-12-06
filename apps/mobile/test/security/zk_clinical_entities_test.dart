import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/patients/models/encounter.dart';
import 'package:mednexo/patients/models/patient.dart';
import 'package:mednexo/security/security.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/template_anchor.dart';
import 'package:mednexo/templates/models/template_models.dart';

final _ts = DateTime.utc(2026, 12, 6, 10, 30);
const _patientId = '01950f3a-0000-7000-8000-000000000001';
const _encounterId = '01950f3a-0000-7000-8000-000000000002';
const _noteId = '01950f3a-0000-7000-8000-000000000003';
const _fragmentId = '01950f3a-0000-7000-8000-000000000004';
const _templateId = '01950f3a-0000-7000-8000-000000000005';
const _versionId = '01950f3a-0000-7000-8000-000000000006';
const _anchorId = '01950f3a-0000-7000-8000-000000000007';

ZkClinicalEntityCodec _codec() => ZkClinicalEntityCodec(
      ZkEntityCipher(
        userId: 'user-1',
        masterKey: ZkMasterKey.fromBytes(
          List<int>.generate(32, (i) => i + 1),
          keyVersion: 1,
        ),
        nonceTracker: ZkNonceTracker(),
      ),
    );

void main() {
  group('Entidades clínicas v2', () {
    test('Patient se cifra y descifra sin pérdida', () async {
      final patient = Patient(
        id: _patientId,
        displayName: 'Ana Pérez',
        firstNames: 'Ana',
        lastNames: 'Pérez',
        documentType: PatientDocumentType.cedula,
        documentNumber: '0102030405',
        birthDate: '1980-01-02',
        sex: PatientSex.female,
        phone: '+593 99 123 4567',
        email: 'ana@example.test',
        address: 'Quito',
        notes: 'Alergia a penicilina',
        createdAt: _ts,
        updatedAt: _ts,
      );
      final codec = _codec();
      final blob = await codec.encryptPatient(patient, version: 4);
      final decoded = await codec.decryptPatient(blob);

      expect(decoded.toJson(), patient.toJson());
      expect(blob.entityType, ZkEntityType.patient);
      expect(blob.entityId, _patientId);
      expect(blob.version, 4);

      final serverJson = jsonEncode(blob.toJson());
      expect(serverJson, isNot(contains('Ana Pérez')));
      expect(serverJson, isNot(contains('0102030405')));
      expect(serverJson, isNot(contains('penicilina')));
    });

    test('Encounter se cifra y descifra sin pérdida', () async {
      final encounter = Encounter(
        id: _encounterId,
        patientId: _patientId,
        occurredAt: _ts,
        type: EncounterType.outpatient,
        reason: 'Control de hipertensión',
        specialty: 'Medicina interna',
        location: 'Consultorio 3',
        createdAt: _ts,
        updatedAt: _ts,
      );
      final codec = _codec();
      final blob = await codec.encryptEncounter(encounter, version: 2);
      final decoded = await codec.decryptEncounter(blob);

      expect(decoded.toJson(), encounter.toJson());
      expect(blob.entityType, ZkEntityType.encounter);
    });

    test('Note se cifra y descifra sin pérdida', () async {
      final note = Note(
        id: _noteId,
        patientId: _patientId,
        encounterId: _encounterId,
        templateId: _templateId,
        templateVersion: 1,
        title: 'Evolución del día',
        status: NoteStatus.finalized,
        values: const [
          NoteFieldValue(
            fieldKey: 'motivo_consulta',
            fieldType: FieldType.text,
            value: 'Dolor torácico',
          ),
          NoteFieldValue(
            fieldKey: 'ta_sistolica',
            fieldType: FieldType.number,
            value: 140,
            source: NoteValueSource.manual,
          ),
        ],
        createdAt: _ts,
        updatedAt: _ts,
      );
      final codec = _codec();
      final blob = await codec.encryptNote(note, version: 9);
      final decoded = await codec.decryptNote(blob);

      expect(decoded.toJson(), note.toJson());
      expect(blob.entityType, ZkEntityType.note);
    });

    test('NoteFragment se cifra y descifra sin pérdida', () async {
      final fragment = NoteFragment(
        id: _fragmentId,
        noteId: _noteId,
        text: 'Dolor torácico opresivo desde hace 2 horas.',
        startOffset: 0,
        endOffset: 52,
        source: NoteFragmentSource.asr,
        confidence: 0.94,
        fieldKey: 'motivo_consulta',
        bbox: const AnchorBBox(x: 0.1, y: 0.2, w: 0.5, h: 0.1),
        page: 1,
        orderIndex: 3,
        createdAt: _ts,
        updatedAt: _ts,
      );
      final codec = _codec();
      final blob = await codec.encryptNoteFragment(fragment, version: 1);
      final decoded = await codec.decryptNoteFragment(blob);

      expect(decoded.toJson(), fragment.toJson());
      expect(blob.entityType, ZkEntityType.fragment);
    });

    test('Template se cifra y descifra sin pérdida', () async {
      final anchor = TemplateAnchor(
        id: _anchorId,
        fieldKey: 'motivo_consulta',
        bbox: const AnchorBBox(x: 0.1, y: 0.1, w: 0.4, h: 0.08),
        page: 1,
        exampleText: 'Motivo de consulta',
        order: 1,
      );
      final version = TemplateVersion(
        id: _versionId,
        templateId: _templateId,
        version: 1,
        title: 'SOAP',
        description: 'Plantilla de evolución',
        fields: const [],
        anchors: [anchor],
        createdAt: _ts,
      );
      final template = Template(
        id: _templateId,
        slug: 'soap',
        origin: TemplateOrigin.user,
        currentVersion: 1,
        createdAt: _ts,
        updatedAt: _ts,
        versions: [version],
      );
      final codec = _codec();
      final blob = await codec.encryptTemplate(template, version: 3);
      final decoded = await codec.decryptTemplate(blob);

      expect(decoded.toJson(), template.toJson());
      expect(blob.entityType, ZkEntityType.template);
    });

    test('TemplateAnchor se cifra y descifra sin pérdida', () async {
      final anchor = TemplateAnchor(
        id: _anchorId,
        sectionKey: 's',
        bbox: const AnchorBBox(x: 0.2, y: 0.3, w: 0.3, h: 0.1),
        page: 2,
        exampleText: 'Subjetivo',
        vectorRef: 'vec-1',
        order: 2,
      );
      final codec = _codec();
      final blob = await codec.encryptTemplateAnchor(
        anchor,
        version: 1,
        updatedAt: _ts,
      );
      final decoded = await codec.decryptTemplateAnchor(blob);

      expect(decoded.toJson(), anchor.toJson());
      expect(blob.entityType, ZkEntityType.anchor);
    });

    test('rechaza descifrar un tipo de entidad distinto', () async {
      final patient = Patient(
        id: _patientId,
        displayName: 'Paciente',
        createdAt: _ts,
        updatedAt: _ts,
      );
      final codec = _codec();
      final blob = await codec.encryptPatient(patient, version: 1);

      await expectLater(
        () => codec.decryptNote(blob),
        throwsA(isA<ZkFormatException>()),
      );
    });
  });
}
