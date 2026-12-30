import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/luqa_form_sheet.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/application/money_controller.dart';
import 'package:luqa/features/money/data/money_repository.dart';
import 'package:luqa/features/money/domain/money_models.dart';
import 'package:luqa/features/money/presentation/widgets/identity_picker.dart';
import 'package:luqa/features/money/presentation/widgets/person_avatar.dart';

/// Adding or restyling someone.
///
/// [person] null means a new person. Returns the person once the device has
/// recorded them, which is immediately.
Future<Person?> showPersonEditorSheet(
  BuildContext context,
  WidgetRef ref, {
  Person? person,
}) {
  return showLuqaFormSheet<Person>(
    context,
    builder: (context) => _PersonEditorSheet(person: person),
  );
}

class _PersonEditorSheet extends ConsumerStatefulWidget {
  const _PersonEditorSheet({required this.person});

  final Person? person;

  @override
  ConsumerState<_PersonEditorSheet> createState() => _PersonEditorSheetState();
}

class _PersonEditorSheetState extends ConsumerState<_PersonEditorSheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.person?.name ?? '',
  );
  late final TextEditingController _percent = TextEditingController(
    text: widget.person?.defaultPercent?.toString() ?? '',
  );

  late final int _initialColor =
      widget.person?.colorValue ?? identitySpectrum.first;
  late int _colorValue = _initialColor;
  late String? _emoji = widget.person?.emoji;
  bool _saving = false;
  String? _error;

  bool get _isEdit => widget.person != null;

  bool get _dirty =>
      _name.text != (widget.person?.name ?? '') ||
      _percent.text != (widget.person?.defaultPercent?.toString() ?? '') ||
      _colorValue != _initialColor ||
      _emoji != widget.person?.emoji;

  /// Empty means an even share. Anything else has to be a share that exists:
  /// 150 is a mistake to point out, not a 100 to save quietly.
  bool get _percentInvalid {
    final typed = _percent.text.trim();
    if (typed.isEmpty) return false;
    final percent = int.tryParse(typed);
    return percent == null || percent < 0 || percent > 100;
  }

  @override
  void dispose() {
    _name.dispose();
    _percent.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _percentInvalid || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });

    final percent = int.tryParse(_percent.text.trim());
    final controller = ref.read(moneyControllerProvider.notifier);
    final existing = widget.person;

    if (existing == null) {
      final created = await controller.addPerson(
        PersonWrite(
          name: name,
          colorValue: _colorValue,
          emoji: _emoji,
          defaultPercent: percent,
        ),
      );
      if (!mounted) return;
      if (created == null) return _failed();
      Navigator.of(context).pop(created);
      return;
    }

    final ok = await controller.updatePerson(
      id: existing.id,
      name: name,
      colorValue: _colorValue,
      emoji: _emoji,
      clearEmoji: _emoji == null,
      defaultPercent: percent,
      clearDefaultPercent: percent == null,
    );
    if (!mounted) return;
    if (!ok) return _failed();
    Navigator.of(context).pop(
      existing.copyWith(
        name: name,
        colorValue: _colorValue,
        emoji: _emoji,
        clearEmoji: _emoji == null,
        defaultPercent: percent,
        clearDefaultPercent: percent == null,
      ),
    );
  }

  void _failed() => setState(() {
    _saving = false;
    _error = ref.read(moneyControllerProvider).error;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = _name.text.trim();
    final label = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return LuqaFormSheet(
      title: _isEdit ? 'Edit person' : 'New person',
      actionLabel: _isEdit ? 'Save changes' : 'Add person',
      onAction: name.isEmpty || _percentInvalid ? null : _save,
      isDirty: _dirty,
      isBusy: _saving,
      error: _error,
      child: AbsorbPointer(
        absorbing: _saving,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                PersonAvatar(
                  name: name.isEmpty ? '?' : name,
                  colorValue: _colorValue,
                  emoji: _emoji,
                  size: 44,
                ),
                const SizedBox(width: LuqaSpacing.md),
                Expanded(
                  child: TextField(
                    controller: _name,
                    autofocus: !_isEdit,
                    textCapitalization: TextCapitalization.words,
                    inputFormatters: [LengthLimitingTextInputFormatter(60)],
                    decoration: const InputDecoration(labelText: 'Name'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            const SizedBox(height: LuqaSpacing.xl),
            Text('Colour', style: label),
            const SizedBox(height: LuqaSpacing.sm),
            IdentityColorPicker(
              selected: _colorValue,
              onChanged: (value) => setState(() => _colorValue = value),
            ),
            const SizedBox(height: LuqaSpacing.lg),
            Text('Glyph', style: label),
            const SizedBox(height: LuqaSpacing.sm),
            IdentityEmojiPicker(
              selected: _emoji,
              onChanged: (value) => setState(() => _emoji = value),
            ),
            const SizedBox(height: LuqaSpacing.xl),
            TextField(
              controller: _percent,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Usual cut',
                suffixText: '%',
                // The everyday default is an even split, so this field exists
                // for the flatmate who always takes 30% — not for everyone.
                helperText: 'Leave empty to share equally',
                errorText: _percentInvalid ? 'Use 0 to 100' : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
    );
  }
}
