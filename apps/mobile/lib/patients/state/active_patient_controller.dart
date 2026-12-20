import 'package:flutter/foundation.dart';

import '../models/patient.dart';

/// Paciente activo de la sesión y contexto PII asociado (#208).
///
/// Vive solo en memoria: el ID del paciente no se persiste en preferencias.
/// La UI de notas y el timeline consumen este controlador; el filtro PII (#210)
/// puede usar [redactKnownIdentifiers] para no enviar identificadores conocidos
/// a servicios externos.
class ActivePatientController extends ChangeNotifier {
  Patient? _patient;

  Patient? get patient => _patient;
  String? get patientId => _patient?.id;
  bool get hasPatient => _patient != null;

  void select(Patient patient) {
    if (_patient?.id == patient.id &&
        _patient?.updatedAt == patient.updatedAt) {
      return;
    }
    _patient = patient;
    notifyListeners();
  }

  void clear() {
    if (_patient == null) return;
    _patient = null;
    notifyListeners();
  }

  /// Identificadores directos del paciente activo, de más a menos específicos.
  List<String> get knownIdentifiers {
    final patient = _patient;
    if (patient == null) return const [];
    final values = <String>[
      patient.displayName,
      if (patient.firstNames != null) patient.firstNames!,
      if (patient.lastNames != null) patient.lastNames!,
      if (patient.documentNumber != null) patient.documentNumber!,
      if (patient.phone != null) patient.phone!,
      if (patient.email != null) patient.email!,
    ];
    return values
        .map((value) => value.trim())
        .where((value) => value.length >= 3)
        .toSet()
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length));
  }

  /// Sustituye los identificadores conocidos del paciente por `[PACIENTE]`.
  String redactKnownIdentifiers(String text) {
    var result = text;
    for (final identifier in knownIdentifiers) {
      result = result.replaceAll(
        RegExp(RegExp.escape(identifier), caseSensitive: false),
        '[PACIENTE]',
      );
    }
    return result;
  }
}
