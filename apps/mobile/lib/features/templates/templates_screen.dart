import 'package:flutter/material.dart';

/// Vista base de Plantillas clínicas (base estructural para #17, #19 y #22).
class TemplatesScreen extends StatelessWidget {
  const TemplatesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.view_list_outlined, size: 48),
            const SizedBox(height: 12),
            Text(
              'Plantillas clínicas',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              'Gestiona plantillas SOAP, evolución e ingreso.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
