import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:luqa/design_system/luqa_tokens.dart';

class LuqaSegment<T> {
  const LuqaSegment({required this.value, required this.label, this.icon});

  final T value;
  final String label;
  final IconData? icon;
}

/// One choice out of a few, all of them visible.
///
/// The only way Luqa draws this, whether it switches a view, a time span or a
/// split mode. The widths do not depend on the choice, so the control does not
/// move under the thumb when it changes: every segment gets the same one, or,
/// where a long label would not fit that way, a share by the length of its
/// label. Labels that no longer fit side by side at all, which at large system
/// text is almost any of them, move into rows rather than being cut short.
class LuqaSegments<T> extends StatelessWidget {
  const LuqaSegments({
    required this.segments,
    required this.selected,
    required this.onChanged,
    super.key,
  });

  /// The same, for values that already know what they are called.
  LuqaSegments.from({
    required Iterable<T> values,
    required String Function(T value) labelOf,
    required this.selected,
    required this.onChanged,
    super.key,
  }) : segments = [
         for (final value in values)
           LuqaSegment(value: value, label: labelOf(value)),
       ];

  final List<LuqaSegment<T>> segments;
  final T selected;

  /// Null while the choice cannot be changed.
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final needed = _neededWidths(context);
    final widest = needed.fold(0.0, math.max);
    final together = needed.fold(0.0, (sum, width) => sum + width);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: LuqaPalette.of(context).raised,
        borderRadius: BorderRadius.circular(LuqaRadii.control),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final count = segments.length;
          bool fits(int perRow) => widest <= constraints.maxWidth / perRow;
          final byLength = !fits(count) && together <= constraints.maxWidth;
          final perRow = fits(count) || byLength
              ? count
              : count.isEven && fits(2)
              ? 2
              : 1;
          return Column(
            children: [
              for (var start = 0; start < count; start += perRow)
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = start; i < start + perRow && i < count; i++)
                        Expanded(
                          flex: byLength ? (needed[i] * 100).round() : 1,
                          child: _Segment(
                            segment: segments[i],
                            selected: segments[i].value == selected,
                            onTap: onChanged == null
                                ? null
                                : () => onChanged!(segments[i].value),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// What each segment takes to show its whole label.
  List<double> _neededWidths(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge;
    final scaler = MediaQuery.textScalerOf(context);
    return [
      for (final segment in segments)
        _Segment.chrome +
            (segment.icon == null ? 0 : _Segment.iconExtent) +
            _labelWidth(context, segment.label, style, scaler),
    ];
  }

  static double _labelWidth(
    BuildContext context,
    String label,
    TextStyle? style,
    TextScaler scaler,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: Directionality.of(context),
      textScaler: scaler,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.segment,
    required this.selected,
    required this.onTap,
  });

  static const _iconSize = 18.0;
  static const _iconGap = LuqaSpacing.xs + LuqaSpacing.xxs;
  static const iconExtent = _iconSize + _iconGap;

  /// Everything beside the label: the inset, the padding and the border.
  static const chrome = 4 * LuqaSpacing.xs + 2.0;

  final LuqaSegment<Object?> segment;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);
    final color = selected ? theme.colorScheme.onSurface : palette.muted;
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(LuqaRadii.control),
          onTap: onTap,
          // The whole height takes the tap; the raised part sits inside it.
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : LuqaMotion.state,
              curve: LuqaMotion.curve,
              margin: const EdgeInsets.all(LuqaSpacing.xs),
              padding: const EdgeInsets.symmetric(
                horizontal: LuqaSpacing.xs,
                vertical: LuqaSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: selected
                    ? palette.workingSurface
                    : palette.workingSurface.withValues(alpha: 0),
                borderRadius: BorderRadius.circular(LuqaRadii.compact),
                border: Border.all(
                  color: selected
                      ? palette.border
                      : palette.border.withValues(alpha: 0),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (segment.icon != null) ...[
                    Icon(segment.icon, size: _iconSize, color: color),
                    const SizedBox(width: _iconGap),
                  ],
                  Flexible(
                    child: Text(
                      segment.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(color: color),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
