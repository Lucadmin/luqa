import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:luqa/app/top_level_header.dart';
import 'package:luqa/design_system/luqa_section_header.dart';
import 'package:luqa/design_system/luqa_segments.dart';
import 'package:luqa/design_system/luqa_sync_status.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/presentation/widgets/identity_picker.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/application/shared_time_provider.dart';
import 'package:luqa/features/people/data/people_repository.dart';
import 'package:luqa/features/people/domain/calendar_days.dart';
import 'package:luqa/features/people/domain/people_math.dart';
import 'package:luqa/features/people/domain/person.dart';
import 'package:luqa/features/people/presentation/birthdays_screen.dart';
import 'package:luqa/features/people/presentation/connections_screen.dart';
import 'package:luqa/features/people/presentation/person_editor_sheet.dart';
import 'package:luqa/features/people/presentation/places_screen.dart';
import 'package:luqa/features/people/presentation/widgets/person_row.dart';

/// The People tab.
///
/// The reason to open this tab is almost always a name, so the roster is the
/// working surface and search is the real verb — permanently on screen rather
/// than behind a magnifier, because a tab whose verb is hidden reads as a tab
/// with nothing to do. Above the list, and only when there is something to
/// say, is who is about to need attention.
///
/// Birthdays, cities and the relationship graph are **lenses on the same
/// roster**, not destinations. They were three pushed screens behind three
/// header icons, which made one tab feel like four half-features and left the
/// owner navigating between them to answer one question about one person.
class PeopleScreen extends ConsumerStatefulWidget {
  const PeopleScreen({super.key});

  @override
  ConsumerState<PeopleScreen> createState() => _PeopleScreenState();
}

/// The four ways of looking at one roster.
///
/// Short words on purpose: four lenses have to fit across a phone at once, or
/// the fourth one is a feature nobody finds.
enum PeopleLens {
  everyone('All'),
  birthdays('Birthdays'),
  places('Places'),
  circle('Circle');

  const PeopleLens(this.label);

  final String label;
}

class _PeopleScreenState extends ConsumerState<PeopleScreen> {
  final _searchController = TextEditingController();
  String _query = '';
  PeopleLens _lens = PeopleLens.everyone;

  /// The lenses looked through so far. Kept once opened, so coming back to the
  /// graph finds it panned, zoomed and arranged the way it was left rather
  /// than dealt again — and not opened before, so nobody pays for a map they
  /// never look at.
  final Set<PeopleLens> _opened = {PeopleLens.everyone};

  /// A second tap on a slow phone is impatience, not a second person.
  bool _adding = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _selectLens(PeopleLens lens) {
    if (lens == _lens) return;
    setState(() {
      _lens = lens;
      _opened.add(lens);
      // A query typed against the roster means nothing under the graph, and
      // coming back to a list that is still filtered by a forgotten word is
      // how a roster looks broken.
      _searchController.clear();
      _query = '';
    });
  }

  /// The header's way in: the editor, holding whatever was being searched for.
  Future<void> _add() =>
      _addWith(() => showPersonEditorSheet(context, name: _query.trim()));

  /// Creates somebody from what was typed into the search field and opens
  /// them, which is the whole flow for "the person I am looking for is not in
  /// here yet".
  Future<void> _addTyped() => _addWith(
    () => ref
        .read(peopleControllerProvider.notifier)
        .addPerson(PersonWrite(name: _query.trim(), colorValue: _nextColour())),
  );

  Future<void> _addWith(Future<Person?> Function() create) async {
    if (_adding) return;
    _adding = true;
    try {
      final person = await create();
      if (person == null || !mounted) return;
      setState(() {
        _searchController.clear();
        _query = '';
      });
      // Straight onto their page: a name on its own is a complete person, and
      // everything else is worth adding only where it is worth adding.
      context.push('/people/${person.id}');
    } finally {
      _adding = false;
    }
  }

