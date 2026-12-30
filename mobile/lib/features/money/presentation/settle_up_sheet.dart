import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/luqa_form_sheet.dart';
import 'package:luqa/design_system/luqa_segments.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/application/money_controller.dart';
import 'package:luqa/features/money/data/money_repository.dart';
import 'package:luqa/features/money/domain/money_models.dart';
import 'package:luqa/features/money/presentation/money_formatters.dart';
import 'package:luqa/features/money/presentation/widgets/money_date_picker.dart';

/// Clearing a debt.
///
/// Opens with the whole balance filled in and the direction already decided,
/// because settling up in full is what almost every payback is. Typing a
/// smaller number is the exception, and it is one keystroke away.
Future<void> showSettleUpSheet(
  BuildContext context,
  WidgetRef ref, {
  required Person person,
  required int balanceCents,
  required String currency,
}) {
  ref.invalidate(moneyNowProvider);
  return showLuqaFormSheet<void>(
    context,
    builder: (context) => _SettleUpSheet(
      person: person,
      balanceCents: balanceCents,
      currency: currency,
    ),
  );
}

class _SettleUpSheet extends ConsumerStatefulWidget {
  const _SettleUpSheet({
    required this.person,
    required this.balanceCents,
    required this.currency,
  });

  final Person person;
  final int balanceCents;
  final String currency;

  @override
  ConsumerState<_SettleUpSheet> createState() => _SettleUpSheetState();
}

class _SettleUpSheetState extends ConsumerState<_SettleUpSheet> {
  late final String _fullAmount = (widget.balanceCents.abs() / 100)
      .toStringAsFixed(2);
  late final TextEditingController _amount = TextEditingController(
    text: _fullAmount,
  );
  late final TextEditingController _notes = TextEditingController();

  /// Positive balance means they owe the user, so the money comes to them.
  late final SettlementDirection _owedDirection = widget.balanceCents > 0
      ? SettlementDirection.toMe
      : SettlementDirection.fromMe;
  late SettlementDirection _direction = _owedDirection;

  late final String _today = moneyDateKey(ref.read(moneyNowProvider));
  late String _dateKey = _today;
  bool _saving = false;
  String? _error;

  int get _amountCents => parseAmountToCents(_amount.text) ?? 0;

  bool get _dirty =>
      _amount.text != _fullAmount ||
      _notes.text.isNotEmpty ||
      _direction != _owedDirection ||
      _dateKey != _today;

  @override
  void initState() {
    super.initState();
    // Pinned as the sheet opens, not when the date is first asked for.
    _dateKey = _today;
  }

  @override
  void dispose() {
    _amount.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_amountCents <= 0 || _amountCents > maxAmountCents || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final ok = await ref
        .read(moneyControllerProvider.notifier)
        .settleUp(
          SettlementWrite(
            personId: widget.person.id,
            amountCents: _amountCents,
            direction: _direction,
            dateKey: _dateKey,
            notes: _notes.text.trim(),
          ),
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

  Future<void> _pickDate() async {
    final picked = await pickMoneyDate(
      context,
      dateKey: _dateKey,
      now: ref.read(moneyNowProvider),
    );
    if (picked != null && mounted) setState(() => _dateKey = picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = widget.person.name;
    final outstanding = widget.balanceCents.abs();
    final now = ref.watch(moneyNowProvider);
    // What would still be open afterwards, with the sign the balance has. Money
    // going the other way from the debt adds to it rather than paying it off.
    final after = _direction == SettlementDirection.toMe
        ? widget.balanceCents - _amountCents
        : widget.balanceCents + _amountCents;
    final remaining = after * widget.balanceCents.sign;

    return LuqaFormSheet(
      title: 'Settle up with $name',
      actionLabel: 'Record payback',
      onAction: _amountCents > 0 && _amountCents <= maxAmountCents
          ? _save
          : null,
      isDirty: _dirty,
      isBusy: _saving,
      error: _error,
      child: AbsorbPointer(
        absorbing: _saving,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  currencySymbol(widget.currency).trim(),
                  style: theme.textTheme.headlineLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: LuqaSpacing.sm),
                Expanded(
                  child: TextField(
                    key: const ValueKey('settle-amount'),
                    controller: _amount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')),
                    ],
                    style: theme.textTheme.displaySmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    decoration: const InputDecoration(
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      isDense: true,
                      hintText: '0',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            const SizedBox(height: LuqaSpacing.sm),
            Text(
              _amountCents <= 0
                  ? '${formatMoney(outstanding, widget.currency)} outstanding'
                  : _amountCents > maxAmountCents
                  ? 'That is more than ${formatMoney(maxAmountCents, widget.currency, compact: true)}, the most it can be.'
                  : remaining > 0
                  ? 'Leaves ${formatMoney(remaining, widget.currency)} outstanding'
                  : remaining == 0
                  ? 'Clears the balance'
                  : 'Overshoots by ${formatMoney(-remaining, widget.currency)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: LuqaSpacing.xl),
            LuqaSegments<SettlementDirection>(
              segments: [
                LuqaSegment(
                  value: SettlementDirection.toMe,
                  label: '$name paid me',
                ),
                const LuqaSegment(
                  value: SettlementDirection.fromMe,
                  label: 'I paid them',
                ),
              ],
              selected: _direction,
              onChanged: (direction) => setState(() => _direction = direction),
            ),
            const SizedBox(height: LuqaSpacing.lg),
            TextField(
              controller: _notes,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [LengthLimitingTextInputFormatter(500)],
              decoration: const InputDecoration(
                labelText: 'Note',
                hintText: 'Cash, bank transfer…',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: LuqaSpacing.xs),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _pickDate,
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: theme.colorScheme.onSurfaceVariant,
                ),
                icon: const Icon(Icons.calendar_today_rounded, size: 18),
                label: Text(moneyDayLabel(context, _dateKey, now)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
