import 'dart:typed_data';

import 'export_transport_native.dart'
    if (dart.library.js_interop) 'export_transport_web.dart' as impl;

/// Indica si el entorno actual es Android nativo (sin importar `dart:io` en web).
bool get isAndroidNative => impl.isAndroidNative;

/// Indica si el entorno actual es Web/PWA.
bool get isWebExport => impl.isWebExport;

/// Comparte (nativo) o descarga (web) bytes generados en memoria sin persistir PHI en caché web.
Future<String?> shareOrDownloadBytes({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
  required String title,
  required String chooserTitle,
}) =>
    impl.shareOrDownloadBytes(
      bytes: bytes,
      fileName: fileName,
      mimeType: mimeType,
      title: title,
      chooserTitle: chooserTitle,
    );

/// Invoca la exportación PDF nativa en Android.
Future<String?> invokeNativePdfExport(Map<String, Object?> payload) =>
    impl.invokeNativePdfExport(payload);
