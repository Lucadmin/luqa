import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/domain/category.dart';
import 'package:luqa/features/today/presentation/category_picker_sheet.dart';
import 'package:luqa/features/today/presentation/person_picker_sheet.dart';

/// The same explicit selections in docked capture and the full entry editor.
/// Pickers own temporary choices; only a confirmed result changes this form.
class CaptureSelections extends ConsumerWidget {
  const CaptureSelections({
    required this.categories,
    required this.categoryId,
    required this.personIds,
    required this.onCategoryChanged,
    required this.onPeopleChanged,
    required this.keyPrefix,
    super.key,
  });

  final List<Category> categories;
  final String? categoryId;
  final List<String> personIds;
  final ValueChanged<String?> onCategoryChanged;
  final ValueChanged<List<String>> onPeopleChanged;
  final String keyPrefix;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people = ref.watch(peopleControllerProvider).people;
    final names = {for (final person in people) person.id: person.displayName};
    final entries = ref.watch(timelineControllerProvider).entries;
    final counts = <String, int>{};
    final latest = <String, DateTime>{};
    for (final entry in entries) {
      final id = entry.categoryId;
      if (id == null) continue;
      counts[id] = (counts[id] ?? 0) + 1;
      if (latest[id] == null || entry.start.isAfter(latest[id]!)) {
        latest[id] = entry.start;
      }
    }
    final frequent =
        categories
            .where(
              (category) =>
                  !category.archived && counts.containsKey(category.id),
            )
            .toList()
          ..sort((a, b) {
            final frequency = counts[b.id]!.compareTo(counts[a.id]!);
            if (frequency != 0) return frequency;
            final recency = latest[b.id]!.compareTo(latest[a.id]!);
            return recency != 0 ? recency : a.name.compareTo(b.name);
          });
    Category? selected;
    for (final category in categories) {
      if (category.id == categoryId) selected = category;
    }
    Future<void> pickCategory() async {
      FocusManager.instance.primaryFocus?.unfocus();
      final result = await showCategoryPickerSheet(
        context,
        selectedId: categoryId,
      );
      if (result != null) onCategoryChanged(result.categoryId);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SelectionRow(
          key: ValueKey('$keyPrefix-category'),
          label: 'Category',
          value: selected?.name ?? 'No category',
          icon: Icons.label_outline_rounded,
          onTap: pickCategory,
        ),
        if (frequent.isNotEmpty)
          // One line however large the text is: a second would push who was
          // there under the keyboard.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: LuqaSpacing.sm,
              children: [
                for (final category in frequent.take(3))
                  TextButton(
                    key: ValueKey(
                      '$keyPrefix-category-shortcut-${category.id}',
                    ),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      foregroundColor: Theme.of(context).colorScheme.onSurface,
                      backgroundColor: category.id == categoryId
                          ? LuqaPalette.of(context).raised
                          : null,
                    ),
                    onPressed: () => onCategoryChanged(category.id),
                    child: Text(category.name),
                  ),
              ],
            ),
          ),
        _SelectionRow(
          key: ValueKey('$keyPrefix-people'),
          label: 'With',
          value: personIds.isEmpty ? 'Add people' : 'Edit people',
          icon: Icons.group_outlined,
          onTap: () async {
            FocusManager.instance.primaryFocus?.unfocus();
            final result = await showPersonPickerSheet(
              context,
              selectedIds: personIds,
            );
            if (result != null) onPeopleChanged(result);
          },
        ),
        if (personIds.isNotEmpty)
          Wrap(
            spacing: LuqaSpacing.sm,
            runSpacing: LuqaSpacing.xs,
            children: [
              for (final id in personIds)
                InputChip(
                  key: ValueKey('$keyPrefix-remove-person-$id'),
                  label: Text(names[id] ?? 'Someone'),
                  deleteButtonTooltipMessage: 'Remove ${names[id] ?? 'person'}',
                  onDeleted: () => onPeopleChanged([
                    for (final chosen in personIds)
                      if (chosen != id) chosen,
                  ]),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  visualDensity: VisualDensity.standard,
                ),
            ],
          ),
      ],
    );
  }
}

class _SelectionRow extends StatelessWidget {
  const _SelectionRow({
    required this.label,
    required this.value,
    required this.icon,
    required this.onTap,
    super.key,
  });
  final String label;
  final String value;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: '$label: $value',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(LuqaRadii.control),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.sm),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (MediaQuery.textScalerOf(context).scale(14) > 20) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            icon,
                            size: 20,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: LuqaSpacing.sm),
                          Expanded(
                            child: Text(
                              label,
                              style: theme.textTheme.labelLarge,
                            ),
                          ),
                          const Icon(Icons.expand_more_rounded, size: 20),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(
                          left: 28,
                          top: LuqaSpacing.xs,
                        ),
                        child: Text(value, style: theme.textTheme.bodyMedium),
                      ),
                    ],
                  );
                }
                return Row(
                  children: [
                    Icon(
                      icon,
                      size: 20,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: LuqaSpacing.sm),
                    Text(label, style: theme.textTheme.labelLarge),
                    const SizedBox(width: LuqaSpacing.md),
                    Expanded(
                      child: Text(
                        value,
                        textAlign: TextAlign.end,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: LuqaSpacing.xs),
                    const Icon(Icons.expand_more_rounded, size: 20),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
