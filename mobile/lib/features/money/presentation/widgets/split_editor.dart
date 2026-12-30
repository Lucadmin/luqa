import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:luqa/design_system/luqa_segments.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/domain/money_models.dart';
import 'package:luqa/features/money/domain/money_split.dart';
import 'package:luqa/features/money/presentation/money_formatters.dart';
import 'package:luqa/features/money/presentation/widgets/money_layout.dart';
import 'package:luqa/features/money/presentation/widgets/person_avatar.dart';

/// Who is on the bill and what each carries, previewed in exact cents while it
/// is being decided.
///
/// One list: everybody is named once. Those on the bill are rows with their
/// share; everybody else is a chip underneath that puts them on it.
///
/// The preview is not an estimate: it runs the same allocation the server will
/// re-run on save, down to which person absorbs the odd cent. That is the
/// whole point — the number somebody reads off the screen at the table is the
/// number that ends up owed.
class SplitEditor extends StatelessWidget {
  const SplitEditor({
    required this.overview,
    required this.mode,
    required this.includeMe,
    required this.participants,
    required this.split,
    required this.amountCents,
    required this.allowGifts,
    required this.others,
    required this.onModeChanged,
    required this.onIncludeMeChanged,
    required this.onParticipantChanged,
    required this.onAdd,
    required this.onRemove,
    required this.onAddNew,
    super.key,
  });

  final MoneyOverview overview;
  final SplitMode mode;
  final bool includeMe;
  final List<SplitParticipant> participants;
  final SplitResult split;
  final int amountCents;

  /// A treat only means something when the user is the one who paid.
  final bool allowGifts;

  /// Who could still be put on the bill.
  final List<Person> others;

  final ValueChanged<SplitMode> onModeChanged;
  final ValueChanged<bool> onIncludeMeChanged;
  final ValueChanged<SplitParticipant> onParticipantChanged;
  final ValueChanged<Person> onAdd;
  final ValueChanged<String> onRemove;
  final VoidCallback onAddNew;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Split with',
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: LuqaSpacing.sm),
        if (participants.isNotEmpty) ...[
          LuqaSegments<SplitMode>(
            segments: const [
              LuqaSegment(value: SplitMode.equal, label: 'Equal'),
              LuqaSegment(value: SplitMode.percent, label: 'Percent'),
              LuqaSegment(value: SplitMode.amount, label: 'Amounts'),
            ],
            selected: mode,
            onChanged: onModeChanged,
          ),
          const SizedBox(height: LuqaSpacing.xs),
          _MyShareRow(
            amountCents: split.myShareCents,
            currency: overview.currency,
            totalCents: amountCents,
            mode: mode,
            included: includeMe,
            onIncludedChanged: onIncludeMeChanged,
          ),
          for (final participant in participants) ...[
            const Divider(),
            _ParticipantRow(
              key: ValueKey('share-${participant.personId}'),
              person: overview.personById(participant.personId),
              participant: participant,
              amountCents: split.amountFor(participant.personId),
              currency: overview.currency,
              mode: mode,
              allowGifts: allowGifts,
              onChanged: onParticipantChanged,
              onRemove: () => onRemove(participant.personId),
            ),
          ],
          const SizedBox(height: LuqaSpacing.sm),
        ],
        Wrap(
          spacing: LuqaSpacing.sm,
          runSpacing: LuqaSpacing.sm,
          children: [
            for (final person in others)
              _AddChip(
                key: ValueKey('split-person-${person.id}'),
                label: person.name,
                semanticsLabel: 'Add ${person.name}',
                mark: PersonAvatar(
                  name: person.name,
                  colorValue: person.colorValue,
                  emoji: person.emoji,
                  size: 24,
                ),
                onTap: () => onAdd(person),
              ),
            _AddChip(
              label: 'Someone new',
              mark: Icon(
                Icons.add_rounded,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              onTap: onAddNew,
            ),
          ],
        ),
      ],
    );
  }
}

class _AddChip extends StatelessWidget {
  const _AddChip({
    required this.label,
    required this.mark,
    required this.onTap,
    this.semanticsLabel,
    super.key,
  });

