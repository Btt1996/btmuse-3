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
}
