// Benchmark reproducible de la KDF ZK (issue #251).
//
// Uso en escritorio/CI:
//   cd apps/mobile
//   dart run tool/zk_kdf_benchmark.dart
//
// En Android/iOS usar el mismo presupuesto desde un test de integración en el
// dispositivo objetivo. En Safari iOS, ejecutar el benchmark desde la PWA y
// comparar con `ZkKdfParameters.pbkdf2V1`; el fallback solo se acepta si
// Argon2id supera el presupuesto de 250–500 ms y queda documentado.
import 'dart:io';

import 'package:mednexo/security/zk_kdf.dart';

Future<void> main(List<String> args) async {
  const password = 'benchmark-password-not-a-real-secret';
  final salt = List<int>.generate(16, (i) => i + 1);
  final rounds = args.isEmpty ? 3 : int.tryParse(args.first) ?? 3;

  stdout.writeln('ZK KDF benchmark');
  stdout.writeln('platform: ${Platform.operatingSystem} ${Platform.version}');
  stdout.writeln('rounds: $rounds');
  stdout.writeln('');

  await _measure(
    label: 'argon2id v1 (m=64 MiB, t=3, p=1)',
    parameters: ZkKdfParameters.argon2idV1,
    password: password,
    salt: salt,
    rounds: rounds,
  );
  await _measure(
    label: 'pbkdf2-hmac-sha256 v1 (600k)',
    parameters: ZkKdfParameters.pbkdf2V1,
    password: password,
    salt: salt,
    rounds: rounds,
  );
}

Future<void> _measure({
  required String label,
  required ZkKdfParameters parameters,
  required String password,
  required List<int> salt,
  required int rounds,
}) async {
  // Calentamiento para no medir la compilación JIT del primer uso.
  await ZkKdf.deriveKek(
    password: password,
    salt: salt,
    parameters: parameters,
  );

  final samples = <int>[];
  for (var i = 0; i < rounds; i++) {
    final watch = Stopwatch()..start();
    await ZkKdf.deriveKek(
      password: password,
      salt: salt,
      parameters: parameters,
    );
    watch.stop();
    samples.add(watch.elapsedMilliseconds);
  }
  samples.sort();
  final median = samples[samples.length ~/ 2];
  stdout.writeln(
    '$label: median=${median}ms '
    'min=${samples.first}ms max=${samples.last}ms '
    'samples=$samples',
  );
}
