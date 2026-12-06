/// Caja normalizada (0..1) sobre una imagen o página.
///
/// Se comparte entre anclas de plantilla y fragmentos de nota para no duplicar
/// la validación geométrica.
class NormalizedBBox {
  const NormalizedBBox({
    required this.x,
    required this.y,
    required this.w,
    required this.h,
  });

  final double x;
  final double y;
  final double w;
  final double h;

  bool get isValid =>
      x >= 0 &&
      y >= 0 &&
      w > 0 &&
      h > 0 &&
      x + w <= 1 &&
      y + h <= 1;

  factory NormalizedBBox.fromJson(Map<String, dynamic> json) {
    double read(String key) {
      final raw = json[key];
      if (raw is! num || !raw.isFinite) {
        throw FormatException('bbox.$key debe ser un número finito.');
      }
      return raw.toDouble();
    }

    return NormalizedBBox(
      x: read('x'),
      y: read('y'),
      w: read('w'),
      h: read('h'),
    );
  }

  Map<String, dynamic> toJson() => {'x': x, 'y': y, 'w': w, 'h': h};

  NormalizedBBox copyWith({
    double? x,
    double? y,
    double? w,
    double? h,
  }) =>
      NormalizedBBox(
        x: x ?? this.x,
        y: y ?? this.y,
        w: w ?? this.w,
        h: h ?? this.h,
      );

  @override
  bool operator ==(Object other) =>
      other is NormalizedBBox &&
      other.x == x &&
      other.y == y &&
      other.w == w &&
      other.h == h;

  @override
  int get hashCode => Object.hash(x, y, w, h);
}