  final String label;
  final String? semanticsLabel;
  final Widget mark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(LuqaRadii.compact),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(
            horizontal: LuqaSpacing.md,
            vertical: LuqaSpacing.sm,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(LuqaRadii.compact),
            border: Border.all(color: LuqaPalette.of(context).border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              mark,
              const SizedBox(width: LuqaSpacing.sm),
              Flexible(
                child: Text(
                  label,
                  semanticsLabel: semanticsLabel,
                  style: theme.textTheme.labelLarge,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The columns every share row is laid out in, so that the figures line up.
const _markSize = 32.0;
const _toggleWidth = 52.0;
const _shareWidth = 88.0;
const _removeWidth = 48.0;

/// The frame of one share: who, the one thing that can be switched about them,
/// their figure, and the way off the bill.
class _ShareRow extends StatelessWidget {
  const _ShareRow({
    required this.mark,
    required this.name,
    required this.share,
    this.note,
    this.toggle,
    this.remove,
  });

  final Widget mark;
  final String name;
  final Widget? note;
  final Widget? toggle;
  final Widget share;
  final Widget? remove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stacked = moneyStacked(context);
    final who = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
        ?note,
      ],
    );
    final top = Row(
      children: [
        mark,
        const SizedBox(width: LuqaSpacing.md),
        Expanded(child: who),
        SizedBox(
          width: _toggleWidth,
          child: Center(child: toggle),
        ),
        if (!stacked)
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: _shareWidth),
            child: Align(
              alignment: Alignment.centerRight,
              widthFactor: 1,
              child: share,
            ),
          ),
        SizedBox(width: _removeWidth, child: remove),
      ],
    );

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: LuqaSpacing.xs),
        child: stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  top,
                  Padding(
                    padding: const EdgeInsets.only(right: _removeWidth),
                    child: share,
                  ),
                ],
              )
            : top,
      ),
    );
  }
}

/// The user's own slice. Never editable: it is whatever the bill has left
/// after everyone else, which is what makes the total exact. In an even split
/// it can be switched out of the division altogether.
class _MyShareRow extends StatelessWidget {
  const _MyShareRow({
    required this.amountCents,
    required this.currency,
    required this.totalCents,
    required this.mode,
    required this.included,
    required this.onIncludedChanged,
  });

  final int amountCents;
  final String currency;
  final int totalCents;
  final SplitMode mode;
  final bool included;
  final ValueChanged<bool> onIncludedChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);
    final even = mode == SplitMode.equal;
    final out = even && !included;
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final row = _ShareRow(
      mark: Container(
        width: _markSize,
        height: _markSize,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: palette.raised,
          borderRadius: BorderRadius.circular(LuqaRadii.compact),
          border: Border.all(color: palette.border),
        ),
        child: Icon(
          Icons.person_rounded,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      name: 'You',
      note: out
          ? Text('Not in', style: quiet)
          // What is left over, as a percentage, only matters while the others
          // are being given percentages.
          : mode == SplitMode.percent && totalCents > 0
          ? Text('${(amountCents * 100 / totalCents).round()}%', style: quiet)
          : null,
      toggle: even
          ? Semantics(
              label: 'Count me in the split',
              child: Switch(
                key: const ValueKey('include-me'),
                value: included,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: onIncludedChanged,
              ),
            )
          : null,
      share: Text(
        formatMoney(amountCents, currency),
        style: theme.textTheme.bodyLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: out ? theme.colorScheme.onSurfaceVariant : null,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );

    return even
        ? MergeSemantics(
            child: InkWell(
              onTap: () => onIncludedChanged(!included),
              child: row,
            ),
          )
        : row;
  }
}

class _ParticipantRow extends StatefulWidget {
  const _ParticipantRow({
    required this.person,
    required this.participant,
    required this.amountCents,
    required this.currency,
    required this.mode,
    required this.allowGifts,
    required this.onChanged,
    required this.onRemove,
    super.key,
  });

  final Person? person;
  final SplitParticipant participant;
  final int amountCents;
  final String currency;
  final SplitMode mode;
  final bool allowGifts;
  final ValueChanged<SplitParticipant> onChanged;
  final VoidCallback onRemove;

  @override
  State<_ParticipantRow> createState() => _ParticipantRowState();
}

class _ParticipantRowState extends State<_ParticipantRow> {
  late final TextEditingController _input = TextEditingController(
    text: _textFor(widget.mode),
  );
  final FocusNode _focus = FocusNode();

