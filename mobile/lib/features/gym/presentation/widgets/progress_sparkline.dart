import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';

/// An exercise's best estimated max over time. Takes no room at all until
/// there are two workouts to draw a line between.
class ProgressSparkline extends StatelessWidget {
  const ProgressSparkline({required this.points, this.height = 48, super.key});

  final List<GymExercisePoint> points;
  final double height;

  @override
  Widget build(BuildContext context) {
    final values = points
        .map((point) => point.bestOneRepMax)
        .whereType<double>()
        .toList(growable: false);
    if (values.length < 2) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: LuqaSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Progress over ${values.length} workouts',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: LuqaSpacing.sm),
          SizedBox(
            height: height,
            child: CustomPaint(
              painter: _SparklinePainter(
                values: values,
                color: theme.colorScheme.primary,
                rule: LuqaPalette.of(context).border,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter({
    required this.values,
    required this.color,
    required this.rule,
  });

  final List<double> values;
  final Color color;
  final Color rule;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 4.0;
    final minValue = values.reduce(math.min);
    final maxValue = values.reduce(math.max);
    final range = math.max(maxValue - minValue, maxValue.abs() * 0.08);
    final dx = (size.width - inset * 2) / (values.length - 1);

    final rulePaint = Paint()
      ..color = rule.withValues(alpha: 0.7)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(inset, size.height - inset),
      Offset(size.width - inset, size.height - inset),
      rulePaint,
    );

    final path = Path();
    final offsets = <Offset>[];
    for (var index = 0; index < values.length; index += 1) {
      final normalized = (values[index] - minValue) / range;
      final point = Offset(
        inset + dx * index,
        size.height - inset - normalized * (size.height - inset * 2),
      );
      offsets.add(point);
      if (index == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    final linePaint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, linePaint);

    final pointPaint = Paint()..color = color;
    for (final point in offsets) {
      canvas.drawCircle(point, 2.5, pointPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.color != color ||
      oldDelegate.rule != rule;
}
