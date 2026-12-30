import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:luqa/design_system/luqa_section_header.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/application/money_controller.dart';
import 'package:luqa/features/money/presentation/money_formatters.dart';
import 'package:luqa/features/money/presentation/widgets/person_avatar.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/application/shared_time_provider.dart';
import 'package:luqa/features/people/domain/calendar_days.dart';
import 'package:luqa/features/people/domain/people_math.dart';
import 'package:luqa/features/people/domain/person.dart';
import 'package:luqa/features/people/presentation/connections_screen.dart';
import 'package:luqa/features/people/presentation/people_screen.dart'
    show describeSince;
import 'package:luqa/features/people/presentation/widgets/city_picker_sheet.dart';
import 'package:luqa/features/people/presentation/widgets/note_sheet.dart';
import 'package:luqa/features/people/presentation/widgets/person_field_sheets.dart';

/// One person: who they are, then what there is to remember about them.
///
/// The money ledger stays where it is and is linked to rather than reproduced:
/// this screen is the relationship, and a balance is one fact about it.
///
/// It is also the only place a person is edited. There used to be an "Edit"
/// button here opening a sheet that held four fields while notes, gifts,
/// cities and closeness were edited on the page itself — two surfaces, one
/// person, and no way to tell which one owned what. Now every fact is changed
/// on the row that shows it.
///
/// Ordered by how often each part is read: what matters today, what was
/// written down, and only then the facts that rarely change.
class PersonScreen extends ConsumerStatefulWidget {
  const PersonScreen({required this.personId, super.key});

  final String personId;

