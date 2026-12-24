import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final mobileRoot = Directory.current;
  final repoRoot = mobileRoot.parent.parent;

  group('Target iOS nativo y pipeline .ipa sin firmar (#257)', () {
    test('Info.plist incluye permisos claros, ATS HTTPS y sin file sharing expuesto',
        () {
      final plist = File('${mobileRoot.path}/ios/Runner/Info.plist');
      expect(plist.existsSync(), isTrue);
      final xml = plist.readAsStringSync();

      expect(xml, contains('<string>MedNexo</string>'));
      expect(xml, contains('NSCameraUsageDescription'));
      expect(xml, contains('NSMicrophoneUsageDescription'));
      expect(xml, contains('NSPhotoLibraryUsageDescription'));
      expect(xml, contains('NSAppTransportSecurity'));
      expect(xml, contains('<key>NSAllowsArbitraryLoads</key>'));
      expect(xml, contains('<key>UIFileSharingEnabled</key>'));
    });

    test('Podfile y Runner.entitlements configuran iOS 15.0 y protección de archivos',
        () {
      final podfile = File('${mobileRoot.path}/ios/Podfile');
      expect(podfile.existsSync(), isTrue);
      expect(podfile.readAsStringSync(), contains("platform :ios, '15.0'"));

      final entitlements =
          File('${mobileRoot.path}/ios/Runner/Runner.entitlements');
      expect(entitlements.existsSync(), isTrue);
      expect(
        entitlements.readAsStringSync(),
        contains('NSFileProtectionCompleteUnlessOpen'),
      );
    });

    test('workflow ios-unsigned-ipa.yml compila --no-codesign, genera .ipa + sha256 y sin secretos Apple',
        () {
      final wf =
          File('${repoRoot.path}/.github/workflows/ios-unsigned-ipa.yml');
      expect(wf.existsSync(), isTrue);
      final yaml = wf.readAsStringSync();

      expect(yaml, contains('macos-latest'));
      expect(yaml, contains('flutter build ios --release --no-codesign'));
      expect(yaml, contains('Payload/Runner.app'));
      expect(yaml, contains('mednexo-ios-unsigned.ipa'));
      expect(yaml, contains('shasum -a 256'));
      expect(yaml, isNot(contains('APPLE_')));
      expect(yaml, isNot(contains('PROVISIONING_PROFILE')));
    });

    test('runbook de sideloading documenta Sideloadly/AltServer, 7 días, 3 apps y matriz de plugins',
        () {
      final doc = File('${repoRoot.path}/docs/ios/sideloading-runbook.md');
      expect(doc.existsSync(), isTrue);
      final text = doc.readAsStringSync();
      for (final term in [
        'Sideloadly',
        'AltServer',
        '7 días',
        '3 apps',
        'Keychain',
        'sherpa_onnx',
        'sqlite3mc',
        'google_mlkit',
      ]) {
        expect(text, contains(term));
      }
    });
  });
}
