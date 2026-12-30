import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_gym_repository.dart';
import '../../helpers/pump_luqa.dart';

Future<FakeGymRepository> _openGym(
  WidgetTester tester, {
  FakeGymRepository? gym,
  Size size = const Size(412, 915),
}) async {
  final repository = gym ?? FakeGymRepository.week();
  await pumpLuqa(tester, gymRepository: repository, size: size);
  await tester.tap(find.byIcon(Icons.fitness_center_outlined));
  await tester.pumpAndSettle();
  return repository;
}

Future<FakeGymRepository> _openWorkout(
  WidgetTester tester, {
  Size size = const Size(412, 915),
}) async {
  final repository = await _openGym(tester, size: size);
  await tester.tap(find.text('Continue workout'));
  await tester.pumpAndSettle();
  return repository;
}

Finder _field(String key) => find.byKey(ValueKey(key));

bool _focused(WidgetTester tester, String key) => tester
    .state<EditableTextState>(
      find.descendant(of: _field(key), matching: find.byType(EditableText)),
    )
    .widget
    .focusNode
    .hasFocus;

void main() {
  testWidgets('the tab says what was trained and what comes next', (
    tester,
  ) async {
    await _openGym(tester);

    expect(find.text('Luqa Gym · 42 min · 3 exercises'), findsOneWidget);
    // Tuesday's five exercises: three named with their top set, two counted.
    expect(find.text('72.5×10'), findsWidgets);
    expect(find.text('+2'), findsOneWidget);
    expect(find.textContaining('in\u00a04\u00a0weeks'), findsOneWidget);
  });

  testWidgets('a recent exercise opens its history at that gym', (
    tester,
  ) async {
    await _openGym(tester);

    await tester.scrollUntilVisible(
      find.text('Gyms'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Lat pulldown').last);
    await tester.pumpAndSettle();

    expect(find.text('History'), findsOneWidget);
    expect(find.text('Lat pulldown'), findsOneWidget);
  });

  testWidgets('next on the keyboard walks kg, reps, then the next set', (
    tester,
  ) async {
    await _openWorkout(tester);

    await tester.showKeyboard(_field('weight-0'));
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(_focused(tester, 'reps-0'), isTrue);

    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(_focused(tester, 'weight-1'), isTrue);

    await tester.showKeyboard(_field('reps-2'));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(_focused(tester, 'reps-2'), isFalse);
  });

  testWidgets('last time sits in each row until something is typed', (
    tester,
  ) async {
    await _openWorkout(tester);

    String hint(String key) =>
        tester.widget<TextField>(_field(key)).decoration!.hintText!;
    expect((hint('weight-1'), hint('reps-1')), ('72.5', '9'));
    expect((hint('weight-2'), hint('reps-2')), ('70', '11'));
    expect(tester.getTopLeft(_field('weight-0')).dy, lessThan(915 / 3));
  });

  testWidgets('the other exercises stay below and a tap switches', (
    tester,
  ) async {
    await _openWorkout(tester);

    // Once there is an exercise, adding another is not the thing to do.
    expect(find.byType(FilledButton), findsNothing);
    expect(find.text('2 sets'), findsOneWidget);

    await tester.tap(find.text('Seated row'));
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(_field('weight-0')).controller!.text, '60');
    // The one just left is now in the list, with what was entered on it.
    expect(find.text('1 set'), findsOneWidget);
  });

  testWidgets('a gym that will not save says so and keeps what was typed', (
    tester,
  ) async {
    final gym = FakeGymRepository.week()..locationError = StateError('refused');
    await pumpLuqa(
      tester,
      gymRepository: gym,
      initialLocation: '/gym/locations',
    );
    await tester.tap(find.text('Add gym'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Name'),
      'Cellar Gym',
    );
    await tester.enterText(find.widgetWithText(TextField, 'Short code'), 'CG');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Add gym').last);
    await tester.pumpAndSettle();

    expect(find.text('Cellar Gym'), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
  });

  for (final size in const [Size(360, 740), Size(412, 915)]) {
    testWidgets(
      'no screen overflows at ${size.width.toInt()} wide with double text',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _openGym(tester, size: size);
        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, -3000),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.drag(find.byType(CustomScrollView), const Offset(0, 3000));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Continue workout'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -3000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.drag(find.byType(ListView), const Offset(0, 3000));
        await tester.pumpAndSettle();
        await tester.tap(find.text('History'));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -3000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
