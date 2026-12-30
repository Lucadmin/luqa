import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/data/people_repository.dart';
import 'package:luqa/features/people/domain/city_candidate.dart';
import 'package:luqa/features/people/domain/people_math.dart';
import 'package:luqa/features/people/domain/person.dart';
import 'package:luqa/features/people/presentation/people_screen.dart';

import '../../helpers/fake_people_repository.dart';
import '../../helpers/in_memory_people_repository.dart';
import '../../helpers/pump_luqa.dart';
import 'lens_finder.dart';

/// What the roster and a person's page promise about where things are, and
/// what the repairs to their editors promise about not losing anything.

/// Refuses the writes, the way a full disk or a refused request would.
class _Refusing extends InMemoryPeopleRepository {
  _Refusing() : super(seed: fakePeopleRepository(now: fixedNow).seedPeople);

  @override
  Future<Person> createPerson({required PersonWrite write, String? id}) =>
      throw StateError('no');

  @override
  Future<Person> addNote(
    String personId, {
    required String body,
    bool pinned = false,
    String? happenedOn,
    String? id,
  }) => throw StateError('no');

  @override
  Future<void> deletePerson(String id) => throw StateError('no');
}

/// A search that never comes back.
class _Hanging extends InMemoryPeopleRepository {
  _Hanging() : super(seed: fakePeopleRepository(now: fixedNow).seedPeople);

  @override
  Future<List<CityCandidate>> searchCities(String query) =>
      Future.any(const []);
}

Person _person(String id, {Birthday? birthday}) => Person(
  id: id,
  name: id,
  colorValue: 0xFF2563EB,
  emoji: null,
  defaultPercent: null,
  order: 0,
  archived: false,
  birthday: birthday,
);

UpcomingBirthday _birthday(String id, int days) => UpcomingBirthday(
  person: _person(id),
  daysAway: days,
  date: DateTime(2026, 9, days),
  turningAge: null,
);

OverdueContact _overdue(String id) =>
    OverdueContact(person: _person(id), daysSince: 300, cadenceDays: 30);

List<String> _names(List<PeopleFocus> rows) => [
  for (final row in rows)
    switch (row) {
      BirthdayFocus(:final birthday) => 'birthday ${birthday.person.id}',
      ReconnectFocus(:final contact) => 'overdue ${contact.person.id}',
      QuietFocus() => 'quiet',
    },
];

Future<InMemoryPeopleRepository> _open(
  WidgetTester tester,
  String at, {
  InMemoryPeopleRepository? repository,
  Size size = const Size(412, 915),
}) async {
  final people = repository ?? fakePeopleRepository(now: fixedNow);
  await pumpLuqa(
    tester,
    peopleRepository: people,
    size: size,
    initialLocation: at,
  );
  await tester.pumpAndSettle();
  return people;
}

Finder _page() => find
    .descendant(
      of: find.byKey(const ValueKey('person-scroll')),
      matching: find.byType(Scrollable),
    )
    .first;

Future<void> _tapRow(WidgetTester tester, String key) async {
  final row = find.byKey(ValueKey(key));
  await tester.scrollUntilVisible(row, 120, scrollable: _page());
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

Future<void> _openNewPerson(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('people-add')));
  await tester.pumpAndSettle();
}