  @override
  ConsumerState<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends ConsumerState<PersonScreen> {
  final _identityKey = GlobalKey();
  double _identityHeight = double.infinity;

  /// The app bar takes over the name only once the page has scrolled its own
  /// copy of it away, so it is never on screen twice.
  bool _nameGone = false;

  bool _onScroll(ScrollNotification notification) {
    // The gift field scrolls too, and is not the page.
    if (notification.depth != 0) return false;
    final gone = notification.metrics.pixels >= _identityHeight;
    if (gone != _nameGone) setState(() => _nameGone = gone);
    return false;
  }

  /// Read between frames, never while scrolling: by then the lazy list may be
  /// in the middle of letting the block go.
  void _measureIdentity() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _identityKey.currentContext?.findRenderObject();
      if (box is RenderBox && box.hasSize) _identityHeight = box.size.height;
    });
  }

  @override
  Widget build(BuildContext context) {
    _measureIdentity();
    final state = ref.watch(peopleControllerProvider);
    final person = state.byId(widget.personId);

    if (person == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(LuqaSpacing.xl),
            child: Text(
              state.loaded
                  ? 'This person is no longer on your list.'
                  : 'Loading…',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
        ),
      );
    }

    final now = ref.watch(peopleNowProvider);
    final controller = ref.read(peopleControllerProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: _nameGone ? Text(person.displayName) : null,
        actions: [
          PopupMenuButton<String>(
            key: const ValueKey('person-menu'),
            tooltip: 'Person options',
            onSelected: (action) => switch (action) {
              'archive' => controller.setArchived(
                person.id,
                archived: !person.archived,
              ),
              _ => _confirmDelete(person),
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                key: const ValueKey('person-archive'),
                value: 'archive',
                child: Text(person.archived ? 'Unarchive' : 'Archive'),
              ),
              PopupMenuItem(
                key: const ValueKey('person-delete'),
                value: 'delete',
                child: Text(
                  'Delete',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ),
        ],
      ),
      body: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: ListView(
          key: const ValueKey('person-scroll'),
          padding: EdgeInsets.fromLTRB(
            LuqaSpacing.lg,
            0,
            LuqaSpacing.lg,
            LuqaSpacing.section + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            _Identity(key: _identityKey, person: person),
            const SizedBox(height: LuqaSpacing.lg),
            _Now(
              person: person,
              now: now,
              lastSeen: ref.watch(lastSeenProvider)(person),
              onSeenToday: () => _seenToday(person, now),
              onBirthday: () => editBirthday(context, ref, person),
              onLastSeen: () => showLastSeenSheet(context, ref, person),
            ),
            // Only when there is one, and then near the top: it is the other
            // thing that is true right now.
            _Balance(personId: person.id),
            const SizedBox(height: LuqaSpacing.lg),
            _Notes(person: person),
            const SizedBox(height: LuqaSpacing.lg),
            _Gifts(person: person),
            const SizedBox(height: LuqaSpacing.lg),
            PersonConnectionsSection(person: person),
            const SizedBox(height: LuqaSpacing.lg),
            _Facts(person: person),
            _Together(person: person, now: now),
            const SizedBox(height: LuqaSpacing.lg),
            _Details(person: person),
          ],
        ),
      ),
    );
  }

  /// One tap, so one tap takes it back.
  Future<void> _seenToday(Person person, DateTime now) async {
    final controller = ref.read(peopleControllerProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    final before = person.lastSeenAt;
    final ok = await controller.markSeen(person.id, now);
    if (!mounted) return;
    if (!ok) {
      _sayWhy();
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Marked as seen today'),
          persist: false,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => controller.setLastSeen(person.id, before),
          ),
        ),
      );
  }

  /// The controller keeps the reason for the roster; somebody standing on
  /// this page has to be told here.
  void _sayWhy() {
    final error = ref.read(peopleControllerProvider).error;
    if (error == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(error)));
  }

  /// Deleting takes the money history with it, so it asks. Archiving does not,
  /// which is why it is the one that happens without a dialog.
  Future<void> _confirmDelete(Person person) async {
    final controller = ref.read(peopleControllerProvider.notifier);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${person.displayName}?'),
        content: const Text(
          'Their notes, gift ideas and cities go too. Archiving keeps the '
          'record and takes them out of every list.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const ValueKey('person-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(
              'Delete',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await controller.deletePerson(person.id);
    if (!mounted) return;
    // Leaving a page after a delete that did not happen reads as one that did.
    if (ok) {
      context.pop();
    } else {
      _sayWhy();
    }
  }
}

/// Who they are, and the way to change it: the block that shows the name is
/// the block that renames them.
class _Identity extends ConsumerWidget {
  const _Identity({required this.person, super.key});

  final Person person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final nickname = person.nickname?.trim() ?? '';
    // The contact-book name still shows when a nickname is doing the talking,
    // so the page is recognisable against a phone's contacts.
    final about = [
      if (nickname.isNotEmpty) person.name,
      ?person.primaryPlace?.shortLocation,
    ];

    return InkWell(
      key: const ValueKey('person-identity'),
      onTap: () => showIdentitySheet(context, person),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.sm),
        child: Row(
          children: [
            PersonAvatar(
              name: person.name,
              colorValue: person.colorValue,
              emoji: person.emoji,
              size: 56,
              dimmed: person.archived,
            ),
            const SizedBox(width: LuqaSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      person.displayName,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  if (about.isNotEmpty) ...[
                    const SizedBox(height: LuqaSpacing.xxs),
                    // One per line: a long name and a city side by side is a
                    // sentence nobody can scan.
                    for (final line in about)
                      Text(
                        line,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: muted,
                        ),
                      ),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 20, color: muted),
          ],
        ),
      ),
    );
  }
}

/// The one line about now — the birthday when it is close, otherwise how long
/// it has been — and the one thing most often done about it.
class _Now extends StatelessWidget {
  const _Now({
    required this.person,
    required this.now,
    required this.lastSeen,
    required this.onSeenToday,
    required this.onBirthday,
    required this.onLastSeen,
  });

  final Person person;
  final DateTime now;

  /// The newest of the typed date, a tagged block of time, and a shared bill.
  final DateTime? lastSeen;

  final VoidCallback onSeenToday;
  final VoidCallback onBirthday;
  final VoidCallback onLastSeen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final birthday = person.birthday;
    final days = birthday?.daysUntil(now);
    final seen = lastSeen;
    final since = seen == null ? null : calendarDaysBetween(seen, now);

