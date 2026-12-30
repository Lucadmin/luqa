import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/today/presentation/widgets/pinned_in_block.dart';

const _label = Key('label');
const _viewport = Key('viewport');

/// A block 400 tall with 100 of nothing above it, in a window 300 tall.
Future<ScrollController> _pump(WidgetTester tester) async {
  final scroll = ScrollController();
  addTearDown(scroll.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          key: _viewport,
          height: 300,
          child: SingleChildScrollView(
            controller: scroll,
            child: const Column(
              children: [
                SizedBox(height: 100),
                SizedBox(
                  height: 400,
                  child: PinnedInBlock(
                    child: SizedBox(key: _label, width: 80, height: 20),
                  ),
                ),
                SizedBox(height: 600),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  return scroll;
}

double _labelTop(WidgetTester tester) =>
    tester.getTopLeft(find.byKey(_label)).dy -
    tester.getTopLeft(find.byKey(_viewport)).dy;

void main() {
  testWidgets('sits at the top of a block in view', (tester) async {
    await _pump(tester);
    expect(_labelTop(tester), 100);
  });

  testWidgets('stays in view while the block scrolls past', (tester) async {
    final scroll = await _pump(tester);
    scroll.jumpTo(250);
    await tester.pump();
    expect(_labelTop(tester), 4);
  });

  testWidgets('leaves with the end of its block', (tester) async {
    final scroll = await _pump(tester);
    scroll.jumpTo(490);
    await tester.pump();
    // Ten of the block are left, so the label is half gone with it.
    expect(_labelTop(tester), -10);
  });
}
