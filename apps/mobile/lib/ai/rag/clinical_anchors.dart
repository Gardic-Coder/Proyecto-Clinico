import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../templates/models/field_definition.dart';
import '../heuristic_field_mapper.dart';
import '../pii_filter.dart';

/// Secciones clínicas canónicas y sus anclas calibradas para mapeo semántico
/// con `intfloat/multilingual-e5-small` (incluye SOAP y Nota de Ingreso).
class ClinicalAnchors {
  const ClinicalAnchors._();

  static const Map<String, List<String>> sectionAnchors = {
    'DATOS_PACIENTE': [
      'Apellidos y nombres del paciente, edad, documento de identidad',
      'Fecha de nacimiento, lugar de nacimiento, dirección de domicilio',
      'Ocupación, grado de instrucción, religión, estado civil, fecha de ingreso',
    ],
    'MOTIVO_CONSULTA': [
      'Acude por dolor abdominal de 3 días de evolución',
      'Consulta por fiebre, malestar general y tos seca',
      'Viene a control de tensión arterial y resultados de laboratorio',
      'Refiere cefalea intensa pulsátil desde ayer por la tarde',
      'Paciente traído a urgencias por dificultad respiratoria progresiva',
      'Sensación de falta de aire progresiva al caminar y opresión en el pecho',
      'Presenta dolor torácico opresivo irradiado a brazo izquierdo',
      'Acude por cuadro de diarrea acuosa y vómitos desde hace 24 horas',
      'Consulta por caída desde su propia altura con dolor en tobillo derecho',
    ],
    'ENFERMEDAD_ACTUAL': [
      'Se trata de paciente masculino o femenino natural y procedente de la localidad',
      'Quien es traído por familiares por presentar disnea en reposo y tos con expectoración',
      'Familiar refiere inicio de enfermedad actual hace tres horas cuando comienza a presentar síntomas',
      'Inicio progresivo limitante de sus actividades motivo por el cual acude al centro hospitalario',
      'Evaluado por equipo médico de guardia y se decide su ingreso hospitalario',
    ],
    'ANTECEDENTES_PERSONALES': [
      'Hipertenso diagnosticado hace 5 años en tratamiento con losartán',
      'Cardiovasculares: hipertensión arterial, insuficiencia cardíaca, EPOC diagnosticada previamente',
      'Endocrinometabólicos: niega diabetes mellitus, hipertiroidismo, hipotiroidismo',
      'Infectocontagiosos: niega paludismo, dengue, COVID-19, infecciones de transmisión sexual',
      'Quirúrgicos: apendicectomía, cesárea segmentaria, tonsilectomía, colecistectomía sin complicaciones',
      'Operado de vesícula, apéndice o hernia hace años; antecedente quirúrgico previo',
      'Alérgico a penicilinas, AINES o medicamentos conocidos; traumáticos niega',
      'Ginecoobstétricos: menarquia, gestas, partos, cesáreas, abortos',
      'Fumador de 15 cigarrillos al día, hábito etílico o café diario, niega drogas ilícitas',
    ],
    'ANTECEDENTES_FAMILIARES': [
      'Madre fallecida o viva, antecedentes familiares de diabetes e hipertensión arterial',
      'Padre fallecido por infarto agudo de miocardio o complicación respiratoria',
      'Hermanos e hijos vivos o fallecidos, antecedente familiar de cáncer de mama',
      'Hábitos psicobiológicos: alimentación variada, sueño reparador nocturno sin siestas',
    ],
    'EXAMEN_FUNCIONAL': [
      'Examen funcional general: niega fiebre, escalofríos, pérdida de peso, diaforesis, astenia',
      'Piel: niega palidez, prurito, cianosis, ictericia; cabeza: niega cefalea, vértigos, alopecia',
      'Ojos: niega amaurosis, fotofobia, diplopía; oídos: niega otalgia, otorragia, otorrea, tinnitus',
      'Nariz: niega rinorrea, obstrucción nasal, epistaxis; orofaringe: niega odinofagia, halitosis',
      'Respiratorio funcional: refiere tos con expectoración y disnea, niega hemoptisis',
      'Cardiovascular funcional: niega palpitaciones, dolor retroesternal',
      'Gastrointestinal: niega vómitos, náuseas, hematemesis, melena, evacuaciones líquidas',
      'Genitourinario: niega disuria; osteoarticular: refiere mialgia, niega artralgia; neurológico: niega síncope',
    ],
    'EXAMEN_FISICO': [
      'General: facie simétrica, constitución endomórfica, decúbito supino o sedente',
      'Tensión arterial 120/80 mmHg, frecuencia cardíaca 84 lpm, frecuencia respiratoria 18 rpm, saturación 99%',
      'Piel turgencia y elasticidad conservada o disminuida, llenado capilar menor a 3 segundos',
      'Normocéfalo, escleras blancas, conductos auditivos permeables, mucosa oral sin lesiones, cuello móvil sin adenopatías',
      'Tórax simétrico normoexpansible o hipoexpansible, murmullo vesicular presente, sin agregados o con crepitantes',
      'Ruidos cardíacos rítmicos y regulares, R1 y R2 normales, sin soplos ni galope, ápex en 5to espacio intercostal',
      'Abdomen globoso o plano, ruidos hidroaéreos presentes, blando, depresible, no doloroso, sin visceromegalias',
      'Neurológico vigil consciente orientado en tiempo espacio y persona, reflejos osteotendinosos ++/++++, fuerza muscular V/V',
    ],
    'IMPRESION_DIAGNOSTICA': [
      'Se plantea neumonía adquirida en la comunidad',
      'Cuadro compatible con dengue sin signos de alarma',
      'Impresión diagnóstica: crisis hipertensiva tipo urgencia hipertensiva',
      'Sospecha clínica de accidente cerebrovascular o evento vascular cerebral',
      'Diagnóstico presuntivo de infección del tracto urinario no complicada',
      'Síndrome coronario agudo a descartar, probable angina inestable',
      'Se concluye descompensación hiperglicémica o cetoacidosis en paciente diabético',
      'Diagnóstico clínico, analítico, epidemiológico e imagenológico presuntivo',
    ],
    'PARACLINICOS': [
      'Resultados de laboratorio: hemoglobina 12 g/dL, leucocitos elevados, glicemia, urea y creatinina',
      'Electrolitos séricos normales, tiempos de coagulación PT, PTT y uroanálisis patológico',
      'Hallazgos en radiografía de tórax con infiltrado basal, tomografía o electrocardiograma',
    ],
    'PLAN_TRATAMIENTO': [
      'Se indica amoxicilina 500 mg cada 8 horas por 7 días vía oral',
      'Solicitar radiografía de tórax, hemograma completo, perfil lipídico y electrocardiograma',
      'Plan terapéutico: inhibidor de bomba de protones, diuréticos, insulinoterapia, antibióticos, analgesia, antihipertensivos',
      'Plan educacional: orientar al paciente y familiares sobre las patologías y su manejo',
      'Hidratación oral abundante, reposo relativo y control en 48 horas',
      'Se inicia losartán 50 mg al día y dieta hiposódica estricta',
      'Referir a valoración especializada y explicar signos de alarma para acudir a emergencia',
    ],
  };

