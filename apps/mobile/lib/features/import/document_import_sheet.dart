import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../design_system/design_system.dart';
import 'document_import_models.dart';
import 'document_importer.dart';

/// Diálogo modal que ejecuta la importación con progreso y cancelación.
///
/// Devuelve el [ImportedDocument] al terminar o `null` si se cancela.
class DocumentImportSheet extends StatefulWidget {
  const DocumentImportSheet({
    super.key,
    required this.fileName,
    required this.bytes,
    required this.importer,
  });

  final String fileName;
  final Uint8List bytes;
  final DocumentImporter importer;

  @override
  State<DocumentImportSheet> createState() => _DocumentImportSheetState();
}

class _DocumentImportSheetState extends State<DocumentImportSheet> {
  var _completed = 0;
  var _total = 1;
  var _running = true;
  var _cancelled = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _error = null;
      _completed = 0;
      _total = 1;
      _cancelled = false;
    });
    try {
      final document = await widget.importer.importDocument(
        fileName: widget.fileName,
        bytes: widget.bytes,
        isCancelled: () => _cancelled,
        onProgress: (completed, total) {
          if (!mounted) return;
          setState(() {
            _completed = completed;
            _total = total;
          });
        },
      );
      if (!mounted) return;
      Navigator.of(context).pop(document);
    } on DocumentImportCancelled {
      if (!mounted) return;
      Navigator.of(context).pop();
    } on DocumentImportException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _running = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo importar el archivo: $e';
        _running = false;
      });
    }
  }

  void _cancel() {
    if (_cancelled) return;
    setState(() => _cancelled = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = _total <= 0 ? null : (_completed / _total).clamp(0.0, 1.0);
    return PopScope(
      canPop: !_running,
      child: AlertDialog(
        title: const Text('Importar documento'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.fileName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 12),
              if (_error != null) ...[
                AppInlineBanner(
                  message: _error!,
                  tone: AppBannerTone.error,
                ),
              ] else ...[
                LinearProgressIndicator(value: _running ? progress : null),
                const SizedBox(height: 8),
                Text(
                  _cancelled
                      ? 'Cancelando…'
                      : _running
                          ? 'Procesando $_completed de $_total página(s)…'
                          : 'Listo',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (_error == null)
            TextButton(
              onPressed: _cancelled || !_running ? null : _cancel,
              child: const Text('Cancelar'),
            )
          else ...[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cerrar'),
            ),
            FilledButton(
              onPressed: _run,
              child: const Text('Reintentar'),
            ),
          ],
        ],
      ),
    );
  }
}

Future<ImportedDocument?> showDocumentImportSheet(
  BuildContext context, {
  required String fileName,
  required Uint8List bytes,
  required DocumentImporter importer,
}) {
  return showDialog<ImportedDocument>(
    context: context,
    barrierDismissible: false,
    builder: (_) => DocumentImportSheet(
      fileName: fileName,
      bytes: bytes,
      importer: importer,
    ),
  );
}
