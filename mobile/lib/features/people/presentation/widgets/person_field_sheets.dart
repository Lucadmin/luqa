import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/luqa_form_sheet.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/presentation/widgets/identity_picker.dart';
import 'package:luqa/features/money/presentation/widgets/person_avatar.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/application/shared_time_provider.dart';
import 'package:luqa/features/people/domain/person.dart';
import 'package:luqa/features/people/presentation/people_screen.dart'
    show describeCadence;
import 'package:luqa/features/people/presentation/person_editor_sheet.dart'
    show birthdayDigits, cadenceOptions, formatBirthday;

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

/// The dates offered without opening a picker.
///
/// Stepped back on the calendar: midnight less 24 hours is 23:00 two days
/// before when the night in between was only 23 hours long.
List<(String, DateTime)> lastSeenChoices(DateTime now) {
  DateTime back(int days) => DateTime(now.year, now.month, now.day - days);
  return [
    ('Today', back(0)),
    ('Yesterday', back(1)),
    ('A week ago', back(7)),
    ('A month ago', back(30)),
  ];
}

/// Where the birthday picker opens.
///
/// Without a year one has to be borrowed, and a 29 February needs one that has
/// that day, or the picker opens on 1 March and OK moves the birthday there.
DateTime birthdayPickerStart(Birthday? existing, DateTime now) {
  if (existing == null) return DateTime(now.year - 30, now.month, now.day);
  var year = existing.year ?? now.year - 30;
  if (existing.year == null && existing.month == 2 && existing.day == 29) {
    year -= year % 4;
  }
  return DateTime(year, existing.month, existing.day);
}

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
        for (final (label, date) in lastSeenChoices(now))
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

/// The birthday: a first one goes straight to the calendar; one on file can
/// be moved, given its missing year, or removed.
Future<void> editBirthday(
  BuildContext context,
  WidgetRef ref,
  Person person,
) async {
  final existing = person.birthday;
  if (existing == null) return _pickBirthday(context, ref, person);

  final controller = ref.read(peopleControllerProvider.notifier);
  final choice = await _sheet<_BirthdayChoice>(
    context,
    title: 'Birthday',
    subtitle: formatBirthday(existing),
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _SheetRow(
          valueKey: const ValueKey('birthday-change'),
          label: 'Change date…',
          onTap: () => Navigator.of(sheetContext).pop(_BirthdayChoice.change),
        ),
        if (!existing.hasYear)
          _SheetRow(
            valueKey: const ValueKey('birthday-add-year'),
            label: 'Add year…',
            onTap: () => Navigator.of(sheetContext).pop(_BirthdayChoice.year),
          ),
        _SheetRow(
          valueKey: const ValueKey('birthday-remove'),
          label: 'Remove birthday',
          onTap: () => Navigator.of(sheetContext).pop(_BirthdayChoice.remove),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;

  switch (choice) {
    case _BirthdayChoice.change:
      await _pickBirthday(context, ref, person);
    case _BirthdayChoice.year:
      await showLuqaFormSheet<void>(
        context,
        builder: (context) => _BirthYearForm(person: person),
      );
    case _BirthdayChoice.remove:
      await controller.updatePerson(id: person.id, clearBirthday: true);
  }
}

enum _BirthdayChoice { change, year, remove }

Future<void> _pickBirthday(
  BuildContext context,
  WidgetRef ref,
  Person person,
) async {
  final now = ref.read(peopleNowProvider);
  final existing = person.birthday;
  final controller = ref.read(peopleControllerProvider.notifier);

  final picked = await showDatePicker(
    context: context,
    initialDate: birthdayPickerStart(existing, now),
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

/// The year of a birthday that arrived without one. Typed, because four digits
/// are quicker than paging a calendar back three decades.
class _BirthYearForm extends ConsumerStatefulWidget {
  const _BirthYearForm({required this.person});

  final Person person;

  @override
  ConsumerState<_BirthYearForm> createState() => _BirthYearFormState();
}

class _BirthYearFormState extends ConsumerState<_BirthYearForm> {
  final _year = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _year.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _year.text.isEmpty) return;
    final now = ref.read(peopleNowProvider);
    final birthday = widget.person.birthday!;
    final year = int.parse(_year.text);
    final date = DateTime(year, birthday.month, birthday.day);
    // A 29 February asked of a common year rolls over into March.
    final problem = year < now.year - 120 || date.isAfter(now)
        ? 'Enter the year they were born.'
        : date.month != birthday.month
        ? 'There was no 29 February in $year.'
        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    final ok = await ref
        .read(peopleControllerProvider.notifier)
        .updatePerson(
          id: widget.person.id,
          birthday: Birthday(
            month: birthday.month,
            day: birthday.day,
            year: year,
          ),
        );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _saving = false;
      _error = ref.read(peopleControllerProvider).error;
    });
  }

  @override
  Widget build(BuildContext context) => LuqaFormSheet(
    title: 'Birth year',
    actionLabel: 'Save year',
    onAction: _year.text.length == 4 ? _save : null,
    isDirty: _year.text.isNotEmpty,
    isBusy: _saving,
    error: _error,
    child: TextField(
      key: const ValueKey('birthday-year'),
      controller: _year,
      autofocus: true,
      keyboardType: TextInputType.number,
      inputFormatters: [birthdayDigits, LengthLimitingTextInputFormatter(4)],
      decoration: InputDecoration(
        labelText: 'Year',
        helperText: 'Born ${formatBirthday(widget.person.birthday!)}',
      ),
      onChanged: (_) => setState(() => _error = null),
      onSubmitted: (_) => _save(),
    ),
  );
}

/// Name, nickname, colour and glyph — the things that make a row recognisable.
Future<void> showIdentitySheet(BuildContext context, Person person) =>
    showLuqaFormSheet<void>(
      context,
      builder: (context) => _IdentityForm(person: person),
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
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _nickname.dispose();
    super.dispose();
  }

  /// Only what was changed here is written. The sheet holds the person as they
  /// were when it opened, and sending all of it back would undo whatever
  /// arrived from another device in the meantime.
  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });

    final before = widget.person;
    final nickname = _nickname.text.trim();
    final renamed = nickname != (before.nickname ?? '').trim();
    final ok = await ref
        .read(peopleControllerProvider.notifier)
        .updatePerson(
          id: before.id,
          name: name == before.name ? null : name,
          colorValue: _colorValue == before.colorValue ? null : _colorValue,
          emoji: _emoji == before.emoji ? null : _emoji,
          clearEmoji: _emoji == null && before.emoji != null,
          nickname: renamed && nickname.isNotEmpty ? nickname : null,
          clearNickname: renamed && nickname.isEmpty,
        );
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _saving = false;
        _error = ref.read(peopleControllerProvider).error;
      });
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final name = _name.text.trim();
    final before = widget.person;

    return LuqaFormSheet(
      title: 'Name and look',
      actionLabel: 'Save changes',
      onAction: name.isEmpty ? null : _save,
      isDirty:
          name != before.name.trim() ||
          _nickname.text.trim() != (before.nickname ?? '').trim() ||
          _colorValue != before.colorValue ||
          _emoji != before.emoji,
      isBusy: _saving,
      error: _error,
      child: Column(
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
            onChanged: (_) => setState(() {}),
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
      ),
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
