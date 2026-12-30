import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/today/domain/category.dart';
import 'package:luqa/features/today/domain/time_entry.dart';
import 'package:luqa/features/today/domain/timeline_geometry.dart';
import 'package:luqa/features/today/presentation/today_formatters.dart';

/// The clock the elapsed time counts against. Replaced by goldens, which
/// cannot have a number that is different on every run.
@visibleForTesting
DateTime Function() captureClock = DateTime.now;

/// Capture, at the thumb: the dock between the day and the navigation bar.
///
/// At rest it offers the two ways in — `Log time`, which is how most of a day
/// gets written down, and a timer beside it. While a timer runs the dock is
/// that timer's row and nothing else.
class CaptureDock extends StatefulWidget {
  const CaptureDock({
    required this.description,
    required this.running,
    required this.runningCategory,
    required this.pendingCategory,
    required this.onStart,
    required this.onStop,
    required this.onOpenRunning,
    required this.onCorrectStart,
    required this.onPickCategory,
    required this.onLogRecent,
    super.key,
  });

  /// What has been typed for the next timer. Owned by the screen, because a
  /// block composed on the grid takes the dock's place and the text must still
  /// be there when the dock comes back.
  final TextEditingController description;

  final TimeEntry? running;
  final Category? runningCategory;
  final Future<void> Function(String description) onStart;
  final Future<void> Function() onStop;
  final VoidCallback onOpenRunning;
  final VoidCallback onCorrectStart;

  /// Composes a block for the time since whatever was logged last. Tapping the
  /// grid does the same thing faster, but this is the path a screen reader or
  /// a one-handed thumb can always find.
  final VoidCallback onLogRecent;

  /// Opens the category picker for the timer about to be started.
  final Future<void> Function() onPickCategory;
  final Category? pendingCategory;

  @override
  State<CaptureDock> createState() => _CaptureDockState();
}

class _CaptureDockState extends State<CaptureDock> {
  final FocusNode _focus = FocusNode();

  // Open again if there is something in it, without taking the keyboard.
  late bool _expanded = widget.description.text.isNotEmpty;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(CaptureDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.running != null && oldWidget.running == null) {
      _expanded = false;
    }
  }

  void _expand() {
    setState(() => _expanded = true);
    _focus.requestFocus();
  }

  void _collapse() {
    _focus.unfocus();
    setState(() => _expanded = false);
  }

  Future<void> _start() async {
    _focus.unfocus();
    // Fire and forget: the confirmation should be felt as the work starts,
    // not gate it behind a platform round trip.
    unawaited(HapticFeedback.mediumImpact());
    await widget.onStart(widget.description.text);
  }

  Future<void> _stop() async {
    unawaited(HapticFeedback.mediumImpact());
    await widget.onStop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);
    final running = widget.running;

    return Material(
      // A wash of the accent says something is live without a card inside the
      // dock.
      color: running == null
          ? theme.scaffoldBackgroundColor
          : Color.alphaBlend(
              theme.colorScheme.primary.withValues(
                alpha: theme.brightness == Brightness.dark ? 0.14 : 0.07,
              ),
              theme.scaffoldBackgroundColor,
            ),
      shape: Border(top: BorderSide(color: palette.border)),
      child: SafeArea(
        top: false,
        child: AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : LuqaMotion.state,
          curve: LuqaMotion.curve,
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: LuqaSpacing.lg,
              vertical: LuqaSpacing.sm,
            ),
            child: running != null
                ? _RunningRow(
                    entry: running,
                    category: widget.runningCategory,
                    onStop: _stop,
                    onOpen: widget.onOpenRunning,
                    onCorrectStart: widget.onCorrectStart,
                  )
                : _expanded
                ? _StartComposer(
                    controller: widget.description,
                    focus: _focus,
                    category: widget.pendingCategory,
                    onPickCategory: widget.onPickCategory,
                    onStart: _start,
                    onCollapse: _collapse,
                  )
                : _IdleRow(
                    typed: widget.description.text,
                    onTimer: _expand,
                    onLogRecent: widget.onLogRecent,
                  ),
          ),
        ),
      ),
    );
  }
}

/// Whether text is so large that two controls no longer share a line.
bool _stacks(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) > 20;

class _IdleRow extends StatelessWidget {
  const _IdleRow({
    required this.typed,
    required this.onTimer,
    required this.onLogRecent,
  });

  final String typed;
  final VoidCallback onTimer;
  final VoidCallback onLogRecent;

  static const _height = 52.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = LuqaPalette.of(context);

    final timer = Semantics(
      button: true,
      label: 'Start a timer',
      child: Material(
        color: palette.raised,
        borderRadius: BorderRadius.circular(LuqaRadii.control),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTimer,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: _height),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: LuqaSpacing.md),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      typed.isEmpty ? 'Start a timer' : typed,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: typed.isEmpty
                            ? theme.colorScheme.onSurfaceVariant
                            : theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: LuqaSpacing.sm),
                  Icon(
                    Icons.play_arrow_rounded,
                    size: 28,
                    color: theme.colorScheme.onSurface,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final log = Tooltip(
      message: 'Log time already spent',
      child: FilledButton(
        key: const ValueKey('log-recent-button'),
        onPressed: onLogRecent,
        style: FilledButton.styleFrom(
          minimumSize: const Size(104, _height),
          padding: const EdgeInsets.symmetric(horizontal: 20),
        ),
        child: const Text('Log time'),
      ),
    );

    if (_stacks(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          timer,
          const SizedBox(height: LuqaSpacing.sm),
          log,
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: timer),
        const SizedBox(width: LuqaSpacing.sm),
        log,
      ],
    );
  }
}

