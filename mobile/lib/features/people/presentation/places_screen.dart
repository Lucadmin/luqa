import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:luqa/design_system/luqa_section_header.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/application/shared_time_provider.dart';
import 'package:luqa/features/people/domain/calendar_days.dart';
import 'package:luqa/features/people/domain/people_math.dart';
import 'package:luqa/features/people/domain/person.dart';
import 'package:luqa/features/people/presentation/widgets/people_map.dart';
import 'package:luqa/features/people/presentation/widgets/person_row.dart';

/// Who is where, as its own route.
///
/// Kept for deep links; the content is the same widget the People tab shows
/// under its Places lens.
class PlacesScreen extends StatelessWidget {
  const PlacesScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Where everyone is')),
    body: const PlacesView(),
  );
}

/// Who is where.
///
/// Two views of one answer. The list works in a basement and is the better
/// surface for "who is in Hamburg on Thursday"; the map is the better one for
/// "I have never been to Porto, does anyone live near it". The list is the
/// default because it is the one that always works.
class PlacesView extends ConsumerStatefulWidget {
  const PlacesView({super.key});

  @override
  ConsumerState<PlacesView> createState() => _PlacesViewState();
}

class _PlacesViewState extends ConsumerState<PlacesView> {
  bool _mapView = false;

  @override
  void initState() {
    super.initState();
    // Cities are geocoded lazily and this is the screen that needs the points,
    // so it is the screen that asks for them. Failure is silent: an unresolved
    // city still lists, which is most of the value.
    Future.microtask(() async {
      try {
        await ref.read(peopleControllerProvider.notifier).geocodePlaces();
      } on Object {
        // Nothing to tell the user: the list is unaffected.
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = ref.watch(peopleNowProvider);
    final cities = ref.watch(peopleByCityProvider);
    final withoutPlace = [
      for (final person in ref.watch(peopleControllerProvider).listed)
        if (person.places.isEmpty) person,
    ];
    final mappable = [
      for (final city in cities)
        if (city.isMappable) city,
    ];

    // The toggle sits on the content rather than in an app bar, because this
    // view has to work inside the People tab, which has no app bar.
    final toggle = TextButton.icon(
      key: const ValueKey('places-view-toggle'),
      onPressed: () => setState(() => _mapView = !_mapView),
      icon: Icon(
        _mapView ? Icons.format_list_bulleted_rounded : Icons.map_outlined,
        size: 18,
      ),
      label: Text(_mapView ? 'List' : 'Map'),
    );

    if (!_mapView) {
      return _CityList(
        cities: cities,
        withoutPlace: withoutPlace,
        now: now,
        // The same answer the roster and their own page give, so a shared
        // bill or a tagged dinner counts here too.
        lastSeen: ref.watch(lastSeenProvider),
        theme: theme,
        toggle: toggle,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: LuqaSpacing.xs),
          child: Align(alignment: Alignment.centerRight, child: toggle),
        ),
        Expanded(
          child: _MapView(
            cities: mappable,
            unpinned: cities.length - mappable.length,
          ),
        ),
      ],
    );
  }
}

class _MapView extends StatelessWidget {
  const _MapView({required this.cities, required this.unpinned});

  final List<PeopleInCity> cities;

  /// Cities on file that have no point yet. Said out loud rather than left as
  /// a silently short map.
  final int unpinned;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (cities.isEmpty) {
      return _Message(
        // Distinguishes "nothing to draw" from "the map is broken". Tiles need
        // a connection and points need a geocoder; neither is the user's
        // fault, and the list beside this works regardless.
        title: 'Nothing to pin yet',
        body: unpinned > 0
            ? 'The cities on file have not been placed on the map yet. This '
                  'needs a connection, and the list works without one.'
            : 'Add a city to somebody and they will show up here.',
      );
    }

    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              LuqaSpacing.lg,
              LuqaSpacing.sm,
              LuqaSpacing.lg,
              LuqaSpacing.sm,
            ),
            child: PeopleMap(
              cities: cities,
              onSelect: (city) => _showCity(context, city),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            LuqaSpacing.lg,
            0,
            LuqaSpacing.lg,
            LuqaSpacing.lg + MediaQuery.paddingOf(context).bottom,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  unpinned == 0
                      ? 'Tap a city to see who is there.'
                      : '$unpinned more ${unpinned == 1 ? 'city' : 'cities'} '
                            'not placed yet.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _showCity(BuildContext context, PeopleInCity city) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(
            LuqaSpacing.lg,
            LuqaSpacing.lg,
            LuqaSpacing.lg,
            LuqaSpacing.lg,
          ),
          children: [
            Text(city.label, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: LuqaSpacing.sm),
            for (final person in city.people)
              PersonRow(
                key: ValueKey('map-${city.key}-${person.id}'),
                person: person,
                onTap: () {
                  Navigator.of(context).pop();
                  context.push('/people/${person.id}');
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _CityList extends StatelessWidget {
  const _CityList({
    required this.cities,
    required this.withoutPlace,
    required this.now,
    required this.lastSeen,
    required this.theme,
    required this.toggle,
  });

  final List<PeopleInCity> cities;
  final List<Person> withoutPlace;
  final DateTime now;
  final DateTime? Function(Person) lastSeen;
  final ThemeData theme;

  /// The way to the map, at the end of the first heading.
  final Widget toggle;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        LuqaSpacing.lg,
        0,
        LuqaSpacing.lg,
        LuqaSpacing.section + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        if (cities.isEmpty) ...[
          Align(alignment: Alignment.centerRight, child: toggle),
          Text(
            'No cities on file yet. Add one to a person and they will turn '
            'up here when you are in town.',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        for (final (index, city) in cities.indexed) ...[
          Row(
            children: [
              Expanded(
                child: LuqaSectionHeader(
                  city.label,
                  detail: '${city.people.length}',
                ),
              ),
              if (index == 0) toggle,
            ],
          ),
          ...dividedRows([
            for (final person in city.people)
              PersonRow(
                key: ValueKey('city-${city.key}-${person.id}'),
                person: person,
                detail: _reasonToVisit(lastSeen(person), now),
                onTap: () => context.push('/people/${person.id}'),
              ),
          ]),
          const SizedBox(height: LuqaSpacing.md),
        ],
        if (withoutPlace.isNotEmpty) ...[
          const SizedBox(height: LuqaSpacing.md),
          const LuqaSectionHeader('No city yet'),
          ...dividedRows([
            for (final person in withoutPlace)
              PersonRow(
                key: ValueKey('placeless-${person.id}'),
                person: person,
                onTap: () => context.push('/people/${person.id}'),
              ),
          ]),
        ],
      ],
    );
  }

  /// What makes them worth calling while you are in town: how long it has
  /// been. Somebody you saw last week is not who this screen is for.
  String? _reasonToVisit(DateTime? seen, DateTime now) {
    if (seen == null) return null;
    final days = calendarDaysBetween(seen, now);
    return switch (days) {
      <= 0 => 'You saw them today',
      1 => 'You saw them yesterday',
      _ => '${describeElapsed(days)} since you saw them',
    };
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(LuqaSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: LuqaSpacing.sm),
            Text(
              body,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
