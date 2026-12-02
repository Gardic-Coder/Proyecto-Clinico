import 'package:flutter/material.dart';

import '../features/capture/capture_screen.dart';
import '../main.dart';
import 'ai_settings_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  void _openAiSettings(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const AiSettingsScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);

    return CaptureScreen(
      onOpenAiSettings: () => _openAiSettings(context),
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('MedNexo'),
            if ((session.email ?? '').isNotEmpty)
              Text(
                session.email!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Configuración de IA',
            icon: const Icon(Icons.tune),
            onPressed: () => _openAiSettings(context),
          ),
          IconButton(
            tooltip: 'Cerrar sesión',
            icon: const Icon(Icons.logout),
            onPressed: session.logout,
          ),
        ],
      ),
    );
  }
}
