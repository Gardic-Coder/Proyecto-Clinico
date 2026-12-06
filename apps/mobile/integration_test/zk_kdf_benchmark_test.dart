import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mednexo/security/zk_kdf.dart';

/// Benchmark de KDF para ejecutar en un dispositivo real (issue #251).
///
/// Android:
///   `flutter test integration_test/zk_kdf_benchmark_test.dart -d <device-id>`
///
/// iOS:
///   `flutter test integration_test/zk_kdf_benchmark_test.dart -d <device-id>`
///
/// En Safari iOS, ejecutar la misma medición desde la PWA o desde una página
/// de diagnóstico con `dart compile js`; no se acepta un resultado de Chrome
/// como sustituto de Safari.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('benchmark KDF ZK en dispositivo', (tester) async {
    final salt = List<int>.generate(16, (i) => i + 1);
    const password = 'benchmark-password-not-a-real-secret';

    for (final entry in <String, ZkKdfParameters>{
      'argon2id v1 (m=64 MiB, t=3, p=1)': ZkKdfParameters.argon2idV1,
      'pbkdf2-hmac-sha256 v1 (600k)': ZkKdfParameters.pbkdf2V1,
    }.entries) {
      await ZkKdf.deriveKek(
        password: password,
        salt: salt,
        parameters: entry.value,
      );
      final watch = Stopwatch()..start();
      await ZkKdf.deriveKek(
        password: password,
        salt: salt,
        parameters: entry.value,
      );
      watch.stop();
      debugPrint('ZK_BENCHMARK ${entry.key}: ${watch.elapsedMilliseconds}ms');
    }
  });
}
