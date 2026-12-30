import 'package:flutter/material.dart';
import 'package:luqa/design_system/luqa_tokens.dart';

/// Opens a sheet somebody types into.
///
/// It cannot be dragged away: a drag closes a sheet without asking, and what
/// was typed goes with it. The close button, Back and a tap outside all go
/// through [LuqaFormSheet.isDirty] first. For the same reason it covers the
/// tab bar, since switching tabs underneath it would be a fourth way out.
Future<T?> showLuqaFormSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) => showModalBottomSheet<T>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  enableDrag: false,
  showDragHandle: false,
  // Keeps the action clear of the gesture bar.
  builder: (context) => SafeArea(top: false, child: builder(context)),
);

/// The frame every editor shares: what it is, a way out, the fields, and one
/// action that stays above the keyboard.
class LuqaFormSheet extends StatelessWidget {
  const LuqaFormSheet({
    required this.title,
    required this.child,
    required this.actionLabel,
    required this.onAction,
    this.isDirty = false,
    this.isBusy = false,
    this.error,
    this.secondary,
    super.key,
  });

  final String title;
  final Widget child;
  final String actionLabel;

  /// Null while there is nothing to save yet.
  final VoidCallback? onAction;

  /// Whether closing now would lose something that was typed.
  final bool isDirty;

  /// While the save is under way. The sheet stays, and so does what is in it.
  final bool isBusy;

  /// Why the last save failed. Shown here because a message on the screen
  /// behind the sheet is a message nobody sees.
  final String? error;

  /// A quieter action beside the title, such as deleting what is being edited.
  final Widget? secondary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: !isDirty && !isBusy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || isBusy) return;
        final navigator = Navigator.of(context);
        if (await confirmDiscard(context) && navigator.mounted) {
          navigator.pop();
        }
      },
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                LuqaSpacing.lg,
                LuqaSpacing.md,
                LuqaSpacing.xs,
                LuqaSpacing.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(title, style: theme.textTheme.titleLarge),
                    ),
                  ),
                  ?secondary,
                  IconButton(
                    tooltip: 'Close',
                    onPressed: isBusy
                        ? null
                        : () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(
                  LuqaSpacing.lg,
                  LuqaSpacing.sm,
                  LuqaSpacing.lg,
                  LuqaSpacing.lg,
                ),
                child: child,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                LuqaSpacing.lg,
                LuqaSpacing.sm,
                LuqaSpacing.lg,
                LuqaSpacing.lg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: LuqaSpacing.sm),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          error!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ),
                    ),
                  FilledButton(
                    onPressed: isBusy ? null : onAction,
                    child: isBusy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(actionLabel),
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

/// Asks before throwing away something that was typed.
Future<bool> confirmDiscard(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard changes?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Discard'),
          ),
        ],
      ),
    ) ??
    false;
