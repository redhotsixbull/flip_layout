import 'package:material_ui/material_ui.dart';
import 'package:flip_layout/flip_layout.dart';
import 'package:flutter_test/flutter_test.dart';

/// Returns the translation of the nearest [Transform] ancestor of [label].
Offset _translateOf(WidgetTester tester, String label) {
  final transform = tester.widget<Transform>(
    find
        .ancestor(
          of: find.text(label),
          matching: find.byType(Transform),
        )
        .first,
  );
  final t = transform.transform.getTranslation();
  return Offset(t.x, t.y);
}

/// Keeps its child alive in a lazy sliver (a `PageView` page, a list tile)
/// after it has been scrolled away — mounted and registered, but not painted.
class _KeptAlive extends StatefulWidget {
  const _KeptAlive({required this.child});
  final Widget child;

  @override
  State<_KeptAlive> createState() => _KeptAliveState();
}

class _KeptAliveState extends State<_KeptAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

void main() {
  testWidgets('LayoutMotion renders its child', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: LayoutMotion(child: Text('hello'))),
      ),
    );
    expect(find.text('hello'), findsOneWidget);
  });

  testWidgets('reorder slides the moved child (FLIP inverse then settle)',
      (tester) async {
    var order = [1, 2, 3];

    Widget build() => MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  for (final i in order)
                    LayoutMotion(
                      key: ValueKey(i),
                      duration: const Duration(milliseconds: 200),
                      child: SizedBox(height: 60, child: Text('item $i')),
                    ),
                  ElevatedButton(
                    onPressed: () =>
                        setState(() => order = order.reversed.toList()),
                    child: const Text('reverse'),
                  ),
                ],
              ),
            ),
          ),
        );

    await tester.pumpWidget(build());
    await tester.pump(); // establish initial bounds

    // At rest, no translation.
    expect(_translateOf(tester, 'item 1').distance, lessThan(0.01));

    await tester.tap(find.text('reverse'));
    await tester.pump(); // rebuild new order + post-frame measurement → forward
    await tester.pump(const Duration(milliseconds: 40)); // mid-animation

    // item 1 moved from top to bottom → mid-flight it is offset (inverted).
    expect(_translateOf(tester, 'item 1').distance, greaterThan(1.0),
        reason: 'moved child should be mid-slide, not snapped');

    await tester.pumpAndSettle();
    expect(_translateOf(tester, 'item 1').distance, lessThan(0.01),
        reason: 'settles exactly back to identity');
  });

  testWidgets('interruptible: a reorder mid-slide stays continuous and settles',
      (tester) async {
    var order = [1, 2, 3];
    late void Function(void Function()) setter;

    Widget build() => MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setter = setState;
                return Column(
                  children: [
                    for (final i in order)
                      LayoutMotion(
                        key: ValueKey(i),
                        duration: const Duration(milliseconds: 200),
                        child: SizedBox(height: 60, child: Text('r$i')),
                      ),
                  ],
                );
              },
            ),
          ),
        );

    await tester.pumpWidget(build());
    await tester.pump();

    setter(() => order = [3, 2, 1]); // first reorder
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60)); // mid-slide
    final mid = _translateOf(tester, 'r1').distance;
    expect(mid, greaterThan(1.0), reason: 'first slide in flight');

    setter(() => order = [1, 2, 3]); // interrupt with a second reorder
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    // Right after interruption it must not snap to a wildly larger offset —
    // it re-targets from the current on-screen position.
    final afterInterrupt = _translateOf(tester, 'r1').distance;
    expect(afterInterrupt, lessThan(mid + 200),
        reason: 'no discontinuous jump on interruption');

    await tester.pumpAndSettle();
    expect(_translateOf(tester, 'r1').distance, lessThan(0.01),
        reason: 'settles cleanly to identity after interruption');
  });

  testWidgets('scrolling does NOT trigger a spurious slide', (tester) async {
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            controller: controller,
            child: Column(
              children: [
                for (var i = 0; i < 20; i++)
                  LayoutMotion(
                    key: ValueKey('row-$i'),
                    duration: const Duration(milliseconds: 200),
                    child: SizedBox(height: 60, child: Text('row $i')),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    controller.jumpTo(120);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));

    // A visible row must not be animating just because the page scrolled.
    expect(_translateOf(tester, 'row 3').distance, lessThan(0.01),
        reason: 'scrolling is measured in content space → no FLIP');

    controller.dispose();
  });

  testWidgets('AnimatedLayout wraps children with LayoutMotion', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedLayout(
            builder: (context, wrap) => Column(
              children: [
                wrap(const Text('a', key: ValueKey('a'))),
                wrap(const Text('b', key: ValueKey('b'))),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('a'), findsOneWidget);
    expect(find.text('b'), findsOneWidget);
    expect(find.byType(LayoutMotion), findsNWidgets(2));
  });

  testWidgets('AnimatedLayout asserts children carry a key', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimatedLayout(
            builder: (context, wrap) => Column(
              children: [wrap(const Text('no-key'))],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isAssertionError);
  });

  testWidgets('onEnd fires once when a slide completes', (tester) async {
    var ended = 0;
    var order = [1, 2];

    Widget build() => MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  for (final i in order)
                    LayoutMotion(
                      key: ValueKey(i),
                      duration: const Duration(milliseconds: 100),
                      onEnd: () => ended++,
                      child: SizedBox(height: 60, child: Text('n$i')),
                    ),
                  ElevatedButton(
                    onPressed: () =>
                        setState(() => order = order.reversed.toList()),
                    child: const Text('swap'),
                  ),
                ],
              ),
            ),
          ),
        );

    await tester.pumpWidget(build());
    await tester.pump();
    await tester.tap(find.text('swap'));
    await tester.pumpAndSettle();

    expect(ended, greaterThan(0));
  });

  group('MotionGroup', () {
    Widget host(List<int> items, {bool animateInitial = false}) => MaterialApp(
          home: Scaffold(
            body: MotionGroup(
              duration: const Duration(milliseconds: 200),
              animateInitial: animateInitial,
              children: [
                for (final i in items)
                  SizedBox(key: ValueKey(i), height: 40, child: Text('m$i')),
              ],
              builder: (context, children) => Wrap(children: children),
            ),
          ),
        );

    testWidgets('renders its children through the builder', (tester) async {
      await tester.pumpWidget(host([1, 2, 3]));
      await tester.pump();
      expect(find.text('m1'), findsOneWidget);
      expect(find.text('m3'), findsOneWidget);
    });

    testWidgets('a removed child stays mounted while it animates out, then goes',
        (tester) async {
      await tester.pumpWidget(host([1, 2, 3]));
      await tester.pump();
      expect(find.text('m2'), findsOneWidget);

      // Remove item 2.
      await tester.pumpWidget(host([1, 3]));
      await tester.pump(const Duration(milliseconds: 50));
      // Still present, mid-exit (AnimatePresence behaviour).
      expect(find.text('m2'), findsOneWidget,
          reason: 'exiting child is kept mounted during its animation');
      final opacity = tester.widget<FadeTransition>(
        find.ancestor(of: find.text('m2'), matching: find.byType(FadeTransition)).first,
      );
      expect(opacity.opacity.value, lessThan(1.0),
          reason: 'exiting child is fading out');

      await tester.pumpAndSettle();
      expect(find.text('m2'), findsNothing, reason: 'removed after exit');
    });

    testWidgets('an added child animates in (opacity starts below 1)',
        (tester) async {
      await tester.pumpWidget(host([1, 2]));
      await tester.pump();

      await tester.pumpWidget(host([1, 2, 3]));
      await tester.pump(const Duration(milliseconds: 40));
      final fade = tester.widget<FadeTransition>(
        find.ancestor(of: find.text('m3'), matching: find.byType(FadeTransition)).first,
      );
      expect(fade.opacity.value, lessThan(1.0), reason: 'entering child fades in');

      await tester.pumpAndSettle();
      final settled = tester.widget<FadeTransition>(
        find.ancestor(of: find.text('m3'), matching: find.byType(FadeTransition)).first,
      );
      expect(settled.opacity.value, 1.0);
    });

    testWidgets('animateInitial:false shows initial children instantly',
        (tester) async {
      await tester.pumpWidget(host([1, 2], animateInitial: false));
      await tester.pump();
      final fade = tester.widget<FadeTransition>(
        find.ancestor(of: find.text('m1'), matching: find.byType(FadeTransition)).first,
      );
      expect(fade.opacity.value, 1.0);
    });

    testWidgets('asserts children carry a key', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MotionGroup(
              children: const [Text('no-key')],
              builder: (context, children) => Column(children: children),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isAssertionError);
    });

    testWidgets('warns once when child count exceeds the debug threshold',
        (tester) async {
      final logs = <String>[];
      final original = debugPrint;
      // debugPrint is a foundation debug var — it MUST be restored before the
      // test body ends (the framework asserts this), so restore in a finally.
      debugPrint = (String? m, {int? wrapWidth}) {
        if (m != null) logs.add(m);
      };
      MotionGroup.debugChildCountWarningThreshold = 5;
      addTearDown(() => MotionGroup.debugChildCountWarningThreshold = 150);
      try {
        await tester.pumpWidget(host([1, 2, 3, 4, 5, 6])); // 6 > 5
        await tester.pump();
        // Rebuild again — the warning must not repeat.
        await tester.pumpWidget(host([1, 2, 3, 4, 5, 6, 7]));
        await tester.pump();
      } finally {
        debugPrint = original;
      }

      expect(logs.where((l) => l.contains('exceeds')).length, 1,
          reason: 'the large-collection warning fires exactly once');
    });

    testWidgets('exitTransitionBuilder is used only for leaving children',
        (tester) async {
      Widget host(List<int> items) => MaterialApp(
            home: Scaffold(
              body: MotionGroup(
                duration: const Duration(milliseconds: 200),
                animateInitial: false,
                exitTransitionBuilder: (context, animation, child) =>
                    RotationTransition(turns: animation, child: child),
                children: [
                  for (final i in items)
                    SizedBox(key: ValueKey(i), height: 40, child: Text('e$i')),
                ],
                builder: (context, children) => Column(children: children),
              ),
            ),
          );

      await tester.pumpWidget(host([1, 2, 3]));
      await tester.pump();

      await tester.pumpWidget(host([1, 3])); // remove 2
      await tester.pump(const Duration(milliseconds: 50));

      // The leaving child (2) is wrapped by the exit builder...
      expect(
        find.ancestor(
            of: find.text('e2'), matching: find.byType(RotationTransition)),
        findsOneWidget,
        reason: 'the leaving child uses the exit builder',
      );
      // ...but a surviving child (1) is not.
      expect(
        find.ancestor(
            of: find.text('e1'), matching: find.byType(RotationTransition)),
        findsNothing,
        reason: 'present children use the enter builder, not the exit one',
      );

      await tester.pumpAndSettle();
      expect(find.text('e2'), findsNothing, reason: 'removed after exit');
    });

    testWidgets('onEnter/onExitComplete fire with the child key', (tester) async {
      final entered = <Object>[];
      final exited = <Object>[];
      Widget lifecycleHost(List<int> items) => MaterialApp(
            home: Scaffold(
              body: MotionGroup(
                duration: const Duration(milliseconds: 120),
                animateInitial: false, // don't fire onEnter for the first batch
                onEnter: (key) => entered.add((key as ValueKey).value),
                onExitComplete: (key) => exited.add((key as ValueKey).value),
                children: [
                  for (final i in items)
                    SizedBox(key: ValueKey(i), height: 40, child: Text('L$i')),
                ],
                builder: (context, children) => Column(children: children),
              ),
            ),
          );

      await tester.pumpWidget(lifecycleHost([1, 2]));
      await tester.pump();
      expect(entered, isEmpty, reason: 'animateInitial:false → no enter events');

      await tester.pumpWidget(lifecycleHost([1, 2, 3])); // add 3
      await tester.pumpAndSettle();
      expect(entered, contains(3), reason: 'onEnter fired for the new child');

      await tester.pumpWidget(lifecycleHost([1, 3])); // remove 2
      await tester.pumpAndSettle();
      expect(exited, contains(2),
          reason: 'onExitComplete fired once the exit finished');
      expect(find.text('L2'), findsNothing);
    });

    testWidgets('exitStagger delays later leavers (each stays visible in turn)',
        (tester) async {
      double fadeOf(String label) => tester
          .widget<FadeTransition>(find
              .ancestor(of: find.text(label), matching: find.byType(FadeTransition))
              .first)
          .opacity
          .value;

      Widget staggerHost(List<int> items) => MaterialApp(
            home: Scaffold(
              body: MotionGroup(
                duration: const Duration(milliseconds: 120),
                animateInitial: false,
                exitStagger: const Duration(milliseconds: 200),
                children: [
                  for (final i in items)
                    SizedBox(key: ValueKey(i), height: 40, child: Text('x$i')),
                ],
                builder: (context, children) => Column(children: children),
              ),
            ),
          );

      await tester.pumpWidget(staggerHost([1, 2, 3]));
      await tester.pump();

      // Remove 1 and 2 together; with a 200ms exit stagger the first leaver
      // (1) starts fading immediately while the second (2) waits its turn.
      await tester.pumpWidget(staggerHost([3]));
      await tester.pump(const Duration(milliseconds: 60));
      expect(fadeOf('x1'), lessThan(1.0), reason: 'first leaver is exiting');
      expect(fadeOf('x2'), 1.0,
          reason: 'second leaver still fully visible until its staggered turn');

      await tester.pumpAndSettle();
      expect(find.text('x1'), findsNothing);
      expect(find.text('x2'), findsNothing);
    });
  });

  group('SpringCurve', () {
    test('starts at 0, ends at 1, and an underdamped spring overshoots', () {
      final spring = SpringCurve(stiffness: 240, damping: 6); // bouncy
      expect(spring.transform(0.0), 0.0);
      expect(spring.transform(1.0), 1.0);

      var maxValue = 0.0;
      for (var i = 1; i < 40; i++) {
        final v = spring.transform(i / 40);
        if (v > maxValue) maxValue = v;
      }
      expect(maxValue, greaterThan(1.0),
          reason: 'underdamped spring overshoots the target');
    });

    test('an overdamped spring settles without overshooting', () {
      final spring = SpringCurve(stiffness: 120, damping: 30); // stiff/damped
      for (var i = 0; i <= 40; i++) {
        expect(spring.transform(i / 40), lessThanOrEqualTo(1.0 + 1e-6));
      }
    });
  });

  group('MotionSpring (velocity-preserving)', () {
    test('presets and equality/description', () {
      expect(MotionSpring.gentle, isNot(MotionSpring.bouncy));
      const a = MotionSpring(stiffness: 200, damping: 18);
      const b = MotionSpring(stiffness: 200, damping: 18);
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      final d = a.description;
      expect(d.stiffness, 200);
      expect(d.damping, 18);
      expect(d.mass, 1.0);
    });

    // Reads the *current* order via a getter so the StatefulBuilder rebuild
    // sees mutations (capturing the list by value would freeze the first order).
    Widget springColumn(
            List<int> Function() order, void Function(StateSetter) capture,
            {MotionSpring spring = const MotionSpring(stiffness: 200, damping: 18)}) =>
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                capture(setState);
                return Column(
                  children: [
                    for (final i in order())
                      LayoutMotion(
                        key: ValueKey(i),
                        spring: spring,
                        child: SizedBox(height: 60, child: Text('s$i')),
                      ),
                  ],
                );
              },
            ),
          ),
        );

    testWidgets('a spring reorder slides then settles exactly to identity',
        (tester) async {
      var order = [1, 2, 3];
      late StateSetter setter;
      await tester.pumpWidget(springColumn(() => order, (s) => setter = s));
      await tester.pump();
      expect(_translateOf(tester, 's1').distance, lessThan(0.01));

      setter(() => order = [3, 2, 1]);
      await tester.pump(); // rebuild + post-frame → spring starts
      await tester.pump(const Duration(milliseconds: 40)); // mid-slide
      expect(_translateOf(tester, 's1').distance, greaterThan(1.0),
          reason: 'moved child is mid spring-slide, not snapped');

      await tester.pumpAndSettle();
      expect(_translateOf(tester, 's1').distance, lessThan(0.01),
          reason: 'spring settles exactly to identity');
    });

    testWidgets('a re-target mid-spring stays continuous (momentum) and settles',
        (tester) async {
      var order = [1, 2, 3];
      late StateSetter setter;
      await tester.pumpWidget(springColumn(() => order, (s) => setter = s));
      await tester.pump();

      setter(() => order = [3, 2, 1]); // first spring
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final mid = _translateOf(tester, 's1').distance;
      expect(mid, greaterThan(1.0), reason: 'first spring in flight');

      setter(() => order = [1, 2, 3]); // interrupt: re-target
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final afterInterrupt = _translateOf(tester, 's1').distance;
      // Momentum is carried from the in-flight velocity: the offset must evolve
      // continuously from where it was, not snap to a wildly different value.
      expect(afterInterrupt, lessThan(mid + 200),
          reason: 'velocity carried across the re-target — no discontinuity');

      await tester.pumpAndSettle();
      expect(_translateOf(tester, 's1').distance, lessThan(0.01),
          reason: 'settles cleanly after the interruption');
    });

    testWidgets('reduceMotion skips the spring slide (instant)', (tester) async {
      var order = [1, 2, 3];
      late StateSetter setter;
      Widget build() => MaterialApp(
            home: Scaffold(
              body: MotionConfig(
                reduceMotion: true,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    setter = setState;
                    return Column(
                      children: [
                        for (final i in order)
                          LayoutMotion(
                            key: ValueKey(i),
                            spring: const MotionSpring(),
                            child: SizedBox(height: 60, child: Text('q$i')),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );
      await tester.pumpWidget(build());
      await tester.pump();
      setter(() => order = [3, 2, 1]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 8));
      expect(_translateOf(tester, 'q1').distance, lessThan(0.01),
          reason: 'reduced motion → jump, no spring');
    });
  });

  group('MotionSharedId', () {
    testWidgets('flies a copy when the id is handed to a different widget',
        (tester) async {
      var alt = false;
      late StateSetter setter;
      Widget build() => MaterialApp(
            home: Scaffold(
              body: MotionSharedScope(
                duration: const Duration(milliseconds: 200),
                child: StatefulBuilder(
                  builder: (context, setState) {
                    setter = setState;
                    return Stack(
                      children: [
                        if (!alt)
                          Positioned(
                            left: 0,
                            top: 0,
                            child: MotionSharedId(
                              id: 'x',
                              key: const ValueKey('a'),
                              child: Container(
                                  width: 40,
                                  height: 40,
                                  color: const Color(0xFFFF0000),
                                  child: const Text('X',
                                      textDirection: TextDirection.ltr)),
                            ),
                          )
                        else
                          Positioned(
                            left: 180,
                            top: 180,
                            child: MotionSharedId(
                              id: 'x',
                              key: const ValueKey('b'),
                              child: Container(
                                  width: 120,
                                  height: 120,
                                  color: const Color(0xFFFF0000),
                                  child: const Text('X',
                                      textDirection: TextDirection.ltr)),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );

      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      setter(() => alt = true); // hand the id to a different widget → fly

      var sawFlight = false;
      for (var i = 0; i < 12 && !sawFlight; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (tester.widgetList(find.text('X')).length >= 2) sawFlight = true;
      }
      expect(sawFlight, isTrue,
          reason: 'a flying copy appears during the shared-element transition');

      await tester.pumpAndSettle();
      expect(find.text('X'), findsOneWidget, reason: 'flight cleaned up');
      expect(tester.takeException(), isNull);
    });

    testWidgets('does NOT fly when the same element merely moves (scroll)',
        (tester) async {
      var top = 0.0;
      late StateSetter setter;
      Widget build() => MaterialApp(
            home: Scaffold(
              body: MotionSharedScope(
                duration: const Duration(milliseconds: 200),
                child: StatefulBuilder(
                  builder: (context, setState) {
                    setter = setState;
                    return Stack(
                      children: [
                        Positioned(
                          left: 0,
                          top: top,
                          child: MotionSharedId(
                            id: 'y',
                            child: Container(
                                width: 40,
                                height: 40,
                                color: const Color(0xFF00FF00),
                                child: const Text('Y',
                                    textDirection: TextDirection.ltr)),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );

      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      setter(() => top = 320); // same element moves (like a scroll)

      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.widgetList(find.text('Y')).length, 1,
            reason: 'same-element movement must not spawn a flying copy');
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('source stays hidden while a newer holder owns the id',
        (tester) async {
      var overlay = false;
      late StateSetter setter;
      double opacityOf(Key k) => tester
          .widget<Opacity>(find
              .descendant(of: find.byKey(k), matching: find.byType(Opacity))
              .first)
          .opacity;

      Widget box() => Container(
          color: const Color(0xFF123456),
          child: const Text('S', textDirection: TextDirection.ltr));

      Widget build() => MaterialApp(
            home: Scaffold(
              body: MotionSharedScope(
                duration: const Duration(milliseconds: 150),
                child: StatefulBuilder(
                  builder: (context, setState) {
                    setter = setState;
                    return Stack(
                      children: [
                        Positioned(
                          left: 0,
                          top: 0,
                          child: MotionSharedId(
                            id: 's',
                            key: const ValueKey('src'),
                            child: SizedBox(width: 40, height: 40, child: box()),
                          ),
                        ),
                        if (overlay)
                          Center(
                            child: MotionSharedId(
                              id: 's',
                              key: const ValueKey('dst'),
                              child:
                                  SizedBox(width: 120, height: 120, child: box()),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );

      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      expect(opacityOf(const ValueKey('src')), 1.0);

      setter(() => overlay = true);
      await tester.pumpAndSettle(); // fly-in completes
      expect(opacityOf(const ValueKey('src')), 0.0,
          reason: 'source hidden while the detail owns the id');
      expect(opacityOf(const ValueKey('dst')), 1.0);

      setter(() => overlay = false);
      await tester.pumpAndSettle(); // fly-back completes
      expect(opacityOf(const ValueKey('src')), 1.0,
          reason: 'source reappears once the detail is gone');
    });

    testWidgets('does NOT fly when an id reappears after being absent (recycle)',
        (tester) async {
      var phase = 0; // 0: at (10,10) · 1: absent · 2: back at (200,200)
      late StateSetter setter;
      Widget build() => MaterialApp(
            home: Scaffold(
              body: MotionSharedScope(
                duration: const Duration(milliseconds: 200),
                child: StatefulBuilder(
                  builder: (context, setState) {
                    setter = setState;
                    return Stack(
                      children: [
                        if (phase != 1)
                          Positioned(
                            left: phase == 2 ? 200 : 10,
                            top: phase == 2 ? 200 : 10,
                            child: MotionSharedId(
                              id: 'r',
                              child: Container(
                                  width: 40,
                                  height: 40,
                                  color: const Color(0xFF0000FF),
                                  child: const Text('R',
                                      textDirection: TextDirection.ltr)),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );

      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      setter(() => phase = 1); // scrolled off (disposed)
      await tester.pumpAndSettle();
      setter(() => phase = 2); // recycled back at a new position

      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.widgetList(find.text('R')).length, 1,
            reason: 'reappearing after absence is not a swap → no flight');
      }
      expect(tester.takeException(), isNull);
    });

    // A source→destination swap under a scope, parameterised by the scope's
    // flight options, so the shuttle tests share one harness.
    Widget swapHost({
      required bool alt,
      required void Function(StateSetter) capture,
      MotionFlightShuttleBuilder? flightShuttleBuilder,
      bool crossFade = false,
    }) {
      Widget box(String t) => SizedBox(
          width: 40,
          height: 40,
          child: Text(t, textDirection: TextDirection.ltr));
      return MaterialApp(
        home: Scaffold(
          body: MotionSharedScope(
            duration: const Duration(milliseconds: 200),
            flightShuttleBuilder: flightShuttleBuilder,
            crossFade: crossFade,
            child: StatefulBuilder(
              builder: (context, setState) {
                capture(setState);
                return Stack(
                  children: [
                    if (!alt)
                      Positioned(
                        left: 0,
                        top: 0,
                        child: MotionSharedId(
                          id: 'x',
                          key: const ValueKey('a'),
                          child: box('SRC'),
                        ),
                      )
                    else
                      Positioned(
                        left: 180,
                        top: 180,
                        child: MotionSharedId(
                          id: 'x',
                          key: const ValueKey('b'),
                          child: box('DST'),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      );
    }

    testWidgets('flightShuttleBuilder renders a custom in-flight widget with '
        'both source and destination children', (tester) async {
      var alt = false;
      late StateSetter setter;
      Widget host() => swapHost(
            alt: alt,
            capture: (s) => setter = s,
            flightShuttleBuilder: (context, animation, fromChild, toChild) =>
                Stack(fit: StackFit.expand, children: [
              fromChild,
              toChild,
              const Center(
                  child: Text('SHUTTLE', textDirection: TextDirection.ltr)),
            ]),
          );

      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      setter(() => alt = true);
      await tester.pumpWidget(host());

      var sawShuttle = false;
      for (var i = 0; i < 12 && !sawShuttle; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (find.text('SHUTTLE').evaluate().isNotEmpty) sawShuttle = true;
      }
      expect(sawShuttle, isTrue,
          reason: 'the custom shuttle is shown during the flight');
      // The source child only exists in the overlay shuttle now (the real
      // source widget was removed from the tree), proving fromChild is passed.
      expect(find.text('SRC'), findsWidgets,
          reason: 'flightShuttleBuilder received the source child');

      await tester.pumpAndSettle();
      expect(find.text('SHUTTLE'), findsNothing,
          reason: 'shuttle removed when the flight completes');
      expect(find.text('SRC'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('crossFade shuttle carries both children during the flight',
        (tester) async {
      var alt = false;
      late StateSetter setter;
      Widget host() =>
          swapHost(alt: alt, capture: (s) => setter = s, crossFade: true);

      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      setter(() => alt = true);
      await tester.pumpWidget(host());

      var sawBoth = false;
      for (var i = 0; i < 12 && !sawBoth; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        // The source child ('SRC') exists only in the overlay cross-fade now.
        if (find.text('SRC').evaluate().isNotEmpty &&
            find.text('DST').evaluate().isNotEmpty) {
          sawBoth = true;
        }
      }
      expect(sawBoth, isTrue,
          reason: 'cross-fade shows source and destination together');

      await tester.pumpAndSettle();
      expect(find.text('SRC'), findsNothing,
          reason: 'cross-fade overlay cleaned up');
      expect(find.text('DST'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('newest of three holders of one id is the visible one '
        '(birth-order heuristic)', (tester) async {
      double opacityOf(Key k) => tester
          .widget<Opacity>(find
              .descendant(of: find.byKey(k), matching: find.byType(Opacity))
              .first)
          .opacity;

      Widget holder(String key) => Positioned(
            left: 0,
            top: 0,
            child: MotionSharedId(
              id: 'multi',
              key: ValueKey(key),
              child: SizedBox(
                  width: 30,
                  height: 30,
                  child: Text(key, textDirection: TextDirection.ltr)),
            ),
          );

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MotionSharedScope(
            child: Stack(children: [holder('h1'), holder('h2'), holder('h3')]),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // h3 was built last → newest by birth order → the visible holder.
      expect(opacityOf(const ValueKey('h3')), 1.0);
      expect(opacityOf(const ValueKey('h1')), 0.0);
      expect(opacityOf(const ValueKey('h2')), 0.0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('rapid open/close swaps settle cleanly to one holder',
        (tester) async {
      var alt = false;
      late StateSetter setter;
      Widget host() => swapHost(alt: alt, capture: (s) => setter = s);

      await tester.pumpWidget(host());
      await tester.pumpAndSettle();

      // Toggle several times with only a couple of frames between each — each
      // flip hands the id to the other widget mid-flight.
      for (var i = 0; i < 4; i++) {
        setter(() => alt = !alt);
        await tester.pumpWidget(host());
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();

      // Whichever end we finished on, exactly one real widget survives and no
      // overlay copies leak.
      final surviving = alt ? 'DST' : 'SRC';
      final gone = alt ? 'SRC' : 'DST';
      expect(find.text(surviving), findsOneWidget);
      expect(find.text(gone), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a flight interrupted by a new flight settles cleanly',
        (tester) async {
      var alt = false;
      late StateSetter setter;
      Widget host() => swapHost(alt: alt, capture: (s) => setter = s);

      await tester.pumpWidget(host());
      await tester.pumpAndSettle();

      setter(() => alt = true); // start SRC→DST flight
      await tester.pumpWidget(host());
      await tester.pump(const Duration(milliseconds: 40)); // mid-flight

      setter(() => alt = false); // interrupt with DST→SRC flight
      await tester.pumpWidget(host());
      await tester.pump(const Duration(milliseconds: 40));

      await tester.pumpAndSettle();
      expect(find.text('SRC'), findsOneWidget,
          reason: 'ends on the source, overlays cleaned up');
      expect(find.text('DST'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'a flight starts where the source IS, not where it last built '
        '(it scrolled without rebuilding)', (tester) async {
      // The hard case on purpose: the source lives in a scrollable and is
      // REPLACED by the destination in a single frame, so by the time the
      // hand-off is seen the source is gone and only its tracked rect can say
      // where it was. Scrolling moves it without rebuilding it — a rect
      // recorded only on build would still point at the pre-scroll position.
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      var alt = false;
      late StateSetter setter;
      Widget build() => MaterialApp(
            home: Scaffold(
              body: MotionSharedScope(
                duration: const Duration(milliseconds: 200),
                child: StatefulBuilder(
                  builder: (context, setState) {
                    setter = setState;
                    return Stack(
                      children: [
                        SingleChildScrollView(
                          controller: scroll,
                          child: SizedBox(
                            height: 2000,
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 300),
                                child: alt
                                    ? const SizedBox(width: 40, height: 40)
                                    : const MotionSharedId(
                                        id: 'x',
                                        key: ValueKey('a'),
                                        child: SizedBox(
                                            width: 40,
                                            height: 40,
                                            child: Text('X')),
                                      ),
                              ),
                            ),
                          ),
                        ),
                        if (alt)
                          const Positioned(
                            left: 300,
                            top: 20,
                            child: MotionSharedId(
                              id: 'x',
                              key: ValueKey('b'),
                              child: SizedBox(
                                  width: 120, height: 120, child: Text('X')),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );

      // The overlay copy is the only Positioned built with `fromRect` (so the
      // only one carrying an explicit width as well as a left).
      Rect? flightRect() {
        for (final element in find.byType(Positioned).evaluate()) {
          final p = element.widget as Positioned;
          if (p.left != null && p.width != null) {
            return Rect.fromLTWH(p.left!, p.top!, p.width!, p.height!);
          }
        }
        return null;
      }

      await tester.pumpWidget(build());
      await tester.pumpAndSettle();
      final built = tester.getRect(find.byKey(const ValueKey('a')));

      scroll.jumpTo(150); // moves the source; rebuilds nothing
      await tester.pump();
      final moved = tester.getRect(find.byKey(const ValueKey('a')));
      expect(moved.top, built.top - 150, reason: 'the source really moved');

      setter(() => alt = true); // replace source with destination → fly
      Rect? first;
      for (var i = 0; i < 6 && first == null; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        first = flightRect();
      }
      expect(first, isNotNull, reason: 'a flight started');
      expect(first!.topLeft, offsetMoreOrLessEquals(moved.topLeft, epsilon: 0.5),
          reason: 'take-off is from the scrolled position, not the built one');
      expect(first.size, moved.size);

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    // A plain source→destination swap, with the scope itself removable and
    // optionally hoisted above the Navigator (where there is no Overlay).
    Widget holderSwap({required bool alt}) => Stack(
          children: [
            if (!alt)
              const Positioned(
                left: 0,
                top: 0,
                child: MotionSharedId(
                  id: 'x',
                  key: ValueKey('a'),
                  child: SizedBox(width: 40, height: 40, child: Text('SRC')),
                ),
              )
            else
              const Positioned(
                left: 180,
                top: 180,
                child: MotionSharedId(
                  id: 'x',
                  key: ValueKey('b'),
                  child: SizedBox(width: 40, height: 40, child: Text('DST')),
                ),
              ),
          ],
        );

    testWidgets(
        'a holder kept alive off-screen is not a take-off point '
        '(its rect is not finite)', (tester) async {
      // A page kept alive by AutomaticKeepAlive stays mounted — and registered
      // — after it is scrolled away, but its sliver stops painting it and
      // zeroes its paint transform, so its global rect comes back NaN. Measured
      // every frame, that rect has to count as "not there": flying from it
      // would hand NaN to the overlay's layout.
      final pages = PageController();
      addTearDown(pages.dispose);
      var showSecond = false;
      late StateSetter setter;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MotionSharedScope(
            duration: const Duration(milliseconds: 200),
            child: StatefulBuilder(
              builder: (context, setState) {
                setter = setState;
                return Stack(
                  children: [
                    PageView(
                      controller: pages,
                      children: const [
                        _KeptAlive(
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: MotionSharedId(
                              id: 'x',
                              key: ValueKey('a'),
                              child: SizedBox(
                                  width: 40, height: 40, child: Text('X')),
                            ),
                          ),
                        ),
                        SizedBox.expand(),
                      ],
                    ),
                    if (showSecond)
                      const Positioned(
                        left: 200,
                        top: 200,
                        child: MotionSharedId(
                          id: 'x',
                          key: ValueKey('b'),
                          child: SizedBox(
                              width: 120, height: 120, child: Text('X')),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      pages.jumpToPage(1); // page 0 is kept alive, but no longer painted
      await tester.pumpAndSettle();
      final keptAlive = tester.renderObject<RenderBox>(
          find.byKey(const ValueKey('a'), skipOffstage: false));
      expect(keptAlive.localToGlobal(Offset.zero).isFinite, isFalse,
          reason: 'precondition: an unpainted kept-alive box has no finite '
              'global position — if this stops holding, the test proves nothing');

      setter(() => showSecond = true);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.takeException(), isNull,
            reason: 'no flight took off from a NaN rect');
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('removing the scope mid-flight ends the flight cleanly',
        (tester) async {
      var alt = false;
      var showScope = true;
      late StateSetter setter;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              setter = setState;
              if (!showScope) return const SizedBox();
              return MotionSharedScope(
                duration: const Duration(milliseconds: 200),
                child: holderSwap(alt: alt),
              );
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();

      setter(() => alt = true);
      var sawFlight = false;
      for (var i = 0; i < 12 && !sawFlight; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        sawFlight = find.text('DST').evaluate().length >= 2;
      }
      expect(sawFlight, isTrue, reason: 'precondition: a flight is running');

      // The scope goes away with the flight still in the air — its route was
      // popped, or a parent rebuilt without it.
      setter(() => showScope = false);
      await tester.pump();
      expect(tester.takeException(), isNull,
          reason: 'the flight was stopped with the scope, not left ticking');
      await tester.pump();
      expect(find.text('DST'), findsNothing,
          reason: 'the copy left the overlay with it');

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'a scope with no Overlay above it skips the flight instead of throwing',
        (tester) async {
      // `MaterialApp.builder` sits above the Navigator: a scope placed there
      // has holders below it but no Overlay to fly them in.
      var alt = false;
      late StateSetter setter;
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MotionSharedScope(
          duration: const Duration(milliseconds: 200),
          child: child!,
        ),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              setter = setState;
              return holderSwap(alt: alt);
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();

      setter(() => alt = true);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.takeException(), isNull);
        expect(find.text('DST'), findsOneWidget,
            reason: 'the destination simply appears; there is no copy');
      }

      // Tracking survived the skipped flight: the next hand-off is handled too.
      setter(() => alt = false);
      await tester.pumpAndSettle();
      expect(find.text('SRC'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('forgets an id once nothing holds it', (tester) async {
      // Bookkeeping has to follow what is mounted, not everything ever shown:
      // a long lazy grid recycles thousands of ids, and remembering each one's
      // last State and child would keep all of them alive for the scope's life.
      final controller = SharedElementController(
        vsync: tester,
        overlayOf: () => null,
        duration: const Duration(milliseconds: 200),
        curve: Curves.linear,
      );
      addTearDown(controller.dispose);
      const rect = Rect.fromLTWH(0, 0, 10, 10);
      final tokens = [for (var i = 0; i < 50; i++) Object()];

      // The controller measures in a post-frame callback, which does not
      // itself ask for a frame — a real holder registers during one. Driving
      // the controller directly, the test has to ask.
      Future<void> frame() async {
        tester.binding.scheduleFrame();
        await tester.pump();
      }

      for (var i = 0; i < 50; i++) {
        controller.register(i, tokens[i], () => rect, const SizedBox());
      }
      await frame();
      expect(controller.debugTrackedIdCount, 50);

      for (var i = 0; i < 50; i++) {
        controller.unregister(i, tokens[i]);
      }
      await frame();
      expect(controller.debugTrackedIdCount, 0);
    });

    // The flying copy is built in the Overlay, outside the subtree its holder
    // lives in. These pin SPEC §-1 "Inherited themes": what the holder inherits
    // travels with the copy, and nothing from any design system is inserted.
    //
    // The host is deliberately `WidgetsApp` — no Material, no Cupertino — with
    // a DefaultTextStyle and an IconTheme sitting BETWEEN the Overlay and the
    // holders, which is exactly what a copy built in the overlay would lose.
    const themedStyle = TextStyle(fontSize: 31, color: Color(0xFF123456));
    const themedIcons = IconThemeData(size: 37, color: Color(0xFF654321));

    Widget themedHost({
      required bool alt,
      required void Function(StateSetter) capture,
      MotionFlightShuttleBuilder? flightShuttleBuilder,
    }) {
      Widget holder(String key, double offset, double size) => Positioned(
            left: offset,
            top: offset,
            child: MotionSharedId(
              id: 'x',
              key: ValueKey(key),
              child: SizedBox(width: size, height: size, child: const Text('X')),
            ),
          );
      return WidgetsApp(
        color: const Color(0xFF000000),
        pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
          settings: settings,
          pageBuilder: (context, _, _) => builder(context),
        ),
        home: DefaultTextStyle(
          style: themedStyle,
          child: IconTheme(
            data: themedIcons,
            child: MotionSharedScope(
              duration: const Duration(milliseconds: 200),
              flightShuttleBuilder: flightShuttleBuilder,
              child: StatefulBuilder(
                builder: (context, setState) {
                  capture(setState);
                  return Stack(
                    children: [
                      if (!alt) holder('a', 0, 60) else holder('b', 180, 140),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('the flying copy inherits the destination holder\'s themes',
        (tester) async {
      var alt = false;
      late StateSetter setter;
      Widget host() => themedHost(alt: alt, capture: (s) => setter = s);

      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      setter(() => alt = true);
      await tester.pumpWidget(host());

      // Mid-flight there are two 'X's: the real (hidden) destination holder and
      // the copy in the overlay. Both must resolve the same inherited themes.
      var copies = const <Element>[];
      for (var i = 0; i < 12 && copies.length < 2; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        copies = find.text('X').evaluate().toList();
      }
      expect(copies, hasLength(2), reason: 'real holder + flying copy');
      for (final element in copies) {
        expect(DefaultTextStyle.of(element).style, themedStyle,
            reason: 'the copy keeps the holder\'s DefaultTextStyle');
        expect(IconTheme.of(element).size, themedIcons.size,
            reason: 'the copy keeps the holder\'s IconTheme');
      }

      await tester.pumpAndSettle();
      expect(find.text('X'), findsOneWidget, reason: 'flight cleaned up');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a flightShuttleBuilder context sees the captured themes too',
        (tester) async {
      var alt = false;
      late StateSetter setter;
      TextStyle? seenByBuilder;
      Widget host() => themedHost(
            alt: alt,
            capture: (s) => setter = s,
            flightShuttleBuilder: (context, animation, fromChild, toChild) {
              seenByBuilder = DefaultTextStyle.of(context).style;
              return toChild;
            },
          );

      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      setter(() => alt = true);
      await tester.pumpWidget(host());
      for (var i = 0; i < 12 && seenByBuilder == null; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(seenByBuilder, themedStyle,
          reason: 'the shuttle is built under the captured themes');

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a child that brings its own Material keeps its ink in flight',
        (tester) async {
      // The library inserts no Material above the copy, so a child whose
      // descendants need one (InkWell asserts it has a Material ancestor)
      // carries it itself — the pattern the README documents.
      var alt = false;
      late StateSetter setter;
      Widget holder(String key, double offset, double size) => Positioned(
            left: offset,
            top: offset,
            child: MotionSharedId(
              id: 'x',
              key: ValueKey(key),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: () {},
                  child: SizedBox(
                      width: size, height: size, child: const Text('X')),
                ),
              ),
            ),
          );
      Widget host() => MaterialApp(
            home: Scaffold(
              body: MotionSharedScope(
                duration: const Duration(milliseconds: 200),
                child: StatefulBuilder(
                  builder: (context, setState) {
                    setter = setState;
                    return Stack(
                      children: [
                        if (!alt) holder('a', 0, 60) else holder('b', 180, 140),
                      ],
                    );
                  },
                ),
              ),
            ),
          );

      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      setter(() => alt = true);
      await tester.pumpWidget(host());

      var sawFlight = false;
      for (var i = 0; i < 12 && !sawFlight; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        sawFlight = find.byType(InkWell).evaluate().length >= 2;
        expect(tester.takeException(), isNull,
            reason: 'the InkWell in the flying copy found its Material');
      }
      expect(sawFlight, isTrue);

      await tester.pumpAndSettle();
      expect(find.byType(InkWell), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('MotionConfig', () {
    testWidgets('reduceMotion skips the LayoutMotion slide (instant)',
        (tester) async {
      var order = [1, 2, 3];
      late StateSetter setter;
      Widget build() => MaterialApp(
            home: Scaffold(
              body: MotionConfig(
                reduceMotion: true,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    setter = setState;
                    return Column(
                      children: [
                        for (final i in order)
                          LayoutMotion(
                            key: ValueKey(i),
                            child: SizedBox(height: 60, child: Text('z$i')),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );

      await tester.pumpWidget(build());
      await tester.pump();
      setter(() => order = [3, 2, 1]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 8));
      expect(_translateOf(tester, 'z1').distance, lessThan(0.01),
          reason: 'reduced motion → jump to new position, no slide');
    });
  });
}
