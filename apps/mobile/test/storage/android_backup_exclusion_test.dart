import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Exclusión de backups Android (ADR 0005 §2.3)', () {
    final androidMain = p.join('android', 'app', 'src', 'main');

    test('AndroidManifest.xml deshabilita allowBackup y enlaza reglas XML', () {
      final manifestFile = File(p.join(androidMain, 'AndroidManifest.xml'));
      expect(manifestFile.existsSync(), isTrue);

      final xml = manifestFile.readAsStringSync();
      expect(xml, contains('android:allowBackup="false"'));
      expect(xml, contains('android:fullBackupContent="@xml/backup_rules"'));
      expect(
        xml,
        contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
      );
    });

    test(
        'data_extraction_rules.xml excluye BD, sharedpref, files y root en cloud y D2D',
        () {
      final rulesFile =
          File(p.join(androidMain, 'res', 'xml', 'data_extraction_rules.xml'));
      expect(rulesFile.existsSync(), isTrue);

      final xml = rulesFile.readAsStringSync();
      expect(xml, contains('<cloud-backup>'));
      expect(xml, contains('<device-transfer>'));
      for (final domain in const ['root', 'file', 'database', 'sharedpref']) {
        final pattern = RegExp('<exclude\\s+domain="$domain"\\s+path="\\."\\s*/>');
        expect(
          pattern.allMatches(xml).length,
          greaterThanOrEqualTo(2),
          reason:
              'El dominio "$domain" debe excluirse en cloud-backup y device-transfer.',
        );
      }
    });

    test('backup_rules.xml excluye BD, sharedpref, files y root en API <= 30',
        () {
      final rulesFile =
          File(p.join(androidMain, 'res', 'xml', 'backup_rules.xml'));
      expect(rulesFile.existsSync(), isTrue);

      final xml = rulesFile.readAsStringSync();
      expect(xml, contains('<full-backup-content>'));
      for (final domain in const ['root', 'file', 'database', 'sharedpref']) {
        expect(
          xml,
          contains('<exclude domain="$domain" path="." />'),
        );
      }
    });
  });
}
