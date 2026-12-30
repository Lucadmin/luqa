import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_money_repository.dart';
import '../helpers/pump_luqa.dart';

/// Light and dark are separately tuned schemes with equal product status, so
/// each is pinned on its own rather than one being checked and the other
/// assumed to follow.
Future<void> _openMoney(
  WidgetTester tester, {
  required ThemeMode themeMode,
  bool oneWay = false,
}) async {
  await pumpLuqa(
    tester,
    themeMode: themeMode,
    moneyRepository: FakeMoneyRepository.history(oneWay: oneWay),
  );
  await tester.tap(find.byIcon(Icons.account_balance_wallet_outlined));
  await tester.pumpAndSettle();
}

Future<void> _openComposer(
  WidgetTester tester, {
  required ThemeMode themeMode,
}) async {
  await _openMoney(tester, themeMode: themeMode);
  await tester.tap(find.byKey(const ValueKey('quick-group-flat')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('expense-amount')), '90');
  await tester.pumpAndSettle();
}

Future<void> _openLedger(
  WidgetTester tester, {
  required ThemeMode themeMode,
}) async {
  await _openMoney(tester, themeMode: themeMode);
  await tester.tap(find.byKey(const ValueKey('balance-mira')));
  await tester.pumpAndSettle();
}

Future<void> _openSettleUp(
  WidgetTester tester, {
  required ThemeMode themeMode,
}) async {
  await _openLedger(tester, themeMode: themeMode);
  await tester.tap(find.text('Settle up'));
  await tester.pumpAndSettle();
}

Future<void> _openPayback(
  WidgetTester tester, {
  required ThemeMode themeMode,
}) async {
  await _openLedger(tester, themeMode: themeMode);
  await tester.tap(find.byKey(const ValueKey('ledger-payback')));
  await tester.pumpAndSettle();
}

void main() {
  final screens =
      <
        String,
        (String, Future<void> Function(WidgetTester, {required ThemeMode mode}))
      >{
        'Money overview': (
          'money_overview',
          (tester, {required mode}) => _openMoney(tester, themeMode: mode),
        ),
        'Money overview, all one way': (
          'money_overview_one_way',
          (tester, {required mode}) =>
              _openMoney(tester, themeMode: mode, oneWay: true),
        ),
        'Expense composer': (
          'money_composer',
          (tester, {required mode}) => _openComposer(tester, themeMode: mode),
        ),
        'Person ledger': (
          'money_ledger',
          (tester, {required mode}) => _openLedger(tester, themeMode: mode),
        ),
        'Settle up': (
          'money_settle',
          (tester, {required mode}) => _openSettleUp(tester, themeMode: mode),
        ),
        'Payback': (
          'money_payback',
          (tester, {required mode}) => _openPayback(tester, themeMode: mode),
        ),
      };

  for (final MapEntry(key: name, value: (file, open)) in screens.entries) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('$name ${mode.name}', (tester) async {
        await open(tester, mode: mode);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('${file}_${mode.name}.png'),
        );
      });
    }
  }
}
