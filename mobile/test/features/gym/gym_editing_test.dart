import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/gym/application/gym_overview_controller.dart';
import 'package:luqa/features/gym/data/gym_providers.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';
import 'package:luqa/features/gym/presentation/gym_history_screen.dart';

import '../../helpers/fake_gym_repository.dart';
import '../../helpers/pump_luqa.dart';

final _weight = find.byKey(const ValueKey('weight-0'));
final _reps = find.byKey(const ValueKey('reps-0'));

/// A device that will not let go of a workout.
class _StubbornRepository extends FakeGymRepository {
  _StubbornRepository(FakeGymRepository sample)
    : super(overview: sample.overview, histories: sample.histories);

  @override
  Future<void> deleteSession(String id) async => throw StateError('disk full');
}

GymExercise _exercise(String id, String name, {bool archived = false}) =>
    GymExercise(
      id: id,
      name: name,
      notes: '',
      archived: archived,
      sessionCount: 0,
      lastPerformed: null,
      locationIds: const [],
    );

Future<void> _openGym(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.fitness_center_outlined));
  await tester.pumpAndSettle();
}

Future<FakeGymRepository> _openWorkout(
  WidgetTester tester, {
  FakeGymRepository? gym,
}) async {
  final repository = gym ?? FakeGymRepository.sample();
  await pumpLuqa(tester, gymRepository: repository);
  await _openGym(tester);
  await tester.tap(find.text('Continue workout'));
  await tester.pumpAndSettle();
  return repository;
}

Future<void> _autosave(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 700));
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String name) async {
  await tester.tap(find.text('Add exercise'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).last, name);
  await tester.pumpAndSettle();
}

