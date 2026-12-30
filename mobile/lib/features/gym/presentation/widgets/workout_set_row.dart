import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/gym/application/workout_controller.dart';
import 'package:luqa/features/gym/domain/gym_models.dart';

/// Keeps a field to numbers the server will take.
///
/// A save carries the whole workout and is refused as a whole, so one slipped
/// digit would cost every other set in it. Text that is not a number at all is
/// worse: it is saved as an empty set while the field still shows it.
class _NumberFormatter extends TextInputFormatter {
  const _NumberFormatter({required this.parse, required this.max});

  final num? Function(String text) parse;
  final num max;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    // Always lets text be taken away, or a value from before this limit could
    // not be corrected.
    if (text.length < oldValue.text.length) return newValue;
    if (text.isEmpty || text == ',' || text == '.') return newValue;
    final value = parse(text);
    return value != null && value <= max ? newValue : oldValue;
  }
}

/// The set table's columns: set, kg, reps, remove. The heading and every row
/// are laid out by this, so the two cannot drift apart.
class WorkoutSetColumns extends StatelessWidget {
  const WorkoutSetColumns({
    required this.set,
    required this.weight,
    required this.reps,
    this.remove,
    super.key,
  });

  final Widget set;
  final Widget weight;
  final Widget reps;
  final Widget? remove;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 32, child: set),
        Expanded(child: weight),
        const SizedBox(width: LuqaSpacing.sm),
        Expanded(child: reps),
        SizedBox(width: 48, child: remove),
      ],
    );
  }
}

class WorkoutSetRow extends StatefulWidget {
  const WorkoutSetRow({
    required this.index,
    required this.set,
    required this.reference,
    required this.onChanged,
    required this.onRemove,
    required this.canRemove,
    required this.isLast,
    this.takesFocus = false,
    super.key,
  });

  final int index;
  final WorkoutSetDraft set;
  final GymSet? reference;
  final void Function({String? weight, String? reps}) onChanged;
  final VoidCallback onRemove;
  final bool canRemove;

  /// The last row's reps close the keyboard; any other moves on to the next
  /// set's weight.
  final bool isLast;

  /// A set just asked for is about to be typed, so it opens ready for that.
  final bool takesFocus;

  @override
  State<WorkoutSetRow> createState() => _WorkoutSetRowState();
}

class _WorkoutSetRowState extends State<WorkoutSetRow> {
  late final TextEditingController _weight = TextEditingController(
    text: widget.set.weight,
  );
  late final TextEditingController _reps = TextEditingController(
    text: widget.set.reps,
  );

  final FocusNode _weightFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    if (!widget.takesFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _weightFocus.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant WorkoutSetRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync(_weight, widget.set.weight);
    _sync(_reps, widget.set.reps);
  }

  void _sync(TextEditingController controller, String text) {
    if (controller.text == text) return;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  void dispose() {
    _weightFocus.dispose();
    _weight.dispose();
    _reps.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reference = widget.reference;
    final inputStyle = theme.textTheme.titleLarge?.copyWith(
      fontSize: 24,
      height: 1.2,
      fontWeight: FontWeight.w700,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    // Last time's value, in place and plainly not yet entered: lighter and
    // muted, at the same size so typing over it moves nothing.
    final hintStyle = TextStyle(
      fontWeight: FontWeight.w400,
      color: theme.colorScheme.onSurfaceVariant,
    );
    const padding = EdgeInsets.symmetric(
      horizontal: LuqaSpacing.xs,
      vertical: LuqaSpacing.md,
    );
    return Semantics(
      label: 'Set ${widget.index + 1}',
      container: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.xxs),
          // These are already half again the size of body text. Grown without
          // end, a weight like 122,5 no longer fits its column on a phone.
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.5,
            child: WorkoutSetColumns(
              set: Text(
                '${widget.index + 1}',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              weight: TextField(
                key: ValueKey('weight-${widget.index}'),
                controller: _weight,
                focusNode: _weightFocus,
                style: inputStyle,
                textAlign: TextAlign.center,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]')),
                  const _NumberFormatter(parse: parseGymWeight, max: 2000),
                ],
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  hintText: reference?.weight == null
                      ? '—'
                      : formatGymNumber(reference!.weight!),
                  hintStyle: hintStyle,
                  semanticCounterText: 'Weight in kilograms',
                  isDense: true,
                  contentPadding: padding,
                ),
                onChanged: (value) => widget.onChanged(weight: value),
              ),
              reps: TextField(
                key: ValueKey('reps-${widget.index}'),
                controller: _reps,
                style: inputStyle,
                textAlign: TextAlign.center,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  const _NumberFormatter(parse: parseGymReps, max: 1000),
                ],
                textInputAction: widget.isLast
                    ? TextInputAction.done
                    : TextInputAction.next,
                decoration: InputDecoration(
                  hintText: reference?.reps?.toString() ?? '—',
                  hintStyle: hintStyle,
                  semanticCounterText: 'Repetitions',
                  isDense: true,
                  contentPadding: padding,
                ),
                onChanged: (value) => widget.onChanged(reps: value),
              ),
              // Out of the keyboard's path: "next" goes from a set's reps to
              // the following set's weight, never to a delete button.
              remove: widget.canRemove
                  ? ExcludeFocusTraversal(
                      child: IconButton(
                        tooltip: 'Remove set ${widget.index + 1}',
                        onPressed: widget.onRemove,
                        color: theme.colorScheme.onSurfaceVariant,
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
