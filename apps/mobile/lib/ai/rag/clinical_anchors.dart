import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../templates/models/field_definition.dart';
import '../heuristic_field_mapper.dart';
import '../pii_filter.dart';

/// Secciones clínicas canónicas y sus 8 anclas calibradas de
/// `configs/rag/field_anchors_v1.yaml` para mapeo semántico con `e5-small`.
class ClinicalAnchors {
  const ClinicalAnchors._();

  static const Map<String, List<String>> sectionAnchors = {
    'MOTIVO_CONSULTA': [
      'Acude por dolor abdominal de 3 días de evolución',
      'Consulta por fiebre, malestar general y tos seca',
      'Viene a control de tensión arterial y resultados de laboratorio',
      'Refiere cefalea intensa pulsátil desde ayer por la tarde',
      'Paciente traído a urgencias por dificultad respiratoria progresiva',
      'Presenta dolor torácico opresivo irradiado a brazo izquierdo',
      'Acude por cuadro de diarrea acuosa y vómitos desde hace 24 horas',
      'Consulta por caída desde su propia altura con dolor en tobillo derecho',
    ],
    'ANTECEDENTES': [
      'Hipertenso diagnosticado hace 5 años en tratamiento con losartán',
      'Alérgico a la penicilina y a los AINES',
      'Cirugía de apendicectomía en la infancia sin complicaciones',
      'El paciente cuenta que es diabético tipo 2 y toma metformina diaria',
      'Niega alergias medicamentosas conocidas y niega cirugías previas',
      'Antecedente familiar de madre diabética y padre con infarto de miocardio',
      'Fumador de 10 cigarrillos diarios desde hace 15 años, niega alcohol',
      'Asma bronquial en la niñez, actualmente sin crisis ni inhaladores',
    ],
    'EXAMEN_FISICO': [
      'Paciente consciente, orientado, hidratado, frecuencia cardíaca 85 lpm, abdomen blando depresible',
      'Ruidos cardíacos rítmicos sin soplos, murmullo vesicular conservado sin agregados',
      'Tensión arterial 120/80 mmHg, frecuencia respiratoria 18 rpm, temperatura 37.5 grados, saturación 98 por ciento',
      'Abdomen blando, depresible, doloroso a la palpación en fosa ilíaca derecha sin signos de irritación peritoneal',
      'Orofaringe hiperémica sin exudados, cuello móvil sin adenopatías palpables',
      'Examen neurológico sin déficit focal, Glasgow 15 puntos, pupilas isocóricas normorreactivas',
      'Extremidades simétricas sin edemas, pulsos periféricos presentes y llenado capilar menor a 2 segundos',
      'Auscultación pulmonar con crepitantes bibasales y sibilancias espiratorias difusas',
    ],
    'IMPRESION_DIAGNOSTICA': [
      'Se plantea neumonía adquirida en la comunidad',
      'Cuadro compatible con dengue sin signos de alarma',
      'Impresión diagnóstica: crisis hipertensiva tipo urgencia hipertensiva',
      'Sospecha clínica de apendicitis aguda versus gastroenteritis infecciosa',
      'Diagnóstico presuntivo de infección del tracto urinario no complicada',
      'Síndrome coronario agudo a descartar, probable angina inestable',
      'Se concluye descompensación hiperglicémica en paciente diabético conocido',
      'Diagnóstico de esguince de tobillo derecho grado II',
    ],
    'PLAN_TRATAMIENTO': [
      'Se indica amoxicilina 500 mg cada 8 horas por 7 días vía oral',
      'Solicitar hematología completa, química sanguínea y radiografía de tórax',
      'Administrar paracetamol 500 mg cada 6 horas en caso de fiebre o dolor',
      'Hidratación oral abundante, reposo relativo y control en 48 horas',
      'Se inicia losartán 50 mg al día y dieta hiposódica estricta',
      'Referir a valoración por cardiología y realizar electrocardiograma de 12 derivaciones',
      'Explicar signos de alarma para acudir de inmediato a emergencia',
      'Indicar hidratación parenteral con solución fisiológica 0.9 por ciento y observación',
    ],
  };

