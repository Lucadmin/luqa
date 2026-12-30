import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/design_system/luqa_section_header.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/application/money_controller.dart';
import 'package:luqa/features/money/application/person_ledger_provider.dart';
import 'package:luqa/features/money/domain/money_models.dart';
import 'package:luqa/features/money/presentation/expense_sheet.dart';
import 'package:luqa/features/money/presentation/money_formatters.dart';
import 'package:luqa/features/money/presentation/payback_sheet.dart';
import 'package:luqa/features/money/presentation/person_editor_sheet.dart';
import 'package:luqa/features/money/presentation/settle_up_sheet.dart';
import 'package:luqa/features/money/presentation/widgets/money_layout.dart';
import 'package:luqa/features/money/presentation/widgets/person_avatar.dart';

/// One person, and everything between them and the user.
///
/// The focal object is the balance; the history under it is the evidence for
/// it. Settling up is the one filled action, and it opens pre-filled with the
/// exact amount outstanding — the number the user came here to clear.
class PersonLedgerScreen extends ConsumerWidget {
  const PersonLedgerScreen({required this.personId, super.key});

  final String personId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ledger = ref.watch(personLedgerProvider(personId));
    final overview = ref.watch(moneyControllerProvider).overview;
    final now = ref.watch(moneyNowProvider);
    // Before the ledger arrives, the overview already knows the name — enough
    // for a title bar that does not flash "…" on the way in.
    final known = overview?.personById(personId);

    return Scaffold(
      appBar: AppBar(
        title: Text(ledger.value?.person.name ?? known?.name ?? 'Person'),
        actions: [
          if (ledger.value?.person ?? known case final person?)
            IconButton(
              tooltip: 'Edit person',
              onPressed: () =>
                  showPersonEditorSheet(context, ref, person: person),
              icon: const Icon(Icons.tune_rounded),
            ),
        ],
      ),
      body: ledger.when(
        // The history on screen stays while it is read again after a write.
        skipLoadingOnReload: true,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => _LedgerError(
          onRetry: () => ref.invalidate(personLedgerProvider(personId)),
        ),
        data: (data) => _Ledger(
          ledger: data,
          overview: overview,
          now: now,
          onRefresh: () async {
            await ref.read(moneyControllerProvider.notifier).refresh();
            // The screen can be left while that is on its way.
            if (context.mounted) {
              ref.invalidate(personLedgerProvider(personId));
            }
          },
        ),
      ),
    );
  }
}

class _Ledger extends ConsumerWidget {
  const _Ledger({
    required this.ledger,
    required this.overview,
    required this.now,
    required this.onRefresh,
  });

