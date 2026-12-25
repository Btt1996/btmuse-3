import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/widgets/scroll_linked_item.dart';

void main() {
  testWidgets('scroll-linked items scale/fade with scroll', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = ScrollController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        backgroundColor: const Color(0xFF141013),
        body: ListView.builder(
          controller: controller,
          padding: const EdgeInsets.all(22),
          itemCount: 20,
          itemBuilder: (_, i) => ScrollLinkedItem(
            child: Container(
              height: 92,
              margin: const EdgeInsets.only(bottom: 13),
              decoration: BoxDecoration(
                color: const Color(0xFF2A1E24),
                borderRadius: BorderRadius.circular(24),
              ),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.only(left: 22),
              child: Text('Song ${i + 1}',
                  style: const TextStyle(color: Colors.white, fontSize: 18)),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../../screenshots/scroll-linked-top.png'));
    // Scroll down: elements travel with him, edge items shrink/fade.
    controller.jumpTo(420);
    await tester.pump();
    await tester.pump();
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../../screenshots/scroll-linked-mid.png'));
    final opacities = tester
        .widgetList<Opacity>(find.byType(Opacity))
        .map((o) => o.opacity)
        .toList();
    expect(opacities.any((o) => o < 0.95), isTrue,
        reason: 'edge items fade/scale while scrolling');
    // Scroll back up works the same.
    controller.jumpTo(0);
    await tester.pump();
    expect(find.text('Song 1'), findsOneWidget);
  });
}
