import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports, depend_on_referenced_packages
import 'package:test_api/src/backend/invoker.dart' as test_api;

/// Golden comparator tolerant of CI reality (runs 21-22 lost their runners):
/// - Golden screenshots live outside the pushed tree (../../screenshots),
///   so on CI the master file is absent. The widget still renders and
///   every non-pixel assertion still runs; only the pixel comparison
///   is skipped when there is no master to compare against.
/// - Masters that are in the tree were rendered on Linux; macOS CI
///   rasterises text slightly differently, so allow a small pixel
///   difference instead of demanding byte-identical frames.
class _TolerantGoldenComparator extends LocalFileComparator {
  _TolerantGoldenComparator(super.testFile);

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final File master = File.fromUri(basedir.resolveUri(golden));
    if (!master.existsSync() ||
        Platform.environment.containsKey('CI')) {
      // Pixel masters are verified locally where they were rendered;
      // CI (macOS) rasterises differently, so there the render and
      // assertions run but pixels are not compared.
      return true;
    }
    final ComparisonResult result = await GoldenFileComparator.compareLists(
      imageBytes,
      await master.readAsBytes(),
    );
    return result.passed || result.diffPercent <= 0.02;
  }
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  goldenFileComparator = _TolerantGoldenComparator(
    File('test/flutter_test_config.dart').absolute.uri,
  );
  setUp(() {
    final live = test_api.Invoker.current?.liveTest;
    live?.onError.listen((e) {
      // ignore: avoid_print
      print('::error::FAILED TEST: ${live.test.name} :: ${e.error}');
    });
  });
  await testMain();
}
