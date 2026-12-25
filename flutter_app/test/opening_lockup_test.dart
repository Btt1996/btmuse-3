import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/shell/opening_lockup.dart';

void main() {
  testWidgets('lockup starts centre then glides to corner and stays',
      (t) async {
    await t.pumpWidget(const MaterialApp(
        home: Scaffold(body: Stack(children: [OpeningLockup()]))));
    expect(find.byKey(const ValueKey('bt-lockup-centre')), findsOneWidget);
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 900));
    expect(find.byKey(const ValueKey('bt-lockup-corner')), findsOneWidget);
    // Ahmed 2026-12-25: logo only — no by-line, no typed BT.
    expect(find.textContaining('Taboubi Ahmed'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
  });
  testWidgets('reduce motion: corner immediately', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Scaffold(body: Stack(children: [OpeningLockup()])),
      ),
    ));
    expect(find.byKey(const ValueKey('bt-lockup-corner')), findsOneWidget);
  });

  testWidgets('lockup never blocks touches to content under it', (t) async {
    var taps = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Stack(children: [
      Center(
          child: ElevatedButton(
              onPressed: () => taps++, child: const Text('under'))),
      const OpeningLockup(),
    ]))));
    await t.tap(find.text('under'), warnIfMissed: false);
    await t.pump();
    expect(taps, 1);
  });
}
