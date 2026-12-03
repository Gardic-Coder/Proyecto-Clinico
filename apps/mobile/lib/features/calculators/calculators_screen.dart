import 'package:flutter/material.dart';

import '../../design_system/design_system.dart';

/// Vista base de Calculadoras médicas (base estructural para #18 y #21).
class CalculatorsScreen extends StatelessWidget {
  const CalculatorsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const AppEmptyState(
      icon: Icons.calculate_outlined,
      badgeText: 'Disponibles sin conexión',
      title: 'Calculadoras médicas',
      description: 'Cálculos clínicos rápidos sin conexión con rangos y '
          'referencias verificadas en cada guardia.',
    );
  }
}
