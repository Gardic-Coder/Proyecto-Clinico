/// Identificador local del paciente sintético usado durante la transición
/// previa a la UI de selección de paciente (#208) y en migraciones legacy.
const String kPlaceholderPatientId =
    '01950f3a-0000-7000-8000-0000000000ff';

/// Tipo de documento de identidad.
enum PatientDocumentType {
  cedula('cedula'),
  passport('passport'),
  other('other');

  const PatientDocumentType(this.wireName);

  final String wireName;

  static PatientDocumentType? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final value in values) {
      if (value.wireName == normalized) return value;
    }
    return null;
  }
}

/// Sexo registrado del paciente.
enum PatientSex {
  female('female'),
  male('male'),
  other('other'),
  unknown('unknown');

  const PatientSex(this.wireName);

  final String wireName;

  static PatientSex? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final value in values) {
      if (value.wireName == normalized) return value;
    }
    return null;
  }
}

/// Paciente local cifrado. Nunca se sincroniza en claro con el servidor.
class Patient {
  const Patient({
    required this.id,
    required this.displayName,
    this.firstNames,
    this.lastNames,
    this.documentType,
    this.documentNumber,
    this.birthDate,
    this.sex,
    this.phone,
    this.email,
    this.address,
    this.notes,
    this.isPlaceholder = false,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  final String id;
  final String displayName;
  final String? firstNames;
  final String? lastNames;
  final PatientDocumentType? documentType;
  final String? documentNumber;

  /// Fecha ISO `YYYY-MM-DD` (sin hora) para evitar desplazamientos de zona.
  final String? birthDate;
  final PatientSex? sex;
  final String? phone;
  final String? email;
  final String? address;
  final String? notes;
  final bool isPlaceholder;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  factory Patient.placeholder({DateTime? now}) {
    final ts = (now ?? DateTime.now()).toUtc();
    return Patient(
      id: kPlaceholderPatientId,
      displayName: 'Paciente sin identificar',
      isPlaceholder: true,
      createdAt: ts,
      updatedAt: ts,
    );
  }

  factory Patient.fromJson(Map<String, dynamic> json) {
    DateTime? parseOptDate(String key) {
      final raw = json[key];
      if (raw is! String || raw.trim().isEmpty) return null;
      return DateTime.parse(raw.trim()).toUtc();
    }

    final createdAt = parseOptDate('created_at') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final updatedAt = parseOptDate('updated_at') ?? createdAt;

    return Patient(
      id: (json['id'] as String? ?? '').trim(),
      displayName: (json['display_name'] as String? ?? '').trim(),
      firstNames: (json['first_names'] as String?)?.trim(),
      lastNames: (json['last_names'] as String?)?.trim(),
      documentType:
          PatientDocumentType.tryParse(json['document_type'] as String?),
      documentNumber: (json['document_number'] as String?)?.trim(),
      birthDate: (json['birth_date'] as String?)?.trim(),
      sex: PatientSex.tryParse(json['sex'] as String?),
      phone: (json['phone'] as String?)?.trim(),
      email: (json['email'] as String?)?.trim(),
      address: (json['address'] as String?)?.trim(),
      notes: (json['notes'] as String?)?.trim(),
      isPlaceholder: json['is_placeholder'] as bool? ?? false,
      createdAt: createdAt,
      updatedAt: updatedAt,
      deletedAt: parseOptDate('deleted_at'),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'display_name': displayName,
        if (firstNames != null && firstNames!.isNotEmpty)
          'first_names': firstNames,
        if (lastNames != null && lastNames!.isNotEmpty) 'last_names': lastNames,
        if (documentType != null) 'document_type': documentType!.wireName,
        if (documentNumber != null && documentNumber!.isNotEmpty)
          'document_number': documentNumber,
        if (birthDate != null && birthDate!.isNotEmpty)
          'birth_date': birthDate,
        if (sex != null) 'sex': sex!.wireName,
        if (phone != null && phone!.isNotEmpty) 'phone': phone,
        if (email != null && email!.isNotEmpty) 'email': email,
        if (address != null && address!.isNotEmpty) 'address': address,
        if (notes != null && notes!.isNotEmpty) 'notes': notes,
        'is_placeholder': isPlaceholder,
        'created_at': createdAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
        if (deletedAt != null)
          'deleted_at': deletedAt!.toUtc().toIso8601String(),
      };

  Patient copyWith({
    String? id,
    String? displayName,
    String? firstNames,
    String? lastNames,
    PatientDocumentType? documentType,
    String? documentNumber,
    String? birthDate,
    PatientSex? sex,
    String? phone,
    String? email,
    String? address,
    String? notes,
    bool? isPlaceholder,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    bool clearDocumentType = false,
    bool clearSex = false,
  }) =>
      Patient(
        id: id ?? this.id,
        displayName: displayName ?? this.displayName,
        firstNames: firstNames ?? this.firstNames,
        lastNames: lastNames ?? this.lastNames,
        documentType:
            clearDocumentType ? null : (documentType ?? this.documentType),
        documentNumber: documentNumber ?? this.documentNumber,
        birthDate: birthDate ?? this.birthDate,
        sex: clearSex ? null : (sex ?? this.sex),
        phone: phone ?? this.phone,
        email: email ?? this.email,
        address: address ?? this.address,
        notes: notes ?? this.notes,
        isPlaceholder: isPlaceholder ?? this.isPlaceholder,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      );

  @override
  bool operator ==(Object other) =>
      other is Patient &&
      other.id == id &&
      other.displayName == displayName &&
      other.firstNames == firstNames &&
      other.lastNames == lastNames &&
      other.documentType == documentType &&
      other.documentNumber == documentNumber &&
      other.birthDate == birthDate &&
      other.sex == sex &&
      other.phone == phone &&
      other.email == email &&
      other.address == address &&
      other.notes == notes &&
      other.isPlaceholder == isPlaceholder &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt &&
      other.deletedAt == deletedAt;

  @override
  int get hashCode => Object.hash(
        id,
        displayName,
        firstNames,
        lastNames,
        documentType,
        documentNumber,
        birthDate,
        sex,
        phone,
        email,
        address,
        notes,
        isPlaceholder,
        createdAt,
        updatedAt,
        deletedAt,
      );
}
