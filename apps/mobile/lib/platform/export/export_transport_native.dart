import 'dart:io';

import 'package:flutter/services.dart';

const MethodChannel _exportChannel = MethodChannel('mednexo/pdf_exporter');

bool get isAndroidNative => Platform.isAndroid;

bool get isWebExport => false;

Future<String?> shareOrDownloadBytes({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
  required String title,
  required String chooserTitle,
}) async {
  if (!Platform.isAndroid) {
    throw UnsupportedError(
      'La exportación directa está disponible en Android y en la PWA.',
    );
  }
  return _exportChannel.invokeMethod<String>('shareFileBytes', {
    'bytes': bytes,
    'fileName': fileName,
    'mimeType': mimeType,
    'title': title,
    'chooserTitle': chooserTitle,
  });
}

Future<String?> invokeNativePdfExport(Map<String, Object?> payload) {
  if (!Platform.isAndroid) {
    throw UnsupportedError(
      'La exportación PDF nativa está disponible en la app Android.',
    );
  }
  return _exportChannel.invokeMethod<String>('exportAndSharePdf', payload);
}
