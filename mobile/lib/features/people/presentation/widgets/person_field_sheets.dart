import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/presentation/widgets/identity_picker.dart';
import 'package:luqa/features/money/presentation/widgets/person_avatar.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/application/shared_time_provider.dart';
import 'package:luqa/features/people/domain/person.dart';
import 'package:luqa/features/people/presentation/people_screen.dart'
    show describeCadence;
import 'package:luqa/features/people/presentation/person_editor_sheet.dart'
    show cadenceOptions, formatBirthday;

/// One field at a time, edited where the fact is shown.
///
/// The person screen used to be read-only next to a single "Edit person" sheet
/// that held four of the eleven things a person has — so changing a birthday
/// and changing a city were different gestures on different surfaces, and the
/// sheet was a second, partial copy of the page. Each sheet here is opened by
/// the row it belongs to, writes that one fact, and closes.

/// A sheet's frame: a title, an optional subtitle, and content.
Future<T?> _sheet<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  required Widget Function(BuildContext context) builder,
}) => showModalBottomSheet<T>(
  context: context,
  useRootNavigator: true,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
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
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            if (subtitle != null) ...[
              const SizedBox(height: LuqaSpacing.xs),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: LuqaSpacing.lg),
            builder(context),
          ],
        ),
      ),
    ),
  ),
);

/// When somebody was last seen.
///
/// The whole reason this exists: the screen could only ever say "today". A
/// catch-up remembered on the train home is three days old by the time it gets
/// typed, and a record that can only be right on the day it happens is a
/// record nobody keeps.
Future<void> showLastSeenSheet(
  BuildContext context,
  WidgetRef ref,
  Person person,
) async {
  final now = ref.read(peopleNowProvider);
  final today = DateTime(now.year, now.month, now.day);
  final controller = ref.read(peopleControllerProvider.notifier);
  final derived = ref.read(lastSeenProvider)(person);

  // The date on the row may come from a tagged block of time or a shared bill
  // rather than from anything typed here. Saying so is the difference between
  // "my correction did not save" and "the app already knew something newer".
  final elsewhere =
      derived != null &&
      (person.lastSeenAt == null || derived.isAfter(person.lastSeenAt!));

  await _sheet<void>(
    context,
    title: 'Last seen',
    subtitle: person.displayName,
    builder: (sheetContext) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (label, date) in <(String, DateTime)>[
          ('Today', today),
          ('Yesterday', today.subtract(const Duration(days: 1))),
          ('A week ago', today.subtract(const Duration(days: 7))),
          ('A month ago', today.subtract(const Duration(days: 30))),
        ])
          _SheetRow(
            valueKey: ValueKey('last-seen-${label.toLowerCase()}'),
            label: label,
            selected:
                person.lastSeenAt != null && _sameDay(person.lastSeenAt!, date),
            onTap: () {
              Navigator.of(sheetContext).pop();
              // Today goes through the guarded write, which cannot be replayed
              // over a later sighting; a date the owner picked is a deliberate
              // correction and is allowed to move either way.
              if (date == today) {
                controller.markSeen(person.id, now);
              } else {
                controller.setLastSeen(person.id, date);
              }
            },
          ),
        _SheetRow(
          valueKey: const ValueKey('last-seen-pick'),
          label: 'Pick a date…',
          onTap: () async {
            final picked = await showDatePicker(
              context: sheetContext,
              initialDate: person.lastSeenAt ?? today,
              firstDate: DateTime(now.year - 20),
              lastDate: today,
              helpText: 'When did you last see them?',
            );
            if (picked == null) return;
            if (sheetContext.mounted) Navigator.of(sheetContext).pop();
            await controller.setLastSeen(person.id, picked);
          },
        ),
        if (person.lastSeenAt != null)
          _SheetRow(
            valueKey: const ValueKey('last-seen-clear'),
            label: 'Not recorded',
            onTap: () {
              Navigator.of(sheetContext).pop();
              controller.setLastSeen(person.id, null);
            },
          ),
        if (elsewhere) ...[
          const SizedBox(height: LuqaSpacing.md),
          Text(
            'A block of time or a shared bill already puts you together more '
            'recently than this, and that is what the screen shows.',
            style: Theme.of(sheetContext).textTheme.bodyMedium?.copyWith(
              color: Theme.of(sheetContext).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    ),
  );
}

/// How often being in touch is worth aiming for.
Future<void> showCadenceSheet(
  BuildContext context,
  WidgetRef ref,
  Person person,
) async {
  final controller = ref.read(peopleControllerProvider.notifier);

  await _sheet<void>(
    context,
    title: 'Stay in touch',
    // Said plainly, because an empty cadence is the right answer for most
    // people and the sheet should not imply otherwise.
    subtitle: 'Only people with a rhythm ever show up as overdue.',
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (label, days) in cadenceOptions)
          _SheetRow(
            valueKey: ValueKey('cadence-${days ?? 'off'}'),
            label: label,
            selected: person.cadenceDays == days,
            onTap: () {
              Navigator.of(sheetContext).pop();
              controller.updatePerson(
                id: person.id,
                cadenceDays: days,
                clearCadence: days == null,
              );
            },
          ),
      ],
    ),
  );
}

