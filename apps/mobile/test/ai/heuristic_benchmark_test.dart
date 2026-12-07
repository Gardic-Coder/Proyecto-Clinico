import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/ai/field_mapping.dart';
import 'package:mednexo/features/notebook/smart_notepad_controller.dart';
import 'package:mednexo/templates/models/template_models.dart';

TemplateVersion _loadAssetTemplate(String fileName) {
  final raw = File('assets/templates/$fileName').readAsStringSync();
  return Template.fromJsonString(raw).activeVersion!;
}

class _BenchmarkCase {
  const _BenchmarkCase({
    required this.name,
    required this.templateFile,
    required this.text,
    required this.expectedSnippetsByLabelPrefix,
    this.forbiddenInObservations = const [],
  });

  final String name;
  final String templateFile;
  final String text;
  final Map<String, List<String>> expectedSnippetsByLabelPrefix;
  final List<String> forbiddenInObservations;
}

void main() {
  final cases = <_BenchmarkCase>[
    const _BenchmarkCase(
      name: '1. Ingreso completo con typos y plan estructurado',
      templateFile: 'ingreso.json',
      text: '''
RESUMEN DE INGRESO
APELLIDOS, Nombres: Demo Uno
EDAD: 71 AÑOS
C.I: 00000001
FECHA DE NACIMIENTO: 01/01/1955
LUGAR DE NACIMIENTO: Ciudad Sintética
DIRECCIÓN: Avenida Central casa 10
OCUPACIÓN: Jubilado
GRADO DE INSTRUCCIÓN: Bachiller
RELIGIÓN: Católico
ESTADO CIVIL: Casado
FECHA DE INGRESO: 01/12/2026
SE TRATA DE PACIENTE MASCULINO DE 71 AÑOS DE EDAD NATURAL Y PROCEDENTE DE LA LOCALIDAD CON DIAGNÓSTICOS PATOLÓGICOS CONOCIDOS DE HTA ESTADIO II Y EPOC, QUIEN ES TRAÍDO POR FAMILIAR POR PRESENTAR ORTOPNEA Y TOS CON EXPECTORACIÓN DE 3 HORAS DE EVOLUCIÓN.
ANTECEDENTES PERSONALES:
CARDIOVASCULARES: Hipertensión arterial diagnosticada en 2018.
ENDROCRINOMETABOLICOS: Niega diabetes mellitus.
INFECTOCONTAGIOSO: Niega paludismo y dengue.
QUIRÚRGICOS: Tonsilectomía.
TRAUMÁTICOS: Niega.
ALERGIA A MEDICAMENTOS: Niega.
HÁBITOS PSICOBIOLÓGICOS:
ALIMENTACIÓN: Variada.
TABÁQUICOS: 15 cigarros diarios desde los 18 años.
ETÍLICOS: Niega.
DROGAS ILÍCITAS: Niega.
SUEÑO: 6 horas nocturnas, reparador.
ANTECEDENTES FAMILIARES:
MADRE: Fallecida, 88 años.
PADRE: Fallecido, complicación quirúrgica.
HERMANOS: 2 masculinos.
HIJOS: 3 hijos aparentemente sanos.
EXAMEN FUNCIONAL:
GENERAL: Niega fiebre, pérdida de peso.
RESPIRATORIO: Tos con expectoración y disnea en reposo.
CARDIOVASCULAR: Niega palpitaciones.
EXAMEN FÍSICO:
SIGNOS VITALES: TA 140/85 mmHg, FC 88 lpm, FR 20 rpm, SatO2 95%.
RESPIRATORIO: Tórax hipoexpansible, crepitantes bibasales.
IMPRESIÓN DIAGNÓSTICA:
1. Insuficiencia cardíaca descompensada.
PARACLÍNICOS DE INGRESO
LABORATORIOS: Leucocitos 11.200/mm3, Hb 12.8 g/dL.
RX DE TÓRAX: Cardiomegalia grado II.
PLAN DE TRABAJO
DIAGNÓSTICO: Hematología completa, ECG, Rx de tórax PA.
TERAPÉUTICO: Diurético de asa IV, oxígeno suplementario.
EDUCACIONAL: Orientar a familiares sobre signos de alarma.
''',
      expectedSnippetsByLabelPrefix: {
        'Datos del paciente': ['EDAD: 71 AÑOS', 'ESTADO CIVIL: Casado'],
        'Enfermedad actual': ['SE TRATA DE PACIENTE'],
        'Antecedentes personales': [
          'CARDIOVASCULARES:',
          'ENDROCRINOMETABOLICOS:',
          'DROGAS ILÍCITAS:',
          'SUEÑO:',
        ],
        'Antecedentes familiares': ['MADRE:', 'PADRE:', 'HIJOS:'],
        'Examen funcional': ['RESPIRATORIO: Tos con expectoración'],
        'Examen físico': ['TA 140/85 mmHg', 'crepitantes bibasales'],
        'Diagnósticos presuntivos': ['Insuficiencia cardíaca'],
        'Paraclínicos': ['Leucocitos 11.200', 'Cardiomegalia'],
        'Plan de trabajo': ['DIAGNÓSTICO:', 'TERAPÉUTICO:', 'EDUCACIONAL:'],
      },
      forbiddenInObservations: ['DROGAS', 'SUEÑO', 'TERAPÉUTICO'],
    ),
    const _BenchmarkCase(
      name: '2. Ingreso desordenado sin encabezados formales (dictado libre)',
      templateFile: 'ingreso.json',
      text: '''
Paciente masculino de 62 años de edad, comerciante, casado.
Acude por dolor precordial opresivo irradiado a brazo izquierdo de 2 horas de evolución.
Antecedente de diabetes mellitus tipo 2 e hipertensión arterial. Niega alergias a medicamentos. Fumador 10 cigarrillos/día.
Padre fallecido por infarto agudo de miocardio a los 60 años.
Niega fiebre, refiere diaforesis fría y náuseas.
Al examen físico: TA 160/95 mmHg, FC 104 lpm, FR 22 rpm, SatO2 94%. Ruidos cardíacos taquicárdicos sin soplos.
IDX: Síndrome coronario agudo sin elevación del ST.
Troponina I positiva 2.4 ng/mL, ECG con infradesnivel del ST en V4-V6.
Plan: AAS 300 mg VO dosis de carga, clopidogrel 300 mg, enoxaparina subcutánea y monitoreo continuo.
''',
      expectedSnippetsByLabelPrefix: {
        'Datos del paciente': ['62 años'],
        'Motivo de consulta': ['dolor precordial'],
        'Antecedentes personales': ['diabetes mellitus', 'Fumador'],
        'Antecedentes familiares': ['Padre fallecido'],
        'Examen físico': ['TA 160/95 mmHg', 'taquicárdicos'],
        'Diagnósticos presuntivos': ['Síndrome coronario'],
        'Paraclínicos': ['Troponina I'],
        'Plan de trabajo': ['AAS 300 mg'],
      },
      forbiddenInObservations: ['Troponina', 'AAS 300 mg', 'Padre fallecido'],
    ),
    const _BenchmarkCase(
      name: '3. Ingreso gineco-obstétrico con abreviaturas y sin dos puntos',
      templateFile: 'ingreso.json',
      text: '''
RESUMEN DE INGRESO
EDAD: 34 AÑOS
SEXO: Femenino
MC: Dolor pélvico y sangrado genital anormal.
EA: Paciente femenina de 34 años con sangrado transvaginal abundante desde hace 48 horas.
AP: Niega patologías crónicas. Quirúrgicos: Cesárea segmentaria hace 4 años.
GINECO OBSTÉTRICOS: MENARQUIA: 12 años. GESTAS: II PARTOS: I CESÁREAS: I ABORTOS: 0.
HÁBITOS PSICOBIOLÓGICOS:
CAFÉ: 2 tazas diarias.
SEXUALIDAD: Heterosexual.
ANTECEDENTES FAMILIARES:
HERMANOS: 3 femeninas, 1 fallecida por Ca de mama.
EXAMEN FUNCIONAL:
MAMA: Niega mastalgia, niega nódulos.
GENITOURINARIO: Niega disuria.
EXAMEN FÍSICO:
TA 100/65 mmHg, FC 92 lpm, Temp 36.9 °C.
ABDOMEN: Blando, doloroso a la palpación en hipogastrio.
IMPRESIÓN DIAGNÓSTICA: Hemorragia uterina anormal.
LABORATORIOS: Hb 9.8 g/dL, Beta-hCG negativa.
PLAN: Ecografía transvaginal y reposición con hierro endovenoso.
''',
      expectedSnippetsByLabelPrefix: {
        'Datos del paciente': ['EDAD: 34 AÑOS'],
        'Motivo de consulta': ['Dolor pélvico'],
        'Enfermedad actual': ['Paciente femenina de 34 años'],
        'Antecedentes personales': ['Cesárea segmentaria', 'GINECO OBSTÉTRICOS'],
        'Antecedentes familiares': ['HERMANOS:'],
        'Examen funcional': ['MAMA: Niega mastalgia', 'GENITOURINARIO:'],
        'Examen físico': ['TA 100/65 mmHg', 'ABDOMEN:'],
        'Diagnósticos presuntivos': ['Hemorragia uterina'],
        'Paraclínicos': ['Beta-hCG'],
        'Plan de trabajo': ['Ecografía transvaginal'],
      },
      forbiddenInObservations: ['Ecografía', 'Beta-hCG', 'Hemorragia uterina'],
    ),
    const _BenchmarkCase(
      name: '4. Nota de evolución hospitalaria',
      templateFile: 'evolucion.json',
      text: '''
Fecha de evolución: 06/12/2026
Diagnósticos activos: Neumonía adquirida en la comunidad, HTA estadio II.
Evolución subjetiva: Paciente refiere mejoría progresiva de la disnea, sin fiebre en últimas 24 horas.
Signos vitales: TA 122/76 mmHg, FC 74 lpm, FR 17 rpm, SatO2 98%, Temp 36.6 °C.
Examen físico: Paciente vigil, hidratado, tórax simétrico con disminución de crepitantes basales.
Tendencia clínica: Evolución clínica favorable, afebril.
Plan terapéutico: Continuar ceftriaxona 1 g IV c/24h y fisioterapia respiratoria.
''',
      expectedSnippetsByLabelPrefix: {
        'Fecha': ['06/12/2026'],
        'Diagnósticos activos': ['Neumonía adquirida'],
        'Evolución subjetiva': ['mejoría progresiva'],
        'TA Sistólica': ['122'],
        'TA Diastólica': ['76'],
        'Frecuencia cardíaca': ['74'],
        'Frecuencia respiratoria': ['17'],
        'Saturación O': ['98'],
        'Temperatura': ['36.6'],
        'Examen físico': ['tórax simétrico'],
        'Tendencia clínica': ['Evolución clínica favorable'],
        'Plan y ajustes terapéuticos': ['ceftriaxona'],
      },
    ),
    const _BenchmarkCase(
      name: '5. Nota SOAP ambulatoria',
      templateFile: 'soap.json',
      text: '''
Motivo de consulta: Cefalea pulsátil unilateral.
Enfermedad actual: Paciente de 29 años con episodios recurrentes de cefalea hemicraneal acompañada de fotofobia y náuseas desde hace 3 días.
Signos vitales: TA 118/74 mmHg, Temp 36.7 °C.
Impresión diagnóstica: Migraña sin aura.
Conducta: Sumatriptán 50 mg VO al inicio de la crisis.
Indicaciones: Evitar desencadenantes, diario de cefalea y control en 4 semanas.
''',
      expectedSnippetsByLabelPrefix: {
        'Motivo de consulta': ['Cefalea pulsátil'],
        'Enfermedad actual': ['Paciente de 29 años'],
        'TA Sistólica': ['118'],
        'TA Diastólica': ['74'],
        'Temperatura': ['36.7'],
        'Impresión diagnóstica': ['Migraña sin aura'],
        'Conducta': ['Sumatriptán'],
        'Indicaciones': ['diario de cefalea'],
      },
    ),
    const _BenchmarkCase(
      name: '6. Reporte de laboratorio clínico',
      templateFile: 'laboratorio.json',
      text: '''
Fecha de muestra: 06/12/2026
Hemoglobina: 11.4 g/dL
Hematocrito: 34.2 %
Leucocitos: 12800 /mm3
Plaquetas: 245000 /mm3
Glucosa: 142 mg/dL
Creatinina: 1.3 mg/dL
Urea: 48 mg/dL
Sodio: 138 mEq/L
Potasio: 4.6 mEq/L
Cloro: 101 mEq/L
''',
      expectedSnippetsByLabelPrefix: {
        'Fecha': ['06/12/2026'],
        'Hemoglobina': ['11.4'],
        'Hematocrito': ['34.2'],
        'Leucocitos': ['12800'],
        'Plaquetas': ['245000'],
        'Glucosa': ['142'],
        'Creatinina': ['1.3'],
        'Urea': ['48'],
        'Sodio': ['138'],
        'Potasio': ['4.6'],
        'Cloro': ['101'],
      },
    ),
  ];

  group('Benchmark sintético de mapeo heurístico', () {
    for (final c in cases) {
      test(c.name, () async {
        final tpl = _loadAssetTemplate(c.templateFile);
        final controller = SmartNotepadController(
          template: tpl,
          initialText: c.text,
        );
        addTearDown(controller.dispose);

        await controller.runAutoMap(backend: const HeuristicFieldMapBackend());
        final sections = controller.buildOrderedDocumentSections();

        final failures = <String>[];
        for (final entry in c.expectedSnippetsByLabelPrefix.entries) {
          final matching = sections.where(
            (s) => s.label.toLowerCase().startsWith(entry.key.toLowerCase()),
          );
          if (matching.isEmpty) {
            failures.add('FALTA sección "${entry.key}"');
            continue;
          }
          final combinedBody = matching.map((s) => s.body).join('\n');
          for (final snippet in entry.value) {
            if (!combinedBody.toLowerCase().contains(snippet.toLowerCase())) {
              failures.add(
                'Sección "${entry.key}" no contiene "$snippet" (obtuvo: "$combinedBody")',
              );
            }
          }
        }

        final obs = sections
            .where((s) => s.label == 'Observaciones adicionales')
            .map((s) => s.body)
            .join('\n');
        for (final forbidden in c.forbiddenInObservations) {
          if (obs.toLowerCase().contains(forbidden.toLowerCase())) {
            failures.add(
              '"$forbidden" cayó en Observaciones adicionales en lugar de su campo',
            );
          }
        }

        expect(
          failures,
          isEmpty,
          reason: 'Fallos en "${c.name}":\n${failures.join('\n')}',
        );
      });
    }
  });
}
