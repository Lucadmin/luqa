import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:luqa/design_system/luqa_section_header.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/domain/people_math.dart';
import 'package:luqa/features/people/presentation/widgets/person_row.dart';

/// The birthday year, as its own route.
///
/// The route stays for deep links and for anything that pushed it before the
/// People tab grew lenses; the content is the same widget the tab shows.
class BirthdaysScreen extends StatelessWidget {
  const BirthdaysScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Birthdays')),
    body: const BirthdaysView(),
  );
}

/// The birthday year, from here forward.
///
/// Ordered by how soon rather than by calendar month, because the question is
/// always "what is next", never "who was born in March". The month headings
/// are there to break the list up, not to sort it.
class BirthdaysView extends ConsumerWidget {
  const BirthdaysView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(peopleNowProvider);
    final people = ref.watch(peopleControllerProvider).listed;
    // A full year ahead: every birthday there is, each one exactly once.
    final birthdays = upcomingBirthdays(people, now, within: 366);
    final withoutBirthday = [
      for (final person in people)
        if (person.birthday == null) person,
    ];

    if (birthdays.isEmpty && withoutBirthday.isEmpty) return const _Empty();

    // Already in order of how soon, so a change of month starts a group.
    final months = <List<UpcomingBirthday>>[];
    for (final birthday in birthdays) {
      if (months.isEmpty ||
          months.last.first.date.month != birthday.date.month) {
        months.add([]);
      }
      months.last.add(birthday);
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(
        LuqaSpacing.lg,
        0,
        LuqaSpacing.lg,
        LuqaSpacing.section + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        if (birthdays.isEmpty)
          Text(
            'No birthdays recorded yet.',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        for (final month in months) ...[
          LuqaSectionHeader(_monthNames[month.first.date.month - 1]),
          ...dividedRows([
            for (final birthday in month)
              PersonRow(
                key: ValueKey('birthday-${birthday.person.id}'),
                person: birthday.person,
                detail: _detail(birthday),
                trailing: _DayMark(date: birthday.date),
                onTap: () => context.push('/people/${birthday.person.id}'),
              ),
          ]),
        ],
        if (withoutBirthday.isNotEmpty) ...[
          const SizedBox(height: LuqaSpacing.xl),
          const LuqaSectionHeader('No birthday on file'),
          ...dividedRows([
            for (final person in withoutBirthday)
              PersonRow(
                key: ValueKey('no-birthday-${person.id}'),
                person: person,
                onTap: () => context.push('/people/${person.id}'),
              ),
          ]),
        ],
      ],
    );
  }

  String _detail(UpcomingBirthday birthday) {
    final age = birthday.turningAge;
    return [
      describeCountdown(birthday.daysAway),
      if (age != null) 'turns $age',
    ].join(' · ');
  }
}

const _monthNames = [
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

/// The day of the month, in tabular figures so a column of them lines up.
class _DayMark extends StatelessWidget {
  const _DayMark({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      date.day.toString().padLeft(2, '0'),
      style: theme.textTheme.titleMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(LuqaSpacing.xl),
        child: Text(
          'Nobody on your list yet.',
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
