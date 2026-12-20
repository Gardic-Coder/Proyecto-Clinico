import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

bool get isAndroidNative => false;

bool get isWebExport => true;

Future<String?> shareOrDownloadBytes({
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
  required String title,
  required String chooserTitle,
}) async {
  final blob = web.Blob(
    [bytes.toJS].toJS,
    web.BlobPropertyBag(type: mimeType),
  );
  final url = web.URL.createObjectURL(blob);
  try {
    final anchor = web.HTMLAnchorElement()
      ..href = url
      ..download = fileName
      ..style.display = 'none';
    web.document.body?.appendChild(anchor);
    anchor.click();
    anchor.remove();
  } finally {
    web.URL.revokeObjectURL(url);
  }
  return fileName;
}

Future<String?> invokeNativePdfExport(Map<String, Object?> payload) {
  throw UnsupportedError('El canal nativo PDF no está disponible en web.');
}