  @override
  void didUpdateWidget(_ParticipantRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The field is the user's to type in while they are in it; it only
    // re-syncs when the mode changed underneath them or somebody else's edit
    // moved this share.
    if (oldWidget.mode != widget.mode ||
        (!_focus.hasFocus &&
            (oldWidget.amountCents != widget.amountCents ||
                oldWidget.participant.percentBp !=
                    widget.participant.percentBp))) {
      _input.text = _textFor(widget.mode);
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  String _textFor(SplitMode mode) => switch (mode) {
    SplitMode.percent =>
      widget.participant.percentBp == null
          ? ''
          : (widget.participant.percentBp! / 100)
                .toStringAsFixed(2)
                .replaceFirst(RegExp(r'\.?0+$'), ''),
    SplitMode.amount =>
      widget.amountCents == 0
          ? ''
          : (widget.amountCents / 100).toStringAsFixed(2),
    SplitMode.equal => '',
  };

  void _commit(String value) {
    switch (widget.mode) {
      case SplitMode.percent:
        final parsed = double.tryParse(value.trim().replaceAll(',', '.'));
        widget.onChanged(
          widget.participant.copyWith(
            // Kept as typed. Reading 150 as 100 would save a split that is
            // not the one on screen; past the whole bill, the editor says so.
            percentBp: parsed == null ? 0 : (parsed * 100).round(),
          ),
        );
      case SplitMode.amount:
        widget.onChanged(
          widget.participant.copyWith(
            amountCents: parseAmountToCents(value) ?? 0,
          ),
        );
      case SplitMode.equal:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);
    final person = widget.person;
    // The flag is kept while somebody else is down as the payer, so putting it
    // back to "You" brings the treat back, but until then nothing is covered.
    final gifted = widget.allowGifts && widget.participant.gifted;
    final name = person?.name ?? 'Someone';

    return _ShareRow(
      mark: PersonAvatar(
        name: name,
        colorValue: person?.colorValue ?? 0xFF6366F1,
        emoji: person?.emoji,
        size: _markSize,
      ),
      name: name,
      note: gifted
          ? Text(
              'Covered as a treat',
              style: theme.textTheme.bodyMedium?.copyWith(color: palette.pink),
            )
          : null,
      toggle: widget.allowGifts
          ? IconButton(
              tooltip: gifted
                  ? 'Stop covering $name'
                  : 'Cover $name as a treat',
              onPressed: () => widget.onChanged(
                widget.participant.copyWith(gifted: !gifted),
              ),
              icon: Icon(
                gifted
                    ? Icons.card_giftcard_rounded
                    : Icons.card_giftcard_outlined,
                size: 20,
                color: gifted
                    ? palette.pink
                    : theme.colorScheme.onSurfaceVariant,
              ),
            )
          : null,
      share: widget.mode == SplitMode.equal
          ? Text(
              formatMoney(widget.amountCents, widget.currency),
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w600,
                decoration: gifted ? TextDecoration.lineThrough : null,
                color: gifted ? theme.colorScheme.onSurfaceVariant : null,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            )
          : _ShareField(
              controller: _input,
              focusNode: _focus,
              suffix: widget.mode == SplitMode.percent
                  ? '%'
                  : currencySymbol(widget.currency).trim(),
              // In percent mode the resolved cents are the answer the user
              // actually wants; the percentage is only how they said it.
              helper: widget.mode == SplitMode.percent
                  ? formatMoney(
                      widget.amountCents,
                      widget.currency,
                      compact: true,
                    )
                  : null,
              onChanged: _commit,
            ),
      remove: IconButton(
        key: ValueKey('remove-person-${widget.participant.personId}'),
        tooltip: 'Remove $name',
        onPressed: widget.onRemove,
        icon: Icon(
          Icons.close_rounded,
          size: 20,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _ShareField extends StatelessWidget {
  const _ShareField({
    required this.controller,
    required this.focusNode,
    required this.suffix,
    required this.helper,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String suffix;
  final String? helper;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: MediaQuery.textScalerOf(context).scale(_shareWidth),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          TextField(
            controller: controller,
            focusNode: focusNode,
            textAlign: TextAlign.end,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')),
            ],
            decoration: InputDecoration(
              isDense: true,
              hintText: '0',
              suffixText: suffix,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: LuqaSpacing.sm,
                vertical: LuqaSpacing.md,
              ),
            ),
            style: theme.textTheme.bodyLarge?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            onChanged: onChanged,
          ),
          if (helper != null)
            Padding(
              padding: const EdgeInsets.only(top: LuqaSpacing.xs),
              child: Text(
                helper!,
                style: theme.textTheme.bodyMedium?.copyWith(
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
