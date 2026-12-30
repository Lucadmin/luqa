import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/domain/city_candidate.dart';
import 'package:luqa/features/people/domain/person.dart';
import 'package:luqa/features/people/presentation/widgets/person_field_sheets.dart';

import '../../helpers/fake_people_repository.dart';
import '../../helpers/in_memory_people_repository.dart';
import '../../helpers/pump_luqa.dart';
import 'lens_finder.dart';

/// Answers a search only when the test says so, which is the only way to make
/// answers arrive late.
class _SlowCities extends InMemoryPeopleRepository {
  _SlowCities(List<Person> seed) : super(seed: seed);

  final pending = <Completer<List<CityCandidate>>>[];

  @override
  Future<List<CityCandidate>> searchCities(String query) {
    final answer = Completer<List<CityCandidate>>();
    pending.add(answer);
    return answer.future;
  }
}

const _bern = CityCandidate(
  id: 1,
  name: 'Bern',
  countryCode: 'CH',
  latitude: 46.9,
  longitude: 7.4,
);

/// Somebody no bill or block of time mentions, last seen before the clocks
/// went forward. The pinned today is 168 days later: six months, but only 167
/// whole lots of 24 hours in Europe/Berlin, which reads as five.
final _beforeSummerTime = Person(
  id: 'ada',
  name: 'Ada Lovelace',
  colorValue: 0xFFBE185D,
  emoji: null,
  defaultPercent: null,
  order: 0,
  archived: false,
  lastSeenAt: DateTime(2026, 3, 12),
  places: const [
    PersonPlace(id: 'ada-home', label: 'Home', city: 'Bern', isPrimary: true),
  ],
);

List<Person> _sample() => fakePeopleRepository(now: fixedNow).seedPeople;

