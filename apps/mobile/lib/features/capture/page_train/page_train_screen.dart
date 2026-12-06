import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image_picker/image_picker.dart';

import '../../../design_system/design_system.dart';
import 'local_page_ocr_runner.dart';
import 'page_train_controller.dart';
import 'page_train_models.dart';

/// Pantalla del tren de fotos multipágina (#211).
///
/// Permite añadir páginas desde cámara, galería o escáner, reordenarlas,
/// eliminarlas, reintentar una página fallida y procesarlas en orden. Devuelve
/// un [PageTrainResult] cuando el usuario decide usar el texto consolidado.
class PageTrainScreen extends StatefulWidget {
  const PageTrainScreen({
    super.key,
    this.runner,
    this.initialPages = const [],
  });

  final PageOcrRunner? runner;
  final List<PageTrainPage> initialPages;

  @override
  State<PageTrainScreen> createState() => _PageTrainScreenState();
}

class _PageTrainScreenState extends State<PageTrainScreen> {
  final _picker = ImagePicker();
  late final PageTrainController _controller;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _controller = PageTrainController(
      runner: widget.runner ?? LocalPageOcrRunner(),
      onDiscard: const PageTrainFileStore().discard,
    );
    if (widget.initialPages.isNotEmpty) {
      _controller.addPages(widget.initialPages);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _addFromCamera() async {
    if (_controller.isFull || _adding) return;
    setState(() => _adding = true);
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.camera,
        maxWidth: 2400,
        imageQuality: 90,
      );
      if (picked == null || !mounted) return;
      _controller.addPages([
        _controller.newPage(path: picked.path, name: picked.name),
      ]);
    } catch (e) {
      _showMessage('No se pudo abrir la cámara: $e');
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _addFromGallery() async {
    if (_controller.isFull || _adding) return;
    setState(() => _adding = true);
    try {
      final picked = await _picker.pickMultiImage(
        maxWidth: 2400,
        imageQuality: 90,
      );
      if (picked.isEmpty || !mounted) return;
      final remaining = _controller.remainingSlots;
      final accepted = picked.take(remaining);
      final pages = [
        for (final file in accepted)
          _controller.newPage(path: file.path, name: file.name),
      ];
      final added = _controller.addPages(pages);
      if (added < picked.length) {
        _showMessage(
          'Se añadieron $added de ${picked.length} imágenes. '
          'El tren admite ${_controller.maxPages} páginas.',
        );
      }
    } catch (e) {
      _showMessage('No se pudo abrir la galería: $e');
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _scanDocument() async {
    if (_controller.isFull || _adding) return;
    final remaining = _controller.remainingSlots;
    setState(() => _adding = true);
    final scanner = DocumentScanner(
      options: DocumentScannerOptions(
        documentFormats: {DocumentFormat.jpeg},
        mode: ScannerMode.full,
        isGalleryImport: true,
        pageLimit: remaining,
      ),
    );
    try {
      final result = await scanner.scanDocument();
      final images = result.images;
      if (images == null || images.isEmpty || !mounted) return;
      final pages = [
        for (var i = 0; i < images.length; i++)
          _controller.newPage(
            path: images[i],
            name: 'escaneo-${i + 1}.jpg',
          ),
      ];
      _controller.addPages(pages);
    } catch (e) {
      final msg = '$e';
      if (!msg.toLowerCase().contains('cancel')) {
        _showMessage('No se pudo abrir el escáner: ${msg.split('\n').first}');
      }
    } finally {
      await scanner.close();
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _process() async {
    await _controller.process();
    if (!mounted) return;
    final result = _controller.result;
    if (result != null) {
      await _showResult(result);
    } else if (_controller.failedCount > 0) {
      _showMessage(
        '${_controller.failedCount} página(s) fallaron. '
        'Reinténtalas antes de consolidar.',
      );
    }
  }

  Future<void> _showResult(PageTrainResult result) async {
    final use = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _PageTrainResultSheet(result: result),
    );
    if (use == true && mounted) {
      Navigator.of(context).pop(result);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final items = _controller.items;
        final busy = _controller.busy;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Tren de páginas'),
            actions: [
              if (items.isNotEmpty)
                IconButton(
                  tooltip: 'Descartar tren',
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: busy ? null : _controller.clear,
                ),
            ],
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Hasta ${_controller.maxPages} fotos de la misma historia. '
                      'Se procesan en orden, una a la vez, para cuidar la RAM.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: busy || _adding || _controller.isFull
                              ? null
                              : _addFromCamera,
                          icon: const Icon(Icons.photo_camera_outlined),
                          label: const Text('Cámara'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: busy || _adding || _controller.isFull
                              ? null
                              : _addFromGallery,
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('Galería'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: busy || _adding || _controller.isFull
                              ? null
                              : _scanDocument,
                          icon: const Icon(Icons.document_scanner_outlined),
                          label: const Text('Escanear'),
                        ),
                      ],
                    ),
                    if (_controller.error != null) ...[
                      const SizedBox(height: 10),
                      AppInlineBanner(
                        icon: Icons.info_outline,
                        message: _controller.error!,
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? const AppEmptyState(
                        icon: Icons.collections_outlined,
                        title: 'Sin páginas todavía',
                        description:
                            'Añade fotos de la misma historia. Podrás '
                            'reordenarlas antes de procesar.',
                      )
                    : ReorderableListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        buildDefaultDragHandles: false,
                        itemCount: items.length,
                        onReorderItem: _controller.move,
                        itemBuilder: (context, index) {
                          final item = items[index];
                          return _PageTrainTile(
                            key: ValueKey(item.page.id),
                            index: index,
                            item: item,
                            reduced: busy,
                            onRemove: () => _controller.remove(item.page.id),
                            onRetry: () => _controller.retry(item.page.id),
                          );
                        },
                      ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: busy
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            LinearProgressIndicator(
                              value: _controller.progress,
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Procesando ${_controller.completedCount} '
                                    'de ${items.length} páginas…',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                                TextButton(
                                  onPressed: _controller.cancel,
                                  child: const Text('Cancelar'),
                                ),
                              ],
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            if (_controller.result != null) ...[
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => _showResult(
                                    _controller.result!,
                                  ),
                                  icon: const Icon(Icons.text_snippet_outlined),
                                  label: const Text('Ver resultado'),
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: FilledButton.icon(
                                onPressed:
                                    _controller.canProcess ? _process : null,
                                icon: const Icon(Icons.playlist_add_check),
                                label: Text(
                                  _controller.failedCount > 0
                                      ? 'Reintenta las fallidas'
                                      : 'Procesar ${items.length} página(s)',
                                ),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                ),
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PageTrainTile extends StatelessWidget {
  const _PageTrainTile({
    super.key,
    required this.index,
    required this.item,
    required this.reduced,
    required this.onRemove,
    required this.onRetry,
  });

  final int index;
  final PageTrainItem item;
  final bool reduced;
  final VoidCallback onRemove;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = item.status;
    final color = switch (status) {
      PageTrainStatus.failed => theme.colorScheme.error,
      PageTrainStatus.done => theme.colorScheme.primary,
      PageTrainStatus.processing => theme.colorScheme.tertiary,
      PageTrainStatus.pending => theme.colorScheme.onSurfaceVariant,
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: index,
              enabled: !reduced,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Icon(
                  Icons.drag_indicator,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.file(
                File(item.page.path),
                width: 52,
                height: 66,
                fit: BoxFit.cover,
                cacheWidth: 160,
                errorBuilder: (_, _, _) => Container(
                  width: 52,
                  height: 66,
                  color: theme.colorScheme.surfaceContainerHighest,
                  child: const Icon(Icons.broken_image_outlined),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Página ${index + 1}',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.page.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        switch (status) {
                          PageTrainStatus.failed => Icons.error_outline,
                          PageTrainStatus.done => Icons.check_circle_outline,
                          PageTrainStatus.processing =>
                            Icons.hourglass_top_outlined,
                          PageTrainStatus.pending => Icons.schedule,
                        },
                        size: 14,
                        color: color,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          status == PageTrainStatus.failed
                              ? '${status.label}: ${item.error ?? 'error'}'
                              : status.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: color,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              enabled: !reduced,
              tooltip: 'Opciones de la página',
              onSelected: (value) {
                switch (value) {
                  case 'retry':
                    onRetry();
                    break;
                  case 'remove':
                    onRemove();
                    break;
                }
              },
              itemBuilder: (_) => [
                if (item.canRetry)
                  const PopupMenuItem(
                    value: 'retry',
                    child: Text('Reintentar OCR'),
                  ),
                const PopupMenuItem(
                  value: 'remove',
                  child: Text('Quitar página'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PageTrainResultSheet extends StatelessWidget {
  const _PageTrainResultSheet({required this.result});

  final PageTrainResult result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Tren consolidado',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                '${result.pages.length} páginas · '
                '${result.fragmentCount} fragmentos · '
                '${(result.elapsedMs / 1000).toStringAsFixed(1)} s',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SelectableText(
                      result.text.isEmpty ? '(sin texto)' : result.text,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => Navigator.of(context).pop(true),
                icon: const Icon(Icons.check),
                label: const Text('Usar este texto'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
