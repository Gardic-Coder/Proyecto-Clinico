/// Tipo de episodio/asistencia clínica.
enum EncounterType {
  outpatient('outpatient'),
  emergency('emergency'),
  inpatient('inpatient'),
  other('other');

  const EncounterType(this.wireName);

  final String wireName;

  static EncounterType? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final value in values) {
      if (value.wireName == normalized) return value;
    }
    return null;
  }
}

/// Episodio/asistencia que agrupa notas de un paciente.
class Encounter {
  const Encounter({
    required this.id,
    required this.patientId,
    required this.occurredAt,
    required this.type,
    this.reason,
    this.specialty,
    this.location,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  final String id;
  final String patientId;
  final DateTime occurredAt;
  final EncounterType type;
  final String? reason;
  final String? specialty;
  final String? location;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  factory Encounter.fromJson(Map<String, dynamic> json) {
    DateTime? parseOptDate(String key) {
      final raw = json[key];
      if (raw is! String || raw.trim().isEmpty) return null;
      return DateTime.parse(raw.trim()).toUtc();
    }

    final occurredAt = parseOptDate('occurred_at') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final createdAt = parseOptDate('created_at') ?? occurredAt;
    final updatedAt = parseOptDate('updated_at') ?? createdAt;
    final rawType = json['type'] as String?;
    final type = EncounterType.tryParse(rawType);
    if (type == null) {
      throw FormatException('encounter.type inválido: "$rawType".');
    }

    return Encounter(
      id: (json['id'] as String? ?? '').trim(),
      patientId: (json['patient_id'] as String? ?? '').trim(),
      occurredAt: occurredAt,
      type: type,
      reason: (json['reason'] as String?)?.trim(),
      specialty: (json['specialty'] as String?)?.trim(),
      location: (json['location'] as String?)?.trim(),
      createdAt: createdAt,
      updatedAt: updatedAt,
      deletedAt: parseOptDate('deleted_at'),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'patient_id': patientId,
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        'type': type.wireName,
        if (reason != null && reason!.isNotEmpty) 'reason': reason,
        if (specialty != null && specialty!.isNotEmpty)
          'specialty': specialty,
        if (location != null && location!.isNotEmpty) 'location': location,
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
        if (deletedAt != null)
          'deleted_at': deletedAt!.toUtc().toIso8601String(),
      };

  Encounter copyWith({
    String? id,
    String? patientId,
    DateTime? occurredAt,
    EncounterType? type,
    String? reason,
    String? specialty,
    String? location,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) =>
      Encounter(
        id: id ?? this.id,
        patientId: patientId ?? this.patientId,
        occurredAt: occurredAt ?? this.occurredAt,
        type: type ?? this.type,
        reason: reason ?? this.reason,
        specialty: specialty ?? this.specialty,
        location: location ?? this.location,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      );

  @override
  bool operator ==(Object other) =>
      other is Encounter &&
      other.id == id &&
      other.patientId == patientId &&
      other.occurredAt == occurredAt &&
      other.type == type &&
      other.reason == reason &&
      other.specialty == specialty &&
      other.location == location &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt &&
      other.deletedAt == deletedAt;

  @override
  int get hashCode => Object.hash(
        id,
        patientId,
        occurredAt,
        type,
        reason,
        specialty,
        location,
        createdAt,
        updatedAt,
        deletedAt,
      );
}
