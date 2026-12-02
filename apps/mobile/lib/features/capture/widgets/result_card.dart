import 'package:flutter/material.dart';

import '../../../api/models.dart';
import '../capture_controller.dart';

class CaptureResultCard extends StatelessWidget {
  const CaptureResultCard({
    super.key,
    required this.job,
    required this.showOriginals,
    required this.isLocalResult,
    required this.checkingServerDeid,
    required this.onValidateServerDeid,
    required this.onToggleOriginals,
  });

  final Job job;
  final bool showOriginals;
  final bool isLocalResult;
  final bool checkingServerDeid;
  final VoidCallback? onValidateServerDeid;
  final ValueChanged<bool>? onToggleOriginals;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final result = job.result!;
    final text = showOriginals
        ? CaptureController.restoreText(result.text, job.mapping)
        : result.text;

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
                  Icons.check_circle_outline,
                  size: 20,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    showOriginals
                        ? 'Texto íntegro (local)'
                        : 'Vista anonimizada (prueba DeID)',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (job.latencyMs != null)
                  Text(
                    '${(job.latencyMs! / 1000).toStringAsFixed(1)} s',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
            if (result.entities.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final entity in result.entities)
                    Chip(
                      label: Text('${entity.label} ×${entity.count}'),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(text.isEmpty ? '(sin texto)' : text),
            ),
            if (onToggleOriginals != null) ...[
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: !showOriginals,
                onChanged: (anonymize) => onToggleOriginals!(!anonymize),
                title: const Text('Vista anonimizada (validar DeID)'),
                subtitle: Text(
                  isLocalResult
                      ? 'Muestra qué campos se ocultarían antes de enviar al servidor.'
                      : 'El mapeo reversible del servidor expira en una hora.',
                ),
              ),
            ],
            if (onValidateServerDeid != null) ...[
              const SizedBox(height: 4),
              OutlinedButton.icon(
                onPressed: checkingServerDeid ? null : onValidateServerDeid,
                icon: checkingServerDeid
                    ? const SizedBox(
                        height: 16,
                        width: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.verified_user_outlined, size: 18),
                label: const Text('Validar también con DeID del servidor (spaCy)'),
              ),
            ],
            if (result.segments.isNotEmpty) ...[
              const Divider(height: 24),
              Text('Segmentos', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              for (final segment in result.segments.take(30))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${_mmss(segment.start)}  ${showOriginals ? CaptureController.restoreText(segment.text, job.mapping) : segment.text}',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
            if (job.modelName != null) ...[
              const SizedBox(height: 10),
              Text(
                [
                  job.modelName,
                  if (job.modelVersion != null) job.modelVersion,
                  if (result.language != null) 'idioma ${result.language}',
                ].whereType<String>().join(' · '),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _mmss(double seconds) {
    final total = seconds.round();
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}
