import 'template_ocr_provider_native.dart'
    if (dart.library.js_interop) 'template_ocr_provider_web.dart' as impl;
import 'template_reference_models.dart';

/// Crea el proveedor OCR de referencia para la plataforma actual.
TemplateOcrProvider createTemplateOcrProvider() =>
    impl.createTemplateOcrProvider();
