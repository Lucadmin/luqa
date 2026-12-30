import 'package:flutter/material.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';
import 'package:luqa/features/gym/domain/gym_summary.dart';
import 'package:luqa/features/gym/presentation/gym_formatters.dart';

/// One past workout: when and where, then what was trained.
class GymSessionRow extends StatelessWidget {
  const GymSessionRow({
    required this.session,
    required this.location,
    required this.now,
    required this.onTap,
    super.key,
  });

  /// Enough to recognise a workout by without one row becoming the screen.
  static const _shown = 3;

  final GymSession session;
  final GymLocation? location;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final value = theme.textTheme.bodyMedium?.copyWith(
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final more = session.exercises.length - _shown;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.md),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  if (location != null) ...[
                    Padding(
                      // Centred on the first line, however large the text is.
                      padding: EdgeInsets.only(
                        top:
                            MediaQuery.textScalerOf(context).scale(12) -
                            LuqaSpacing.xs,
                      ),
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: Color(location!.colorValue),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: LuqaSpacing.sm),
                  ],
                  Expanded(
                    // Wraps rather than truncates: at large text the gym moves
                    // under the day.
                    child: Wrap(
                      spacing: LuqaSpacing.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          gymDayLabel(context, session.dateKey, now),
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (location != null)
                          Text(location!.name, style: quiet),
                      ],
                    ),
                  ),
                  const SizedBox(width: LuqaSpacing.sm),
                  Text(gymSetCount(session.completedSetCount), style: quiet),
                ],
              ),
              const SizedBox(height: LuqaSpacing.xs),
              if (session.exercises.isEmpty) Text('No exercises', style: quiet),
              for (final exercise in session.exercises.take(_shown))
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        exercise.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: quiet,
                      ),
                    ),
                    if (topSet(exercise.sets) case final set?) ...[
                      const SizedBox(width: LuqaSpacing.md),
                      Text(formatGymSet(set), style: value),
                    ],
                  ],
                ),
              if (more > 0)
                Text('+$more', semanticsLabel: '$more more', style: quiet),
            ],
          ),
        ),
      ),
    );
  }
}
