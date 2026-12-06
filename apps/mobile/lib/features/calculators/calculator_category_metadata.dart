import 'package:flutter/material.dart';

/// Metadatos visuales (etiqueta legible e icono) para categorías de calculadoras.
class CalculatorCategoryMetadata {
  const CalculatorCategoryMetadata._();

  static const Map<String, String> _labels = {
    'antropometria': 'Antropometría',
    'nefrologia': 'Nefrología',
    'farmacologia': 'Farmacología',
    'obstetricia': 'Obstetricia',
    'medio_interno': 'Medio interno',
    'cardiologia': 'Cardiología',
    'urgencias': 'Urgencias',
    'pediatria': 'Pediatría',
    'neumologia': 'Neumología',
    'neurologia': 'Neurología',
    'hepatologia': 'Hepatología',
    'personalizadas': 'Personalizadas',
  };

  static const Map<String, IconData> _icons = {
    'antropometria': Icons.straighten_outlined,
    'nefrologia': Icons.water_drop_outlined,
    'farmacologia': Icons.medication_outlined,
    'obstetricia': Icons.pregnant_woman_outlined,
    'medio_interno': Icons.science_outlined,
    'cardiologia': Icons.favorite_outline,
    'urgencias': Icons.local_hospital_outlined,
    'pediatria': Icons.child_care_outlined,
    'neumologia': Icons.air_outlined,
    'neurologia': Icons.psychology_outlined,
    'personalizadas': Icons.tune_outlined,
  };

  static String labelFor(String rawCategory) {
    final key = rawCategory.trim().toLowerCase();
    final mapped = _labels[key];
    if (mapped != null) return mapped;
    if (key.isEmpty) return 'General';
    final cleaned = key.replaceAll('_', ' ').replaceAll('-', ' ');
    return cleaned[0].toUpperCase() + cleaned.substring(1);
  }

  static IconData iconFor(String rawCategory) {
    final key = rawCategory.trim().toLowerCase();
    return _icons[key] ?? Icons.calculate_outlined;
  }
}
