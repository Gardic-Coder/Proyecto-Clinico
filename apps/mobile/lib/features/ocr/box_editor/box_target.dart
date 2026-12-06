/// Tipo de destino de plantilla al que se puede asignar una caja.
enum BoxTargetKind { field, section }

/// Campo o sección de la plantilla que puede recibir una caja OCR.
class BoxTargetOption {
  const BoxTargetOption({
    required this.key,
    required this.label,
    required this.kind,
  });

  final String key;
  final String label;
  final BoxTargetKind kind;

  bool get isField => kind == BoxTargetKind.field;
  bool get isSection => kind == BoxTargetKind.section;
}
