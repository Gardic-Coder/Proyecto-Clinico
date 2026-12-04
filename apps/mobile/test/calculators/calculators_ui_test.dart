import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/app/router/app_router.dart';
import 'package:mednexo/calculators/calculators.dart';
import 'package:mednexo/design_system/design_system.dart';
import 'package:mednexo/features/calculators/calculator_detail_screen.dart';
import 'package:mednexo/features/calculators/calculator_favorites_controller.dart';
import 'package:mednexo/features/calculators/calculators_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

CalculatorDefinition _loadImcFromDisk() {
  final raw = File('assets/calculators/imc.json').readAsStringSync();
  return CalculatorDefinition.fromJsonString(raw);
}

CalculatorDefinition _buildSampleCkdEpi() {
  return CalculatorDefinition.fromJsonString('''
  {
    "contract_version": 1,
    "id": "ckd_epi_demo",
    "version": 1,
    "origin": "official",
    "title": "TFG estimada (CKD-EPI 2021)",
    "short_title": "TFG (CKD-EPI)",
    "category": "nefrologia",
    "tags": ["tfg", "egfr", "creatinina", "renal"],
    "description": "Estima la tasa de filtración glomerular.",
    "inputs": [
      {
        "key": "creatinina",
        "label": "Creatinina sérica",
        "type": "number",
        "unit_dimension": "creatinine",
        "canonical_unit": "mg/dL",
        "default_unit": "mg/dL",
        "allowed_units": ["mg/dL", "µmol/L"],
        "range": { "min": 0.1, "max": 30 }
      },
      {
        "key": "edad",
        "label": "Edad",
        "type": "number",
        "canonical_unit": "años",
        "range": { "min": 18, "max": 120 }
      },
      {
        "key": "sexo",
        "label": "Sexo",
        "type": "select",
        "options": [
          { "value": "female", "label": "Femenino" },
          { "value": "male", "label": "Masculino" }
        ]
      }
    ],
    "steps": [
      { "key": "kappa", "label": "κ", "expression": "if(sexo == 'female', 0.7, 0.9)" },
      { "key": "alpha", "label": "α", "expression": "if(sexo == 'female', -0.241, -0.302)" },
      { "key": "ratio", "label": "Cr / κ", "expression": "creatinina / kappa", "decimals": 4 }
    ],
    "outputs": [
      {
        "key": "egfr",
        "label": "TFG estimada",
        "type": "number",
        "expression": "142 * pow(min(ratio, 1), alpha) * pow(max(ratio, 1), -1.200) * pow(0.9938, edad) * if(sexo == 'female', 1.012, 1.0)",
        "unit": "mL/min/1.73m²",
        "rounding": { "decimals": 1, "mode": "half_up" },
        "primary": true,
        "interpretations": [
          { "condition": "value >= 90", "label": "G1 — Normal", "severity": "normal" },
          { "condition": "value >= 60 && value < 90", "label": "G2 — Leve", "severity": "info" },
          { "condition": "value < 60", "label": "G3-G5", "severity": "warning" }
        ]
      }
    ]
  }
  ''');
}

