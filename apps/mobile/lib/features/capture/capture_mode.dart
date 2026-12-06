/// Modos de captura asistida por IA (imagen/OCR y audio/ASR).
enum CaptureMode {
  image('ocr', 'Imagen'),
  audio('asr', 'Audio');

  const CaptureMode(this.apiKind, this.label);

  final String apiKind;
  final String label;
}
