import 'package:clinia/api/api_client.dart';
import 'package:clinia/main.dart';
import 'package:clinia/screens/login_screen.dart';
import 'package:clinia/session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Widget harness(Session session) {
    return SessionScope(
      session: session,
      child: const MaterialApp(home: LoginScreen()),
    );
  }

  testWidgets('muestra los campos de acceso', (tester) async {
    final session = Session(client: ApiClient(httpClient: MockClient((_) async {
      return http.Response('{}', 500);
    })));

    await tester.pumpWidget(harness(session));

    expect(find.text('ClinIA'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Correo'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Contraseña'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Entrar'), findsOneWidget);
  });

  testWidgets('valida correo y contraseña antes de llamar a la API',
      (tester) async {
    var calls = 0;
    final session = Session(client: ApiClient(httpClient: MockClient((_) async {
      calls++;
      return http.Response('{}', 500);
    })));

    await tester.pumpWidget(harness(session));
    await tester.tap(find.widgetWithText(FilledButton, 'Entrar'));
    await tester.pump();

    expect(find.text('Correo inválido'), findsOneWidget);
    expect(find.text('Mínimo 10 caracteres'), findsOneWidget);
    expect(calls, 0);
  });
}
