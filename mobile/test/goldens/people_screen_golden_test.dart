import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/people/lens_finder.dart';
import '../helpers/pump_luqa.dart';

/// Light and dark are separately tuned schemes with equal product status, so
/// each is pinned on its own rather than one being checked and the other
/// assumed to follow.
Future<void> _openPeople(
  WidgetTester tester, {
  required ThemeMode themeMode,
}) async {
  await pumpLuqa(tester, themeMode: themeMode);
  await tester.tap(find.byIcon(Icons.group_outlined));
  await tester.pumpAndSettle();
}

Future<void> _openPerson(
  WidgetTester tester, {
  required ThemeMode themeMode,
}) async {
  await _openPeople(tester, themeMode: themeMode);
  final row = find.byKey(const ValueKey('person-mira'));
  await tester.scrollUntilVisible(
    row,
    120,
    // The roster, not the search field, which scrolls too.
    scrollable: find
        .descendant(
          of: find.byKey(const ValueKey('people-roster')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

/// The graph is a lens on the roster rather than a screen of its own, so the
/// golden pins it where it actually lives — inside the tab.
Future<void> _openConnections(
  WidgetTester tester, {
  required ThemeMode themeMode,
}) async {
  await _openPeople(tester, themeMode: themeMode);
  await tester.tap(lens('circle'));
  await tester.pumpAndSettle();
}

Future<void> _openBirthdays(
  WidgetTester tester, {
  required ThemeMode themeMode,
}) async {
  await _openPeople(tester, themeMode: themeMode);
  await tester.tap(lens('birthdays'));
  await tester.pumpAndSettle();
}

Future<void> _openPlaces(
  WidgetTester tester, {
  required ThemeMode themeMode,
}) async {
  await _openPeople(tester, themeMode: themeMode);
  await tester.tap(lens('places'));
  await tester.pumpAndSettle();
}

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('People birthdays ${mode.name}', (tester) async {
      await _openBirthdays(tester, themeMode: mode);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('people_birthdays_${mode.name}.png'),
      );
    });

    testWidgets('People places ${mode.name}', (tester) async {
      await _openPlaces(tester, themeMode: mode);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('people_places_${mode.name}.png'),
      );
    });
  }

  testWidgets('People roster light', (tester) async {
    await _openPeople(tester, themeMode: ThemeMode.light);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('people_roster_light.png'),
    );
  });

  testWidgets('People roster dark', (tester) async {
    await _openPeople(tester, themeMode: ThemeMode.dark);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('people_roster_dark.png'),
    );
  });

  testWidgets('Person detail light', (tester) async {
    await _openPerson(tester, themeMode: ThemeMode.light);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('people_person_light.png'),
    );
  });

  testWidgets('Person detail dark', (tester) async {
    await _openPerson(tester, themeMode: ThemeMode.dark);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('people_person_dark.png'),
    );
  });

  testWidgets('People connections light', (tester) async {
    await _openConnections(tester, themeMode: ThemeMode.light);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('people_connections_light.png'),
    );
  });

  testWidgets('People connections dark', (tester) async {
    await _openConnections(tester, themeMode: ThemeMode.dark);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('people_connections_dark.png'),
    );
  });

  testWidgets('People connections selected light', (tester) async {
    await _openConnections(tester, themeMode: ThemeMode.light);
    await tester.tap(find.byKey(const ValueKey('connection-node-mira')));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('people_connections_selected_light.png'),
    );
  });

  testWidgets('People connections selected dark', (tester) async {
    await _openConnections(tester, themeMode: ThemeMode.dark);
    await tester.tap(find.byKey(const ValueKey('connection-node-mira')));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('people_connections_selected_dark.png'),
    );
  });
}
