import 'ai_backends.dart';
import 'capability_registry.dart';

import 'ai_backend_factory_native.dart'
    if (dart.library.js_interop) 'ai_backend_factory_web.dart' as impl;

/// Construye el [CapabilityRegistry] de la plataforma actual (#268).
CapabilityRegistry createCapabilityRegistry({AiTelemetrySink? onTelemetry}) =>
    impl.createCapabilityRegistry(onTelemetry: onTelemetry);
