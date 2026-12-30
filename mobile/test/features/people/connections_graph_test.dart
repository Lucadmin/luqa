import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/app/router.dart';
import 'package:luqa/features/money/presentation/widgets/person_avatar.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/data/people_repository.dart';
import 'package:luqa/features/people/domain/person.dart';

import '../../helpers/in_memory_people_repository.dart';
import '../../helpers/pump_luqa.dart';
import 'lens_finder.dart';

Person _person(
  String id, {
  int order = 0,
  Closeness? closeness = Closeness.close,
  List<PersonConnection> connections = const [],
}) => Person(
  id: id,
  name: 'Name $id',
  colorValue: 0xFF2563EB,
  emoji: null,
  defaultPercent: null,
  order: order,
  archived: false,
  closeness: closeness,
  connections: connections,
);

/// A dozen people who all know each other: as crowded as faces get.
List<Person> _crowd() => [
  for (var i = 0; i < 12; i += 1)
    _person(
      'p$i',
      order: i,
      connections: [
        for (var j = i + 1; j < 12; j += 1)
          PersonConnection(personId: 'p$j', closeness: Closeness.innerCircle),
      ],
    ),
];

Finder _node(String id) => find.byKey(ValueKey('connection-node-$id'));

Rect _face(WidgetTester tester, String id) => tester.getRect(
  find.descendant(of: _node(id), matching: find.byType(PersonAvatar)),
);

double _scale(WidgetTester tester) => tester
    .widget<InteractiveViewer>(
      find.byKey(const ValueKey('connections-interactive-viewer')),
    )
    .transformationController!
    .value
    .getMaxScaleOnAxis();

