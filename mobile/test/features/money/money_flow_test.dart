import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/app/luqa_app.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/design_system/luqa_form_sheet.dart';
import 'package:luqa/design_system/luqa_theme.dart';
import 'package:luqa/features/auth/application/auth_controller.dart';
import 'package:luqa/features/money/application/money_controller.dart';
import 'package:luqa/features/money/application/money_sync_engine.dart';
import 'package:luqa/features/money/data/money_providers.dart';
import 'package:luqa/features/money/data/money_repository.dart';
import 'package:luqa/features/money/domain/money_models.dart';
import 'package:luqa/features/money/presentation/money_screen.dart';

import '../../helpers/fake_money_repository.dart';
import '../../helpers/pump_luqa.dart';

/// Holds reads of the overview and new bills back for as long as [gate] is
/// shut, so that something can happen in the meantime.
class _Slow extends FakeMoneyRepository {
  _Slow()
    : super(
        overview: FakeMoneyRepository.sample().overview,
        expenses: FakeMoneyRepository.sample().expenses,
        ledgers: FakeMoneyRepository.sample().ledgers,
      );

  Completer<void>? gate;

  @override
  Future<MoneyOverview> loadOverview() async {
    await gate?.future;
    return super.loadOverview();
  }

  @override
  Future<Expense> createExpense({
    String? id,
    required ExpenseWrite write,
  }) async {
    await gate?.future;
    return super.createExpense(id: id, write: write);
  }
}

/// Records everything and then cannot be read, which is where "it failed" and
/// "it was not saved" stop being the same thing.
class _FailsToReadBack extends FakeMoneyRepository {
  _FailsToReadBack()
    : super(
        overview: FakeMoneyRepository.sample().overview,
        expenses: FakeMoneyRepository.sample().expenses,
      );

  bool broken = false;

  @override
  Future<MoneyOverview> loadOverview() {
    if (broken) throw StateError('cannot read');
    return super.loadOverview();
  }
}

Future<void> _openMoney(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.account_balance_wallet_outlined));
  await tester.pumpAndSettle();
}

/// The pinned action of whichever editor is open.
final _action = find.descendant(
  of: find.byType(LuqaFormSheet),
  matching: find.byType(FilledButton),
);

Finder _within(String key, Finder matching) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: matching);