class _StartComposer extends StatelessWidget {
  const _StartComposer({
    required this.controller,
    required this.focus,
    required this.category,
    required this.onPickCategory,
    required this.onStart,
    required this.onCollapse,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final Category? category;
  final Future<void> Function() onPickCategory;
  final Future<void> Function() onStart;
  final VoidCallback onCollapse;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: TextField(
            key: const ValueKey('timer-description'),
            controller: controller,
            focusNode: focus,
            maxLength: 500,
            textInputAction: TextInputAction.go,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'Start a timer',
              counterText: '',
              isDense: true,
              prefixIcon: IconButton(
                tooltip: category == null
                    ? 'Choose category'
                    : 'Category ${category!.name}',
                onPressed: onPickCategory,
                icon: category == null
                    ? Icon(
                        Icons.label_outline_rounded,
                        color: theme.colorScheme.onSurfaceVariant,
                      )
                    : DecoratedBox(
                        decoration: BoxDecoration(
                          color: Color(category!.colorValue),
                          shape: BoxShape.circle,
                        ),
                        child: const SizedBox.square(dimension: 14),
                      ),
              ),
              suffixIcon: IconButton(
                tooltip: 'Cancel',
                onPressed: onCollapse,
                icon: const Icon(Icons.close_rounded),
              ),
            ),
            onSubmitted: (_) => onStart(),
          ),
        ),
        const SizedBox(width: LuqaSpacing.sm),
        SizedBox.square(
          dimension: 52,
          child: IconButton.filled(
            key: const ValueKey('start-timer-button'),
            tooltip: 'Start timer',
            onPressed: onStart,
            // The app's icon button theme sets ink, which is black on purple.
            style: IconButton.styleFrom(
              foregroundColor: theme.colorScheme.onPrimary,
            ),
            icon: const Icon(Icons.play_arrow_rounded),
          ),
        ),
      ],
    );
  }
}

class _RunningRow extends StatelessWidget {
  const _RunningRow({
    required this.entry,
    required this.category,
    required this.onStop,
    required this.onOpen,
    required this.onCorrectStart,
  });

  final TimeEntry entry;
  final Category? category;
  final Future<void> Function() onStop;
  final VoidCallback onOpen;
  final VoidCallback onCorrectStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final quiet = theme.textTheme.labelMedium?.copyWith(
      color: muted,
      fontWeight: FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final label = entry.description.trim().isEmpty
        ? 'Untitled'
        : entry.description.trim();

    final what = InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(LuqaRadii.compact),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Row(
          children: [
            // The category mark: its colour, and its name underneath.
            SizedBox.square(
              dimension: 12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: category == null ? null : Color(category!.colorValue),
                  border: category == null
                      ? Border.all(color: muted, width: 1.5)
                      : null,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: LuqaSpacing.sm),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge,
                  ),
                  if (category != null)
                    Text(
                      category!.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: quiet,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    // The elapsed time and the start it is counted from are one control: the
    // number is wrong exactly when the start is.
    final time = Tooltip(
      message: 'Change start time',
      child: InkWell(
        key: const ValueKey('running-start'),
        onTap: onCorrectStart,
        borderRadius: BorderRadius.circular(LuqaRadii.compact),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: LuqaSpacing.xs),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                _Stopwatch(
                  since: entry.start,
                  color: theme.colorScheme.primary,
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_since(entry.start), style: quiet),
                    const SizedBox(width: LuqaSpacing.xs),
                    Icon(Icons.edit_outlined, size: 13, color: muted),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final stop = FilledButton(
      key: const ValueKey('stop-timer-button'),
      onPressed: onStop,
      style: FilledButton.styleFrom(
        minimumSize: const Size(72, 52),
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      child: const Text('Stop'),
    );

    if (_stacks(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          what,
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(fit: BoxFit.scaleDown, child: time),
                ),
              ),
              const SizedBox(width: LuqaSpacing.sm),
              stop,
            ],
          ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: what),
        const SizedBox(width: LuqaSpacing.sm),
        time,
        const SizedBox(width: LuqaSpacing.sm),
        stop,
      ],
    );
  }

  /// `from 14:05`. A start on an earlier day says which, and drops the word to
  /// leave the description its room on a narrow phone.
  static String _since(DateTime start) {
    final days = dayNumber(captureClock()) - dayNumber(start);
    return switch (days) {
      0 => 'from ${clock(start)}',
      1 => '${clock(start)} −1d',
      _ => '${shortDate(start)}, ${clock(start)}',
    };
  }
}

/// Counts up once a second. Kept in its own widget so the rest of the screen
/// is not rebuilt sixty times a minute.
class _Stopwatch extends StatefulWidget {
  const _Stopwatch({required this.since, required this.color});

  final DateTime since;
  final Color color;

  @override
  State<_Stopwatch> createState() => _StopwatchState();
}

class _StopwatchState extends State<_Stopwatch> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = captureClock().difference(widget.since);
    return Text(
      stopwatch(elapsed),
      style: Theme.of(context).textTheme.titleLarge?.copyWith(
        fontSize: 18,
        color: widget.color,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}
