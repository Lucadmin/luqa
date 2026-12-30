import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:luqa/app/top_level_header.dart';
import 'package:luqa/design_system/luqa_sync_status.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/presentation/widgets/identity_picker.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/data/people_repository.dart';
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
/// with nothing to do.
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

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _selectLens(PeopleLens lens) {
    if (lens == _lens) return;
    setState(() {
      _lens = lens;
      // A query typed against the roster means nothing under the graph, and
      // coming back to a list that is still filtered by a forgotten word is
      // how a roster looks broken.
      _searchController.clear();
      _query = '';
    });
  }

  /// Creates somebody from what was typed into the search field and opens
  /// them, which is the whole flow for "the person I am looking for is not in
  /// here yet". With nothing typed it opens the editor instead.
  Future<void> _add() async {
    final typed = _query.trim();
    final controller = ref.read(peopleControllerProvider.notifier);

    final person = typed.isEmpty
        ? await showPersonEditorSheet(context, ref)
        : await controller.addPerson(
            PersonWrite(name: typed, colorValue: _nextColour()),
          );
    if (person == null || !mounted) return;

    setState(() {
      _searchController.clear();
      _query = '';
    });
    if (!mounted) return;
    // Straight onto their page: a name on its own is a complete person, and
    // everything else is worth adding only where it is worth adding.
    context.push('/people/${person.id}');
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
          ),
          const SizedBox(height: LuqaSpacing.lg),
          _LensBar(selected: _lens, onSelect: _selectLens),
          Expanded(
            child: switch (_lens) {
              PeopleLens.everyone => _Roster(
                state: state,
                query: _query,
                searchController: _searchController,
                onQueryChanged: (value) => setState(() => _query = value),
                onAdd: _add,
                onRefresh: controller.refresh,
              ),
              PeopleLens.birthdays => const BirthdaysView(),
              PeopleLens.places => const PlacesView(),
              PeopleLens.circle => const ConnectionsView(),
            },
          ),
        ],
      ),
    );
  }
}

/// The lens switcher: words with a rule under the chosen one.
///
/// Deliberately not tabs with icons, and not a filled segmented control. Both
/// would put more weight on the switch than on what it switches between.
class _LensBar extends StatelessWidget {
  const _LensBar({required this.selected, required this.onSelect});

