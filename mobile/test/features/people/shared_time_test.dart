import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/auth/application/auth_controller.dart';
import 'package:luqa/features/money/data/money_providers.dart';
import 'package:luqa/features/money/data/money_repository.dart';
import 'package:luqa/features/money/domain/money_models.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/application/shared_time_provider.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/data/today_providers.dart';
import 'package:luqa/features/today/domain/time_entry.dart';

import '../../helpers/fake_money_repository.dart';
import '../../helpers/fake_timeline_repository.dart';
import '../../helpers/pump_luqa.dart';

const _tessa = Person(
  id: 'tessa',
  name: 'Tessa',
  colorValue: 0xFF2563EB,
  emoji: null,
  defaultPercent: null,
  order: 0,
  archived: false,
);

TimeEntry _with(String person, DateTime start, {String id = 'block'}) =>
    TimeEntry(
      id: id,
      description: 'Dinner',
      categoryId: 'food',
      start: start,
      end: start.add(const Duration(hours: 2)),
      personIds: [person],
    );

Future<ProviderContainer> _open(
  List<TimeEntry> entries, {
  MoneyRepository? money,
}) async {
  final timeline = FakeTimelineRepository(today: fixedNow)
    ..entries.addAll(entries);
  final container = ProviderContainer(
    overrides: [
      outboxProvider.overrideWithValue(const NullOutbox()),
      discardLogProvider.overrideWithValue(const NullDiscardLog()),
      timelineLocalStoreProvider.overrideWithValue(null),
      todayRepositoryProvider.overrideWithValue(timeline),
      currentTimeProvider.overrideWithValue(fixedNow),
      moneyOutboxProvider.overrideWithValue(const NullOutbox()),
      moneyDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
      moneyLocalStoreProvider.overrideWithValue(null),
      moneyRepositoryProvider.overrideWithValue(
        money ?? FakeMoneyRepository.sample(),
      ),
      peopleNowProvider.overrideWithValue(fixedNow),
      authControllerProvider.overrideWith(FixedAuthController.new),
    ],
  );
  addTearDown(container.dispose);
  container
    ..listen(lastSeenProvider, (_, _) {})
    ..listen(sharedEntriesProvider, (_, _) {});
  for (var i = 0; i < 20; i += 1) {
    await Future<void>.delayed(Duration.zero);
  }
  return container;
}

void main() {
  test('a dinner outside the weeks on screen still counts', () async {
    // The timeline holds three weeks. Somebody seen five weeks ago read as
    // never seen at all — until the timeline was scrolled back to that week.
    final dinner = DateTime(2026, 7, 20, 19);
    final container = await _open([_with('tessa', dinner)]);

    expect(container.read(lastSeenProvider)(_tessa), DateTime(2026, 7, 20, 21));
    expect(container.read(sharedEntriesProvider)('tessa'), hasLength(1));
  });

  test('a dinner that is only planned has not been had', () async {
    final container = await _open([
      _with('tessa', DateTime(2026, 8, 20, 19), id: 'had'),
      _with('tessa', DateTime(2026, 8, 29, 19), id: 'planned'),
    ]);

    expect(container.read(lastSeenProvider)(_tessa), DateTime(2026, 8, 20, 21));
    expect(
      container.read(sharedEntriesProvider)('tessa').map((entry) => entry.id),
      ['had'],
    );
  });

  test('later today still counts as today', () async {
    // Only the day is known well enough to judge by.
    final container = await _open([_with('tessa', DateTime(2026, 8, 27, 19))]);
    expect(container.read(lastSeenProvider)(_tessa), isNotNull);
  });

  test('a bill dated ahead is not a sighting', () async {
    final sample = await FakeMoneyRepository.sample().loadOverview();
    final container = await _open(
      const [],
      money: FakeMoneyRepository(
        overview: MoneyOverview(
          currency: 'EUR',
          people: const [
            PersonBalance(
              person: _tessa,
              balanceCents: 0,
              coveredCents: 0,
              lastActivity: '2026-09-30',
            ),
          ],
          groups: sample.groups,
          owedToYouCents: 0,
          youOweCents: 0,
          coveredCents: 0,
        ),
      ),
    );
    expect(container.read(lastSeenProvider)(_tessa), isNull);
  });
}
