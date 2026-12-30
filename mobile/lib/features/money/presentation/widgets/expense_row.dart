import 'package:flutter/material.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/domain/money_models.dart';
import 'package:luqa/features/money/presentation/money_formatters.dart';
import 'package:luqa/features/money/presentation/widgets/money_layout.dart';

/// One bill in the feed.
///
/// The right-hand number is what the bill did to the user's balances, not the
/// total — the total is context and sits quietly under it. "I paid ninety and
/// I am owed sixty" is two different facts, and the one worth aligning down
/// the edge of the list is the second.
class ExpenseRow extends StatelessWidget {
  const ExpenseRow({
    required this.expense,
    required this.currency,
    required this.nameOf,
    required this.now,
    required this.onTap,
    super.key,
  });

  final Expense expense;
  final String currency;
  final String Function(String personId) nameOf;
  final DateTime now;
  final VoidCallback onTap;

  /// Who fronted it and who it was divided with, in one short line. The words
  /// are what say which way the coloured amount beside it points.
  String get _who {
    final payer = expense.paidByPersonId;
    final others = [
      if (payer != null && expense.myShareCents > 0) 'you',
      for (final share in expense.shares)
        if (share.personId != payer) nameOf(share.personId),
    ];
    if (payer == null) {
      if (expense.shares.isEmpty) return 'Just you';
      final preposition = expense.myShareCents > 0 ? 'with' : 'for';
      return 'You paid · $preposition ${_listed(others)}';
    }
    final paid = '${nameOf(payer)} paid';
    return others.isEmpty ? paid : '$paid · with ${_listed(others)}';
  }

  String _listed(List<String> names) => names.length <= 3
      ? names.join(', ')
      : '${names.take(2).join(', ')} +${names.length - 2}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);
    final delta = expense.deltaCents;
    final stacked = moneyStacked(context);
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final change = Text(
      delta == 0
          ? '—'
          : formatMoney(delta, currency, signed: true, compact: true),
      semanticsLabel: delta == 0
          ? 'no change to balances'
          : '${delta > 0 ? "you're owed" : 'you owe'} '
                '${formatMoney(delta.abs(), currency, compact: true)}',
      style: theme.textTheme.bodyLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: delta == 0
            ? theme.colorScheme.onSurfaceVariant
            : delta > 0
            ? palette.credit
            : palette.debit,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final total = Text(
      'of ${formatMoney(expense.amountCents, currency, compact: true)}',
      style: quiet,
    );

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MoneyDateColumn(dateKey: expense.dateKey, now: now),
            const SizedBox(width: LuqaSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (expense.hasGift) ...[
                        Icon(
                          Icons.card_giftcard_rounded,
                          size: 15,
                          color: palette.pink,
                          semanticLabel: 'Includes a treat',
                        ),
                        const SizedBox(width: LuqaSpacing.xs),
                      ],
                      Flexible(
                        child: Text(
                          expense.title,
                          maxLines: stacked ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    _who,
                    maxLines: stacked ? 3 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: quiet,
                  ),
                  if (stacked)
                    Wrap(
                      spacing: LuqaSpacing.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [change, total],
                    ),
                ],
              ),
            ),
            if (!stacked) ...[
              const SizedBox(width: LuqaSpacing.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [change, total],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