  /// Resuelve los textos ancla relevantes para un campo de plantilla cualquiera
  /// (tanto plantillas base SOAP/Ingreso como plantillas personalizadas).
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
    if (_matchesAny(norm, const ['datos_paciente', 'datos del paciente', 'apellidos', 'cedula', 'nacimiento'])) {
      for (final a in sectionAnchors['DATOS_PACIENTE']!) {
        add(a);
      }
    }
    if (_matchesAny(norm, const ['motivo', 'motivo_ingreso', 'razon principal'])) {
      for (final a in sectionAnchors['MOTIVO_CONSULTA']!) {
        add(a);
      }
    }
    if (_matchesAny(norm, const ['enfermedad actual', 'enfermedad_actual', 'subjetivo', 'anamnesis'])) {
      for (final a in sectionAnchors['ENFERMEDAD_ACTUAL']!) {
        add(a);
      }
    }
    if (_matchesAny(norm, const ['antecedentes_familiares', 'familiares', 'madre', 'padre'])) {
      for (final a in sectionAnchors['ANTECEDENTES_FAMILIARES']!) {
        add(a);
      }
    } else if (_matchesAny(norm, const [
      'antecedente',
      'alergia',
      'medicacion habitual',
      'patologico',
      'quirurgico',
      'gineco',
    ])) {
      for (final a in sectionAnchors['ANTECEDENTES_PERSONALES']!) {
        add(a);
      }
    }
    if (_matchesAny(norm, const ['examen_funcional', 'examen funcional', 'funcional', 'aparatos y sistemas'])) {
      for (final a in sectionAnchors['EXAMEN_FUNCIONAL']!) {
        add(a);
      }
    }
    if (_matchesAny(norm, const [
      'examen fisico',
      'examen_fisico',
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
      'presuntiv',
    ])) {
      for (final a in sectionAnchors['IMPRESION_DIAGNOSTICA']!) {
        add(a);
      }
    }
    if (_matchesAny(norm, const ['paraclinico', 'laboratorio', 'rx de torax', 'imagen'])) {
      for (final a in sectionAnchors['PARACLINICOS']!) {
        add(a);
      }
    }
    if (_matchesAny(norm, const [
      'plan',
      'tratamiento',
      'indicacion',
      'conducta',
      'manejo',
      'ordenes',
      'terapeutico',
      'educacional',
    ])) {
      for (final a in sectionAnchors['PLAN_TRATAMIENTO']!) {
        add(a);
      }
    }

    // 3) Siempre incluir la etiqueta y aiHints propios para soportar plantillas
    // creadas por el médico aunque no encajen en las secciones estándar.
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
/// libreta, se guarda una versión **libre de PII** (redactada con [PiiFilter])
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