Future<void> _open(
  WidgetTester tester, {
  required PeopleRepository people,
  String at = '/people/connections',
}) async {
  await pumpLuqa(tester, peopleRepository: people, initialLocation: at);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a link can be removed from its own menu', (tester) async {
    // A menu reports a null choice as having been dismissed, so an item whose
    // value was null could be tapped for ever and never do anything.
    final repository = InMemoryPeopleRepository(
      seed: [
        _person(
          'ada',
          connections: const [
            PersonConnection(personId: 'bea', closeness: Closeness.close),
          ],
        ),
        _person('bea', order: 1),
      ],
    );
    await _open(tester, people: repository);
    await tester.tapAt(_face(tester, 'ada').center);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('connections-edit-selected')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('connection-edit-ada-bea')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove connection'));
    await tester.pumpAndSettle();

    expect((await repository.loadPerson('ada')).connections, isEmpty);
  });

  testWidgets('a link can still be changed from its own menu', (tester) async {
    final repository = InMemoryPeopleRepository(
      seed: [
        _person(
          'ada',
          connections: const [
            PersonConnection(personId: 'bea', closeness: Closeness.close),
          ],
        ),
        _person('bea', order: 1),
      ],
    );
    await _open(tester, people: repository);
    await tester.tapAt(_face(tester, 'ada').center);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('connections-edit-selected')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('connection-edit-ada-bea')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Familiar').last);
    await tester.pumpAndSettle();

    expect(
      (await repository.loadPerson('ada')).connections.single.closeness,
      Closeness.familiar,
    );
  });

  testWidgets('tapping somebody does not set the graph moving', (tester) async {
    // Losing the gesture to a tap was reported as the end of a drag, so every
    // tap warmed the layout up and re-framed the view around it.
    await _open(tester, people: InMemoryPeopleRepository(seed: _crowd()));
    final before = {
      for (var i = 0; i < 12; i += 1) 'p$i': _face(tester, 'p$i').center,
    };

    await tester.tapAt(_face(tester, 'p3').center);
    await tester.pump();
    await tester.pumpAndSettle();
    // The chosen face is drawn slightly larger, so it is allowed that much.
    for (final MapEntry(key: id, value: was) in before.entries) {
      expect(
        (_face(tester, id).center - was).distance,
        lessThan(2),
        reason: id,
      );
    }
  });

  for (final (label, button, taps) in const [
    ('zoomed out', 'connections-zoom-out', 3),
    ('zoomed in', 'connections-zoom-in', 3),
  ]) {
    testWidgets('somebody dragged stays under the finger $label', (
      tester,
    ) async {
      // The movement arrived already in the graph's own scale and was scaled
      // again, so a face ran ahead of the finger or trailed behind it.
      await _open(
        tester,
        people: InMemoryPeopleRepository(
          seed: [_person('ada'), _person('bea', order: 1)],
        ),
      );
      for (var i = 0; i < taps; i += 1) {
        await tester.tap(find.byKey(ValueKey(button)));
        await tester.pump();
      }
      // On the glass, not under the controls that float over it.
      final graph = tester.getRect(
        find.byKey(const ValueKey('connections-graph')),
      );
      final id = graph.contains(_face(tester, 'ada').center) ? 'ada' : 'bea';
      final gesture = await tester.startGesture(_face(tester, id).center);
      await gesture.moveBy(const Offset(-30, 30));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveBy(const Offset(-10, 10));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));
      final held = _face(tester, id).center;

      await gesture.moveBy(const Offset(-30, 40));
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        (_face(tester, id).center - held - const Offset(-30, 40)).distance,
        lessThan(2),
      );
      await gesture.up();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('tapping a face picks that face, however crowded', (
    tester,
  ) async {
    // Every node answers for a box much larger than its face, and whoever was
    // drawn last answered for the edges of everybody beneath them.
    await _open(tester, people: InMemoryPeopleRepository(seed: _crowd()));
    final graph = tester.getRect(
      find.byKey(const ValueKey('connections-graph')),
    );
    // Clear of the counter, the zoom buttons and the bar along the bottom.
    final glass = Rect.fromLTRB(
      graph.left,
      graph.top + 60,
      graph.right - 70,
      graph.bottom - 80,
    );
    var checked = 0;
    for (var i = 0; i < 12; i += 1) {
      for (final side in const [Offset(-0.4, 0), Offset(0.4, 0), Offset.zero]) {
        final face = _face(tester, 'p$i');
        final point =
            face.center + Offset(side.dx * face.width, side.dy * face.height);
        if (!glass.contains(point)) continue;
        // Faces can touch; the nearer one is the one meant.
        final nearest = [for (var j = 0; j < 12; j += 1) 'p$j']
          ..sort(
            (a, b) => (_face(tester, a).center - point).distance.compareTo(
              (_face(tester, b).center - point).distance,
            ),
          );
        if (nearest.first != 'p$i') continue;
        await tester.tapAt(point);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('connections-selection')),
            matching: find.text('Name p$i'),
          ),
          findsOneWidget,
          reason: 'p$i at $side',
        );
        checked += 1;
      }
    }
    expect(checked, greaterThan(15));
  });

  testWidgets('a near miss when zoomed right out still counts', (tester) async {
    await _open(
      tester,
      people: InMemoryPeopleRepository(
        seed: [_person('ada'), _person('bea', order: 1)],
      ),
    );
    for (var i = 0; i < 8; i += 1) {
      await tester.tap(find.byKey(const ValueKey('connections-zoom-out')));
      await tester.pump();
    }
    final face = _face(tester, 'ada');
    expect(face.width, lessThan(24));
    // A finger's width of the middle, on the side away from everybody.
    final you = tester.getCenter(find.text('You'));
    final away = (face.center - you) / (face.center - you).distance;
    await tester.tapAt(face.center + away * 20);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('connections-selection')),
        matching: find.text('Name ada'),
      ),
      findsOneWidget,
    );
  });

  group('with animations switched off', () {
    void reduceMotion(WidgetTester tester) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
    }

    testWidgets('leaving the graph does not throw', (tester) async {
      // The ticker was made the first time it was needed, which here was while
      // the graph was being taken down.
      reduceMotion(tester);
      await _open(tester, people: InMemoryPeopleRepository(seed: _crowd()));
      luqaRouter.go('/');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('letting go of somebody leaves everybody where they are', (
      tester,
    ) async {
      reduceMotion(tester);
      await _open(tester, people: InMemoryPeopleRepository(seed: _crowd()));
      final gesture = await tester.startGesture(_face(tester, 'p5').center);
      for (var i = 0; i < 6; i += 1) {
        await gesture.moveBy(const Offset(-10, 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final other = _face(tester, 'p2').center;
      final dropped = _face(tester, 'p5').center;
      await gesture.up();
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpAndSettle();
      expect((_face(tester, 'p2').center - other).distance, lessThan(1));
      expect((_face(tester, 'p5').center - dropped).distance, lessThan(1));
    });
  });

  group('the view the owner arranged is kept', () {
    testWidgets('when looking at another lens and back', (tester) async {
      await _open(
        tester,
        people: InMemoryPeopleRepository(seed: _crowd()),
        at: '/people',
      );
      await tester.tap(lens('circle'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('connections-zoom-in')));
      await tester.tap(find.byKey(const ValueKey('connections-zoom-in')));
      await tester.pumpAndSettle();
      final zoomed = _scale(tester);
      final was = _face(tester, 'p4').center;

      await tester.tap(lens('birthdays'));
      await tester.pumpAndSettle();
      // Out of sight is out of the running: no frames spent on it.
      expect(_node('p4'), findsNothing);
      await tester.tap(lens('circle'));
      await tester.pumpAndSettle();

      expect(_scale(tester), closeTo(zoomed, 0.001));
      expect((_face(tester, 'p4').center - was).distance, lessThan(1));
    });

    testWidgets('when a relationship on it changes', (tester) async {
      final repository = InMemoryPeopleRepository(seed: _crowd());
      await _open(tester, people: repository);
      await tester.tap(find.byKey(const ValueKey('connections-zoom-in')));
      await tester.tap(find.byKey(const ValueKey('connections-zoom-in')));
      await tester.pumpAndSettle();
      final zoomed = _scale(tester);

      final container = ProviderScope.containerOf(
        tester.element(find.byKey(const ValueKey('connections-graph'))),
      );
      await container
          .read(peopleControllerProvider.notifier)
          .setCloseness('p4', Closeness.familiar);
      await tester.pumpAndSettle();
      expect(_scale(tester), closeTo(zoomed, 0.001));
    });
  });

  testWidgets('somebody chosen for a link can disappear meanwhile', (
    tester,
  ) async {
    // Everybody else in the dropdown was still there; the one it was set to
    // was not, which is an assertion rather than a menu.
    await _open(
      tester,
      people: InMemoryPeopleRepository(
        seed: [
          _person('ada'),
          _person('bea', order: 1),
          _person('cleo', order: 2),
        ],
      ),
    );
    await tester.tapAt(_face(tester, 'ada').center);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('connections-edit-selected')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('connections-add-person')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name bea').last);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('connections-add-level-3')),
      findsOneWidget,
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byKey(const ValueKey('connections-add-person'))),
    );
    await container
        .read(peopleControllerProvider.notifier)
        .setCloseness('bea', null);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('connections-add-level-3')), findsNothing);
  });
}
