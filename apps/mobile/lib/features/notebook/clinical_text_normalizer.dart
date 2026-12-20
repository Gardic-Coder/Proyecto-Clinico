/// Normalizador determinista de mayúsculas/minúsculas y espaciado para texto
/// clínico importado (OCR, PDF, DOCX) o redactado en la Libreta Inteligente.
///
/// Corrige bloques en MAYÚSCULAS sostenidas y mezclas anómalas (`fiebRE`,
/// `PÉRDIDA DE PESO`, `PANÍCULO adiposo`) a formato oración legible,
/// preservando siglas médicas, unidades y abreviaturas clínicas estándar.
class ClinicalTextNormalizer {
  const ClinicalTextNormalizer._();

  /// Siglas clínicas, unidades y abreviaturas cuya capitalización exacta se
  /// preserva intacta al normalizar.
  static const Map<String, String> _preservedTokens = {
    // Signos vitales y medidas
    'ta': 'TA',
    'pa': 'PA',
    'fc': 'FC',
    'fr': 'FR',
    'sato2': 'SatO2',
    'spo2': 'SpO2',
    'fio2': 'FiO2',
    'pao2': 'PaO2',
    'paco2': 'PaCO2',
    'imc': 'IMC',
    'mmhg': 'mmHg',
    'bpm': 'bpm',
    'lpm': 'lpm',
    'rpm': 'rpm',
    'mg': 'mg',
    'mcg': 'mcg',
    'ml': 'mL',
    'dl': 'dL',
    'kg': 'kg',
    'cm': 'cm',
    'meq': 'mEq',
    'ui': 'UI',
    'ph': 'pH',
    // Estudios e imágenes
    'rx': 'RX',
    'tac': 'TAC',
    'rmn': 'RMN',
    'ecg': 'ECG',
    'ekg': 'EKG',
    'eeg': 'EEG',
    'usg': 'USG',
    'eco': 'Eco',
    'ap': 'AP',
    'aa': 'AA',
    // Auscultación y vías
    'r1': 'R1',
    'r2': 'R2',
    'r3': 'R3',
    'r4': 'R4',
    'vo': 'VO',
    'iv': 'IV',
    'ev': 'EV',
    'im': 'IM',
    'sc': 'SC',
    'sl': 'SL',
    'od': 'OD',
    'oi': 'OI',
    'ao': 'AO',
    // Patologías y síndromes frecuentes
    'hta': 'HTA',
    'dm': 'DM',
    'dm1': 'DM1',
    'dm2': 'DM2',
    'epoc': 'EPOC',
    'itu': 'ITU',
    'icc': 'ICC',
    'acv': 'ACV',
    'iam': 'IAM',
    'erc': 'ERC',
    'ira': 'IRA',
    'vih': 'VIH',
    'vhc': 'VHC',
    'vhb': 'VHB',
    'tbc': 'TBC',
    'tep': 'TEP',
    'tvp': 'TVP',
    'fa': 'FA',
    'sca': 'SCA',
    'eap': 'EAP',
    'sira': 'SIRA',
    'cie-10': 'CIE-10',
    'cie10': 'CIE-10',
    'uci': 'UCI',
    'mpps': 'MPPS',
    // Laboratorio
    'hb': 'Hb',
    'hto': 'Hto',
    'vcm': 'VCM',
    'hcm': 'HCM',
    'pcr': 'PCR',
    'vsg': 'VSG',
    'tsh': 'TSH',
    't3': 'T3',
    't4': 'T4',
    't4l': 'T4L',
    'ast': 'AST',
    'alt': 'ALT',
    'tgo': 'TGO',
    'tgp': 'TGP',
    'ldh': 'LDH',
    'cpk': 'CPK',
    'inr': 'INR',
    'pt': 'PT',
    'ptt': 'PTT',
    'bun': 'BUN',
    'o2': 'O2',
    'co2': 'CO2',
    'na': 'Na',
    'cl': 'Cl',
    'ca': 'Ca',
    'hba1c': 'HbA1c',
  };

  static final RegExp _spaceBeforePunctRe = RegExp(r'[ \t]+([,.;:!?])');
  static final RegExp _multiSpaceRe = RegExp(r'[ \t]{2,}');
  static final RegExp _wordTokenRe =
      RegExp(r"[A-Za-zÁÉÍÓÚÜÑáéíóúüñ0-9]+(?:-[A-Za-zÁÉÍÓÚÜÑáéíóúüñ0-9]+)*");

  /// Normaliza el texto completo línea por línea, preservando saltos de línea.
  static String normalize(String raw) {
    if (raw.trim().isEmpty) return raw;
    final lines = raw.split('\n');
    final normalizedLines = <String>[
      for (final line in lines) _normalizeLine(line),
    ];
    return normalizedLines.join('\n');
  }

  static String _normalizeLine(String line) {
    if (line.trim().isEmpty) return line;

    // 1. Limpiar espacios antes de puntuación (`fiebRE ,` -> `fiebRE,`) y
    //    colapsar espacios múltiples horizontales.
    var cleaned = line
        .replaceAllMapped(_spaceBeforePunctRe, (m) => m.group(1)!)
        .replaceAll(_multiSpaceRe, ' ')
        .trim();

    // 2. Transformar cada token a minúsculas salvo siglas médicas reconocidas
    //    y capitalizar inicio de línea / oración.
    final buf = StringBuffer();
    var lastEnd = 0;
    var capitalizeNext = true;

    for (final match in _wordTokenRe.allMatches(cleaned)) {
      if (match.start > lastEnd) {
        final sep = cleaned.substring(lastEnd, match.start);
        buf.write(sep);
        if (RegExp(r'[.!?]').hasMatch(sep)) {
          capitalizeNext = true;
        }
      }

      final token = match.group(0)!;
      final lower = token.toLowerCase();
      final preserved = _preservedTokens[lower];

      if (preserved != null) {
        buf.write(preserved);
        capitalizeNext = false;
      } else {
        final normalizedWord = capitalizeNext ? _capitalizeFirst(lower) : lower;
        buf.write(normalizedWord);
        capitalizeNext = false;
      }

      lastEnd = match.end;
    }

    if (lastEnd < cleaned.length) {
      buf.write(cleaned.substring(lastEnd));
    }

    return buf.toString();
  }

  static String _capitalizeFirst(String word) {
    if (word.isEmpty) return word;
    final first = word[0];
    if (RegExp(r'[a-záéíóúüñ]').hasMatch(first)) {
      return first.toUpperCase() + word.substring(1);
    }
    return word;
  }
}
