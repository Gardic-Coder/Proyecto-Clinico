import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/patients/models/encounter.dart';
import 'package:mednexo/patients/models/patient.dart';

void main() {
  group('Patient', () {
    test('round-trip JSON conserva PII, placeholder y tombstone', () {
      final patient = Patient(
        id: 'p1',
        displayName: 'Ana Pérez',
        firstNames: 'Ana',
        lastNames: 'Pérez',
        documentType: PatientDocumentType.cedula,
        documentNumber: 'V-12345678',
        birthDate: '1980-05-12',
        sex: PatientSex.female,
        phone: '+58 412 1234567',
        email: 'ana@example.com',
        address: 'Caracas',
        notes: 'Alergia a penicilina',
        createdAt: DateTime.utc(2026, 12, 5),
        updatedAt: DateTime.utc(2026, 12, 5),
        deletedAt: DateTime.utc(2026, 12, 6),
      );

      final parsed = Patient.fromJson(patient.toJson());
      expect(parsed, patient);
      expect(parsed.documentType, PatientDocumentType.cedula);
      expect(parsed.sex, PatientSex.female);
    });

    test('placeholder usa el id local estable y no es PII real', () {
      final placeholder = Patient.placeholder(now: DateTime.utc(2026, 12, 5));
      expect(placeholder.id, kPlaceholderPatientId);
      expect(placeholder.isPlaceholder, isTrue);
      expect(placeholder.displayName, 'Paciente sin identificar');
    });
  });

  group('Encounter', () {
    test('round-trip JSON conserva paciente, tipo y tombstone', () {
      final encounter = Encounter(
        id: 'e1',
        patientId: 'p1',
        occurredAt: DateTime.utc(2026, 12, 5, 9, 30),
        type: EncounterType.emergency,
        reason: 'Dolor torácico',
        specialty: 'Cardiología',
        location: 'Urgencias',
        createdAt: DateTime.utc(2026, 12, 5, 9, 30),
        updatedAt: DateTime.utc(2026, 12, 5, 10),
        deletedAt: DateTime.utc(2026, 12, 6),
      );

      final parsed = Encounter.fromJson(encounter.toJson());
      expect(parsed, encounter);
      expect(parsed.type, EncounterType.emergency);
    });
  });
}
