import 'package:flutter/material.dart';

/// The heading above a group of rows, with at most one quiet way out of it.
class LuqaSectionHeader extends StatelessWidget {
  const LuqaSectionHeader(
    this.title, {
    this.detail,
    this.actionLabel,
    this.onAction,
    super.key,
  });

  final String title;

  /// A count or a total, read together with the title.
  final String? detail;

  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text.rich(
                TextSpan(
                  text: title,
                  children: [
                    if (detail != null)
                      TextSpan(
                        text: '  $detail',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
                style: theme.textTheme.titleMedium,
              ),
            ),
          ),
          if (actionLabel != null)
            // Pulled out by its own padding, so the label and not the invisible
            // button lines up with the rows below.
            Transform.translate(
              offset: const Offset(12, 0),
              child: TextButton(
                onPressed: onAction,
                // A short label sits at the edge, not centred in a button
                // wider than it is.
                style: TextButton.styleFrom(alignment: Alignment.centerRight),
                child: Text(actionLabel!),
              ),
            ),
        ],
      ),
    );
  }
}
