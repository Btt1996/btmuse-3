import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/btt_motion.dart';
import 'package:btmu/app/widgets/folding_nav_bar.dart';

/// Btmus 3.2 folding bar — the deterministic rule (audit Variant A):
/// scrolling (>8 px) shows the pill, it folds exactly 500 ms after the
/// LAST scroll update, one timer only, tap-expanded stays until the next
/// scroll stops, tab taps arm nothing, overscroll never flips, and a
/// watchdog recovers missed scroll-ends.
class _FakeScheduler {
  final List<({Duration delay, void Function() callback, bool cancelled})>
      _pending = [];

  void Function() schedule(Duration delay, void Function() callback) {
    final entry = (delay: delay, callback: callback, cancelled: false);
    _pending.add(entry);
    return () {
      final i = _pending.indexOf(entry);
      if (i >= 0) {
        _pending[i] =
            (delay: entry.delay, callback: entry.callback, cancelled: true);
      }
    };
  }

  List<Duration> get liveDelays => [
        for (final e in _pending)
          if (!e.cancelled) e.delay
      ];

  void fireAll() {
    final live = [
      for (final e in _pending)
        if (!e.cancelled) e
    ];
    _pending.clear();
    for (final e in live) {
      e.callback();
    }
  }
}

void main() {
  group('FoldingBarController', () {
    late _FakeScheduler timers;
    late FoldingBarController bar;

    setUp(() {
      timers = _FakeScheduler();
      bar = FoldingBarController(schedule: timers.schedule);
    });

    tearDown(() => bar.dispose());

    void foldByScrolling() {
      bar.onScrollStart();
      bar.onScrollUpdate(60);
      bar.onScrollEnd();
      timers.fireAll();
    }

    test('initial state is expanded, nothing scheduled', () {
      expect(bar.expanded, isTrue);
      expect(timers.liveDelays, isEmpty);
    });

    test('a real scroll folds exactly 500 ms after the last update', () {
      bar.onScrollStart();
      bar.onScrollUpdate(40);
      expect(timers.liveDelays, [const Duration(milliseconds: 500)]);
      bar.onScrollEnd();
      // Scroll-end must not move the timing.
      expect(timers.liveDelays, [const Duration(milliseconds: 500)]);
      expect(bar.expanded, isTrue);
      timers.fireAll();
      expect(bar.expanded, isFalse);
    });

    test('fling: momentum updates keep retriggering the one timer', () {
      bar.onScrollStart();
      bar.onScrollUpdate(120); // finger
      for (final delta in [90.0, 60.0, 30.0, 12.0, 4.0, 1.0]) {
        bar.onScrollUpdate(delta); // ballistic, finger long gone
        // Always exactly one live timer: 500 ms from THIS update.
        expect(timers.liveDelays, [const Duration(milliseconds: 500)]);
        expect(bar.expanded, isTrue);
      }
      bar.onScrollEnd();
      expect(timers.liveDelays, [const Duration(milliseconds: 500)]);
      timers.fireAll();
      expect(bar.expanded, isFalse,
          reason: 'same fold as a slow drag: 500 ms after motion stops');
    });

    test('scrolling expands a folded bar', () {
      foldByScrolling();
      expect(bar.expanded, isFalse);
      bar.onScrollStart();
      bar.onScrollUpdate(30);
      expect(bar.expanded, isTrue);
    });

    test('a jiggle never expands and never arms a fold', () {
      foldByScrolling();
      bar.onScrollStart();
      bar.onScrollUpdate(1);
      bar.onScrollUpdate(3);
      bar.onScrollUpdate(-2);
      expect(bar.expanded, isFalse);
      expect(timers.liveDelays, [BttMotion.foldWatchdogDelay],
          reason: 'only the watchdog, no fold');
      bar.onScrollEnd();
      expect(timers.liveDelays, isEmpty);
      timers.fireAll();
      expect(bar.expanded, isFalse);
    });

    test('threshold is >8 px accumulated', () {
      foldByScrolling();
      bar.onScrollStart();
      bar.onScrollUpdate(8);
      expect(bar.expanded, isFalse);
      bar.onScrollUpdate(0.5);
      expect(bar.expanded, isTrue);
    });

    test('tap expands and stays — no auto-fold, ever', () {
      foldByScrolling();
      bar.expandByTap();
      expect(bar.expanded, isTrue);
      expect(timers.liveDelays, isEmpty);
      timers.fireAll();
      expect(bar.expanded, isTrue);
    });

    test('tap-expanded folds only when the next scroll stops', () {
      foldByScrolling();
      bar.expandByTap();
      bar.onScrollStart();
      bar.onScrollUpdate(50);
      bar.onScrollEnd();
      expect(timers.liveDelays, [const Duration(milliseconds: 500)]);
      timers.fireAll();
      expect(bar.expanded, isFalse);
    });

    test('tab tap arms no timer and cancels a pending fold', () {
      bar.onScrollStart();
      bar.onScrollUpdate(50);
      bar.onScrollEnd();
      expect(timers.liveDelays, [const Duration(milliseconds: 500)]);
      bar.onTabSelected();
      expect(timers.liveDelays, isEmpty);
      timers.fireAll();
      expect(bar.expanded, isTrue);
    });

    test('watchdog: a scroll that says nothing ends without folding', () {
      bar.onScrollStart();
      expect(bar.scrolling, isTrue);
      expect(timers.liveDelays, [const Duration(milliseconds: 1500)]);
      timers.fireAll();
      expect(bar.scrolling, isFalse);
      expect(bar.expanded, isTrue);
    });

    test('missed scroll-end still folds on the 500 ms timer', () {
      bar.onScrollStart();
      bar.onScrollUpdate(80);
      // No onScrollEnd at all (scrollable unmounted mid-ballistic).
      timers.fireAll();
      expect(bar.expanded, isFalse);
      expect(bar.scrolling, isFalse);
      // And the machine is not wedged afterwards.
      bar.expandByTap();
      expect(bar.expanded, isTrue);
    });

    test('a new scroll start resets bookkeeping', () {
      bar.onScrollStart();
      bar.onScrollUpdate(80); // qualified, fold armed
      bar.onScrollStart(); // fresh gesture before the fold landed
      expect(timers.liveDelays, [BttMotion.foldWatchdogDelay]);
      bar.onScrollUpdate(2); // jiggle in the new session
      bar.onScrollEnd();
      expect(timers.liveDelays, isEmpty);
      timers.fireAll();
      expect(bar.expanded, isTrue);
    });

    test('holdExpanded cancels a pending fold (player sheet up)', () {
      bar.onScrollStart();
      bar.onScrollUpdate(50);
      bar.holdExpanded();
      expect(timers.liveDelays, isEmpty);
      timers.fireAll();
      expect(bar.expanded, isTrue);
    });

    test('travel durations and curve are unchanged', () {
      expect(bar.travelDuration, BttMotion.expandDuration);
      foldByScrolling();
      expect(bar.travelDuration, BttMotion.foldDuration);
      expect(BttMotion.foldIdleDelay, const Duration(milliseconds: 500));
      expect(BttMotion.foldCurve, Curves.easeOutCubic);
    });

    test('reduced motion: zero travel, state machine unchanged', () {
      bar.reducedMotion = true;
      expect(bar.travelDuration, Duration.zero);
      foldByScrolling();
      expect(bar.expanded, isFalse);
      expect(bar.travelDuration, Duration.zero);
      bar.expandByTap();
      expect(bar.expanded, isTrue);
    });

    test('dispose cancels the pending fold', () {
      final t = _FakeScheduler();
      final b = FoldingBarController(schedule: t.schedule);
      b.onScrollStart();
      b.onScrollUpdate(50);
      b.dispose();
      expect(t.liveDelays, isEmpty);
    });
  });

  group('FoldingNavBar widget', () {
    const destinations = <FoldingNavDestination>[
      FoldingNavDestination(
        tabIndex: 0,
        icon: Icons.home_outlined,
        selectedIcon: Icons.home_rounded,
        label: 'Home',
      ),
      FoldingNavDestination(
        tabIndex: 1,
        icon: Icons.album_outlined,
        selectedIcon: Icons.album_rounded,
        label: 'Library',
      ),
      FoldingNavDestination(
        tabIndex: 2,
        icon: Icons.devices_outlined,
        selectedIcon: Icons.devices_rounded,
        label: 'Connect',
      ),
      FoldingNavDestination(
        tabIndex: 3,
        icon: Icons.add_circle_outline_rounded,
        selectedIcon: Icons.add_circle_rounded,
        label: 'Import',
      ),
    ];

    Widget harness({
      required double expansion,
      required ValueChanged<int> onSelected,
      required VoidCallback onExpandTap,
      double? progress,
    }) {
      return MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: FoldingNavBar(
                expansion: expansion,
                selectedIndex: 0,
                destinations: destinations,
                onSelected: onSelected,
                onExpandTap: onExpandTap,
                playbackProgress: progress,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('expanded: four tabs, tapping Connect selects it',
        (tester) async {
      int? selected;
      var expands = 0;
      await tester.pumpWidget(harness(
        expansion: 1,
        onSelected: (i) => selected = i,
        onExpandTap: () => expands++,
      ));
      expect(find.text('HOME'), findsOneWidget);
      expect(find.text('LIBRARY'), findsOneWidget);
      expect(find.text('CONNECT'), findsOneWidget);
      expect(find.text('IMPORT'), findsOneWidget);
      await tester.tap(find.text('CONNECT'));
      expect(selected, 2);
      expect(expands, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('folded: one circle, playback arc, whole circle taps',
        (tester) async {
      int? selected;
      var expands = 0;
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(harness(
        expansion: 0,
        onSelected: (i) => selected = i,
        onExpandTap: () => expands++,
        progress: 0.42,
      ));
      expect(find.bySemanticsLabel('Open navigation'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(FoldingNavBar),
          matching: find.byKey(const ValueKey('btmus-playback-arc')),
        ),
        findsOneWidget,
      );
      final circle = tester.getSize(find.bySemanticsLabel('Open navigation'));
      expect(circle.width, FoldingNavBar.circleSize);
      expect(circle.height, FoldingNavBar.circleSize);
      await tester.tap(find.bySemanticsLabel('Open navigation'));
      expect(expands, 1);
      expect(selected, isNull);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('mid-fold and no track: no arc, no overflow', (tester) async {
      await tester.pumpWidget(harness(
        expansion: 0.5,
        onSelected: (_) {},
        onExpandTap: () {},
      ));
      expect(find.byKey(const ValueKey('btmus-playback-arc')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('overscroll never flips the bar', (tester) async {
    final timers = _FakeScheduler();
    final bar = FoldingBarController(schedule: timers.schedule);
    addTearDown(bar.dispose);
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        ctx = context;
        return const SizedBox();
      }),
    ));
    final metrics = FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 100,
      pixels: 0,
      viewportDimension: 100,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 1,
    );
    // Fold it first, then tug the edge hard.
    bar.onScrollStart();
    bar.onScrollUpdate(60);
    bar.onScrollEnd();
    timers.fireAll();
    expect(bar.expanded, isFalse);
    handleFoldingBarScroll(
      bar,
      OverscrollNotification(metrics: metrics, context: ctx, overscroll: -80),
    );
    expect(bar.expanded, isFalse);
    expect(timers.liveDelays, isEmpty);
  });

  testWidgets(
    'real scrollables: vertical drives the bar, horizontal is filtered',
    (tester) async {
      final timers = _FakeScheduler();
      final bar = FoldingBarController(schedule: timers.schedule);
      addTearDown(bar.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotificationListener<ScrollNotification>(
              onNotification: (n) => handleFoldingBarScroll(bar, n),
              child: Column(
                children: [
                  SizedBox(
                    height: 60,
                    child: ListView(
                      key: const ValueKey('chips'),
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (var i = 0; i < 30; i++)
                          SizedBox(width: 90, child: Text('chip $i')),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      key: const ValueKey('page'),
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        for (var i = 0; i < 60; i++)
                          SizedBox(height: 56, child: Text('row $i')),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.drag(
        find.byKey(const ValueKey('chips')),
        const Offset(-300, 0),
      );
      await tester.pumpAndSettle();
      expect(bar.scrolling, isFalse);
      expect(timers.liveDelays, isEmpty);

      await tester.drag(
        find.byKey(const ValueKey('page')),
        const Offset(0, -400),
      );
      await tester.pumpAndSettle();
      expect(bar.expanded, isTrue);
      expect(timers.liveDelays, [const Duration(milliseconds: 500)]);
      timers.fireAll();
      expect(bar.expanded, isFalse);
    },
  );
}