    final (key, line) = switch ((days, since)) {
      (final int days, _) when days <= 30 => (
        'person-focus-birthday',
        [
          days == 0 ? 'Birthday today' : 'Birthday ${describeCountdown(days)}',
          if (birthday!.ageOnNext(now) case final age?) 'turns $age',
        ].join(', '),
      ),
      (_, final int since) => (
        'person-focus-seen',
        'Last seen ${describeSince(since)}',
      ),
      (final int days, _) => (
        'person-focus-birthday',
        'Birthday ${describeCountdown(days)}',
      ),
      _ => ('person-focus-none', 'No catch-up recorded'),
    };

    return SizedBox(
      width: double.infinity,
      // Wraps, so large text puts the button under the line rather than
      // squeezing the line into a column beside it.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: LuqaSpacing.md,
        runSpacing: LuqaSpacing.sm,
        children: [
          // The line is also the way to change what it says, so correcting it
          // does not mean scrolling down to the row that states it.
          InkWell(
            key: ValueKey(key),
            onTap: key == 'person-focus-birthday' ? onBirthday : onLastSeen,
            borderRadius: BorderRadius.circular(LuqaRadii.compact),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Align(
                widthFactor: 1,
                heightFactor: 1,
                alignment: Alignment.centerLeft,
                child: Text(line, style: theme.textTheme.titleMedium),
              ),
            ),
          ),
          if (since == null || since > 0)
            // Outlined: it is offered on every visit, and must not outweigh
            // who the page is about.
            OutlinedButton.icon(
              key: const ValueKey('person-seen-today'),
              onPressed: onSeenToday,
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('Seen today'),
            ),
        ],
      ),
    );
  }
}

/// The facts that decide how this person shows up everywhere else, each edited
/// on the row that states it.
///
/// Last seen is the one that matters most. It used to be a button that could
/// only say "today", which meant a catch-up remembered on the way home was
/// unrecordable — the commonest way to use the feature at all.
class _Facts extends ConsumerWidget {
  const _Facts({required this.person});

  final Person person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(peopleNowProvider);
    final seen = ref.watch(lastSeenProvider)(person);
    final controller = ref.read(peopleControllerProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const LuqaSectionHeader('About'),
        _FactRow(
          key: const ValueKey('person-last-seen'),
          label: 'Last seen',
          value: seen == null ? 'Not recorded' : _describeSeen(seen, now),
          onTap: () => showLastSeenSheet(context, ref, person),
        ),
        _FactRow(
          key: const ValueKey('person-birthday-row'),
          label: 'Birthday',
          value: describeBirthdaySetting(person.birthday),
          onTap: () => editBirthday(context, ref, person),
        ),
        _FactRow(
          key: const ValueKey('person-cadence-row'),
          label: 'Stay in touch',
          value: describeCadenceSetting(person.cadenceDays),
          onTap: () => showCadenceSheet(context, ref, person),
        ),
        _FactRow(
          key: const ValueKey('person-closeness-row'),
          label: 'Closeness',
          value: person.closeness?.label ?? 'Not placed',
          onTap: () => showClosenessSheet(context, ref, person),
        ),
        for (final place in person.places)
          _FactRow(
            key: ValueKey('place-${place.id}'),
            label: place.label,
            value: place.shortLocation,
            // Which one is the main one only means something with two.
            mark: place.isPrimary && person.places.length > 1
                ? Icons.location_on_rounded
                : null,
            trailing: IconButton(
              tooltip: 'Remove place',
              onPressed: () => controller.removePlace(person.id, place.id),
              icon: const Icon(Icons.close_rounded),
            ),
          ),
        _FactRow(
          key: const ValueKey('person-add-place'),
          label: person.places.isEmpty ? 'City' : '',
          value: 'Add a city',
          onTap: () => showCityPickerSheet(context, person),
        ),
      ],
    );
  }

  /// "Today", or elapsed time in the words somebody would use for it.
  String _describeSeen(DateTime seen, DateTime now) {
    final elapsed = describeElapsed(calendarDaysBetween(seen, now));
    // The same words the roster uses, starting a row rather than a sentence.
    return elapsed[0].toUpperCase() + elapsed.substring(1);
  }
}

