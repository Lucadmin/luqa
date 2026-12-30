import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/application/money_controller.dart';
import 'package:luqa/features/money/domain/money_models.dart';
import 'package:luqa/features/money/presentation/money_formatters.dart';
import 'package:luqa/design_system/luqa_form_sheet.dart';

/// What a payback in a history says: which way the money went, and the note if
/// one was typed. An entry without a note arrives titled with its direction.
({String title, String? note}) paybackWords(LedgerItem item) {
  final title = item.direction == SettlementDirection.toMe
      ? 'Paid you back'
      : 'You paid them';
  final own = item.title == 'Paid you back' || item.title == 'You paid them';
  return (title: title, note: own ? null : item.title);
}

/// One recorded payback, and the way to take it back.
///
/// Nothing is typed here, so it is an ordinary sheet; deleting asks first,
/// like deleting a bill.
Future<void> showPaybackSheet(
  BuildContext context, {
  required Person person,
  required LedgerItem item,
  required String currency,
}) => showLuqaFormSheet<void>(
  context,
  builder: (context) =>
      _PaybackSheet(person: person, item: item, currency: currency),
);

class _PaybackSheet extends ConsumerStatefulWidget {
  const _PaybackSheet({
    required this.person,
    required this.item,
    required this.currency,
  });

  final Person person;
  final LedgerItem item;
  final String currency;

  @override
  ConsumerState<_PaybackSheet> createState() => _PaybackSheetState();
}

class _PaybackSheetState extends ConsumerState<_PaybackSheet> {
  bool _deleting = false;
  String? _error;

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this payback?'),
        content: const Text('The balance moves back.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _deleting = true;
      _error = null;
    });
    final ok = await ref
        .read(moneyControllerProvider.notifier)
        .deleteSettlement(widget.item.id);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _deleting = false;
        _error = ref.read(moneyControllerProvider).error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item = widget.item;
    final name = widget.person.name;
    final words = paybackWords(item);
    final now = ref.watch(moneyNowProvider);
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return PopScope(
      canPop: !_deleting,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          LuqaSpacing.lg,
          LuqaSpacing.md,
          LuqaSpacing.xs,
          LuqaSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text('Payback', style: theme.textTheme.titleLarge),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: _deleting
                      ? null
                      : () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: LuqaSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: LuqaSpacing.sm),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      formatMoney(item.shareCents, widget.currency),
                      style: theme.textTheme.displaySmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(height: LuqaSpacing.sm),
                  Text(
                    item.direction == SettlementDirection.toMe
                        ? '$name paid you'
                        : 'You paid $name',
                    style: theme.textTheme.bodyLarge,
                  ),
                  Text(moneyDayLabel(context, item.dateKey, now), style: quiet),
                  if (words.note case final note?) ...[
                    const SizedBox(height: LuqaSpacing.sm),
                    Text(note, style: theme.textTheme.bodyLarge),
                  ],
                  const SizedBox(height: LuqaSpacing.xl),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: LuqaSpacing.sm),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _error!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: _deleting ? null : _delete,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Delete payback'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
