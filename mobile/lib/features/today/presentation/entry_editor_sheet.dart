import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/luqa_form_sheet.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/presentation/widgets/capture_selections.dart';
import 'package:luqa/features/today/presentation/today_formatters.dart';

/// What the sheet hands back. `delete` is the only outcome that is not a save.
class EntryEdit {
  const EntryEdit({
    required this.description,
    required this.categoryId,
    required this.start,
    required this.end,
    this.personIds = const [],
    this.delete = false,
  });

  const EntryEdit.deleted()
    : description = '',
      categoryId = null,
      start = null,
      end = null,
      personIds = const [],
      delete = true;

  final String description;
  final String? categoryId;
  final DateTime? start;
  final DateTime? end;

  /// Who was there, complete. The write replaces the tags wholesale.
  final List<String> personIds;

  final bool delete;
}

Future<EntryEdit?> showEntryEditorSheet(
  BuildContext context, {
  required String title,
  required String description,
  required String? categoryId,
  required DateTime start,
  required DateTime end,
  required bool canDelete,
  List<String> personIds = const [],
}) {
  return showLuqaFormSheet<EntryEdit>(
    context,
    builder: (context) => _EntryEditorSheet(
      title: title,
      description: description,
      categoryId: categoryId,
      start: start,
      end: end,
      canDelete: canDelete,
      personIds: personIds,
    ),
  );
}

class _EntryEditorSheet extends ConsumerStatefulWidget {
  const _EntryEditorSheet({
    required this.title,
    required this.description,
    required this.categoryId,
    required this.start,
    required this.end,
    required this.canDelete,
    required this.personIds,
  });

  final String title;
  final String description;
  final String? categoryId;
  final DateTime start;
  final DateTime end;
  final bool canDelete;
  final List<String> personIds;

  @override
  ConsumerState<_EntryEditorSheet> createState() => _EntryEditorSheetState();
}

class _EntryEditorSheetState extends ConsumerState<_EntryEditorSheet> {
  late final TextEditingController _description = TextEditingController(
    text: widget.description,
  );
  late DateTime _start = widget.start;
  late DateTime _end = widget.end;
  late String? _categoryId = widget.categoryId;
  late List<String> _personIds = [...widget.personIds];

  @override
  void initState() {
    super.initState();
    // The sheet has to know about typing to ask before discarding it.
    _description.addListener(_redraw);
  }

  void _redraw() => setState(() {});

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  Duration get _duration => _end.difference(_start);

  /// Whether closing now would lose something.
  bool get _isDirty =>
      _description.text != widget.description ||
      _categoryId != widget.categoryId ||
      !setEquals(_personIds.toSet(), widget.personIds.toSet()) ||
      _start != widget.start ||
      _end != widget.end;

  Future<void> _pickTime({required bool isStart}) async {
    final current = isStart ? _start : _end;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
      helpText: isStart ? 'Start time' : 'End time',
    );
    if (!mounted || picked == null) return;

    setState(() {
      if (isStart) {
        final length = _duration;
        _start = DateTime(
          _start.year,
          _start.month,
          _start.day,
          picked.hour,
          picked.minute,
        );
        // Moving the start drags the block rather than stretching it, which
        // is what "I started later than I thought" almost always means.
        _end = _start.add(length);
      } else {
        var next = DateTime(
          _start.year,
          _start.month,
          _start.day,
          picked.hour,
          picked.minute,
        );
        // An end at or before the start reads as the small hours of the
        // following day, the way a late session actually runs.
        // By the calendar: 24 hours on from 08:00 is 09:00 the night the
        // clocks go forward.
        if (!next.isAfter(_start)) {
          next = DateTime(
            _start.year,
            _start.month,
            _start.day + 1,
            picked.hour,
            picked.minute,
          );
        }
        _end = next;
      }
    });
  }

  void _save() {
    Navigator.of(context).pop(
      EntryEdit(
        description: _description.text.trim(),
        categoryId: _categoryId,
        start: _start,
        end: _end,
        personIds: _personIds,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final categories = ref.watch(timelineControllerProvider).categories;
    final nextDay = nextDays(_start, _end).trim();

    return LuqaFormSheet(
      title: widget.title,
      actionLabel: widget.canDelete ? 'Save changes' : 'Add entry',
      onAction: _duration > Duration.zero ? _save : null,
      isDirty: _isDirty,
      secondary: widget.canDelete
          ? IconButton(
              tooltip: 'Delete entry',
              onPressed: () =>
                  Navigator.of(context).pop(const EntryEdit.deleted()),
              icon: const Icon(Icons.delete_outline_rounded),
            )
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('editor-description'),
            controller: _description,
            autofocus: widget.description.isEmpty,
            maxLength: 500,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'What did you do?',
              counterText: '',
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: LuqaSpacing.md),
          CaptureSelections(
            keyPrefix: 'editor',
            categories: categories,
            categoryId: _categoryId,
            personIds: _personIds,
            onCategoryChanged: (id) => setState(() => _categoryId = id),
            onPeopleChanged: (ids) => setState(() => _personIds = ids),
          ),
          const SizedBox(height: LuqaSpacing.md),
          Row(
            children: [
              Expanded(
                child: _FieldRow(
                  label: 'Start',
                  value: clock(_start),
                  onTap: () => _pickTime(isStart: true),
                ),
              ),
              const SizedBox(width: LuqaSpacing.md),
              Expanded(
                child: _FieldRow(
                  label: 'End',
                  value: clock(_end),
                  hint: nextDay.isEmpty ? null : nextDay,
                  onTap: () => _pickTime(isStart: false),
                ),
              ),
            ],
          ),
          const SizedBox(height: LuqaSpacing.sm),
          Center(
            child: Text(
              compactDuration(_duration),
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldRow extends StatelessWidget {
  const _FieldRow({
    required this.label,
    required this.value,
    required this.onTap,
    this.hint,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  final String? hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: '$label $value${hint == null ? '' : ' $hint'}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(LuqaRadii.compact),
        child: InputDecorator(
          decoration: InputDecoration(labelText: label),
          // Right beside the time it qualifies, and under it at large text.
          child: Wrap(
            spacing: LuqaSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                value,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (hint != null) Text(hint!, style: theme.textTheme.labelLarge),
            ],
          ),
        ),
      ),
    );
  }
}
