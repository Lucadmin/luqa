import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/luqa_form_sheet.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/application/money_controller.dart';
import 'package:luqa/features/money/data/money_repository.dart';
import 'package:luqa/features/money/domain/money_models.dart';
import 'package:luqa/features/money/presentation/widgets/identity_picker.dart';
import 'package:luqa/features/money/presentation/widgets/person_avatar.dart';

/// Naming a set of people: the flat, the friend group, a trip.
///
/// A group only ever pre-selects people on a bill — balances stay strictly per
/// person, so nothing here can change what anybody owes. That is why removing
/// somebody from a group is not a destructive action and is not confirmed.
Future<void> showGroupEditorSheet(
  BuildContext context,
  WidgetRef ref, {
  required MoneyOverview overview,
  PersonGroup? group,
}) {
  return showLuqaFormSheet<void>(
    context,
    builder: (context) => _GroupEditorSheet(overview: overview, group: group),
  );
}

class _GroupEditorSheet extends ConsumerStatefulWidget {
  const _GroupEditorSheet({required this.overview, required this.group});

  final MoneyOverview overview;
  final PersonGroup? group;

  @override
  ConsumerState<_GroupEditorSheet> createState() => _GroupEditorSheetState();
}

class _GroupEditorSheetState extends ConsumerState<_GroupEditorSheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.group?.name ?? '',
  );
  late final int _initialColor =
      widget.group?.colorValue ?? identitySpectrum.first;
  late int _colorValue = _initialColor;
  late final String _initialEmoji = widget.group?.emoji ?? '👥';
  late String? _emoji = _initialEmoji;
  late Set<String> _memberIds = {...?widget.group?.memberIds};
  bool _saving = false;
  String? _error;

  bool get _isEdit => widget.group != null;

  bool get _dirty {
    final members = {...?widget.group?.memberIds};
    return _name.text != (widget.group?.name ?? '') ||
        _colorValue != _initialColor ||
        _emoji != _initialEmoji ||
        _memberIds.length != members.length ||
        !_memberIds.containsAll(members);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });

    final controller = ref.read(moneyControllerProvider.notifier);
    final existing = widget.group;
    final ok = existing == null
        ? await controller.addGroup(
                GroupWrite(
                  name: name,
                  colorValue: _colorValue,
                  emoji: _emoji,
                  memberIds: _memberIds.toList(),
                ),
              ) !=
              null
        : await controller.updateGroup(
            id: existing.id,
            name: name,
            colorValue: _colorValue,
            emoji: _emoji,
            clearEmoji: _emoji == null,
            memberIds: _memberIds.toList(),
          );

    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = ref.read(moneyControllerProvider).error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = _name.text.trim();
    final people = [
      for (final balance in widget.overview.people)
        if (!balance.person.archived || _memberIds.contains(balance.id))
          balance.person,
    ];

    final label = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return LuqaFormSheet(
      title: _isEdit ? 'Edit group' : 'New group',
      actionLabel: _isEdit ? 'Save changes' : 'Create group',
      onAction: name.isEmpty ? null : _save,
      isDirty: _dirty,
      isBusy: _saving,
      error: _error,
      child: AbsorbPointer(
        absorbing: _saving,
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
                  child: TextField(
                    controller: _name,
                    autofocus: !_isEdit,
                    textCapitalization: TextCapitalization.words,
                    inputFormatters: [LengthLimitingTextInputFormatter(60)],
                    decoration: const InputDecoration(
                      labelText: 'Name',
                      hintText: 'The flat, Lisbon trip…',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            const SizedBox(height: LuqaSpacing.xl),
            Text('Colour', style: label),
            const SizedBox(height: LuqaSpacing.sm),
            IdentityColorPicker(
              selected: _colorValue,
              onChanged: (value) => setState(() => _colorValue = value),
            ),
            const SizedBox(height: LuqaSpacing.lg),
            Text('Glyph', style: label),
            const SizedBox(height: LuqaSpacing.sm),
            IdentityEmojiPicker(
              selected: _emoji,
              onChanged: (value) => setState(() => _emoji = value),
            ),
            const SizedBox(height: LuqaSpacing.xl),
            Text('Members', style: label),
            const SizedBox(height: LuqaSpacing.sm),
            if (people.isEmpty)
              Text(
                'Add people first, then group them.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              for (final person in people)
                CheckboxListTile(
                  value: _memberIds.contains(person.id),
                  onChanged: (checked) => setState(() {
                    if (checked ?? false) {
                      _memberIds = {..._memberIds, person.id};
                    } else {
                      _memberIds = {..._memberIds}..remove(person.id);
                    }
                  }),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(person.name),
                  secondary: PersonAvatar(
                    name: person.name,
                    colorValue: person.colorValue,
                    emoji: person.emoji,
                    size: 32,
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
