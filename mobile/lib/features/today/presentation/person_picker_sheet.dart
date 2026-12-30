import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/presentation/widgets/person_avatar.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/domain/person.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';

/// Who was there.
///
/// Multi-select, and it hands back the complete set rather than a diff — the
/// write replaces the tags wholesale, so there is nothing to merge and no
/// separate "remove" to get wrong.
///
/// Returns null when dismissed, which leaves the entry's tags alone.
Future<List<String>?> showPersonPickerSheet(
  BuildContext context, {
  required List<String> selectedIds,
}) {
  return showModalBottomSheet<List<String>>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: 0.76,
        child: _PersonPickerSheet(selectedIds: selectedIds),
      ),
    ),
  );
}

class _PersonPickerSheet extends ConsumerStatefulWidget {
  const _PersonPickerSheet({required this.selectedIds});

  final List<String> selectedIds;

  @override
  ConsumerState<_PersonPickerSheet> createState() => _PersonPickerSheetState();
}

class _PersonPickerSheetState extends ConsumerState<_PersonPickerSheet> {
  final _searchController = TextEditingController();
  late final Set<String> _selected = {...widget.selectedIds};
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final needle = _query.trim().toLowerCase();
    // Only explicit timeline tags establish recency, never a relationship,
    // cadence or an inferred last-seen date on the People side.
    final recent = <String, DateTime>{};
    for (final entry in ref.watch(timelineControllerProvider).entries) {
      for (final id in entry.personIds) {
        if (recent[id] == null || entry.start.isAfter(recent[id]!)) {
          recent[id] = entry.start;
        }
      }
    }
    final people =
        [
          for (final person in ref.watch(peopleControllerProvider).listed)
            if (needle.isEmpty ||
                person.displayName.toLowerCase().contains(needle) ||
                person.name.toLowerCase().contains(needle))
              person,
        ]..sort((a, b) {
          final left = recent[a.id];
          final right = recent[b.id];
          if (left != null && right != null) return right.compareTo(left);
          if (left != null) return -1;
          if (right != null) return 1;
          final order = a.order.compareTo(b.order);
          return order != 0 ? order : a.displayName.compareTo(b.displayName);
        });

    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              LuqaSpacing.lg,
              LuqaSpacing.lg,
              LuqaSpacing.lg,
              LuqaSpacing.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Who was there',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                TextButton(
                  key: const ValueKey('person-picker-done'),
                  onPressed: () => Navigator.of(
                    context,
                  ).pop(_selected.toList(growable: false)),
                  child: const Text('Done'),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: LuqaSpacing.lg),
            child: TextField(
              key: const ValueKey('person-picker-search'),
              controller: _searchController,
              onChanged: (value) => setState(() => _query = value),
              decoration: const InputDecoration(
                hintText: 'Search people',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
          ),
          const SizedBox(height: LuqaSpacing.sm),
          Expanded(
            child: people.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(LuqaSpacing.lg),
                    child: Text(
                      needle.isEmpty
                          ? 'Nobody on your list yet. People get added in the '
                                'People tab, or as you split bills with them.'
                          : 'Nobody by that name.',
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: LuqaSpacing.lg),
                    itemCount: people.length,
                    itemBuilder: (context, index) => _PersonOption(
                      person: people[index],
                      selected: _selected.contains(people[index].id),
                      onToggle: () => setState(() {
                        final id = people[index].id;
                        if (!_selected.remove(id)) _selected.add(id);
                      }),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _PersonOption extends StatelessWidget {
  const _PersonOption({
    required this.person,
    required this.selected,
    required this.onToggle,
  });

  final Person person;
  final bool selected;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return InkWell(
      key: ValueKey('person-option-${person.id}'),
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: LuqaSpacing.lg,
          vertical: LuqaSpacing.sm,
        ),
        child: Row(
          children: [
            PersonAvatar(
              name: person.name,
              colorValue: person.colorValue,
              emoji: person.emoji,
              size: 36,
            ),
            const SizedBox(width: LuqaSpacing.md),
            Expanded(
              child: Text(
                person.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyLarge,
              ),
            ),
            // A checkbox rather than a tint: selection has to be readable to
            // somebody who cannot tell the identity colours apart.
            Checkbox(value: selected, onChanged: (_) => onToggle()),
          ],
        ),
      ),
    );
  }
}