String _text(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

GymSession _saved(FakeGymRepository gym) =>
    gym.overview.sessions.firstWhere((item) => item.id == 'current-workout');

void main() {
  group('entering sets', () {
    testWidgets('a new exercise keeps the keyboard through its first save', (
      tester,
    ) async {
      await _openWorkout(tester);
      await _type(tester, 'Zercher squat');
      await tester.tap(find.text('Add “Zercher squat”'));
      await tester.pumpAndSettle();

      await tester.showKeyboard(_weight);
      tester.testTextInput.enterText('6');
      await _autosave(tester);

      final field = tester.state<EditableTextState>(
        find.descendant(of: _weight, matching: find.byType(EditableText)),
      );
      expect(field.widget.focusNode.hasFocus, isTrue);
    });

    testWidgets('a decimal comma is a decimal', (tester) async {
      final gym = await _openWorkout(tester);

      await tester.enterText(_weight, '72,5');
      await _autosave(tester);

      expect(_text(tester, _weight), '72,5');
      expect(_saved(gym).exercises.single.sets.single.weight, 72.5);
    });

    testWidgets('a pause after the comma does not lose the weight', (
      tester,
    ) async {
      final gym = await _openWorkout(tester);

      await tester.enterText(_weight, '72,');
      await _autosave(tester);

      expect(_saved(gym).exercises.single.sets.single.weight, 72);
    });

    testWidgets('what cannot be saved cannot be typed', (tester) async {
      await _openWorkout(tester);

      await tester.enterText(_weight, '72,5');
      await tester.enterText(_weight, '72,5,');
      expect(_text(tester, _weight), '72,5');

      await tester.enterText(_weight, '20000');
      expect(_text(tester, _weight), '72,5');

      await tester.enterText(_reps, '10');
      await tester.enterText(_reps, '1010');
      expect(_text(tester, _reps), '10');
    });

    testWidgets('an added set is ready to be typed', (tester) async {
      await _openWorkout(tester);
      await tester.enterText(_reps, '10');
      await tester.tap(find.text('Add set'));
      await tester.pumpAndSettle();

      // Whatever is typed next goes to the new row, not to the last one.
      tester.testTextInput.enterText('75');
      await tester.pump();

      expect(_text(tester, find.byKey(const ValueKey('weight-1'))), '75');
      expect(_text(tester, _reps), '10');
      await _autosave(tester);
    });

    testWidgets('removing a set leaves the others with their own numbers', (
      tester,
    ) async {
      final gym = await _openWorkout(tester);
      await tester.enterText(_weight, '60');
      await tester.tap(find.text('Add set'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('weight-1')), '70');
      await tester.tap(find.text('Add set'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('weight-2')), '80');

      await tester.tap(find.byTooltip('Remove set 1'));
      await _autosave(tester);

      expect(_text(tester, _weight), '70');
      expect(_text(tester, find.byKey(const ValueKey('weight-1'))), '80');
      expect(_saved(gym).exercises.single.sets.map((set) => set.weight), [
        70,
        80,
      ]);
    });

    testWidgets('clearing a note leaves the field open', (tester) async {
      final gym = FakeGymRepository.sample();
      final current = gym.overview.sessions.first;
      final lift = current.exercises.single;
      gym.overview = gym.overview.copyWith(
        sessions: [
          current.copyWith(
            exercises: [
              GymSessionExercise(
                id: lift.id,
                exerciseId: lift.exerciseId,
                name: lift.name,
                order: 0,
                raw: '',
                notes: 'Seat 4',
                sets: const [],
              ),
            ],
          ),
          ...gym.overview.sessions.skip(1),
        ],
      );
      await _openWorkout(tester, gym: gym);

      final note = find.widgetWithText(TextField, 'Exercise note');
      await tester.enterText(note, '');
      await tester.pumpAndSettle();

      expect(note, findsOneWidget);
    });
  });

  group('leaving and coming back', () {
    testWidgets('a workout is opened as the device has it now', (tester) async {
      final gym = await _openWorkout(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // A sync brought sets that were entered in the browser meanwhile.
      final current = gym.overview.sessions.first;
      final lift = current.exercises.single;
      gym.overview = gym.overview.copyWith(
        sessions: [
          current.copyWith(
            exercises: [
              GymSessionExercise(
                id: lift.id,
                exerciseId: lift.exerciseId,
                name: lift.name,
                order: 0,
                raw: '',
                notes: '',
                sets: const [
                  GymSet(weight: 60, reps: 12, note: null),
                  GymSet(weight: 65, reps: 10, note: null),
                ],
              ),
            ],
          ),
          ...gym.overview.sessions.skip(1),
        ],
      );
      await tester.tap(find.text('Continue workout'));
      await tester.pumpAndSettle();
      expect(_text(tester, _weight), '60');

      await tester.enterText(_reps, '11');
      await _autosave(tester);
      expect(_saved(gym).exercises.single.sets, hasLength(2));
    });

    testWidgets('a failed delete does not stop the workout being saved', (
      tester,
    ) async {
      final gym = _StubbornRepository(FakeGymRepository.sample());
      await _openWorkout(tester, gym: gym);
      await tester.tap(find.byTooltip('Workout options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete workout'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-workout-delete')));
      await tester.pumpAndSettle();

      await tester.enterText(_weight, '75');
      await _autosave(tester);

      expect(gym.saves, 1);
    });

    testWidgets('finishing waits for sets that could not be saved', (
      tester,
    ) async {
      final gym = await _openWorkout(tester);
      gym.saveError = StateError('disk full');
      await tester.enterText(_weight, '75');
      await tester.tap(find.byKey(const ValueKey('finish-workout')));
      await tester.pumpAndSettle();

      expect(gym.endedSessions, isEmpty);
      expect(_weight, findsOneWidget);
      expect(find.text('Save failed'), findsOneWidget);
    });

    testWidgets('the history drops a workout deleted from it', (tester) async {
      final gym = FakeGymRepository.sample();
      await pumpLuqa(
        tester,
        gymRepository: gym,
        initialLocation: '/gym/history',
      );
      expect(find.text('Today'), findsOneWidget);

      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Workout options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete workout'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-workout-delete')));
      await tester.pumpAndSettle();

      expect(find.text('Workout history'), findsOneWidget);
      expect(find.text('Today'), findsNothing);
    });

    testWidgets('the history knows when the day has changed', (tester) async {
      var now = DateTime(2026, 8, 27, 23);
      Widget app(Key key) => MaterialApp(home: GymHistoryScreen(key: key));
      final container = ProviderContainer(
        overrides: [
          gymRepositoryProvider.overrideWithValue(FakeGymRepository.sample()),
          gymOutboxProvider.overrideWithValue(const NullOutbox()),
          gymDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
          gymLocalStoreProvider.overrideWithValue(null),
          gymClockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);
      Future<void> open(String key) async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: app(ValueKey(key)),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open('evening');
      expect(find.text('Today'), findsOneWidget);
      now = DateTime(2026, 8, 28, 8);
      await open('morning');
      expect(find.text('Today'), findsNothing);
      expect(find.text('Yesterday'), findsOneWidget);
    });
  });

  group('choosing', () {
    testWidgets('an exercise removed from the library can be added again', (
      tester,
    ) async {
      final gym = FakeGymRepository.sample();
      gym.overview = gym.overview.copyWith(
        exercises: [
          ...gym.overview.exercises,
          _exercise('dips', 'Dips', archived: true),
        ],
      );
      await _openWorkout(tester, gym: gym);
      await _type(tester, 'dips');
      await tester.tap(find.text('Add “dips”'));
      await tester.pumpAndSettle();
      await _autosave(tester);

      expect(_saved(gym).exercises.last.exerciseId, 'dips');
      expect(gym.overview.exerciseById('dips')!.archived, isFalse);
    });

    testWidgets('a new workout is not offered at an archived gym', (
      tester,
    ) async {
      final gym = FakeGymRepository.sample();
      gym.overview = gym.overview.copyWith(
        sessions: gym.overview.sessions.skip(1).toList(),
        locations: [
          for (final location in gym.overview.locations)
            GymLocation(
              id: location.id,
              code: location.code,
              name: location.name,
              colorValue: location.colorValue,
              order: location.order,
              archived: location.id == 'luqa-gym',
            ),
        ],
      );
      await pumpLuqa(tester, gymRepository: gym);
      await _openGym(tester);
      await tester.tap(find.text('Start workout'));
      await tester.pumpAndSettle();

      expect(find.text('LQA'), findsNothing);
      expect(find.text('MFM'), findsOneWidget);
    });

    testWidgets('an exercise not started yet is not its own last time', (
      tester,
    ) async {
      final gym = FakeGymRepository.sample();
      final current = gym.overview.sessions.first;
      gym.overview = gym.overview.copyWith(
        recentReferences: const [
          GymExerciseReference(
            exerciseId: 'dips',
            sessionId: 'current-workout',
            dateKey: '2026-08-27',
            locationId: 'luqa-gym',
            raw: '20-8',
            notes: '',
            sets: [GymSet(weight: 20, reps: 8, note: null)],
          ),
        ],
        sessions: [
          current.copyWith(
            exercises: [
              ...current.exercises,
              const GymSessionExercise(
                id: 'current-dips',
                exerciseId: 'dips',
                name: 'Dips',
                order: 1,
                raw: '',
                notes: '',
                sets: [],
              ),
            ],
          ),
        ],
      );
      await _openWorkout(tester, gym: gym);

      expect(find.textContaining('Last here'), findsNothing);
      expect(find.text('Not started'), findsOneWidget);
    });
  });

  group('counting', () {
    testWidgets('one is not a plural', (tester) async {
      final gym = FakeGymRepository.sample();
      final current = gym.overview.sessions.first;
      gym.overview = gym.overview.copyWith(
        locations: gym.overview.locations.take(1).toList(),
      );
      await pumpLuqa(tester, gymRepository: gym);
      await _openGym(tester);
      expect(find.text('Luqa Gym · 0 min · 1 exercise'), findsOneWidget);
      expect(find.text('1 location'), findsOneWidget);

      gym.overview = gym.overview.copyWith(
        sessions: [
          current.copyWith(
            exercises: [
              ...current.exercises,
              const GymSessionExercise(
                id: 'current-dips',
                exerciseId: 'dips',
                name: 'Dips',
                order: 1,
                raw: '20-8',
                notes: '',
                sets: [GymSet(weight: 20, reps: 8, note: null)],
              ),
            ],
          ),
        ],
      );
      await tester.tap(find.text('Continue workout'));
      await tester.pumpAndSettle();
      expect(find.text('1 set'), findsOneWidget);
    });
  });

  group('at two hundred percent text size', () {
    void doubled(WidgetTester tester) {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    testWidgets('a long list of gyms can still be picked from', (tester) async {
      doubled(tester);
      final gym = FakeGymRepository.sample();
      gym.overview = gym.overview.copyWith(
        locations: [
          for (var index = 0; index < 9; index += 1)
            GymLocation(
              id: 'gym-$index',
              code: 'G$index',
              name: 'Gym number $index',
              colorValue: 0xFFC2410C,
              order: index,
              archived: false,
            ),
        ],
      );
      await _openWorkout(tester, gym: gym);
      await tester.tap(find.text('Choose gym'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('Manage gyms'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage gyms'));
      await tester.pumpAndSettle();
      expect(find.text('Gyms'), findsOneWidget);
    });

    testWidgets('a gym can be added above the keyboard', (tester) async {
      doubled(tester);
      await pumpLuqa(
        tester,
        gymRepository: FakeGymRepository.sample(),
        initialLocation: '/gym/locations',
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 336);
      addTearDown(tester.view.resetViewInsets);
      await tester.tap(find.text('Add gym'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
