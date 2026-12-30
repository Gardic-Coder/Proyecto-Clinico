import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Comparador golden con tolerancia mínima (0.5%) para diferencias de
/// subpíxeles/antialiasing entre versiones del SDK de Flutter, manteniendo la
/// detección de regresiones visuales reales.
class TolerantGoldenComparator extends LocalFileComparator {
  TolerantGoldenComparator(super.testFile, {this.precisionTolerance = 0.005});

  final double precisionTolerance;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    if (!result.passed && result.diffPercent <= precisionTolerance) {
      result.dispose();
      return true;
    }
    if (!result.passed) {
      final error = await generateFailureOutput(result, golden, basedir);
      result.dispose();
      throw FlutterError(error);
    }
    result.dispose();
    return result.passed;
  }
}

/// Instala [TolerantGoldenComparator] preservando el `basedir` del archivo de
/// test actual y restaura el comparador previo en `tearDownAll`.
void useTolerantGoldenComparator({double precisionTolerance = 0.005}) {
  setUpAll(() {
    final previous = goldenFileComparator;
    if (previous is LocalFileComparator) {
      goldenFileComparator = TolerantGoldenComparator(
        previous.basedir.resolve('__golden_test__.dart'),
        precisionTolerance: precisionTolerance,
      );
      addTearDown(() => goldenFileComparator = previous);
    }
  });
}
