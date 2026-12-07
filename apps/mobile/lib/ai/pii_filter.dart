import '../patients/models/patient.dart';
import 'local_deid.dart';

/// Excepción fail-closed del filtro PII.
class PiiFilterException implements Exception {
  const PiiFilterException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

/// Conteo de entidades redactadas por tipo (sin valores).
class PiiEntityCount {
  const PiiEntityCount({required this.type, required this.count});

  final String type;
  final int count;

  Map<String, dynamic> toJson() => {'type': type, 'count': count};
}

/// Resultado de una redacción PII. El mapping vive solo en esta instancia.
class PiiRedaction {
  const PiiRedaction({
    required this.text,
    required this.mapping,
    required this.entities,
  });

  /// Texto con tokens del contrato `packages/contracts/schemas/pii-tokens.v1.schema.json`
  /// (`[PACIENTE_1]`, `[DOC_1]`, `[TEL_1]`, `[EMAIL_1]`, `[DIRECCION_1]`, `[FECHA_1]`, `[ORG_1]`).
  final String text;

  /// Token → valor original. Nunca debe persistirse ni enviarse al servidor.
  final Map<String, String> mapping;

  final List<PiiEntityCount> entities;

  /// Restaura los tokens con el mapping en memoria.
  String restore(String redacted) {
    var result = redacted;
    for (final entry in mapping.entries) {
      result = result.replaceAll(entry.key, entry.value);
    }
    return result;
  }
}

typedef PiiSpanDetector = List<LocalDeidSpan> Function(String text);

/// Filtro PII determinista de capas 1 y 2 (#210).
///
/// - Capa 1: datos del paciente activo (SQLite → RAM), con matching directo y
///   fuzzy sin distinguir mayúsculas ni tildes.
/// - Capa 2: `LocalDeid.detect` + fechas exactas.
/// - Capa 3: no se usa ML Kit (ADR 0021); la segunda puerta es el gateway del
///   servidor (#229).
///
/// Si cualquier capa lanza o deja identificadores conocidos en el texto, se
/// lanza [PiiFilterException] y la llamada remota debe bloquearse.
class PiiFilter {
  PiiFilter({PiiSpanDetector? spanDetector})
      : _spanDetector = spanDetector ?? LocalDeid.detect;

  final PiiSpanDetector _spanDetector;

  static final RegExp _exactDate = RegExp(
    r'(?<!\d)(?:\d{1,2}[/-]\d{1,2}[/-]\d{2,4}|\d{4}-\d{2}-\d{2})(?!\d)',
  );

  /// Organizaciones con contexto explícito (hospital, clínica, laboratorio…).
  static final RegExp _organization = RegExp(
    r'\b(?:hospital|cl[ií]nica|centro m[eé]dico|laboratorio|universidad|'
    r'instituto|farmacia|seguros?|empresa|compa[ñn][ií]a)\b[^\n,;.]{0,60}',
    caseSensitive: false,
  );

  PiiRedaction redact(String text, {Patient? patient}) {
    try {
      final spans = <_PiiSpan>[
        ..._patientSpans(text, patient),
        ..._spanDetector(text).map(
          (span) => _PiiSpan(
            start: span.start,
            end: span.end,
            type: _tokenType(span.type),
            value: span.value,
            isPatientLayer: false,
          ),
        ),
        for (final match in _exactDate.allMatches(text))
          _PiiSpan(
            start: match.start,
            end: match.end,
            type: 'FECHA',
            value: match.group(0)!,
            isPatientLayer: false,
          ),
        for (final match in _organization.allMatches(text))
          _PiiSpan(
            start: match.start,
            end: match.end - _trailingWhitespace(match.group(0)!),
            type: 'ORG',
            value: match
                .group(0)!
                .trimRight(),
            isPatientLayer: false,
          ),
      ];

      final redaction = _tokenize(text, spans);
      _assertNoKnownIdentifiers(redaction.text, patient);
      return redaction;
    } on PiiFilterException {
      rethrow;
    } catch (e) {
      throw PiiFilterException(
        'El filtro PII falló; se bloquea la llamada remota.',
        cause: e,
      );
    }
  }

  List<_PiiSpan> _patientSpans(String text, Patient? patient) {
    if (patient == null) return const [];
    final candidates = <(String, String)>[
      (patient.displayName, 'PACIENTE'),
      if (patient.firstNames != null) (patient.firstNames!, 'PACIENTE'),
      if (patient.lastNames != null) (patient.lastNames!, 'PACIENTE'),
      if (patient.documentNumber != null) (patient.documentNumber!, 'DOC'),
      if (patient.phone != null) (patient.phone!, 'TEL'),
      if (patient.email != null) (patient.email!, 'EMAIL'),
      if (patient.address != null) (patient.address!, 'DIRECCION'),
    ];

    final spans = <_PiiSpan>[];
    for (final (value, type) in candidates) {
      spans.addAll(_findFuzzy(text, value, type));
    }
    return spans;
  }

  List<_PiiSpan> _findFuzzy(String text, String rawNeedle, String type) {
    final needle = rawNeedle.trim();
    if (needle.length < 3) return const [];
    final foldedText = _fold(text);
    final foldedNeedle = _fold(needle);
    if (foldedNeedle.isEmpty) return const [];

    final spans = <_PiiSpan>[];
    var from = 0;
    while (true) {
      final index = foldedText.indexOf(foldedNeedle, from);
      if (index < 0) break;
      final end = index + foldedNeedle.length;
      final beforeOk = index == 0 || !_isWordChar(foldedText[index - 1]);
      final afterOk = end >= foldedText.length || !_isWordChar(foldedText[end]);
      if (beforeOk && afterOk) {
        spans.add(
          _PiiSpan(
            start: index,
            end: end,
            type: type,
            value: text.substring(index, end),
            isPatientLayer: true,
          ),
        );
      }
      from = index + 1;
    }
    return spans;
  }

