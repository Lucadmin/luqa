import 'package:flutter/material.dart';
import 'package:luqa/design_system/luqa_tokens.dart';

/// The one row under the wall: what it is, how much, how that compares to the
/// rest, and what is worth adding in words.
///
/// Categories, readings and habits are all read this way, so the eye learns
/// where the name and the number are once.
class InsightRow extends StatelessWidget {
  const InsightRow({
    required this.name,
    required this.value,
    this.fraction,
    this.color,
    this.detail,
    this.leading,
    this.semanticsLabel,
    super.key,
  });

  final String name;
  final String value;

  /// How long the bar is, 0..1. No bar without it.
  final double? fraction;
  final Color? color;
  final String? detail;
  final Widget? leading;

  /// Replaces the words read out, where those on screen are too terse.
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);
    final detail = this.detail;
    final fraction = this.fraction;
    final leading = this.leading;
    final primary = theme.textTheme.labelLarge?.copyWith(
      fontSize: 15,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Semantics(
      container: true,
      label: semanticsLabel ?? [name, value, ?detail].join(', '),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.sm),
        child: Row(
          children: [
            if (leading != null) ...[
              leading,
              const SizedBox(width: LuqaSpacing.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // A long value drops under its name rather than squeezing it.
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    spacing: LuqaSpacing.md,
                    children: [
                      Text(name, style: primary),
                      Text(value, style: primary),
                    ],
                  ),
                  if (fraction != null) ...[
                    const SizedBox(height: LuqaSpacing.xs + LuqaSpacing.xxs),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(LuqaRadii.indicator),
                      child: LinearProgressIndicator(
                        value: fraction.clamp(0.0, 1.0),
                        minHeight: 8,
                        backgroundColor: palette.raised,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          color ?? palette.muted,
                        ),
                      ),
                    ),
                  ],
                  if (detail != null) ...[
                    const SizedBox(height: LuqaSpacing.xs),
                    Text(
                      detail,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 13,
                        color: theme.colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