/// How close somebody is, on the four levels the graph is drawn from.
Future<void> showClosenessSheet(
  BuildContext context,
  WidgetRef ref,
  Person person,
) async {
  final controller = ref.read(peopleControllerProvider.notifier);

  await _sheet<void>(
    context,
    title: 'Closeness',
    subtitle: 'Your choice, never inferred from bills or time together.',
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final level in Closeness.values)
          _SheetRow(
            valueKey: ValueKey('closeness-${level.value}'),
            label: level.label,
            selected: person.closeness == level,
            onTap: () {
              Navigator.of(sheetContext).pop();
              controller.setCloseness(person.id, level);
            },
          ),
        if (person.closeness != null)
          _SheetRow(
            valueKey: const ValueKey('closeness-none'),
            label: 'Not placed',
            onTap: () {
              Navigator.of(sheetContext).pop();
              controller.setCloseness(person.id, null);
            },
          ),
      ],
    ),
  );
}

/// The birthday, or the removal of one.
Future<void> editBirthday(
  BuildContext context,
  WidgetRef ref,
  Person person,
) async {
  final now = ref.read(peopleNowProvider);
  final existing = person.birthday;
  final controller = ref.read(peopleControllerProvider.notifier);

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

  await controller.updatePerson(
    id: person.id,
    birthday: Birthday(
      month: picked.month,
      day: picked.day,
      // The picker always yields a year. Keeping whichever one was already
      // known matters more than the one the picker defaulted to: a contact
      // synced without a year must not silently acquire an invented age.
      year: existing != null && !existing.hasYear ? null : picked.year,
    ),
  );
}

/// Name, nickname, colour and glyph — the things that make a row recognisable.
Future<void> showIdentitySheet(
  BuildContext context,
  WidgetRef ref,
  Person person,
) => _sheet<void>(
  context,
  title: 'Name and look',
  builder: (sheetContext) => _IdentityForm(person: person),
);

class _IdentityForm extends ConsumerStatefulWidget {
  const _IdentityForm({required this.person});

  final Person person;

  @override
  ConsumerState<_IdentityForm> createState() => _IdentityFormState();
}

class _IdentityFormState extends ConsumerState<_IdentityForm> {
  late final TextEditingController _name = TextEditingController(
    text: widget.person.name,
  );
  late final TextEditingController _nickname = TextEditingController(
    text: widget.person.nickname ?? '',
  );
  late int _colorValue = widget.person.colorValue;
  late String? _emoji = widget.person.emoji;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _nickname.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _saving) return;
    setState(() => _saving = true);

    final nickname = _nickname.text.trim();
    final ok = await ref
        .read(peopleControllerProvider.notifier)
        .updatePerson(
          id: widget.person.id,
          name: name,
          colorValue: _colorValue,
          emoji: _emoji,
          clearEmoji: _emoji == null,
          nickname: nickname.isEmpty ? null : nickname,
          clearNickname: nickname.isEmpty,
        );
    if (!mounted) return;
    if (!ok) {
      setState(() => _saving = false);
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final name = _name.text.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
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
                key: const ValueKey('person-name'),
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name'),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ],
        ),
        const SizedBox(height: LuqaSpacing.md),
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
        const SizedBox(height: LuqaSpacing.xl),
        SizedBox(
          height: 52,
          width: double.infinity,
          child: FilledButton(
            key: const ValueKey('person-save'),
            onPressed: name.isEmpty || _saving ? null : _save,
            child: const Text('Save changes'),
          ),
        ),
      ],
    );
  }
}

/// One choice in a sheet: a word, and a tick when it is the current answer.
class _SheetRow extends StatelessWidget {
  const _SheetRow({
    required this.valueKey,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final Key valueKey;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      key: valueKey,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.md),
        child: Row(
          children: [
            Expanded(child: Text(label, style: theme.textTheme.bodyLarge)),
            if (selected)
              Icon(
                Icons.check_rounded,
                size: 20,
                color: theme.colorScheme.onSurface,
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

/// How a cadence reads on a row: "Every 2 months", or that there is none.
String describeCadenceSetting(int? days) =>
    days == null ? 'No rhythm set' : 'Every ${describeCadence(days)}';

/// How a birthday reads on a row.
String describeBirthdaySetting(Birthday? birthday) =>
    birthday == null ? 'Not on file' : formatBirthday(birthday);

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