  static bool _isWordChar(String char) =>
      RegExp(r'[a-z0-9]').hasMatch(char);

  /// Minúsculas y sin tildes conservando la longitud (para mapear índices).
  static String _fold(String input) {
    const replacements = {
      'á': 'a',
      'à': 'a',
      'ä': 'a',
      'â': 'a',
      'é': 'e',
      'è': 'e',
      'ë': 'e',
      'ê': 'e',
      'í': 'i',
      'ì': 'i',
      'ï': 'i',
      'î': 'i',
      'ó': 'o',
      'ò': 'o',
      'ö': 'o',
      'ô': 'o',
      'ú': 'u',
      'ù': 'u',
      'ü': 'u',
      'û': 'u',
      'ñ': 'n',
    };
    var result = input.toLowerCase();
    replacements.forEach((from, to) => result = result.replaceAll(from, to));
    return result;
  }

  static int _trailingWhitespace(String value) =>
      value.length - value.trimRight().length;

  static String _tokenType(String raw) {
    return switch (raw) {
      'PERSON' => 'PACIENTE',
      'CEDULA' || 'RIF' || 'ID' => 'DOC',
      'TELEFONO' => 'TEL',
      'EMAIL' => 'EMAIL',
      'DIRECCION' || 'LOC' => 'DIRECCION',
      'FECHA' || 'DATE' => 'FECHA',
      _ => raw.toUpperCase(),
    };
  }

  PiiRedaction _tokenize(String text, List<_PiiSpan> rawSpans) {
    final sorted = List<_PiiSpan>.of(rawSpans)
      ..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        if (byStart != 0) return byStart;
        final byLength = (b.end - b.start).compareTo(a.end - a.start);
        if (byLength != 0) return byLength;
        if (a.isPatientLayer != b.isPatientLayer) {
          return a.isPatientLayer ? -1 : 1;
        }
        return a.type.compareTo(b.type);
      });

    final merged = <_PiiSpan>[];
    for (final span in sorted) {
      if (span.start < 0 || span.end <= span.start || span.end > text.length) {
        continue;
      }
      if (merged.isEmpty || span.start >= merged.last.end) {
        merged.add(span);
      } else {
        final current = merged.last;
        final currentLength = current.end - current.start;
        final spanLength = span.end - span.start;
        // Preferir la cobertura más larga evita que un span corto del paciente
        // tape un nombre/organización ya detectado por la capa determinista.
        if (spanLength > currentLength ||
            (spanLength == currentLength &&
                span.isPatientLayer &&
                !current.isPatientLayer)) {
          merged[merged.length - 1] = span;
        }
      }
    }

    final counters = <String, int>{};
    final reverse = <String, String>{};
    final mapping = <String, String>{};
    final typeCounts = <String, int>{};
    final out = StringBuffer();
    var position = 0;

    for (final span in merged) {
      out.write(text.substring(position, span.start));
      final key = '${span.type}\u0000${_fold(span.value)}';
      var token = reverse[key];
      if (token == null) {
        final next = (counters[span.type] ?? 0) + 1;
        counters[span.type] = next;
        token = '[${span.type}_$next]';
        reverse[key] = token;
        mapping[token] = span.value;
      }
      typeCounts[span.type] = (typeCounts[span.type] ?? 0) + 1;
      out.write(token);
      position = span.end;
    }
    out.write(text.substring(position));

    final entities = typeCounts.entries
        .map((entry) => PiiEntityCount(type: entry.key, count: entry.value))
        .toList()
      ..sort((a, b) => a.type.compareTo(b.type));

    return PiiRedaction(
      text: out.toString(),
      mapping: mapping,
      entities: entities,
    );
  }

  void _assertNoKnownIdentifiers(String text, Patient? patient) {
    if (patient == null) return;
    final folded = _fold(text);
    for (final identifier in [
      patient.displayName,
      if (patient.firstNames != null) patient.firstNames!,
      if (patient.lastNames != null) patient.lastNames!,
      if (patient.documentNumber != null) patient.documentNumber!,
      if (patient.phone != null) patient.phone!,
      if (patient.email != null) patient.email!,
      if (patient.address != null) patient.address!,
    ]) {
      final needle = _fold(identifier.trim());
      if (needle.length >= 3 && folded.contains(needle)) {
        throw PiiFilterException(
          'El filtro PII dejó un identificador conocido sin redactar.',
        );
      }
    }
  }
}

class _PiiSpan {
  const _PiiSpan({
    required this.start,
    required this.end,
    required this.type,
    required this.value,
    required this.isPatientLayer,
  });

  final int start;
  final int end;
  final String type;
  final String value;
  final bool isPatientLayer;
}

/// Respuesta de un envío remoto mediado por el filtro PII.
class PiiGatewayResponse<T> {
  const PiiGatewayResponse({required this.response, required this.redaction});

  final T response;

  /// Mapping en RAM para restaurar la respuesta del servidor.
  final PiiRedaction redaction;
}

/// Gateway mínimamente invasivo para integrar el filtro con llamadas remotas.
///
/// Si el filtro falla, [remote] no se invoca (fail-closed).
class PiiGateway {
  PiiGateway({PiiFilter? filter}) : _filter = filter ?? PiiFilter();

  final PiiFilter _filter;

  Future<PiiGatewayResponse<T>> send<T>({
    required String text,
    Patient? patient,
    required Future<T> Function(String redacted) remote,
  }) async {
    final redaction = _filter.redact(text, patient: patient);
    final response = await remote(redaction.text);
    return PiiGatewayResponse(response: response, redaction: redaction);
  }
}