Future<void> _close(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Close'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the tab opens on the net position, not a list', (tester) async {
    await pumpLuqa(tester, moneyRepository: FakeMoneyRepository.sample());
    await _openMoney(tester);

    // 48.00 out, nothing owed: the headline is the one number that answers
    // "where do I stand", and it is not said again underneath.
    expect(find.byKey(const ValueKey('money-net')), findsOneWidget);
    expect(find.text('€48.00'), findsOneWidget);
    expect(find.text("You're owed"), findsOneWidget);
    expect(find.text('Owed to you'), findsNothing);
    expect(find.text('You owe'), findsNothing);
  });

  testWidgets('money out both ways is shown both ways', (tester) async {
    await pumpLuqa(tester, moneyRepository: FakeMoneyRepository.history());
    await _openMoney(tester);

    expect(find.text('€6.50'), findsOneWidget);
    expect(find.text('Owed to you'), findsOneWidget);
    expect(find.text('€42.50'), findsWidgets);
    expect(find.text('You owe'), findsOneWidget);
    expect(find.text('€36'), findsOneWidget);
  });

  testWidgets('balances name the direction, never colour alone', (
    tester,
  ) async {
    await pumpLuqa(tester, moneyRepository: FakeMoneyRepository.sample());
    await _openMoney(tester);

    expect(_within('balance-mira', find.text('owes you')), findsOneWidget);
    expect(_within('balance-jonas', find.text('owes you')), findsOneWidget);

    // Settled people are folded away, and stay legible with the treat total
    // beside them.
    expect(find.byKey(const ValueKey('balance-sara')), findsNothing);
    await tester.tap(find.text('Settled (1)'));
    await tester.pumpAndSettle();
    expect(
      _within('balance-sara', find.textContaining('€15 covered')),
      findsOneWidget,
    );
  });

  testWidgets('a bill is split and lands on the screen without a round trip', (
    tester,
  ) async {
    final money = FakeMoneyRepository.sample();
    await pumpLuqa(tester, moneyRepository: money);
    await _openMoney(tester);

    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('expense-amount')), '90');
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'What was it?'),
      'Lunch',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('split-person-mira')));
    await tester.pumpAndSettle();

    // The split is previewed in exact cents while it is being decided: half
    // to Mira, half kept, adding up to the bill exactly.
    expect(find.text('€45.00'), findsNWidgets(2));

    await tester.tap(_action);
    await tester.pumpAndSettle();

    expect(money.savedExpenses, hasLength(1));
    expect(money.savedExpenses.single.amountCents, 9000);
    expect(money.savedExpenses.single.participants.single.personId, 'mira');
    // The row is on the feed, and the balance already moved.
    expect(find.text('Lunch'), findsOneWidget);
  });

  testWidgets('an over-assigned split is refused before it can be saved', (
    tester,
  ) async {
    await pumpLuqa(tester, moneyRepository: FakeMoneyRepository.sample());
    await _openMoney(tester);

    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('expense-amount')), '100');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('split-person-mira')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('split-person-jonas')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Percent'));
    await tester.pumpAndSettle();
    // Seventy plus sixty is more of the bill than there is.
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('share-mira')),
        matching: find.byType(TextField),
      ),
      '70',
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('share-jonas')),
        matching: find.byType(TextField),
      ),
      '60',
    );
    await tester.pumpAndSettle();

    expect(find.text('The shares add up to more than 100%.'), findsOneWidget);
    final save = tester.widget<FilledButton>(_action);
    expect(save.onPressed, isNull);
  });

  testWidgets('a group starts a bill with its members already on it', (
    tester,
  ) async {
    await pumpLuqa(tester, moneyRepository: FakeMoneyRepository.sample());
    await _openMoney(tester);

    await tester.tap(find.byKey(const ValueKey('quick-group-flat')));
    await tester.pumpAndSettle();

    // Both flatmates are on the bill, and the three-way split is already shown.
    expect(find.text('New expense'), findsOneWidget);
    for (final id in ['mira', 'jonas']) {
      expect(find.byKey(ValueKey('share-$id')), findsOneWidget);
      expect(find.byKey(ValueKey('split-person-$id')), findsNothing);
    }
  });

  testWidgets('opening a person shows their history and offers to settle up', (
    tester,
  ) async {
    await pumpLuqa(tester, moneyRepository: FakeMoneyRepository.sample());
    await _openMoney(tester);

    await tester.tap(find.byKey(const ValueKey('balance-mira')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('ledger-balance')), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Settle up'), findsOneWidget);
  });

  testWidgets('settling up opens pre-filled with the whole balance', (
    tester,
  ) async {
    final money = FakeMoneyRepository.sample();
    await pumpLuqa(tester, moneyRepository: money);
    await _openMoney(tester);

    await tester.tap(find.byKey(const ValueKey('balance-mira')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settle up'));
    await tester.pumpAndSettle();

    final amount = tester.widget<TextField>(
      find.byKey(const ValueKey('settle-amount')),
    );
    expect(amount.controller!.text, '30.00');
    expect(find.text('Clears the balance'), findsOneWidget);

    await tester.tap(find.text('Record payback'));
    await tester.pumpAndSettle();

    expect(money.savedSettlements.single.amountCents, 3000);
    expect(money.savedSettlements.single.personId, 'mira');
  });

  testWidgets('paying somebody who already owes you adds to what they owe', (
    tester,
  ) async {
    await pumpLuqa(tester, moneyRepository: FakeMoneyRepository.sample());
    await _openMoney(tester);
    await tester.tap(find.byKey(const ValueKey('balance-mira')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settle up'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('I paid them'));
    await tester.pumpAndSettle();

    expect(find.text('Clears the balance'), findsNothing);
    expect(find.text('Leaves €60.00 outstanding'), findsOneWidget);
  });

  testWidgets('leaving a history while it is being refreshed is harmless', (
    tester,
  ) async {
    final money = _Slow();
    await pumpLuqa(tester, moneyRepository: money);
    await _openMoney(tester);
    await tester.tap(find.byKey(const ValueKey('balance-mira')));
    await tester.pumpAndSettle();

    final gate = money.gate = Completer<void>();
    await tester.fling(find.text('History'), const Offset(0, 400), 1000);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('History'), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('a bill cannot be left while it saves, and is saved once', (
    tester,
  ) async {
    final money = _Slow();
    await pumpLuqa(tester, moneyRepository: money, size: const Size(412, 1600));
    await _openMoney(tester);
    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('expense-amount')), '30');
    await tester.pumpAndSettle();

    final gate = money.gate = Completer<void>();
    await tester.tap(_action);
    await tester.pump();
    // Every way out a thumb has: Close, the dimmed screen, Back.
    await tester.tap(find.byTooltip('Close'), warnIfMissed: false);
    await tester.tapAt(const Offset(10, 10));
    await tester.binding.handlePopRoute();
    await tester.tap(_action, warnIfMissed: false);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('New expense'), findsOneWidget);
    expect(find.text('Discard changes?'), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('New expense'), findsNothing);
    expect(money.savedExpenses, hasLength(1));
  });

  testWidgets('a settled person cannot be settled again', (tester) async {
    await pumpLuqa(tester, moneyRepository: FakeMoneyRepository.sample());
    await _openMoney(tester);

    await tester.tap(find.text('Settled (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('balance-sara')));
    await tester.pumpAndSettle();

    expect(find.text('Nothing to settle'), findsOneWidget);
  });

  testWidgets('the money tab survives two hundred percent text size', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await pumpLuqa(tester, moneyRepository: FakeMoneyRepository.history());
    await _openMoney(tester);

    // Compact layouts reflow; they do not silently cap accessible text size.
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('money-net')), findsOneWidget);
    expect(find.text('Owed to you'), findsOneWidget);
  });

  testWidgets('every money screen fits 360 wide at twice the text size', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await pumpLuqa(
      tester,
      moneyRepository: FakeMoneyRepository.history(),
      size: const Size(360, 780),
    );
    await _openMoney(tester);
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    final page = find.byType(CustomScrollView).last;
    await tester.drag(page, const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.drag(page, const Offset(0, 2000));
    await tester.pumpAndSettle();

    await tap(find.byKey(const ValueKey('quick-group-flat')));
    await tester.enterText(
      find.byKey(const ValueKey('expense-amount')),
      '1234.56',
    );
    await tester.pumpAndSettle();
    await tap(find.text('Percent'));
    await tap(find.text('Amounts'));
    await tap(find.byTooltip('Close'));
    await tap(find.text('Discard'));

    await tap(find.byKey(const ValueKey('balance-mira')));
    await tap(find.byKey(const ValueKey('ledger-payback')));
    await tap(find.byTooltip('Close'));
    await tester.drag(
      find.byType(CustomScrollView).last,
      const Offset(0, 2000),
    );
    await tester.pumpAndSettle();
    await tap(find.text('Settle up'));
    await tap(find.byTooltip('Close'));
    await tap(find.byTooltip('Edit person'));
  });

  testWidgets('the composer reflows rather than clipping its own controls', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await pumpLuqa(tester, moneyRepository: FakeMoneyRepository.sample());
    await _openMoney(tester);
    await tester.tap(find.byKey(const ValueKey('quick-group-flat')));
    await tester.pumpAndSettle();
    // A four-figure bill is the widest an amount realistically gets.
    await tester.enterText(
      find.byKey(const ValueKey('expense-amount')),
      '1234.56',
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('managing people reflows at large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await pumpLuqa(
      tester,
      moneyRepository: FakeMoneyRepository.sample(),
      initialLocation: '/money/people',
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Add person'), findsOneWidget);
    // The list explains how each person splits, not just who they are.
    expect(find.textContaining('Shares equally'), findsWidgets);
    expect(find.textContaining('Usually 0%'), findsOneWidget);
  });

  testWidgets('managing groups reflows at large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await pumpLuqa(
      tester,
      moneyRepository: FakeMoneyRepository.sample(),
      initialLocation: '/money/groups',
    );

    expect(tester.takeException(), isNull);
    expect(find.text('The flat'), findsOneWidget);
    expect(find.text('Mira, Jonas'), findsOneWidget);
  });

  testWidgets('a change the server refused is reported on the tab itself', (
    tester,
  ) async {
    await pumpLuqa(tester, moneyRepository: FakeMoneyRepository.sample());
    await _openMoney(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LuqaApp)),
    );
    expect(find.byKey(const ValueKey('discarded-writes')), findsNothing);

    // What the engine does when the server understood a write and refused it.
    container.read(moneySyncEngineProvider.notifier).state = container
        .read(moneySyncEngineProvider)
        .copyWith(
          discarded: [
            DiscardedWrite(
              description: 'the 42.50 Dinner',
              reason: 'Unknown person (invalid_input).',
              discardedAt: fixedNow,
            ),
          ],
        );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('discarded-writes')), findsOneWidget);
    expect(find.text("Couldn't save the 42.50 Dinner"), findsOneWidget);
    expect(container.read(moneyControllerProvider).discarded, hasLength(1));

    await tester.tap(find.byKey(const ValueKey('discarded-writes-dismiss')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('discarded-writes')), findsNothing);
  });

  testWidgets('a person ledger reflows at large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await pumpLuqa(
      tester,
      moneyRepository: FakeMoneyRepository.sample(),
      initialLocation: '/money/people/jonas',
    );

    expect(tester.takeException(), isNull);
    expect(find.text('History'), findsOneWidget);
    // A bill they fronted reads as debt, not credit.
    expect(find.text('You owe'), findsNothing);
    expect(find.text('Owes you'), findsOneWidget);
  });

  group('the composer', () {
    Finder share(String personId) => find.descendant(
      of: find.byKey(ValueKey('share-$personId')),
      matching: find.byType(TextField),
    );
    final amount = find.byKey(const ValueKey('expense-amount'));
    final save = _action;

    Future<FakeMoneyRepository> compose(
      WidgetTester tester, {
      FakeMoneyRepository? money,
      List<String> personIds = const [],
      String? total,
    }) async {
      final repository = money ?? FakeMoneyRepository.sample();
      await pumpLuqa(
        tester,
        moneyRepository: repository,
        size: const Size(412, 1600),
      );
      await _openMoney(tester);
      await tester.tap(find.text('Add expense'));
      await tester.pumpAndSettle();
      if (total != null) await tester.enterText(amount, total);
      for (final id in personIds) {
        await tester.tap(find.byKey(ValueKey('split-person-$id')));
      }
      await tester.pumpAndSettle();
      return repository;
    }

    ExpenseWrite saved(FakeMoneyRepository money) => money.savedExpenses.single;

    testWidgets('editing a bill keeps the note written in the browser', (
      tester,
    ) async {
      final money = FakeMoneyRepository.sample();
      final dinner = money.expenses.first;
      money.expenses[0] = Expense(
        id: dinner.id,
        description: dinner.description,
        amountCents: dinner.amountCents,
        dateKey: dinner.dateKey,
        paidByPersonId: null,
        groupId: dinner.groupId,
        splitMode: dinner.splitMode,
        myShareCents: dinner.myShareCents,
        notes: 'Receipt is in the blue folder',
        shares: dinner.shares,
        createdAt: dinner.createdAt,
      );
      await pumpLuqa(
        tester,
        moneyRepository: money,
        size: const Size(412, 1600),
      );
      await _openMoney(tester);
      await tester.tap(find.text('Dinner'));
      await tester.pumpAndSettle();
      await tester.enterText(amount, '96');
      await tester.pumpAndSettle();
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(saved(money).notes, 'Receipt is in the blue folder');
      expect(saved(money).amountCents, 9600);
      // And everything else nobody touched.
      expect(saved(money).groupId, 'flat');
      expect(saved(money).dateKey, '2026-08-26');
      expect(saved(money).participants.map((p) => p.personId), [
        'mira',
        'jonas',
      ]);
    });

    testWidgets('taking the payer off the bill gives it back to you', (
      tester,
    ) async {
      final money = await compose(tester, personIds: ['mira'], total: '30');
      await tester.tap(find.byKey(const ValueKey('expense-payer')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Mira'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('remove-person-mira')));
      await tester.tap(find.byKey(const ValueKey('split-person-jonas')));
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(saved(money).paidByPersonId, isNull);
    });

    testWidgets('picking somebody with a usual cut gives them that cut', (
      tester,
    ) async {
      // Sara is always covered: her usual cut is nothing.
      final money = await compose(
        tester,
        personIds: ['mira', 'sara'],
        total: '30',
      );
      await tester.tap(save);
      await tester.pumpAndSettle();

      final bill = saved(money).resolve(id: 'x', createdAt: fixedNow);
      expect(
        {for (final s in bill.shares) s.personId: s.amountCents},
        {'mira': 1500, 'sara': 0},
      );
    });

    testWidgets('a split shaped by hand is not redone by adding somebody', (
      tester,
    ) async {
      await compose(tester, personIds: ['mira'], total: '30');
      await tester.tap(find.text('Amounts'));
      await tester.pumpAndSettle();
      await tester.enterText(share('mira'), '20');
      await tester.tap(find.byKey(const ValueKey('split-person-sara')));
      await tester.pumpAndSettle();

      expect(tester.widget<TextField>(share('mira')).controller!.text, '20');
      expect(find.text('€10.00'), findsOneWidget);
    });

    testWidgets('an even split is even in percent before there is an amount', (
      tester,
    ) async {
      await compose(tester, personIds: ['mira', 'jonas']);
      await tester.tap(find.text('Percent'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(share('mira')).controller!.text, '33.33');

      await tester.enterText(amount, '90');
      await tester.pumpAndSettle();
      // Looked for on the rows themselves: the tab behind the sheet has a
      // €30 of its own.
      for (final id in ['mira', 'jonas']) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('share-$id')),
            matching: find.text('€30'),
          ),
          findsOneWidget,
        );
      }
    });

    testWidgets('six even shares are not more than the whole', (tester) async {
      final money = FakeMoneyRepository.sample();
      for (final name in ['A', 'B', 'C']) {
        await money.createPerson(
          id: name,
          write: PersonWrite(
            name: name,
            colorValue: 0xFF2563EB,
            emoji: null,
            defaultPercent: null,
          ),
        );
      }
      await money.updatePerson(id: 'sara', clearDefaultPercent: true);
      await compose(
        tester,
        money: money,
        personIds: ['mira', 'jonas', 'sara', 'A', 'B', 'C'],
        total: '60',
      );
      await tester.tap(find.byKey(const ValueKey('include-me')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Percent'));
      await tester.pumpAndSettle();

      expect(find.textContaining('add up to more'), findsNothing);
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    });

    testWidgets('150% is not quietly 100%', (tester) async {
      await compose(tester, personIds: ['mira'], total: '30');
      await tester.tap(find.text('Percent'));
      await tester.pumpAndSettle();
      await tester.enterText(share('mira'), '150');
      await tester.pumpAndSettle();

      expect(find.text('The shares add up to more than 100%.'), findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
    });

    testWidgets('only the figures the split is made of are sent', (
      tester,
    ) async {
      final money = await compose(tester, personIds: ['mira'], total: '30');
      await tester.tap(find.text('Percent'));
      await tester.pumpAndSettle();
      await tester.enterText(share('mira'), '150');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Equal'));
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(saved(money).participants.single.percentBp, isNull);
      expect(saved(money).participants.single.amountCents, isNull);
    });

    testWidgets('a bill beyond what the server takes cannot be saved', (
      tester,
    ) async {
      await compose(tester, total: '1000000.01');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      expect(find.textContaining('the most a bill can be'), findsOneWidget);
      await tester.enterText(amount, '1.000.000,00');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    });

    testWidgets('a treat stops being one while somebody else paid', (
      tester,
    ) async {
      await compose(tester, personIds: ['mira'], total: '30');
      await tester.tap(find.byTooltip('Cover Mira as a treat'));
      await tester.pumpAndSettle();
      expect(find.text('Covered as a treat'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('expense-payer')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Mira'));
      await tester.pumpAndSettle();
      expect(find.text('Covered as a treat'), findsNothing);
    });

    testWidgets('somebody added from inside it has a name', (tester) async {
      await compose(tester, total: '30');
      await tester.tap(find.text('Someone new'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Ines');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(find.text('Someone'), findsNothing);
      // Named on their share, and no longer offered underneath.
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Ines'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('and keeps it when the server knows them by another id', (
      tester,
    ) async {
      final money = await compose(tester, total: '30');
      await tester.tap(find.text('Someone new'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Ines');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      money.overview = money.overview.copyWith(
        people: [
          for (final balance in money.overview.people)
            if (balance.person.name != 'Ines')
              balance
            else
              const PersonBalance(
                person: Person(
                  id: 'known-ines',
                  name: 'Ines',
                  colorValue: 0xFF2563EB,
                  emoji: null,
                  defaultPercent: null,
                  order: 9,
                  archived: false,
                ),
                balanceCents: 0,
                coveredCents: 0,
                lastActivity: null,
              ),
        ],
      );
      await ProviderScope.containerOf(
        tester.element(find.byType(LuqaApp)),
      ).read(moneyControllerProvider.notifier).load();
      await tester.pumpAndSettle();

      expect(find.text('Someone'), findsNothing);
      expect(find.byKey(const ValueKey('share-known-ines')), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saved(money).participants.single.personId, 'known-ines');
    });

    testWidgets('a bill closed by accident can be gone back to', (
      tester,
    ) async {
      final money = await compose(tester, personIds: ['mira'], total: '30');
      await tester.enterText(
        find.widgetWithText(TextField, 'What was it?'),
        'Lunch',
      );
      await tester.pumpAndSettle();
      // Every way out asks first.
      for (final leave in <Future<void> Function()>[
        () => tester.tap(find.byTooltip('Close')),
        () => tester.tapAt(const Offset(10, 10)),
        () => tester.binding.handlePopRoute(),
      ]) {
        await leave();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();
      }
      expect(money.savedExpenses, isEmpty);

      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(saved(money).description, 'Lunch');
      expect(saved(money).amountCents, 3000);
      expect(saved(money).participants.single.personId, 'mira');
    });

    testWidgets('a bill thrown away on purpose is gone', (tester) async {
      final money = await compose(tester);
      // A description alone is work too.
      await tester.enterText(
        find.widgetWithText(TextField, 'What was it?'),
        'Lunch',
      );
      await tester.pumpAndSettle();
      await _close(tester);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();

      expect(find.text('New expense'), findsNothing);
      expect(money.savedExpenses, isEmpty);
    });

    testWidgets('a composer nothing was typed into just closes', (
      tester,
    ) async {
      await compose(tester);
      await _close(tester);
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.text('New expense'), findsNothing);
    });

    testWidgets('a save that failed says so inside the sheet', (tester) async {
      final money = await compose(tester, total: '30');
      money.failure = StateError('disk full');
      await tester.tap(save);
      await tester.pumpAndSettle();

      final sheet = tester.widget<LuqaFormSheet>(find.byType(LuqaFormSheet));
      expect(sheet.error, isNotNull);
      expect(
        find.descendant(
          of: find.byType(LuqaFormSheet),
          matching: find.text(sheet.error!),
        ),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(amount).controller!.text, '30');
    });

    testWidgets('the button says what it will record', (tester) async {
      await compose(tester, total: '90');
      expect(find.widgetWithText(FilledButton, 'Add €90.00'), findsOneWidget);
    });

    testWidgets('a bill older than the picker reaches can still be opened', (
      tester,
    ) async {
      final money = FakeMoneyRepository.sample();
      money.expenses
        ..clear()
        ..add(
          Expense(
            id: 'old',
            description: 'Deposit',
            amountCents: 1000,
            dateKey: '2019-05-04',
            paidByPersonId: null,
            groupId: null,
            splitMode: SplitMode.equal,
            myShareCents: 1000,
            notes: '',
            shares: const [],
            createdAt: DateTime(2019, 5, 4),
          ),
        );
      await pumpLuqa(
        tester,
        moneyRepository: money,
        size: const Size(412, 1600),
      );
      await _openMoney(tester);
      await tester.tap(find.text('Deposit'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expense-date')));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(DatePickerDialog), findsOneWidget);
    });

    testWidgets('a bill that was recorded is not asked for again', (
      tester,
    ) async {
      final money = _FailsToReadBack();
      await compose(tester, money: money, total: '30');
      money.broken = true;
      await tester.tap(save);
      await tester.pumpAndSettle();

      // The write went through; only reading it back did not. A sheet still
      // standing there with "Add expense" on it gets pressed again.
      expect(find.text('New expense'), findsNothing);
      expect(money.savedExpenses, hasLength(1));
    });
  });

  testWidgets('a settled person with old bills is archived, not erased', (
    tester,
  ) async {
    final money = FakeMoneyRepository.sample();
    money.overview = money.overview.copyWith(
      people: [
        for (final balance in money.overview.people)
          PersonBalance(
            person: balance.person,
            balanceCents: 0,
            coveredCents: 0,
            lastActivity: balance.lastActivity,
          ),
      ],
    );
    await pumpLuqa(
      tester,
      moneyRepository: money,
      initialLocation: '/money/people',
    );
    await tester.tap(find.byTooltip('Manage Mira'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.textContaining('archived instead'), findsOneWidget);
  });

  testWidgets('a bill entered after midnight is dated after midnight', (
    tester,
  ) async {
    var clock = DateTime(2026, 8, 27, 23, 50);
    final money = FakeMoneyRepository.sample();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          moneyRepositoryProvider.overrideWithValue(money),
          moneyLocalStoreProvider.overrideWithValue(null),
          moneyOutboxProvider.overrideWithValue(const NullOutbox()),
          moneyDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
          moneyNowProvider.overrideWith((ref) => clock),
          authControllerProvider.overrideWith(FixedAuthController.new),
        ],
        child: MaterialApp(
          theme: LuqaTheme.light,
          home: const Scaffold(body: MoneyScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    clock = DateTime(2026, 8, 28, 0, 10);
    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('expense-amount')), '5');
    await tester.pumpAndSettle();
    await tester.tap(_action);
    await tester.pumpAndSettle();

    expect(money.savedExpenses.single.dateKey, '2026-08-28');
  });

  group('a payback', () {
    Future<FakeMoneyRepository> open(WidgetTester tester) async {
      final money = FakeMoneyRepository.history();
      await pumpLuqa(tester, moneyRepository: money);
      await _openMoney(tester);
      await tester.tap(find.byKey(const ValueKey('balance-mira')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ledger-payback')));
      await tester.pumpAndSettle();
      expect(find.text('Mira paid you'), findsOneWidget);
      return money;
    }

    Future<void> delete(WidgetTester tester, String answer) async {
      await tester.tap(find.text('Delete payback'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(answer));
      await tester.pumpAndSettle();
    }

    testWidgets('can be opened and deleted, after asking', (tester) async {
      final money = await open(tester);
      await delete(tester, 'Keep');
      expect(money.deletedSettlements, isEmpty);

      await delete(tester, 'Delete');
      expect(money.deletedSettlements, ['payback']);
      expect(find.text('Delete payback'), findsNothing);
      expect(find.byKey(const ValueKey('ledger-payback')), findsNothing);
      // The twenty it had paid off is owed again.
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('ledger-balance'))).data,
        '€62.50',
      );
    });

    testWidgets('that could not be deleted says so where it is', (
      tester,
    ) async {
      final money = await open(tester);
      money.failure = StateError('disk full');
      await delete(tester, 'Delete');

      expect(find.text('Delete payback'), findsOneWidget);
      final error = ProviderScope.containerOf(
        tester.element(find.byType(LuqaApp)),
      ).read(moneyControllerProvider).error!;
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text(error),
        ),
        findsOneWidget,
      );
    });

    testWidgets('being recorded asks before it is thrown away', (tester) async {
      await pumpLuqa(tester, moneyRepository: FakeMoneyRepository.sample());
      await _openMoney(tester);
      await tester.tap(find.byKey(const ValueKey('balance-mira')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settle up'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Note'), 'Cash');
      await tester.pumpAndSettle();
      await _close(tester);

      expect(find.text('Discard changes?'), findsOneWidget);
    });
  });

  testWidgets('a usual cut of 150 is refused, not saved as 100', (
    tester,
  ) async {
    final money = FakeMoneyRepository.sample();
    await pumpLuqa(
      tester,
      moneyRepository: money,
      initialLocation: '/money/people',
    );
    await tester.tap(find.text('Add person'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Ines');
    await tester.enterText(find.widgetWithText(TextField, 'Usual cut'), '150');
    await tester.pumpAndSettle();

    expect(find.text('Use 0 to 100'), findsOneWidget);
    expect(tester.widget<FilledButton>(_action).onPressed, isNull);
    expect(money.savedPeople, isEmpty);

    // And what was typed is not thrown away without asking.
    await _close(tester);
    expect(find.text('Discard changes?'), findsOneWidget);
  });

  testWidgets('a group being named asks before it is thrown away', (
    tester,
  ) async {
    await pumpLuqa(
      tester,
      moneyRepository: FakeMoneyRepository.sample(),
      initialLocation: '/money/groups',
    );
    // Editing is in the group's menu; tapping the row starts a bill instead.
    await tester.tap(
      find.byWidgetPredicate((widget) => widget is PopupMenuButton),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Flat 2');
    await tester.pumpAndSettle();
    await _close(tester);

    expect(find.text('Discard changes?'), findsOneWidget);
  });

  testWidgets('the clock is read again when the app comes back', (
    tester,
  ) async {
    final container = ProviderContainer();
    container.listen(moneyNowProvider, (_, _) {});
    final before = container.read(moneyNowProvider);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(milliseconds: 1));
    expect(identical(container.read(moneyNowProvider), before), isFalse);
    container.dispose();
  });
}
