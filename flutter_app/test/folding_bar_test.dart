import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/btt_motion.dart';
import 'package:btmu/app/widgets/folding_nav_bar.dart';

/// Btmus 3.1 folding bar: the pure state machine (timers injected, no
/// real waiting) and the widget's two resting states.
///
/// Spec under test: scrolling = full pill, stop = fold to one circle
/// after 900 ms, tap the circle = pill back. Initial state is expanded
/// with nothing scheduled, so a first launch and a non-scrollable
/// screen both show the navigation.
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

  /// Fire every live timer, in scheduling order.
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
      bar.onScrollActivity();
      bar.onScrollEnd();
      timers.fireAll();
    }

    test('initial state is expanded, nothing scheduled', () {
      expect(bar.expanded, isTrue);
      expect(timers.liveDelays, isEmpty);
    });

    test('scroll end folds after the 900 ms idle delay', () {
      bar.onScrollActivity();
      bar.onScrollEnd();
      expect(bar.expanded, isTrue, reason: 'not folded yet');
      expect(timers.liveDelays, [const Duration(milliseconds: 900)]);
      timers.fireAll();
      expect(bar.expanded, isFalse);
    });

    test('scrolling expands a folded bar', () {
      foldByScrolling();
      expect(bar.expanded, isFalse);
      bar.onScrollActivity();
      expect(bar.expanded, isTrue);
    });

    test('a finger held still mid-drag never folds', () {
      bar.onScrollActivity(); // start/update, but no scroll end
      expect(timers.liveDelays, isEmpty);
      timers.fireAll();
      expect(bar.expanded, isTrue);
    });

    test('scroll activity cancels a pending fold', () {
      bar.onScrollActivity();
      bar.onScrollEnd();
      bar.onScrollActivity(); // scrolled again inside the 900 ms
      expect(timers.liveDelays, isEmpty);
      timers.fireAll();
      expect(bar.expanded, isTrue);
    });

    test('scroll during the fold turns it around', () {
      foldByScrolling(); // target is the circle; travel may be in flight
      expect(bar.expanded, isFalse);
      bar.onScrollActivity();
      expect(bar.expanded, isTrue);
      expect(timers.liveDelays, isEmpty);
    });

    test('tap expands, with a 4 s grace before folding again', () {
      foldByScrolling();
      bar.expandByTap();
      expect(bar.expanded, isTrue);
      expect(timers.liveDelays, [const Duration(seconds: 4)]);
      timers.fireAll();
      expect(bar.expanded, isFalse);
    });

    test('tap-expand works with no scroll at all (short screen)', () {
      bar.expandByTap();
      expect(bar.expanded, isTrue);
      timers.fireAll();
      expect(bar.expanded, isFalse);
      bar.expandByTap();
      expect(bar.expanded, isTrue);
    });

    test('choosing a tab gets the same grace, then rest', () {
      bar.onTabSelected();
      expect(timers.liveDelays, [const Duration(seconds: 4)]);
      timers.fireAll();
      expect(bar.expanded, isFalse);
    });

    test('holdExpanded cancels a pending fold (player sheet up)', () {
      bar.onScrollActivity();
      bar.onScrollEnd();
      bar.holdExpanded();
      expect(timers.liveDelays, isEmpty);
      timers.fireAll();
      expect(bar.expanded, isTrue);
    });

    test('travel durations: 320 ms fold, 280 ms expand, no bounce curve', () {
      expect(bar.travelDuration, BttMotion.expandDuration);
      foldByScrolling();
      expect(bar.travelDuration, BttMotion.foldDuration);
      expect(BttMotion.foldDuration, const Duration(milliseconds: 320));
      expect(BttMotion.expandDuration, const Duration(milliseconds: 280));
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
      expect(bar.travelDuration, Duration.zero);
    });

    test('dispose cancels the pending fold', () {
      final t = _FakeScheduler();
      final b = FoldingBarController(schedule: t.schedule);
      b.onScrollActivity();
      b.onScrollEnd();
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
        tabIndex: 2,
        icon: Icons.add_circle_outline_rounded,
        selectedIcon: Icons.add_circle_rounded,
        label: 'Import',
      ),
      FoldingNavDestination(
        tabIndex: 1,
        icon: Icons.library_music_outlined,
        selectedIcon: Icons.library_music_rounded,
        label: 'Library',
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

    testWidgets('expanded: labels show, tapping a tab selects it',
        (tester) async {
      int? selected;
      var expands = 0;
      await tester.pumpWidget(harness(
        expansion: 1,
        onSelected: (i) => selected = i,
        onExpandTap: () => expands++,
      ));
      expect(find.text('HOME'), findsOneWidget);
      expect(find.text('IMPORT'), findsOneWidget);
      expect(find.text('LIBRARY'), findsOneWidget);
      await tester.tap(find.text('LIBRARY'));
      expect(selected, 1);
      expect(expands, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'folded: one 64 px circle, "Open navigation", whole circle taps',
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
      // The playback arc is painted on the circle.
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
      // Even a tap on a mini glyph opens the bar; it never navigates.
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
      expect(
        find.descendant(
          of: find.byType(FoldingNavBar),
          matching: find.byKey(const ValueKey('btmus-playback-arc')),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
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

      // A horizontal row must not touch the bar at all.
      await tester.drag(
        find.byKey(const ValueKey('chips')),
        const Offset(-300, 0),
      );
      await tester.pumpAndSettle();
      expect(bar.scrolling, isFalse);
      expect(timers.liveDelays, isEmpty);

      // The primary vertical scroll: expanded while moving, fold
      // scheduled 900 ms after it ends, circle when the timer fires.
      await tester.drag(
        find.byKey(const ValueKey('page')),
        const Offset(0, -400),
      );
      await tester.pumpAndSettle();
      expect(bar.expanded, isTrue);
      expect(timers.liveDelays, [const Duration(milliseconds: 900)]);
      timers.fireAll();
      expect(bar.expanded, isFalse);
    },
  );
}
