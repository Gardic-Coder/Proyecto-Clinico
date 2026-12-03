import 'field_type.dart';

/// Agrupación visual y lógica opcional de campos dentro de una plantilla.
class SectionDefinition {
  const SectionDefinition({
    required this.key,
    required this.title,
    required this.order,
    this.description,
    this.style = SectionStyle.narrative,
  });

  final String key;
  final String title;
  final int order;
  final String? description;
  final SectionStyle style;

  factory SectionDefinition.fromJson(Map<String, dynamic> json) {
    final key = (json['key'] as String? ?? '').trim();
    final title = (json['title'] as String? ?? '').trim();
    final orderRaw = json['order'];
    if (orderRaw is! int) {
      throw FormatException(
        'sections[$key].order es obligatorio y debe ser entero.',
      );
    }
    final rawStyle = json['style'] as String?;
    final style = rawStyle == null
        ? SectionStyle.narrative
        : SectionStyle.tryParse(rawStyle);
    if (style == null) {
      throw FormatException('sections[$key].style inválido: "$rawStyle".');
    }
    return SectionDefinition(
      key: key,
      title: title,
      order: orderRaw,
      description: (json['description'] as String?)?.trim(),
      style: style,
    );
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'title': title,
        'order': order,
        if (description != null && description!.isNotEmpty)
          'description': description,
        if (style != SectionStyle.narrative) 'style': style.wireName,
      };

  SectionDefinition copyWith({
    String? key,
    String? title,
    int? order,
    String? description,
    SectionStyle? style,
  }) =>
      SectionDefinition(
        key: key ?? this.key,
        title: title ?? this.title,
        order: order ?? this.order,
        description: description ?? this.description,
        style: style ?? this.style,
      );

  @override
  bool operator ==(Object other) =>
      other is SectionDefinition &&
      other.key == key &&
      other.title == title &&
      other.order == order &&
      other.description == description &&
      other.style == style;

  @override
  int get hashCode => Object.hash(key, title, order, description, style);
}
