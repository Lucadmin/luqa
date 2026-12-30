import 'package:flutter/material.dart';
import 'package:luqa/features/insights/presentation/insights_readings.dart';
import 'package:luqa/features/insights/presentation/widgets/insight_row.dart';

/// The things the wall implies, said in words.
///
/// A chart can only be read by someone already looking for something. These
/// are the sentences that would otherwise need looking for: when a day
/// usually starts, where the nights drift, how much of the span is accounted
/// for at all. Each one is a number and a plain claim about it — never a
/// score, never a judgement, and never a fact the data does not support.
class ReadingsList extends StatelessWidget {
  const ReadingsList({required this.readings, super.key});

  final List<InsightsReading> readings;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final reading in readings)
          InsightRow(
            key: ValueKey('reading-${reading.id}'),
            name: reading.headline,
            value: reading.value,
            detail: reading.detail,
          ),
      ],
    );
  }
}
