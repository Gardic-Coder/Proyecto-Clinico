import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mednexo/ai/ai_settings.dart';
import 'package:mednexo/ai/dlc/dlc_manager.dart';
import 'package:mednexo/ai/rag/offline_rag_engine.dart';
import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/app/state/app_scope.dart';
import 'package:mednexo/app/state/navigation_state.dart';
import 'package:mednexo/app/state/session.dart';
import 'package:mednexo/features/settings/ai_pro_dlc_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('AiProDlcScreen muestra botón de descarga en Modo Lite',
      (tester) async {
    final tmpDir = Directory.systemTemp.createTempSync('mednexo_dlc_ui_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    final mockHttp = MockClient((req) async {
      if (req.url.path == '/v1/dlc/catalog') {
        return http.Response(
          jsonEncode({
            'bundle_id': 'offline-plus-v0.1.0',
            'version': '0.1.0',
            'min_app': '0.2.0',
            'platforms': ['android', 'ios'],
            'available': true,
            'public_key_ed25519_pem': DlcManager.defaultPinnedPublicKeyPem,
            'total_bytes': 173548732,
            'artifacts': [],
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final api = ApiClient(
      httpClient: mockHttp,
      baseUrl: 'https://mednexo-api.gardic-coder.dev',
    )..restore(accessToken: 'jwt', refreshToken: 'ref');
    final session = Session(client: api, restoring: false);
    final aiSettings = AiSettings();
    final nav = NavigationState();
    final dlc = DlcManager(
      api: api,
      baseDirectoryProvider: () async => tmpDir,
    );
    await dlc.initialize();
    final engine = OfflineRagEngine(dlcManager: dlc);

    addTearDown(() {
      session.dispose();
      aiSettings.dispose();
      nav.dispose();
      dlc.dispose();
    });

    await tester.pumpWidget(
      AppScope(
        session: session,
        aiSettings: aiSettings,
        navigation: nav,
        dlcManager: dlc,
        ragEngine: engine,
        child: const MaterialApp(home: AiProDlcScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Modo Lite (heurístico)'), findsOneWidget);
    expect(find.byKey(const ValueKey('dlc_download_button')), findsOneWidget);
    expect(find.textContaining('Descargar IA Local'), findsOneWidget);
  });
}