  final PersonLedger ledger;
  final MoneyOverview? overview;
  final DateTime now;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);
    final person = ledger.person;
    final balance = ledger.balanceCents;
    final settled = balance == 0;
    final stacked = moneyStacked(context);

    final settle = FilledButton(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
      onPressed: settled
          ? null
          : () => showSettleUpSheet(
              context,
              ref,
              person: person,
              balanceCents: balance,
              currency: ledger.currency,
            ),
      child: Text(settled ? 'Nothing to settle' : 'Settle up'),
    );
    final add = OutlinedButton(
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 52)),
      onPressed: overview == null
          ? null
          : () => showExpenseSheet(
              context,
              ref,
              overview: overview!,
              presetPersonIds: [person.id],
            ),
      child: const Text('Add expense'),
    );

    String monthOf(int index) =>
        moneyMonthLabel(context, ledger.items[index].dateKey, now);

    void open(LedgerItem item) {
      final expense = item.expense;
      final current = overview;
      if (item.isSettlement) {
        showPaybackSheet(
          context,
          person: person,
          item: item,
          currency: ledger.currency,
        );
      } else if (expense != null && current != null) {
        showExpenseSheet(context, ref, overview: current, expense: expense);
      }
    }

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              LuqaSpacing.lg,
              LuqaSpacing.sm,
              LuqaSpacing.lg,
              0,
            ),
            sliver: SliverList.list(
              children: [
                Row(
                  children: [
                    PersonAvatar(
                      name: person.name,
                      colorValue: person.colorValue,
                      emoji: person.emoji,
                      size: 56,
                    ),
                    const SizedBox(width: LuqaSpacing.lg),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // The name is the title bar's; only the direction
                          // is left to say.
                          Text(
                            settled
                                ? 'Settled up'
                                : balance > 0
                                ? 'Owes you'
                                : 'You owe',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: LuqaSpacing.xs),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              formatMoney(balance.abs(), ledger.currency),
                              key: const ValueKey('ledger-balance'),
                              style: theme.textTheme.displaySmall?.copyWith(
                                color: settled
                                    ? theme.colorScheme.onSurfaceVariant
                                    : balance > 0
                                    ? palette.credit
                                    : palette.debit,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (ledger.coveredCents > 0) ...[
                  const SizedBox(height: LuqaSpacing.md),
                  Row(
                    children: [
                      Icon(
                        Icons.card_giftcard_rounded,
                        size: 15,
                        color: palette.pink,
                      ),
                      const SizedBox(width: LuqaSpacing.sm),
                      Expanded(
                        child: Text(
                          '${formatMoney(ledger.coveredCents, ledger.currency, compact: true)} '
                          'covered for ${person.name}'
                          '${ledger.coveredThisYearCents > 0 ? ' · ${formatMoney(ledger.coveredThisYearCents, ledger.currency, compact: true)} this year' : ''}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: LuqaSpacing.lg),
                if (stacked) ...[
                  settle,
                  const SizedBox(height: LuqaSpacing.sm),
                  add,
                ] else
                  Row(
                    children: [
                      Expanded(child: settle),
                      const SizedBox(width: LuqaSpacing.sm),
                      add,
                    ],
                  ),
                const SizedBox(height: LuqaSpacing.xl),
                const LuqaSectionHeader('History'),
              ],
            ),
          ),
          if (ledger.items.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.all(LuqaSpacing.lg),
              sliver: SliverToBoxAdapter(
                child: Text(
                  'Nothing between you two yet.',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: LuqaSpacing.lg),
              sliver: SliverList.builder(
                itemCount: ledger.items.length,
                itemBuilder: (context, index) {
                  final item = ledger.items[index];
                  final row = _LedgerRow(
                    key: ValueKey('ledger-${item.id}'),
                    item: item,
                    currency: ledger.currency,
                    now: now,
                    onTap: () => open(item),
                  );
                  final month = monthOf(index);
                  if (index > 0 && month == monthOf(index - 1)) {
                    return Column(children: [const Divider(), row]);
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MoneyMonthHeading(month, first: index == 0),
                      row,
                    ],
                  );
                },
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.only(
              bottom:
                  LuqaSpacing.section + MediaQuery.paddingOf(context).bottom,
            ),
            sliver: const SliverToBoxAdapter(child: SizedBox.shrink()),
          ),
        ],
      ),
    );
  }
}

class _LedgerRow extends StatelessWidget {
  const _LedgerRow({
    required this.item,
    required this.currency,
    required this.now,
    required this.onTap,
    super.key,
  });

  final LedgerItem item;
  final String currency;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);
    final stacked = moneyStacked(context);
    final payback = item.isSettlement ? paybackWords(item) : null;

    String money(int cents) => formatMoney(cents, currency, compact: true);
    final detail = payback != null
        ? payback.note ?? 'Payback'
        : item.gifted
        ? 'Treat · ${money(item.shareCents)}'
        : item.amountCents == null
        ? null
        // When they fronted it, the slice between the two of them is the
        // user's, not theirs.
        : item.paidByPersonId != null
        ? 'They paid · your share of ${money(item.shareCents)}'
        : 'Their share of ${money(item.amountCents!)}';

    // A payback is not a new debt in either direction: it keeps its sign and
    // stays in ink.
    final amount = Text(
      item.deltaCents == 0
          ? '—'
          : formatMoney(item.deltaCents, currency, signed: true, compact: true),
      style: theme.textTheme.bodyLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: item.deltaCents == 0
            ? theme.colorScheme.onSurfaceVariant
            : item.isSettlement
            ? theme.colorScheme.onSurface
            : item.deltaCents > 0
            ? palette.credit
            : palette.debit,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    return InkWell(
      onTap: item.expense == null && !item.isSettlement ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MoneyDateColumn(dateKey: item.dateKey, now: now),
            const SizedBox(width: LuqaSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (item.isSettlement) ...[
                        Icon(
                          Icons.handshake_outlined,
                          size: 15,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: LuqaSpacing.xs),
                      ] else if (item.gifted) ...[
                        Icon(
                          Icons.card_giftcard_rounded,
                          size: 15,
                          color: palette.pink,
                        ),
                        const SizedBox(width: LuqaSpacing.xs),
                      ],
                      Flexible(
                        child: Text(
                          payback?.title ?? item.title,
                          maxLines: stacked ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (detail != null)
                    Text(
                      detail,
                      maxLines: stacked ? 3 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (stacked) amount,
                ],
              ),
            ),
            if (!stacked) ...[const SizedBox(width: LuqaSpacing.sm), amount],
          ],
        ),
      ),
    );
  }
}

class _LedgerError extends StatelessWidget {
  const _LedgerError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(LuqaSpacing.xl),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.error_outline_rounded, size: 32),
          const SizedBox(height: LuqaSpacing.lg),
          // Read from this phone, so the network has nothing to do with it.
          const Text(
            "Couldn't open this history.",
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: LuqaSpacing.lg),
          FilledButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    );
  }
}
