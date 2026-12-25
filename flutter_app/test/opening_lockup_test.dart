import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/shell/opening_lockup.dart';

void main() {
  testWidgets('lockup starts centre then glides to corner and stays',
      (t) async {
    await t.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: Stack(
                children: [Positioned.fill(child: OpeningLockup())]))));
    expect(find.byKey(const ValueKey('bt-lockup-centre')), findsOneWidget);
    // Intro: BT logo ONLY, no by-line.
    expect(find.textContaining('Taboubi Ahmed'), findsNothing);
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 900));
    expect(find.byKey(const ValueKey('bt-lockup-corner')), findsOneWidget);
    // Corner (U9/U14): Taboubi Ahmed small under BT, logo width.
    expect(find.textContaining('Taboubi Ahmed'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('reduce motion: corner immediately', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Scaffold(
            body: Stack(
                children: [Positioned.fill(child: OpeningLockup())])),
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
      const Positioned.fill(child: OpeningLockup()),
    ]))));
    await t.tap(find.text('under'), warnIfMissed: false);
    await t.pump();
    expect(taps, 1);
  });

  // Regression 2026-12-25: OpeningLockup returned Positioned.fill
  // while app.dart wrapped it in IgnorePointer/Visibility inside a
  // Stack -> ParentDataWidget misuse -> release RenderErrorBox pale
  // grey veil absorbing every touch, logo never rendering. This
  // mounts the EXACT app.dart layout; on the old structure it throws.
  testWidgets('exact app layout: no ParentData error, logo, touches live',
      (t) async {
    var taps = 0;
    final playerUp = ValueNotifier<bool>(false);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Stack(children: [
      Center(
          child: ElevatedButton(
              onPressed: () => taps++, child: const Text('under'))),
      ValueListenableBuilder<bool>(
        valueListenable: playerUp,
        builder: (context, up, _) => Positioned.fill(
          child: IgnorePointer(
            ignoring: up,
            child: Visibility(
              visible: !up,
              child: const OpeningLockup(),
            ),
          ),
        ),
      ),
    ]))));
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('bt-lockup-centre')), findsOneWidget);
    await t.tap(find.text('under'), warnIfMissed: false);
    await t.pump();
    expect(taps, 1);
    playerUp.value = true;
    await t.pump();
    expect(t.takeException(), isNull);
  });
}
