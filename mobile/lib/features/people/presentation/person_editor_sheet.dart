import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/presentation/widgets/identity_picker.dart';
import 'package:luqa/features/money/presentation/widgets/person_avatar.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/data/people_repository.dart';
import 'package:luqa/features/people/domain/person.dart';

/// Adding somebody from the People tab.
///
/// Creating only. Editing happens on the person's own screen, one row at a
/// time — a sheet that could edit four of somebody's eleven fields was a
/// second, partial copy of that page, and having two places to change a name
/// is what made the tab feel like two features.
///
/// A name is the whole requirement. Everything else is behind "More", because
/// most people are added mid-conversation and the rest can wait for a moment
/// when it is worth writing down.
Future<Person?> showPersonEditorSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<Person>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: const _PersonEditorSheet(),
    ),
  );
}

class _PersonEditorSheet extends ConsumerStatefulWidget {
  const _PersonEditorSheet();

  @override
  ConsumerState<_PersonEditorSheet> createState() => _PersonEditorSheetState();
}

class _PersonEditorSheetState extends ConsumerState<_PersonEditorSheet> {
  final _name = TextEditingController();
  final _nickname = TextEditingController();

  late int _colorValue = identitySpectrum.first;
  String? _emoji;
  Birthday? _birthday;
  int? _cadenceDays;
  bool _more = false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _nickname.dispose();
    super.dispose();
  }

  Future<void> _pickBirthday() async {
    final now = ref.read(peopleNowProvider);
    final existing = _birthday;
    final picked = await showDatePicker(
      context: context,
      initialDate: existing == null
          ? DateTime(now.year - 30, now.month, now.day)
          : DateTime(
              existing.year ?? now.year - 30,
              existing.month,
              existing.day,
            ),
      firstDate: DateTime(now.year - 120),
      lastDate: DateTime(now.year + 1, 12, 31),
      helpText: 'Birthday',
    );
    if (picked == null) return;
    setState(
      () => _birthday = Birthday(
        month: picked.month,
        day: picked.day,
        year: picked.year,
      ),
    );
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _saving) return;
    setState(() => _saving = true);

    final nickname = _nickname.text.trim();
    final created = await ref
        .read(peopleControllerProvider.notifier)
        .addPerson(
          PersonWrite(
            name: name,
            colorValue: _colorValue,
            emoji: _emoji,
            nickname: nickname.isEmpty ? null : nickname,
            birthday: _birthday,
            cadenceDays: _cadenceDays,
          ),
        );
    if (!mounted) return;
    if (created == null) {
      setState(() => _saving = false);
      return;
    }
    Navigator.of(context).pop(created);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = _name.text.trim();
    final birthday = _birthday;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          LuqaSpacing.lg,
          LuqaSpacing.sm,
          LuqaSpacing.lg,
          LuqaSpacing.lg,
        ),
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
                  child: Text('New person', style: theme.textTheme.titleLarge),
                ),
              ],
            ),
            const SizedBox(height: LuqaSpacing.lg),
            TextField(
              key: const ValueKey('person-name'),
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(labelText: 'Name'),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: LuqaSpacing.md),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('person-more'),
                onPressed: () => setState(() => _more = !_more),
                icon: Icon(
                  _more ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                ),
                label: Text(_more ? 'Less' : 'More'),
              ),
            ),
            if (_more) ...[
              const SizedBox(height: LuqaSpacing.sm),
              TextField(
                key: const ValueKey('person-nickname'),
                controller: _nickname,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Nickname',
                  helperText: 'What you actually call them',
                ),
              ),
              const SizedBox(height: LuqaSpacing.xl),
              _FieldLabel('Birthday'),
              const SizedBox(height: LuqaSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('person-birthday'),
                      onPressed: _pickBirthday,
                      child: Text(
                        birthday == null
                            ? 'Add a birthday'
                            : formatBirthday(birthday),
                      ),
                    ),
                  ),
                  if (birthday != null)
                    IconButton(
                      tooltip: 'Clear birthday',
                      onPressed: () => setState(() => _birthday = null),
                      icon: const Icon(Icons.close_rounded),
                    ),
                ],
              ),
              const SizedBox(height: LuqaSpacing.xl),
              _FieldLabel('Stay in touch'),
              const SizedBox(height: LuqaSpacing.xs),
              Text(
                // Said plainly, because an empty cadence is the right answer
                // for most people and the field should not imply otherwise.
                'Optional. Only people with a rhythm ever show up as overdue.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: LuqaSpacing.sm),
              _CadencePicker(
                selected: _cadenceDays,
                onChanged: (value) => setState(() => _cadenceDays = value),
              ),
              const SizedBox(height: LuqaSpacing.xl),
              _FieldLabel('Colour'),
              const SizedBox(height: LuqaSpacing.sm),
              IdentityColorPicker(
                selected: _colorValue,
                onChanged: (value) => setState(() => _colorValue = value),
              ),
              const SizedBox(height: LuqaSpacing.lg),
              _FieldLabel('Glyph'),
              const SizedBox(height: LuqaSpacing.sm),
              IdentityEmojiPicker(
                selected: _emoji,
                onChanged: (value) => setState(() => _emoji = value),
              ),
            ],
            const SizedBox(height: LuqaSpacing.xl),
            SizedBox(
              height: 52,
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey('person-save'),
                onPressed: name.isEmpty || _saving ? null : _save,
                child: const Text('Add person'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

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

/// The rhythms people actually keep, plus off.
///
/// A free-text number of days would be more flexible and less usable: nobody
/// thinks "every 91 days".
const cadenceOptions = <(String, int?)>[
  ('Off', null),
  ('Monthly', 30),
  ('Every 3 months', 91),
  ('Every 6 months', 182),
  ('Yearly', 365),
];

class _CadencePicker extends StatelessWidget {
  const _CadencePicker({required this.selected, required this.onChanged});

  final int? selected;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: LuqaSpacing.sm,
      runSpacing: LuqaSpacing.sm,
      children: [
        for (final (label, days) in cadenceOptions)
          ChoiceChip(
            key: ValueKey('cadence-${days ?? 'off'}'),
            label: Text(label),
            selected: selected == days,
            onSelected: (_) => onChanged(days),
          ),
      ],
    );
  }
}

/// "14 March" without a year, "14 March 1997" with one.
String formatBirthday(Birthday birthday) {
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  final month = months[birthday.month - 1];
  return birthday.hasYear
      ? '${birthday.day} $month ${birthday.year}'
      : '${birthday.day} $month';
}

/// Kept beside the editor because both the sheet and the person screen need to
/// filter a typed number the same way.
final birthdayDigits = FilteringTextInputFormatter.digitsOnly;
