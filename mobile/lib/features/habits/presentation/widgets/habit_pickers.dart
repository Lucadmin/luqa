import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/habits/presentation/habit_icons.dart';

/// The small label above a group of fields in the habit editor.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.labelMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// A number with a minus and a plus either side of it.
///
/// Typing "3" into a keyboard to mean three glasses of water is more work than
/// the number deserves, and a stepper cannot be left in a state that will not
/// parse.
class HabitStepper extends StatelessWidget {
  const HabitStepper({
    required this.value,
    required this.label,
    required this.onChanged,
    this.min = 1,
    this.max = 999,
    this.step = 1,
    super.key,
  });

  final int value;
  final String label;
  final ValueChanged<int> onChanged;
  final int min;
  final int max;
  final int step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);

    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      decoration: BoxDecoration(
        color: palette.raised,
        borderRadius: BorderRadius.circular(LuqaRadii.compact),
      ),
      child: Row(
        children: [
          _Step(
            icon: Icons.remove_rounded,
            tooltip: 'Fewer',
            onPressed: value > min ? () => onChanged(value - step) : null,
          ),
          Expanded(
            child: Semantics(
              label: '$label: $value',
              child: ExcludeSemantics(
                child: Center(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          ),
          _Step(
            icon: Icons.add_rounded,
            tooltip: 'More',
            onPressed: value < max ? () => onChanged(value + step) : null,
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.icon, required this.tooltip, this.onPressed});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 48,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
    ),
  );
}

/// Sunday-first day-of-week toggles, matching how a habit stores them.
class WeekdayPicker extends StatelessWidget {
  const WeekdayPicker({
    required this.selected,
    required this.weekStartsOn,
    required this.onChanged,
    super.key,
  });

  final List<int> selected;
  final int weekStartsOn;
  final ValueChanged<List<int>> onChanged;

  static const _letters = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];
  static const _names = [
    'Sunday',
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);

    return Row(
      children: [
        // Shown starting on the day the account's week starts on, so the row
        // reads the way this person's calendar does.
        for (var offset = 0; offset < 7; offset++)
          Builder(
            builder: (context) {
              final day = (weekStartsOn + offset) % 7;
              final isOn = selected.contains(day);
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    right: offset == 6 ? 0 : LuqaSpacing.xs,
                  ),
                  child: Semantics(
                    button: true,
                    selected: isOn,
                    label: _names[day],
                    child: InkWell(
                      onTap: () => onChanged(
                        isOn
                              ? [
                                  for (final value in selected)
                                    if (value != day) value,
                                ]
                              : [...selected, day]
                          ..sort(),
                      ),
                      borderRadius: BorderRadius.circular(LuqaRadii.compact),
                      child: AnimatedContainer(
                        duration: LuqaMotion.press,
                        constraints: const BoxConstraints(minHeight: 48),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isOn
                              ? theme.colorScheme.primary
                              : palette.raised,
                          borderRadius: BorderRadius.circular(
                            LuqaRadii.compact,
                          ),
                        ),
                        child: ExcludeSemantics(
                          child: Text(
                            _letters[day],
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: isOn
                                  ? theme.colorScheme.onPrimary
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// The colour and icon a habit is recognised by.
///
/// The chosen one carries a tick or a heavy edge as well as its colour, so
/// which it is does not depend on telling colours apart.
class HabitAppearancePicker extends StatefulWidget {
  const HabitAppearancePicker({
    required this.icon,
    required this.colorValue,
    required this.onIconChanged,
    required this.onColorChanged,
    super.key,
  });

  final String? icon;
  final int colorValue;
  final ValueChanged<String> onIconChanged;
  final ValueChanged<int> onColorChanged;

  @override
  State<HabitAppearancePicker> createState() => _HabitAppearancePickerState();
}

class _HabitAppearancePickerState extends State<HabitAppearancePicker> {
  /// Opens with the habit's own icon in view rather than somewhere off the end.
  late final ScrollController _icons = ScrollController(
    initialScrollOffset: math.max(
      0,
      (habitIconNames.indexOf(widget.icon ?? defaultHabitIcon) - 2) *
          (48 + LuqaSpacing.sm),
    ),
  );

  @override
  void dispose() {
    _icons.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);
    final ink = theme.colorScheme.onSurface;
    final selected = Color(widget.colorValue);
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FieldLabel('Colour'),
        const SizedBox(height: LuqaSpacing.xs),
        Wrap(
          children: [
            for (final (index, value) in habitColorValues.indexed)
              Semantics(
                button: true,
                selected: value == widget.colorValue,
                label: 'Colour ${index + 1}',
                child: InkResponse(
                  onTap: () => widget.onColorChanged(value),
                  radius: 24,
                  child: SizedBox.square(
                    dimension: 48,
                    child: Center(
                      child: Container(
                        width: 36,
                        height: 36,
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: value == widget.colorValue
                                ? ink
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color(value),
                            shape: BoxShape.circle,
                          ),
                          child: value == widget.colorValue
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 18,
                                  color:
                                      ThemeData.estimateBrightnessForColor(
                                            Color(value),
                                          ) ==
                                          Brightness.dark
                                      ? Colors.white
                                      : LuqaColors.lightInk,
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: LuqaSpacing.md),
        const FieldLabel('Icon'),
        const SizedBox(height: LuqaSpacing.sm),
        SizedBox(
          height: 48,
          child: ListView.separated(
            controller: _icons,
            scrollDirection: Axis.horizontal,
            itemCount: habitIconNames.length,
            separatorBuilder: (_, _) => const SizedBox(width: LuqaSpacing.sm),
            itemBuilder: (context, index) {
              final name = habitIconNames[index];
              final isOn = name == (widget.icon ?? defaultHabitIcon);
              return Semantics(
                button: true,
                selected: isOn,
                label: 'Icon ${index + 1}',
                child: InkWell(
                  onTap: () => widget.onIconChanged(name),
                  borderRadius: BorderRadius.circular(LuqaRadii.control),
                  child: Container(
                    width: 48,
                    decoration: BoxDecoration(
                      color: isOn
                          ? selected.withValues(alpha: isDark ? 0.24 : 0.16)
                          : palette.raised,
                      borderRadius: BorderRadius.circular(LuqaRadii.control),
                      border: Border.all(
                        color: isOn ? ink : Colors.transparent,
                        width: 2,
                      ),
                    ),
                    child: ExcludeSemantics(
                      child: Icon(
                        habitIcons[name],
                        size: 20,
                        color: isOn ? ink : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