  final PeopleLens selected;
  final ValueChanged<PeopleLens> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: LuqaSpacing.lg),
        child: Row(
          children: [
            for (final lens in PeopleLens.values)
              InkWell(
                key: ValueKey('people-lens-${lens.name}'),
                onTap: () => onSelect(lens),
                child: Padding(
                  padding: const EdgeInsets.only(right: LuqaSpacing.lg),
                  // The rule under the chosen word is a border on the word
                  // itself, so it is exactly as wide as the label and needs no
                  // width of its own inside a row that scrolls.
                  child: AnimatedContainer(
                    duration: LuqaMotion.state,
                    curve: LuqaMotion.curve,
                    padding: const EdgeInsets.symmetric(
                      vertical: LuqaSpacing.md,
                    ),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          width: 2,
                          color: lens == selected
                              ? theme.colorScheme.onSurface
                              : Colors.transparent,
                        ),
                      ),
                    ),
                    child: Text(
                      lens.label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: lens == selected
                            ? theme.colorScheme.onSurface
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The roster lens: who needs attention, then everybody.
class _Roster extends ConsumerWidget {
  const _Roster({
    required this.state,
    required this.query,
    required this.searchController,
    required this.onQueryChanged,
    required this.onAdd,
    required this.onRefresh,
  });

  final PeopleState state;
  final String query;
  final TextEditingController searchController;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onAdd;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(peopleNowProvider);
    final controller = ref.read(peopleControllerProvider.notifier);
    final searching = query.trim().isNotEmpty;
    final matches = _matching(state.listed, query);
    final overdue = ref.watch(overdueContactsProvider);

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
                // The focal line steps aside the moment there is a query:
                // while somebody is looking for a name, whose birthday is next
                // is not the answer to anything.
                if (!searching) ...[
                  const SizedBox(height: LuqaSpacing.xl),
                  _Headline(
                    focus: ref.watch(peopleFocusProvider),
                    onOpen: (id) => context.push('/people/$id'),
                  ),
                ],
                const SizedBox(height: LuqaSpacing.lg),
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
                if (!searching && overdue.isNotEmpty) ...[
                  const SizedBox(height: LuqaSpacing.section),
                  const _SectionHeading(title: 'Been a while'),
                  for (final contact in overdue.take(3))
                    PersonRow(
                      key: ValueKey('overdue-${contact.person.id}'),
                      person: contact.person,
                      detail:
                          '${describeElapsed(contact.daysSince)} · '
                          'aiming for every '
                          '${describeCadence(contact.cadenceDays)}',
                      onTap: () => context.push('/people/${contact.person.id}'),
                    ),
                ],
                const SizedBox(height: LuqaSpacing.section),
                _SectionHeading(
                  title: searching ? 'Matches' : 'Everyone',
                  trailing: '${matches.length}',
                ),
                // Adding is the first row of the roster rather than a button
                // under it: it is how a contact book grows, and it was
                // previously below thirty-eight people.
                if (!searching) _AddPersonRow(query: '', onTap: onAdd),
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
                detail: _supportingLine(matches[index], now),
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
                if (searching) _AddPersonRow(query: query.trim(), onTap: onAdd),
                if (matches.isEmpty && !searching)
                  Padding(
                    padding: const EdgeInsets.only(top: LuqaSpacing.lg),
                    child: Text(
                      'Nobody yet. People arrive as you split bills with them, '
                      'and the rest of the record fills in when it is worth '
                      'writing down.',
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
}

/// The row that adds somebody, shaped like the rows around it.
///
/// A filled button here would make the tab look like a CRM; a row that says
/// what it will do — with the typed name in it — reads as part of the list.
class _AddPersonRow extends StatelessWidget {
  const _AddPersonRow({required this.query, required this.onTap});

  /// The name to offer, or empty for the plain "add someone" case.
  final String query;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);

    return InkWell(
      key: const ValueKey('people-add'),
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
              // The same 40 as a PersonAvatar, so the names below line up.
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
                query.isEmpty ? 'Add someone' : 'Add “$query”',
                maxLines: 1,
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

/// The one line under the title, and the only thing on the screen at display
/// size.
class _Headline extends StatelessWidget {
  const _Headline({required this.focus, required this.onOpen});

  final PeopleFocus focus;
  final void Function(String personId) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    return switch (focus) {
      BirthdayFocus(:final birthday) => _FocusBlock(
        label: birthday.isToday ? 'Birthday today' : 'Next birthday',
        title: birthday.person.displayName,
        // Colour never carries this on its own; the words say what it is.
        supporting: [
          describeCountdown(birthday.daysAway),
          if (birthday.turningAge != null) 'turns ${birthday.turningAge}',
        ].join(' · '),
        onTap: () => onOpen(birthday.person.id),
        valueKey: const ValueKey('people-focus-birthday'),
      ),
      ReconnectFocus(:final contact) => _FocusBlock(
        label: 'Been longest',
        title: contact.person.displayName,
        supporting: '${describeElapsed(contact.daysSince)} since you saw them',
        onTap: () => onOpen(contact.person.id),
        valueKey: const ValueKey('people-focus-reconnect'),
      ),
      // Nothing is due and nobody is overdue, which is a perfectly good state
      // for a contact book. It says so plainly rather than inventing a metric.
      QuietFocus(:final peopleCount) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        key: const ValueKey('people-focus-quiet'),
        children: [
          Text(
            peopleCount == 0 ? 'Nobody yet' : 'Nothing coming up',
            style: theme.textTheme.displaySmall,
          ),
          const SizedBox(height: LuqaSpacing.sm),
          Text(
            peopleCount == 0
                ? 'Add the people you actually keep up with.'
                : 'No birthdays in the next month, nobody overdue.',
            style: theme.textTheme.bodyLarge?.copyWith(color: muted),
          ),
        ],
      ),
    };
  }
}

class _FocusBlock extends StatelessWidget {
  const _FocusBlock({
    required this.label,
    required this.title,
    required this.supporting,
    required this.onTap,
    required this.valueKey,
  });

  final String label;
  final String title;
  final String supporting;
  final VoidCallback onTap;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    return InkWell(
      key: valueKey,
      onTap: onTap,
      borderRadius: BorderRadius.circular(LuqaRadii.compact),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(color: muted),
          ),
          const SizedBox(height: LuqaSpacing.sm),
          Text(title, style: theme.textTheme.displaySmall),
          const SizedBox(height: LuqaSpacing.sm),
          Text(
            supporting,
            style: theme.textTheme.bodyLarge?.copyWith(color: muted),
          ),
        ],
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

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: LuqaSpacing.sm),
      child: Row(
        children: [
          Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
          if (trailing != null)
            Text(
              trailing!,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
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

/// The quiet line under a name in the roster: where they are, and a birthday
/// only when it is close enough to matter.
String? _supportingLine(Person person, DateTime now) {
  final parts = <String>[];
  final city = person.primaryPlace?.city;
  if (city != null && city.isNotEmpty) parts.add(city);

  final birthday = person.birthday;
  if (birthday != null) {
    final days = birthday.daysUntil(now);
    if (days <= 30) parts.add('birthday ${describeCountdown(days)}');
  }
  return parts.isEmpty ? null : parts.join(' · ');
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
