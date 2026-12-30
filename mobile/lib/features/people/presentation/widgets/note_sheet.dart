import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/luqa_form_sheet.dart';
import 'package:luqa/features/people/application/people_controller.dart';

/// Writing something down about somebody.
///
/// A sheet rather than a field on the page: what is half written is asked
/// about before it goes, and a save that fails says so where the words still
/// are.
Future<void> showNoteSheet(BuildContext context, String personId) =>
    showLuqaFormSheet<void>(
      context,
      builder: (context) => _NoteSheet(personId: personId),
    );

class _NoteSheet extends ConsumerStatefulWidget {
  const _NoteSheet({required this.personId});

  final String personId;

  @override
  ConsumerState<_NoteSheet> createState() => _NoteSheetState();
}

class _NoteSheetState extends ConsumerState<_NoteSheet> {
  final _body = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final body = _body.text.trim();
    if (body.isEmpty || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final ok = await ref
        .read(peopleControllerProvider.notifier)
        .addNote(widget.personId, body: body);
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
  Widget build(BuildContext context) {
    final written = _body.text.trim().isNotEmpty;

    return LuqaFormSheet(
      title: 'Add a note',
      actionLabel: 'Save note',
      onAction: written ? _save : null,
      isDirty: written,
      isBusy: _saving,
      error: _error,
      child: TextField(
        key: const ValueKey('person-note-field'),
        controller: _body,
        autofocus: true,
        minLines: 3,
        maxLines: 8,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          hintText: 'Allergies, names, what they are up to',
        ),
        onChanged: (_) => setState(() {}),
      ),
    );
  }
}