Future<void> _openCityPicker(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('person-add-place'));
  await tester.scrollUntilVisible(
    button,
    120,
    scrollable: find
        .descendant(
          of: find.byKey(const ValueKey('person-scroll')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  // To the very foot of the screen, where a thumb scrolling down stops.
  await Scrollable.ensureVisible(tester.element(button), alignment: 1);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String query) async {
  await tester.enterText(find.byKey(const ValueKey('place-city')), query);
  await tester.pump(const Duration(milliseconds: 350));
}

void _keyboard(WidgetTester tester, double height) {
  tester.view.viewInsets = FakeViewPadding(bottom: height);
  addTearDown(tester.view.resetViewInsets);
}

void main() {
  group('days are counted on the calendar', () {
    testWidgets('on a person\'s page', (tester) async {
      await pumpLuqa(
        tester,
        peopleRepository: InMemoryPeopleRepository(seed: [_beforeSummerTime]),
        initialLocation: '/people/ada',
      );

      // The line about now, and the row below it.
      expect(find.text('Last seen 6 months ago'), findsOneWidget);
      expect(find.text('6 months'), findsOneWidget);
    });

    testWidgets('on the list of cities', (tester) async {
      await pumpLuqa(
        tester,
        peopleRepository: InMemoryPeopleRepository(seed: [_beforeSummerTime]),
      );
      await tester.tap(find.byIcon(Icons.group_outlined));
      await tester.pumpAndSettle();
      await tester.tap(lens('places'));
      await tester.pumpAndSettle();

      expect(find.text('6 months since you saw them'), findsOneWidget);
    });

    test('in the dates offered for "last seen"', () {
      // The day after the clocks go forward, when midnight less 24 hours is
      // 23:00 two days before.
      final offered = {
        for (final (label, date) in lastSeenChoices(DateTime(2026, 3, 30, 15)))
          label: date,
      };
      expect(offered['Yesterday'], DateTime(2026, 3, 29));
      expect(offered['A week ago'], DateTime(2026, 3, 23));
      expect(offered['A month ago'], DateTime(2026, 2, 28));
    });
  });

  testWidgets('the list of cities knows about a shared bill', (tester) async {
    // Jonas's card says five months; he was on a bill yesterday.
    await pumpLuqa(tester);
    await tester.tap(find.byIcon(Icons.group_outlined));
    await tester.pumpAndSettle();
    await tester.tap(lens('places'));
    await tester.pumpAndSettle();

    expect(find.text('5 months since you saw them'), findsNothing);
    expect(find.text('You saw them yesterday'), findsWidgets);
  });

  test('a yearless 29 February opens the picker on 29 February', () {
    // Thirty years before 2027 had none, so the picker opened on 1 March and
    // pressing OK moved the birthday there.
    final start = birthdayPickerStart(
      const Birthday(month: 2, day: 29),
      DateTime(2027, 1, 5),
    );
    expect((start.month, start.day), (2, 29));
  });

  group('the city search', () {
    testWidgets('ignores an answer to text no longer in the field', (
      tester,
    ) async {
      final repository = _SlowCities(_sample());
      await pumpLuqa(
        tester,
        peopleRepository: repository,
        initialLocation: '/people/mira',
      );
      await _openCityPicker(tester);

      await _type(tester, 'Be');
      await tester.enterText(find.byKey(const ValueKey('place-city')), 'B');
      repository.pending.single.complete([_bern]);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('city-candidate-1')), findsNothing);
      expect(
        find.text('Type a city name to see which one you mean.'),
        findsOneWidget,
      );
    });

    testWidgets('keeps its answers when only the cursor moves', (tester) async {
      final repository = _SlowCities(_sample());
      await pumpLuqa(
        tester,
        peopleRepository: repository,
        initialLocation: '/people/mira',
      );
      await _openCityPicker(tester);

      await _type(tester, 'Be');
      repository.pending.single.complete([_bern]);
      await tester.pumpAndSettle();

      tester
          .widget<TextField>(find.byKey(const ValueKey('place-city')))
          .controller!
          .selection = const TextSelection.collapsed(
        offset: 1,
      );
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byKey(const ValueKey('city-candidate-1')), findsOneWidget);
      expect(repository.pending, hasLength(1));
    });

    testWidgets('can be finished offline with a keyboard on a small phone', (
      tester,
    ) async {
      final repository = InMemoryPeopleRepository(seed: _sample())
        ..searchFails = true;
      await pumpLuqa(
        tester,
        peopleRepository: repository,
        size: const Size(360, 640),
        initialLocation: '/people/mira',
      );
      await _openCityPicker(tester);
      _keyboard(tester, 300);
      await _type(tester, 'Bern');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final asTyped = find.byKey(const ValueKey('place-as-typed'));
      await tester.ensureVisible(asTyped);
      await tester.pumpAndSettle();
      await tester.tap(asTyped);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final add = find.widgetWithText(FilledButton, 'Add');
      expect(tester.getBottomLeft(add).dy, lessThanOrEqualTo(640 - 300));
      await tester.tap(add);
      await tester.pumpAndSettle();

      expect(
        (await repository.loadPerson('mira')).places.map((p) => p.city),
        contains('Bern'),
      );
    });

    testWidgets('saves the city even if the page behind rebuilt meanwhile', (
      tester,
    ) async {
      final repository = InMemoryPeopleRepository(seed: _sample())
        ..searchFails = true;
      await pumpLuqa(
        tester,
        peopleRepository: repository,
        initialLocation: '/people/mira',
      );
      await _openCityPicker(tester);
      // The keyboard squeezes the page underneath, which lets go of whatever
      // it can no longer show, the button that opened this sheet included.
      _keyboard(tester, 500);
      await _type(tester, 'Bern');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('place-as-typed')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        (await repository.loadPerson('mira')).places.map((p) => p.city),
        contains('Bern'),
      );
    });
  });

  testWidgets('saving a name leaves alone what was not touched', (
    tester,
  ) async {
    final repository = InMemoryPeopleRepository(seed: [_beforeSummerTime]);
    await pumpLuqa(
      tester,
      peopleRepository: repository,
      initialLocation: '/people/ada',
    );
    await tester.tap(find.byKey(const ValueKey('person-identity')));
    await tester.pumpAndSettle();

    // A nickname arrives from another device while the sheet is open.
    final container = ProviderScope.containerOf(
      tester.element(find.byKey(const ValueKey('person-name'))),
    );
    await container
        .read(peopleControllerProvider.notifier)
        .updatePerson(id: 'ada', nickname: 'Countess', emoji: '🧮');
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('person-name')),
      'Ada King',
    );
    await tester.pump();
    final save = find.widgetWithText(FilledButton, 'Save changes');
    await tester.tap(save);
    await tester.pumpAndSettle();

    final saved = await repository.loadPerson('ada');
    expect(saved.name, 'Ada King');
    expect(saved.nickname, 'Countess');
    expect(saved.emoji, '🧮');
  });

  testWidgets('a half-written gift idea survives a scroll', (tester) async {
    await pumpLuqa(
      tester,
      size: const Size(360, 480),
      initialLocation: '/people/mira',
    );
    final page = find
        .descendant(
          of: find.byKey(const ValueKey('person-scroll')),
          matching: find.byType(Scrollable),
        )
        .first;
    final position = tester.state<ScrollableState>(page).position;

    final field = find.byKey(const ValueKey('person-gift-field'));
    await tester.scrollUntilVisible(field, 100, scrollable: page);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'half a thought');
    // The keyboard is put away, and the page read on.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    // Both ends, so that one of them is far from the field.
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(field, 100, scrollable: page);
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(field).controller!.text, 'half a thought');
  });
}
