import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/app/top_level_header.dart';
import 'package:luqa/design_system/luqa_sync_status.dart';
import 'package:luqa/design_system/luqa_theme.dart';
import 'package:luqa/features/auth/application/auth_controller.dart';

import '../helpers/pump_luqa.dart';

Future<double> _height(
  WidgetTester tester, {
  required int pending,
  Widget? supporting,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authControllerProvider.overrideWith(FixedAuthController.new)],
      child: MaterialApp(
        theme: LuqaTheme.light,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: LuqaTopLevelHeader(
              primary: const Text('Today'),
              supporting: supporting,
              status: pending == 0
                  ? null
                  : LuqaSyncStatus(pendingWrites: pending, onRetry: () {}),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return tester.getSize(find.byType(LuqaTopLevelHeader)).height;
}

void main() {
  for (final (name, supporting) in [
    ('with a line under the title', const Text('1h tracked')),
    ('with only a title', null),
  ]) {
    testWidgets('a change waiting to sync does not move the page, $name', (
      tester,
    ) async {
      final quiet = await _height(tester, pending: 0, supporting: supporting);
      final waiting = await _height(tester, pending: 3, supporting: supporting);

      expect(find.text('3'), findsOneWidget);
      expect(waiting, quiet);
    });
  }
}
