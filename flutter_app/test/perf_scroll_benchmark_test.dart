// Scroll frame-cost benchmark (host-measured, NOT device fps).
// Pumps a 200-row library-like list with ScrollLinkedItem rows and
// measures wall time per pumped frame during a fling. Host CPU only;
// use for regression comparison, never as an XS Max fps claim.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/widgets/scroll_linked_item.dart';

void main() {
  testWidgets('scroll frame cost benchmark', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView.builder(
          itemExtent: 101,
          scrollCacheExtent: const ScrollCacheExtent.pixels(520),
          itemCount: 200,
          itemBuilder: (_, i) => ScrollLinkedItem(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1A1E),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(children: [
                const SizedBox(width: 16),
                Container(width: 56, height: 56, color: const Color(0xFF7A4A2B)),
                const SizedBox(width: 14),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Text('Song $i'), Text('Artist $i')],
                ),
              ]),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    final times = <int>[];
    final gesture = await tester.startGesture(const Offset(195, 600));
    for (var f = 0; f < 60; f++) {
      final sw = Stopwatch()..start();
      await gesture.moveBy(const Offset(0, -28));
      await tester.pump(const Duration(milliseconds: 16));
      times.add(sw.elapsedMicroseconds);
    }
    await gesture.up();
    times.sort();
    final avg = times.reduce((a, b) => a + b) / times.length / 1000;
    final p95 = times[(times.length * 0.95).floor()] / 1000;
    // ignore: avoid_print
    print('PERF scroll frame host ms avg=${avg.toStringAsFixed(2)} '
        'p95=${p95.toStringAsFixed(2)} max=${(times.last / 1000).toStringAsFixed(2)}');
    expect(avg, lessThan(16.6), reason: 'host frame budget sanity');
  });
}
