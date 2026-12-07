import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../page_train/page_train_models.dart';

/// Resumen del tren multipágina consolidado en la captura de imágenes.
class PageTrainSummaryCard extends StatelessWidget {
  const PageTrainSummaryCard({
    super.key,
    required this.result,
    required this.onClear,
    this.onUseForTemplate,
  });

  final PageTrainResult result;
  final VoidCallback onClear;
  final VoidCallback? onUseForTemplate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.collections_outlined,
                  size: 20,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Tren multipágina',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Descartar resultado',
                  icon: const Icon(Icons.close),
                  onPressed: onClear,
                ),
              ],
            ),
            Text(
              '${result.pages.length} páginas · ${result.fragmentCount} fragmentos · '
              '${(result.elapsedMs / 1000).toStringAsFixed(1)} s',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 260),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  result.text.isEmpty ? '(sin texto)' : result.text,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Consolidado en orden de página',
                    style: theme.textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: result.text));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        const SnackBar(content: Text('Texto copiado')),
                      );
                  },
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  label: const Text('Copiar'),
                ),
                if (onUseForTemplate != null) ...[
                  const SizedBox(width: 4),
                  FilledButton.tonalIcon(
                    key: const ValueKey('page_train_fill_template_button'),
                    onPressed: onUseForTemplate,
                    icon: const Icon(Icons.auto_stories_outlined, size: 18),
                    label: const Text('Llenar plantilla'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
