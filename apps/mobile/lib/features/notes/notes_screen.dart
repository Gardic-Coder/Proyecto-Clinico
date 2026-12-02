import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../config.dart';
import '../capture/capture_mode.dart';

/// Vista base de Notas clínicas (base estructural para #16 y #20).
///
/// El acceso a funciones de IA (llenar plantilla desde foto o desde audio)
/// permanece oculto por defecto mientras [enableAiCapture] sea `false`.
class NotesScreen extends StatelessWidget {
  const NotesScreen({
    super.key,
    this.enableAiCapture = AppConfig.enableAiCapture,
  });

  final bool enableAiCapture;

  Future<void> _showAiOptions(BuildContext context) async {
    final selected = await showModalBottomSheet<CaptureMode>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.document_scanner_outlined),
                title: const Text('Llenar plantilla desde foto'),
                onTap: () => Navigator.of(sheetContext).pop(CaptureMode.image),
              ),
              ListTile(
                leading: const Icon(Icons.mic_outlined),
                title: const Text('Llenar plantilla desde audio'),
                onTap: () => Navigator.of(sheetContext).pop(CaptureMode.audio),
              ),
            ],
          ),
        );
      },
    );

    if (selected == null || !context.mounted) return;
    await Navigator.of(context).pushNamed(
      AppRoutes.capture,
      arguments: CaptureRouteArgs(initialMode: selected),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.description_outlined, size: 48),
            const SizedBox(height: 12),
            Text(
              'Notas clínicas locales',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              'Tus notas viven cifradas en este dispositivo.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (enableAiCapture) ...[
              const SizedBox(height: 20),
              FilledButton.tonalIcon(
                onPressed: () => _showAiOptions(context),
                icon: const Icon(Icons.auto_awesome_outlined),
                label: const Text('Funciones de IA'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
