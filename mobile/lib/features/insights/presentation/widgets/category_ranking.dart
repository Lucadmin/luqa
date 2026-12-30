import 'package:flutter/material.dart';
import 'package:luqa/features/insights/domain/insights_models.dart';
import 'package:luqa/features/insights/presentation/insights_formatters.dart';
import 'package:luqa/features/insights/presentation/widgets/insight_row.dart';
import 'package:luqa/features/today/presentation/today_formatters.dart';

/// Where the time went, ranked, with how that differs from last time.
///
/// A ring would have been the obvious chart and the wrong one: a dozen slices
/// of a circle cannot be compared by eye, cannot carry their own labels, and
/// have nowhere to put the number that actually matters here — whether this is
/// more or less than the span before.
class CategoryRanking extends StatelessWidget {
  const CategoryRanking({
    required this.standings,
    required this.total,
    this.versus,
    super.key,
  });

  final List<CategoryStanding> standings;
  final double total;

  /// What the change is measured against, as "last week". Null for a single
  /// selected day, which has nothing meaningful to be compared with.
  final String? versus;

  @override
  Widget build(BuildContext context) {
    if (standings.isEmpty || total <= 0) {
      return Text(
        'Nothing tracked here yet.',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      );
    }

    final leader = standings.first.minutes;
    return Column(
      children: [
        for (final standing in standings)
          InsightRow(
            name: standing.name,
            value: compactDuration(Duration(minutes: standing.minutes.round())),
            // Bars are measured against the leader rather than the total, so
            // a span split across eight categories still has something to
            // look at instead of eight identical stubs.
            fraction: standing.minutes / leader,
            color: standing.colorValue == null
                ? null
                : Color(standing.colorValue!),
            detail: [
              '${percent(standing.minutes / total)} of tracked',
              ?_change(standing),
            ].join(' · '),
          ),
      ],
    );
  }

  /// Left unsaid under five minutes, which is not a change worth reading.
  String? _change(CategoryStanding standing) {
    final versus = this.versus;
    if (versus == null) return null;
    if (standing.isNew) {
      return versus.endsWith('weeks before')
          ? 'none in $versus'
          : 'none $versus';
    }
    final delta = standing.delta;
    if (delta.abs() < 5) return null;
    final size = compactDuration(Duration(minutes: delta.abs().round()));
    return '$size ${delta > 0 ? 'more' : 'less'} than $versus';
  }
}