  /// Walks the identity spectrum rather than starting everyone off blue, so a
  /// roster built by quick-add still reads as a set of distinguishable people.
  int _nextColour() {
    final people = ref.read(peopleControllerProvider).people;
    return identitySpectrum[people.length % identitySpectrum.length];
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(peopleControllerProvider);
    final controller = ref.read(peopleControllerProvider.notifier);

    if (state.isLoading && !state.loaded) {
      return const SafeArea(child: _PeopleSkeleton());
    }

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          LuqaTopLevelHeader(
            primary: Text(
              'People',
              style: Theme.of(context).textTheme.headlineLarge,
            ),
            status: state.isRefreshing
                ? LuqaSyncStatus(
                    pendingWrites: 0,
                    isRefreshing: true,
                    onRetry: controller.refresh,
                    controlKey: const ValueKey('people-refreshing'),
                  )
                : null,
            contextualActions: [
              IconButton(
                key: const ValueKey('people-add'),
                tooltip: 'Add person',
                onPressed: _add,
                icon: const Icon(Icons.person_add_alt_1_outlined),
              ),
            ],
          ),
          const SizedBox(height: LuqaSpacing.md),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: LuqaSpacing.lg),
            child: _Lenses(selected: _lens, onSelect: _selectLens),
          ),
          const SizedBox(height: LuqaSpacing.sm),
          Expanded(
            child: IndexedStack(
              index: _lens.index,
              sizing: StackFit.expand,
              children: [
                for (final lens in PeopleLens.values)
                  if (!_opened.contains(lens))
                    const SizedBox.shrink()
                  else
                    // Out of sight, a lens neither animates nor holds on to
                    // the keyboard.
                    TickerMode(
                      enabled: lens == _lens,
                      child: ExcludeFocus(
                        excluding: lens != _lens,
                        child: switch (lens) {
                          PeopleLens.everyone => _Roster(
                            state: state,
                            query: _query,
                            searchController: _searchController,
                            onQueryChanged: (value) =>
                                setState(() => _query = value),
                            onAddTyped: _addTyped,
                            onRefresh: controller.refresh,
                          ),
                          PeopleLens.birthdays => const BirthdaysView(),
                          PeopleLens.places => const PlacesView(),
                          PeopleLens.circle => const ConnectionsView(),
                        },
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Lenses extends StatelessWidget {
  const _Lenses({required this.selected, required this.onSelect});

  final PeopleLens selected;
  final ValueChanged<PeopleLens> onSelect;

  @override
  Widget build(BuildContext context) => LuqaSegments<PeopleLens>.from(
    key: const ValueKey('people-lenses'),
    values: PeopleLens.values,
    labelOf: (lens) => lens.label,
    selected: selected,
    onChanged: onSelect,
  );
}

/// The roster lens: find somebody, and see who needs attention.
class _Roster extends ConsumerWidget {
  const _Roster({
    required this.state,
    required this.query,
    required this.searchController,
    required this.onQueryChanged,
    required this.onAddTyped,
    required this.onRefresh,
  });

  final PeopleState state;
  final String query;
  final TextEditingController searchController;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onAddTyped;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(peopleNowProvider);
    final controller = ref.read(peopleControllerProvider.notifier);
    final searching = query.trim().isNotEmpty;
    final matches = _matching(state.listed, query);
    final lastSeen = ref.watch(lastSeenProvider);
    final coming = searching
        ? const <PeopleFocus>[]
        : ref.watch(comingUpProvider);

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: CustomScrollView(
        key: const ValueKey('people-roster'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: LuqaSpacing.lg),
            sliver: SliverList.list(
              children: [
                const SizedBox(height: LuqaSpacing.xs),
                _SearchField(
                  controller: searchController,
                  onChanged: onQueryChanged,
                ),
                if (state.error != null) ...[
                  const SizedBox(height: LuqaSpacing.md),
                  _InlineError(
                    message: state.error!,
                    onRetry: controller.refresh,
                  ),
                ],
                // Gone the moment there is a query: while somebody is looking
                // for a name, whose birthday is next is not the answer.
                if (coming.isNotEmpty) ...[
                  const SizedBox(height: LuqaSpacing.md),
                  const LuqaSectionHeader('Coming up'),
                  ...dividedRows([
                    for (final item in coming) _comingRow(context, item),
                  ]),
                ],
                const SizedBox(height: LuqaSpacing.md),
                LuqaSectionHeader(
                  searching ? 'Matches' : 'Everyone',
                  detail: '${matches.length}',
                ),
              ],
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: LuqaSpacing.lg),
            sliver: SliverList.separated(
              itemCount: matches.length,
              separatorBuilder: (context, index) => const Divider(height: 1),
              itemBuilder: (context, index) => PersonRow(
                key: ValueKey('person-${matches[index].id}'),
                person: matches[index],
                detail: _supportingLine(
                  matches[index],
                  lastSeen(matches[index]),
                  now,
                ),
                onTap: () => context.push('/people/${matches[index].id}'),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: LuqaSpacing.lg),
            sliver: SliverList.list(
              children: [
                // Typed a name nobody answers to? That is the commonest reason
                // to be adding somebody, so the search itself offers it.
                if (searching)
                  _AddTypedRow(name: query.trim(), onTap: onAddTyped),
                if (matches.isEmpty && !searching)
                  Padding(
                    padding: const EdgeInsets.only(top: LuqaSpacing.sm),
                    child: Text(
                      'Nobody yet. Add someone, or split a bill with them.',
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.only(
              bottom:
                  LuqaSpacing.section + MediaQuery.paddingOf(context).bottom,
            ),
            sliver: const SliverToBoxAdapter(child: SizedBox.shrink()),
          ),
        ],
      ),
    );
  }

  Widget _comingRow(BuildContext context, PeopleFocus item) {
    final (key, person, reason) = switch (item) {
      BirthdayFocus(:final birthday) => (
        'coming-birthday-${birthday.person.id}',
        birthday.person,
        [
          birthday.isToday
              ? 'birthday today'
              : 'birthday ${describeCountdown(birthday.daysAway)}',
          if (birthday.turningAge != null) 'turns ${birthday.turningAge}',
        ].join(' · '),
      ),
      ReconnectFocus(:final contact) => (
        'overdue-${contact.person.id}',
        contact.person,
        describeOverdue(contact.daysSince, contact.cadenceDays),
      ),
      QuietFocus() => throw StateError('nobody to show'),
    };
    return PersonRow(
      key: ValueKey(key),
      person: person,
      detail: reason,
      onTap: () => context.push('/people/${person.id}'),
    );
  }
}

/// "Add “Ida”", shaped like the rows around it.
///
/// A filled button here would make the tab look like a CRM; a row that says
/// what it will do — with the typed name in it — reads as part of the list.
class _AddTypedRow extends StatelessWidget {
  const _AddTypedRow({required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);

    return InkWell(
      key: const ValueKey('people-add-typed'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.md),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: palette.raised,
                shape: BoxShape.circle,
                border: Border.all(color: palette.border),
              ),
              // The same 40 as a PersonAvatar, so the names line up.
              child: SizedBox.square(
                dimension: 40,
                child: Icon(
                  Icons.add_rounded,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: LuqaSpacing.md),
            Expanded(
              child: Text(
                'Add “$name”',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: const ValueKey('people-search-field'),
      controller: controller,
      textInputAction: TextInputAction.search,
      onChanged: onChanged,
      decoration: InputDecoration(
        hintText: 'Search people',
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                key: const ValueKey('people-search-clear'),
                tooltip: 'Clear search',
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
                icon: const Icon(Icons.close_rounded),
              ),
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('Retry')),
      ],
    );
  }
}

class _PeopleSkeleton extends StatelessWidget {
  const _PeopleSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Center(child: CircularProgressIndicator());
  }
}

/// Name, nickname, and city all match, because all three are things somebody
/// might type when they are looking for a person.
List<Person> _matching(List<Person> people, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return people;
  return [
    for (final person in people)
      if (person.name.toLowerCase().contains(needle) ||
          (person.nickname ?? '').toLowerCase().contains(needle) ||
          (person.primaryPlace?.city ?? '').toLowerCase().contains(needle))
        person,
  ];
}

/// The one quiet line under a name: where they are, or else how long it has
/// been. Birthdays have their own group above and their own lens.
String? _supportingLine(Person person, DateTime? seen, DateTime now) {
  final city = person.primaryPlace?.city;
  if (city != null && city.isNotEmpty) return city;
  if (seen == null) return null;
  return 'Seen ${describeSince(calendarDaysBetween(seen, now))}';
}

/// "today", "yesterday", "3 weeks ago".
String describeSince(int days) =>
    days <= 1 ? describeElapsed(days) : '${describeElapsed(days)} ago';

/// "11 months, aiming for 6": how long it has been against how long it was
/// meant to be, with the unit said once when both share it.
String describeOverdue(int daysSince, int cadenceDays) {
  final elapsed = describeElapsed(daysSince);
  var target = describeCadence(cadenceDays);
  if (target == 'month' || target == 'year') target = '1 $target';
  final [count, ...unit] = target.split(' ');
  if (count != '1' && elapsed.endsWith(' ${unit.join(' ')}')) target = count;
  return '$elapsed, aiming for $target';
}

/// A cadence in the words somebody would use for it.
String describeCadence(int days) {
  if (days <= 10) return '$days days';
  if (days <= 25) return '${(days / 7).round()} weeks';
  if (days < 330) {
    final months = (days / 30.44).round();
    return months <= 1 ? 'month' : '$months months';
  }
  final years = (days / 365.25).round();
  return years <= 1 ? 'year' : '$years years';
}
