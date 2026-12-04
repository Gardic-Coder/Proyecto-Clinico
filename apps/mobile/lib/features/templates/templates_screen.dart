import 'package:flutter/material.dart';

import '../../design_system/design_system.dart';

/// Vista base de Plantillas clínicas (base estructural para #17, #19 y #22).
class TemplatesScreen extends StatelessWidget {
  const TemplatesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppEmptyState(
      icon: Icons.view_list_outlined,
      badgeText: 'SOAP · Evolución · Ingreso',
      title: 'Plantillas clínicas',
      description: 'Gestiona plantillas SOAP, evolución e ingreso listas para '
          'registrar historias de forma consistente.',
    );
  }
}
