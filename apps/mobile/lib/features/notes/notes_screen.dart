import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../config.dart';
import '../../design_system/design_system.dart';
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
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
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
    return AppEmptyState(
      icon: Icons.description_outlined,
      badgeText: 'Cifrado en este dispositivo',
      title: 'Notas clínicas locales',
      description: 'Tus notas viven cifradas en este dispositivo y están '
          'disponibles incluso sin conexión.',
      actionLabel: enableAiCapture ? 'Funciones de IA' : null,
      actionIcon: enableAiCapture ? Icons.auto_awesome_outlined : null,
      onAction: enableAiCapture ? () => _showAiOptions(context) : null,
    );
  }
}