void main() {
  group('coming up', () {
    test('never loses the overdue to a week full of birthdays', () {
      final rows = comingUp(
        [_birthday('a', 1), _birthday('b', 2), _birthday('c', 3)],
        [_overdue('z'), _overdue('y')],
      );
      expect(_names(rows), ['birthday a', 'birthday b', 'overdue z']);
    });

    test('fills the rows birthdays do not use', () {
      final rows = comingUp(
        [_birthday('a', 1)],
        [_overdue('z'), _overdue('y'), _overdue('x')],
      );
      expect(_names(rows), ['birthday a', 'overdue z', 'overdue y']);
    });

    test('names somebody once, by their birthday', () {
      final rows = comingUp([_birthday('a', 1)], [_overdue('a')]);
      expect(_names(rows), ['birthday a']);
    });

    test('says the unit once when both share it', () {
      expect(describeOverdue(335, 182), '11 months, aiming for 6');
      expect(describeOverdue(42, 30), '6 weeks, aiming for 1 month');
      expect(describeOverdue(400, 365), 'over a year, aiming for 1 year');
    });

    testWidgets('steps aside while somebody is being looked for', (
      tester,
    ) async {
      await _open(tester, '/people');
      expect(find.text('Coming up'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('people-search-field')),
        'mi',
      );
      await tester.pump();
      expect(find.text('Coming up'), findsNothing);
      expect(find.byKey(const ValueKey('overdue-tessa')), findsNothing);
    });

    testWidgets('is absent when there is nothing to say', (tester) async {
      await _open(
        tester,
        '/people',
        repository: InMemoryPeopleRepository(seed: [_person('ada')]),
      );
      expect(find.text('Coming up'), findsNothing);
    });
  });

  group('a person\'s page', () {
    testWidgets('names them once until the name scrolls away', (tester) async {
      await _open(tester, '/people/mira', size: const Size(412, 600));
      expect(find.text('Mira Hensel'), findsOneWidget);
      final title = find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Mira Hensel'),
      );
      expect(title, findsNothing);
      await tester.drag(_page(), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(title, findsOneWidget);
    });

    testWidgets('records seeing them in one tap, and takes it back', (
      tester,
    ) async {
      final repository = await _open(tester, '/people/tessa');
      final before = (await repository.loadPerson('tessa')).lastSeenAt;

      await tester.tap(find.byKey(const ValueKey('person-seen-today')));
      await tester.pumpAndSettle();
      expect((await repository.loadPerson('tessa')).lastSeenAt, fixedNow);
      expect(find.byKey(const ValueKey('person-seen-today')), findsNothing);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect((await repository.loadPerson('tessa')).lastSeenAt, before);
    });

    testWidgets('shows who they are connected to', (tester) async {
      await _open(tester, '/people/mira');
      final jo = find.byKey(const ValueKey('linked-jonas'));
      await tester.scrollUntilVisible(jo, 120, scrollable: _page());
      expect(jo, findsOneWidget);
    });

    testWidgets('stays when deleting them did not work', (tester) async {
      await _open(tester, '/people/mira', repository: _Refusing());
      await tester.tap(find.byKey(const ValueKey('person-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('person-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('person-delete-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('person-scroll')), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
    });
  });

  group('a birthday', () {
    testWidgets('can be removed', (tester) async {
      final repository = await _open(tester, '/people/mira');
      await _tapRow(tester, 'person-birthday-row');
      await tester.tap(find.byKey(const ValueKey('birthday-remove')));
      await tester.pumpAndSettle();
      expect((await repository.loadPerson('mira')).birthday, isNull);
    });

    testWidgets('without a year can gain one', (tester) async {
      final repository = await _open(tester, '/people/tessa');
      final before = (await repository.loadPerson('tessa')).birthday!;
      expect(before.year, isNull);

      await _tapRow(tester, 'person-birthday-row');
      await tester.tap(find.byKey(const ValueKey('birthday-add-year')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('birthday-year')),
        '1994',
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save year'));
      await tester.pumpAndSettle();

      final after = (await repository.loadPerson('tessa')).birthday!;
      expect(
        (after.day, after.month, after.year),
        (before.day, before.month, 1994),
      );
    });

    testWidgets('on 29 February refuses a year that had none', (tester) async {
      await _open(
        tester,
        '/people/ada',
        repository: InMemoryPeopleRepository(
          seed: [_person('ada', birthday: const Birthday(month: 2, day: 29))],
        ),
      );
      await _tapRow(tester, 'person-birthday-row');
      await tester.tap(find.byKey(const ValueKey('birthday-add-year')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('birthday-year')),
        '1995',
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save year'));
      await tester.pumpAndSettle();

      expect(find.text('There was no 29 February in 1995.'), findsOneWidget);
    });
  });

  group('typed text', () {
    testWidgets('in a note is asked about before it goes', (tester) async {
      await _open(tester, '/people/mira');
      await tester.tap(find.text('Add note'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('person-note-field')),
        'half a thought',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('half a thought'), findsOneWidget);
    });

    testWidgets('stays with the reason when a note cannot be saved', (
      tester,
    ) async {
      await _open(tester, '/people/mira', repository: _Refusing());
      await tester.tap(find.text('Add note'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('person-note-field')),
        'half a thought',
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save note'));
      await tester.pumpAndSettle();

      expect(find.text('half a thought'), findsOneWidget);
      expect(find.textContaining('saving the note'), findsOneWidget);
    });

    testWidgets('stays with the reason when a person cannot be added', (
      tester,
    ) async {
      await _open(tester, '/people', repository: _Refusing());
      await _openNewPerson(tester);
      await tester.enterText(
        find.byKey(const ValueKey('person-name')),
        'Ida Weber',
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Add person'));
      await tester.pumpAndSettle();

      expect(find.text('Ida Weber'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.textContaining('adding the person'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('in the search field starts off the new person', (
      tester,
    ) async {
      await _open(tester, '/people');
      await tester.enterText(
        find.byKey(const ValueKey('people-search-field')),
        'Ida',
      );
      await tester.pump();
      await _openNewPerson(tester);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('person-name')))
            .controller!
            .text,
        'Ida',
      );
    });
  });

  testWidgets('a city search that hangs still offers the typed name', (
    tester,
  ) async {
    final repository = await _open(
      tester,
      '/people/mira',
      repository: _Hanging(),
    );
    await _tapRow(tester, 'person-add-place');
    await tester.enterText(find.byKey(const ValueKey('place-city')), 'Bern');
    // Not pumpAndSettle: the spinner never stops.
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Use “Bern” as typed'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('place-as-typed')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    expect(
      (await repository.loadPerson('mira')).places.map((place) => place.city),
      contains('Bern'),
    );
  });

  group('at 360 wide with text doubled', () {
    void largeText(WidgetTester tester) {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    const phone = Size(360, 640);

    testWidgets('every lens lays out, and every lens word is whole', (
      tester,
    ) async {
      largeText(tester);
      await _open(tester, '/people', size: phone);
      for (final name in ['birthdays', 'places', 'circle', 'everyone']) {
        await tester.tap(lens(name));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: name);
        final word = tester.renderObject<RenderParagraph>(lens(name));
        expect(word.didExceedMaxLines, isFalse, reason: name);
      }
      await tester.tap(lens('circle'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('connection-node-mira')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a person\'s page lays out to the bottom', (tester) async {
      largeText(tester);
      await _open(tester, '/people/mira', size: phone);
      for (var i = 0; i < 8; i++) {
        await tester.drag(_page(), const Offset(0, -450));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('the editors fit above a keyboard', (tester) async {
      largeText(tester);
      await _open(tester, '/people', size: phone);
      await _openNewPerson(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester
            .getBottomLeft(find.widgetWithText(FilledButton, 'Add person'))
            .dy,
        lessThanOrEqualTo(640 - 280),
      );
    });
  });

  test('the controller keeps the derived list to three', () {
    expect(
      comingUp([for (var i = 1; i < 9; i++) _birthday('p$i', i)], const []),
      hasLength(3),
    );
  });
}