/// A label, its current answer, and — when tapping changes it — the fact.
class _FactRow extends StatelessWidget {
  const _FactRow({
    required this.label,
    required this.value,
    this.onTap,
    this.mark,
    this.trailing,
    super.key,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;

  /// A small sign after the value.
  final IconData? mark;

  /// In place of the chevron.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    // Beside each other while there is room, the label above once large text
    // would leave the value a column two words wide.
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final name = Text(
      label,
      style: theme.textTheme.bodyMedium?.copyWith(color: muted),
    );
    final answer = Text.rich(
      TextSpan(
        text: value,
        children: [
          if (mark != null)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(left: LuqaSpacing.xs),
                child: Icon(
                  mark,
                  size: 16,
                  color: muted,
                  semanticLabel: 'main city',
                ),
              ),
            ),
        ],
      ),
      style: theme.textTheme.bodyLarge,
    );

    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.xs),
          child: Row(
            children: [
              if (!stacked) SizedBox(width: 120, child: name),
              Expanded(
                child: stacked
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [if (label.isNotEmpty) name, answer],
                      )
                    : answer,
              ),
              ?trailing,
              if (trailing == null && onTap != null)
                Icon(Icons.chevron_right_rounded, size: 20, color: muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// One row, only when there is actually a balance. A settled friend does not
/// need a line of money on their page.
class _Balance extends ConsumerWidget {
  const _Balance({required this.personId});

  final String personId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(moneyControllerProvider).overview;
    final balance = overview?.balanceOf(personId);
    if (overview == null || balance == null || balance.balanceCents == 0) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);
    final owed = balance.balanceCents > 0;

    return InkWell(
      key: const ValueKey('person-balance'),
      onTap: () => context.push('/money/people/$personId'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Text(
                owed ? 'Owes you' : 'You owe',
                style: theme.textTheme.bodyLarge,
              ),
            ),
            Text(
              formatMoney(balance.balanceCents.abs(), overview.currency),
              style: theme.textTheme.bodyLarge?.copyWith(
                color: owed ? palette.credit : palette.debit,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: LuqaSpacing.sm),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

/// The time actually spent together, from the timeline.
///
/// The point of tagging a block of time is that this list builds itself. It
/// only appears once there is something in it, because an empty "Together" on
/// every contact would be a reproach rather than a record.
class _Together extends ConsumerWidget {
  const _Together({required this.person, required this.now});

  final Person person;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final entries = ref.watch(sharedEntriesProvider)(person.id);
    if (entries.isEmpty) return const SizedBox.shrink();

    final thisYear = entries.where((entry) => entry.start.year == now.year);
    final hours = thisYear.fold<Duration>(
      Duration.zero,
      (total, entry) => total + entry.duration,
    );

    return Padding(
      padding: const EdgeInsets.only(top: LuqaSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LuqaSectionHeader(
            'Together',
            detail: hours > Duration.zero
                ? '${_hours(hours)} in ${now.year}'
                : null,
          ),
          // A handful, newest first. The whole history belongs on the
          // timeline, which is where it already is.
          for (final entry in entries.take(6))
            Padding(
              key: ValueKey('together-${entry.id}'),
              padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      entry.description.trim().isEmpty
                          ? 'Untitled'
                          : entry.description.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                  const SizedBox(width: LuqaSpacing.md),
                  Text(
                    _day(entry.start),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _hours(Duration total) {
    final hours = total.inMinutes / 60;
    return hours < 10
        ? '${hours.toStringAsFixed(1)} hours'
        : '${hours.round()} hours';
  }

  String _day(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}.'
      '${value.month.toString().padLeft(2, '0')}.';
}

class _Notes extends ConsumerWidget {
  const _Notes({required this.person});

  final Person person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final controller = ref.read(peopleControllerProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // On the heading, so writing something down does not mean scrolling
        // past everything already written.
        LuqaSectionHeader(
          'Notes',
          actionLabel: 'Add note',
          onAction: () => showNoteSheet(context, person.id),
        ),
        for (final note in person.orderedNotes)
          Padding(
            key: ValueKey('note-${note.id}'),
            padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: LuqaSpacing.md),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          if (note.pinned)
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  right: LuqaSpacing.sm,
                                ),
                                child: Icon(
                                  Icons.push_pin_rounded,
                                  size: 15,
                                  color: theme.colorScheme.onSurfaceVariant,
                                  semanticLabel: 'Pinned',
                                ),
                              ),
                            ),
                          TextSpan(text: note.body),
                        ],
                      ),
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Note options',
                  onSelected: (action) => switch (action) {
                    'pin' => controller.setNotePinned(
                      person.id,
                      noteId: note.id,
                      pinned: !note.pinned,
                    ),
                    _ => controller.removeNote(person.id, note.id),
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'pin',
                      child: Text(note.pinned ? 'Unpin' : 'Pin to top'),
                    ),
                    PopupMenuItem(
                      value: 'remove',
                      child: Text(
                        'Remove',
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Gifts extends ConsumerStatefulWidget {
  const _Gifts({required this.person});

  final Person person;

  @override
  ConsumerState<_Gifts> createState() => _GiftsState();
}

class _GiftsState extends ConsumerState<_Gifts>
    with AutomaticKeepAliveClientMixin {
  final _controller = TextEditingController();

  /// The page is a lazy list, which throws away what scrolls far enough off.
  /// Something half written must not go with it.
  @override
  bool get wantKeepAlive => _controller.text.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _controller.addListener(updateKeepAlive);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final idea = _controller.text.trim();
    if (idea.isEmpty) return;
    final ok = await ref
        .read(peopleControllerProvider.notifier)
        .addGift(widget.person.id, idea: idea);
    if (!mounted) return;
    if (ok) _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final controller = ref.read(peopleControllerProvider.notifier);
    final gifts = widget.person.gifts;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const LuqaSectionHeader('Gift ideas'),
        for (final gift in gifts)
          Row(
            key: ValueKey('gift-${gift.id}'),
            children: [
              Checkbox(
                value: gift.isGiven,
                onChanged: (given) => controller.setGiftGiven(
                  widget.person.id,
                  giftId: gift.id,
                  givenAt: given == true ? DateTime.now() : null,
                ),
              ),
              Expanded(
                child: Text(
                  gift.idea,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    // Given ideas stay on the list — the second job of a gift
                    // list is not giving the same book twice — but they stop
                    // reading as plans.
                    color: gift.isGiven
                        ? theme.colorScheme.onSurfaceVariant
                        : null,
                    decoration: gift.isGiven
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Remove idea',
                onPressed: () =>
                    controller.removeGift(widget.person.id, gift.id),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        const SizedBox(height: LuqaSpacing.xs),
        TextField(
          key: const ValueKey('person-gift-field'),
          controller: _controller,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText: 'Add a gift idea',
            suffixIcon: IconButton(
              key: const ValueKey('person-gift-add'),
              tooltip: 'Save idea',
              onPressed: _add,
              icon: const Icon(Icons.arrow_upward_rounded),
            ),
          ),
          onSubmitted: (_) => _add(),
        ),
      ],
    );
  }
}

/// Only what this screen cannot change. A phone number comes from the contact
/// book and a Google link is a state, not a setting.
class _Details extends StatelessWidget {
  const _Details({required this.person});

  final Person person;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const LuqaSectionHeader('Details'),
        for (final channel in person.channels)
          _FactRow(
            label: channel.label ?? _channelName(channel.kind),
            value: channel.value,
          ),
        _FactRow(
          label: 'Google Contacts',
          // Said plainly either way: whether a row is linked decides what a
          // future sync is allowed to touch, and guessing is worse than
          // knowing.
          value: person.isLinkedToGoogle ? 'Linked' : 'Not linked',
        ),
      ],
    );
  }

  String _channelName(ChannelKind kind) => switch (kind) {
    ChannelKind.phone => 'Phone',
    ChannelKind.email => 'Email',
    ChannelKind.handle => 'Handle',
  };
}
