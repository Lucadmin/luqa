import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/design_system/luqa_segments.dart';
import 'package:luqa/design_system/luqa_theme.dart';

const _labels = ['Everyone', 'Birthdays', 'Places', 'Circle'];

Future<void> _pump(
  WidgetTester tester, {
  double textScale = 1,
  ValueChanged<String>? onChanged,
}) => tester.pumpWidget(
  MaterialApp(
    theme: LuqaTheme.light,
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        body: Center(
          child: SizedBox(
            width: 328,
            child: LuqaSegments<String>.from(
              values: _labels,
              labelOf: (label) => label,
              selected: _labels.first,
              onChanged: onChanged ?? (_) {},
            ),
          ),
        ),
      ),
    ),
  ),
);

Set<double> _rows(WidgetTester tester) => {
  for (final label in _labels) tester.getCenter(find.text(label)).dy,
};

void main() {
  testWidgets('words that fit share one row', (tester) async {
    await _pump(tester);
    expect(_rows(tester), hasLength(1));
  });

  testWidgets('large text makes more rows, not shorter words', (tester) async {
    await _pump(tester, textScale: 2);

    expect(_rows(tester).length, greaterThan(1));
    for (final label in _labels) {
      final text = tester.renderObject<RenderBox>(find.text(label));
      expect(
        text.size.width,
        greaterThanOrEqualTo(text.getMaxIntrinsicWidth(double.infinity)),
        reason: '$label is cut short',
      );
    }
  });

  testWidgets('the whole height of a segment takes the tap', (tester) async {
    String? chosen;
    await _pump(tester, onChanged: (value) => chosen = value);

    final control = tester.getRect(find.byType(LuqaSegments<String>));
    expect(control.height, greaterThanOrEqualTo(48));
    await tester.tapAt(
      Offset(tester.getCenter(find.text('Places')).dx, control.top + 1),
    );
    expect(chosen, 'Places');
  });
}