  /// Resuelve los textos ancla relevantes para un campo de plantilla cualquiera
  /// (tanto plantillas base SOAP/Evolución como plantillas personalizadas).
  static List<String> anchorsForField(
    FieldDefinition field, {
    String? sectionTitle,
    List<String> userExamples = const [],
  }) {
    final norm = HeuristicFieldMapper.normalize(
      '${field.key} ${field.label} ${sectionTitle ?? ''} ${field.aiHints.join(' ')}',
    );
    final out = <String>[];
    final seen = <String>{};

    void add(String s) {
      final clean = s.trim();
      if (clean.length < 3 || !seen.add(clean)) return;
      out.add(clean);
    }

    // 1) Anclas personalizadas del propio médico (adaptación de vocabulario).
    for (final ex in userExamples) {
      add(ex);
    }

    // 2) Anclas clínicas calibradas según rol detectado del campo.
    if (_matchesAny(norm, const [
      'motivo',
      'enfermedad actual',
      'subjetivo',
      'sintoma',
      'padecimiento',
      'evolucion',
    ])) {
      for (final a in sectionAnchors['MOTIVO_CONSULTA']!) {
        add(a);
      }
    }
    if (_matchesAny(norm, const [
      'antecedente',
      'alergia',
      'medicacion habitual',
      'patologico',
      'quirurgico',
      'habito',
      'familiar',
    ])) {
      for (final a in sectionAnchors['ANTECEDENTES']!) {
        add(a);
      }
    }
    if (_matchesAny(norm, const [
      'examen fisico',
      'exploracion',
      'hallazgo',
      'objetivo',
      'signos vitales',
      'auscultacion',
    ])) {
      for (final a in sectionAnchors['EXAMEN_FISICO']!) {
        add(a);
      }
    }
    if (_matchesAny(norm, const [
      'diagnost',
      'impresion',
      'analisis',
      'cie',
      'conclusion',
      'sindrome',
    ])) {
      for (final a in sectionAnchors['IMPRESION_DIAGNOSTICA']!) {
        add(a);
      }
    }
    if (_matchesAny(norm, const [
      'plan',
      'tratamiento',
      'indicacion',
      'conducta',
      'manejo',
      'pendiente',
      'prescripcion',
      'seguimiento',
    ])) {
      for (final a in sectionAnchors['PLAN_TRATAMIENTO']!) {
        add(a);
      }
    }

    // 3) Siempre incluir la etiqueta y aiHints propios para soportar plantillas
    // creadas por el médico aunque no encajen en las 5 secciones estándar.
    add(field.label);
    if (sectionTitle != null && sectionTitle.trim().isNotEmpty) {
      add('${field.label}: $sectionTitle');
    }
    for (final hint in field.aiHints) {
      add(hint);
    }

    return out;
  }

  static bool _matchesAny(String norm, List<String> needles) {
    for (final needle in needles) {
      if (norm.contains(needle)) return true;
    }
    return false;
  }
}

/// Almacén local de adaptación al vocabulario del médico.
///
/// Cada vez que el médico reasigna manualmente un fragmento a un campo en la
/// libreta, se guarda una versión **libre de PII** (redactada con [LocalDeid])
/// como ejemplo personal para mejorar el mapeo semántico futuro en esa plantilla.
class UserVocabularyStore {
  static const String _kPrefKey = 'mednexo.rag.user_vocab.v1';
  static const int maxExamplesPerField = 12;

  Map<String, List<String>> _cache = {};
  bool _loaded = false;

  static String _bucketKey(String templateId, String fieldKey) =>
      '$templateId::$fieldKey';

  Future<void> load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kPrefKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _cache = {
            for (final entry in decoded.entries)
              if (entry.value is List)
                entry.key: (entry.value as List)
                    .map((e) => e.toString())
                    .where((s) => s.trim().isNotEmpty)
                    .toList(),
          };
        }
      }
    } catch (_) {
      // Silencioso en entornos de test sin SharedPreferences.
    }
    _loaded = true;
  }

  List<String> examplesFor(String templateId, String fieldKey) {
    return List<String>.unmodifiable(
      _cache[_bucketKey(templateId, fieldKey)] ?? const [],
    );
  }

  int get totalExamples =>
      _cache.values.fold<int>(0, (acc, list) => acc + list.length);

  /// Registra una corrección manual del médico eliminando cualquier PII antes
  /// de persistir el vocabulario en disco.
  Future<void> recordCorrection({
    required String templateId,
    required String fieldKey,
    required String rawFragmentText,
  }) async {
    await load();
    final trimmed = rawFragmentText.trim();
    if (trimmed.length < 4) return;

    // Nunca persistir PHI/PII en SharedPreferences: solo conservar phrasing clínico.
    final safeText = PiiFilter().redact(trimmed).text.trim();
    if (safeText.length < 4) return;

    final key = _bucketKey(templateId, fieldKey);
    final list = List<String>.from(_cache[key] ?? const <String>[]);
    list.removeWhere((e) => e.toLowerCase() == safeText.toLowerCase());
    list.insert(0, safeText);
    if (list.length > maxExamplesPerField) {
      list.removeRange(maxExamplesPerField, list.length);
    }
    _cache[key] = list;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPrefKey, jsonEncode(_cache));
    } catch (_) {
      // Silencioso si SharedPreferences no está inicializado.
    }
  }

  Future<void> clear() async {
    _cache.clear();
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kPrefKey);
    } catch (_) {}
  }
}
