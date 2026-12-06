/// Tipos de entidad clínica sincronizables como blob cifrado (ADR 0018 §2.4).
enum ZkEntityType {
  patient('patient'),
  encounter('encounter'),
  note('note'),
  fragment('fragment'),
  template('template'),
  anchor('anchor');

  const ZkEntityType(this.wireName);

  final String wireName;

  static ZkEntityType? tryParse(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    for (final value in values) {
      if (value.wireName == normalized) return value;
    }
    return null;
  }
}