CalculatorDefinition _buildMultiTypeCalculator() {
  return CalculatorDefinition.fromJsonString('''
  {
    "contract_version": 1,
    "id": "demo_multitipo",
    "version": 1,
    "origin": "user",
    "title": "Demo Multitipo",
    "category": "farmacologia",
    "description": "Prueba boolean, fecha y cambio de unidad de salida.",
    "inputs": [
      {
        "key": "volumen_h",
        "label": "Velocidad",
        "type": "number",
        "canonical_unit": "mL/h",
        "range": { "min": 1, "max": 1000 }
      },
      {
        "key": "bolus",
        "label": "Incluir bolo inicial (+100 mL)",
        "type": "boolean",
        "required": false
      },
      {
        "key": "fecha_inicio",
        "label": "Fecha de inicio",
        "type": "date",
        "required": false,
        "default_today": true
      }
    ],
    "outputs": [
      {
        "key": "volumen_24h",
        "label": "Volumen en 24 h",
        "type": "number",
        "expression": "volumen_h * 24 + if(bolus, 100, 0)",
        "unit": "mL",
        "unit_dimension": "volume",
        "allowed_units": ["mL", "L"],
        "rounding": { "decimals": 2 },
        "primary": true
      },
      {
        "key": "fecha_control",
        "label": "Control en 2 días",
        "type": "date",
        "expression": "add_days(fecha_inicio, 2)"
      }
    ]
  }
  ''');
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('CalculatorsScreen — listado, búsqueda, categorías y favoritos (#21)', () {
    testWidgets('lista calculadoras, busca sin tildes, filtra por categoría y persiste favoritos',
        (tester) async {
      final assetRegistry = CalculatorRegistry(
        officialSource: InMemoryOfficialCalculatorSource([
          _loadImcFromDisk(),
          _buildSampleCkdEpi(),
        ]),
      );
      await assetRegistry.loadAll();

      final favorites = CalculatorFavoritesController();
      addTearDown(favorites.dispose);

      const router = AppRouter();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            palette: MedNexoPalette.clinicalTeal,
            brightness: Brightness.light,
          ),
          onGenerateRoute: router.onGenerateRoute,
          home: Scaffold(
            appBar: AppBar(title: const Text('Calculadoras')),
            body: CalculatorsScreen(
              registry: assetRegistry,
              favorites: favorites,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Aparecen tanto IMC (asset) como CKD-EPI (registrada).
      expect(find.byKey(const ValueKey('calc-card-imc')), findsOneWidget);
      expect(find.byKey(const ValueKey('calc-card-ckd_epi_demo')), findsOneWidget);

      // Búsqueda sin tildes.
      await tester.enterText(
        find.byKey(const ValueKey('calculators-search-field')),
        'indice masa',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calc-card-imc')), findsOneWidget);
      expect(find.byKey(const ValueKey('calc-card-ckd_epi_demo')), findsNothing);

      // Búsqueda sin resultados + limpiar filtros.
      await tester.enterText(
        find.byKey(const ValueKey('calculators-search-field')),
        'inexistente_xyz',
      );
      await tester.pumpAndSettle();
      expect(find.text('Sin coincidencias'), findsOneWidget);
      await tester.tap(find.text('Limpiar filtros'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calc-card-imc')), findsOneWidget);

      // Filtro por categoría.
      final nefroChip = find.byKey(const ValueKey('calc-filter-cat-nefrologia'));
      await tester.ensureVisible(nefroChip);
      await tester.tap(nefroChip);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calc-card-ckd_epi_demo')), findsOneWidget);
      expect(find.byKey(const ValueKey('calc-card-imc')), findsNothing);

      // Volver a Todas y marcar IMC como favorito.
      final allChip = find.byKey(const ValueKey('calc-filter-all'));
      await tester.ensureVisible(allChip);
      await tester.tap(allChip);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('calc-fav-imc')));
      await tester.pumpAndSettle();

      expect(favorites.isFavorite('imc'), isTrue);
      expect(find.text('Favoritos (1)'), findsOneWidget);

      // Filtrar por Favoritos.
      await tester.tap(find.byKey(const ValueKey('calc-filter-favorites')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calc-card-imc')), findsOneWidget);
      expect(find.byKey(const ValueKey('calc-card-ckd_epi_demo')), findsNothing);

      // Verificar persistencia real en SharedPreferences.
      final reloaded = CalculatorFavoritesController();
      addTearDown(reloaded.dispose);
      await reloaded.load();
      expect(reloaded.isFavorite('imc'), isTrue);

      // Tocar la tarjeta navega a CalculatorDetailScreen vía AppRouter.
      await tester.tap(find.byKey(const ValueKey('calc-card-imc')));
      await tester.pumpAndSettle();
      expect(find.byType(CalculatorDetailScreen), findsOneWidget);
      expect(find.text('Índice de Masa Corporal (IMC)'), findsOneWidget);
    });
  });

  group('CalculatorDetailScreen — formulario dinámico, resultado y pasos (#21)', () {
    testWidgets('ejecuta IMC con unidades, errores de rango, alertas suaves y pasos desplegables',
        (tester) async {
      final imc = _loadImcFromDisk();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            palette: MedNexoPalette.clinicalTeal,
            brightness: Brightness.light,
          ),
          home: CalculatorDetailScreen(definition: imc),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Enviar vacío muestra errores por campo.
      await tester.tap(find.byKey(const ValueKey('calculator-submit-button')));
      await tester.pumpAndSettle();
      expect(find.text('Peso es obligatorio.'), findsOneWidget);
      expect(find.text('Talla es obligatorio.'), findsOneWidget);

      // 2. Ingresar valores válidos usando coma decimal (70,0 kg y 170 cm).
      await tester.enterText(find.byKey(const ValueKey('calc-input-peso')), '70,0');
      await tester.enterText(find.byKey(const ValueKey('calc-input-talla')), '170');
      await tester.tap(find.byKey(const ValueKey('calculator-submit-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('calc-output-imc')), findsOneWidget);
      expect(find.text('24.2'), findsOneWidget);
      expect(find.text('kg/m²'), findsOneWidget);
      expect(find.text('Peso normal'), findsOneWidget);

      // 3. Desplegar pasos y conversiones (170 cm -> 1.7 m, talla_m2 = 2.8900).
      final expansion = find.byKey(const ValueKey('calculator-steps-expansion'));
      await tester.ensureVisible(expansion);
      await tester.tap(expansion);
      await tester.pumpAndSettle();
      expect(find.text('Conversiones de unidad'), findsOneWidget);
      expect(find.text('Talla al cuadrado'), findsOneWidget);
      expect(find.text('2.8900 m²'), findsOneWidget);

      // 4. Valor en rango de alerta suave (280 kg > warning_max 250 kg).
      await tester.enterText(find.byKey(const ValueKey('calc-input-peso')), '280');
      final submit = find.byKey(const ValueKey('calculator-submit-button'));
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.text('Aviso clínico'), findsOneWidget);
      expect(find.text('Obesidad grado III'), findsOneWidget);
    });

    testWidgets('soporta select, boolean, date con default_today y cambio de unidad de salida',
        (tester) async {
      final def = _buildMultiTypeCalculator();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(
            palette: MedNexoPalette.clinicalTeal,
            brightness: Brightness.light,
          ),
          home: CalculatorDetailScreen(
            definition: def,
            clock: () => DateTime(2026, 6, 15),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Fecha default_today precargada.
      expect(find.text('15/06/2026'), findsOneWidget);

      // Velocidad = 50 mL/h + bolo (+100 mL) = 1300 mL -> en L = 1.30 L.
      await tester.enterText(
        find.byKey(const ValueKey('calc-input-volumen_h')),
        '50',
      );
      await tester.tap(find.byKey(const ValueKey('calc-input-bolus')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('calculator-submit-button')));
      await tester.pumpAndSettle();

      expect(find.text('1300.00'), findsOneWidget);
      expect(find.text('17/06/2026'), findsOneWidget);

      // Cambiar unidad de salida de mL a L recalcula automáticamente.
      final outputUnitDropdown =
          find.byKey(const ValueKey('calc-output-unit-volumen_24h'));
      await tester.ensureVisible(outputUnitDropdown);
      await tester.tap(outputUnitDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('L').last);
      await tester.pumpAndSettle();

      expect(find.text('1.30'), findsOneWidget);
    });
  });
}
