import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/platform/platform_capabilities.dart';
import 'package:mednexo/web/web_shell.dart';

void main() {
  group('PlatformCapabilities', () {
    test('web no anuncia IA local ni DLC', () {
      const web = PlatformCapabilities.web;
      expect(web.localAi, isFalse);
      expect(web.localDb, isFalse);
      expect(web.dlc, isFalse);
      expect(web.backgroundRecording, isFalse);
      expect(web.serverAi, isTrue);
      expect(web.cloudSync, isTrue);
    });

    test('nativo conserva IA local, BD y DLC', () {
      const native = PlatformCapabilities.native;
      expect(native.localAi, isTrue);
      expect(native.localDb, isTrue);
      expect(native.dlc, isTrue);
      expect(native.cloudSync, isTrue);
    });
  });

  testWidgets('el shell web muestra el estado de la PWA', (tester) async {
    await tester.pumpWidget(const MedNexoWebShell());

    expect(find.text('PWA en preparación'), findsOneWidget);
    expect(find.text('IA de servidor'), findsOneWidget);
    expect(find.text('Sin IA local'), findsOneWidget);
    expect(find.text('Sin SQLCipher'), findsOneWidget);
  });
}
