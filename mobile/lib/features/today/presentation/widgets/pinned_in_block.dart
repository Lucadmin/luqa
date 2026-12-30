import 'package:flutter/material.dart';

/// Keeps what a tall block says at the top of the screen while the block
/// itself has scrolled past it.
///
/// A morning of work is taller than the space above the fold, so the block on
/// screen would otherwise be a coloured rectangle with no name.
class PinnedInBlock extends StatelessWidget {
  const PinnedInBlock({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null) return child;
    return Flow(
      // The block clips already, and a pinned line never leaves it.
      clipBehavior: Clip.none,
      delegate: _PinnedDelegate(scrollable: scrollable, block: context),
      children: [child],
    );
  }
}

class _PinnedDelegate extends FlowDelegate {
  _PinnedDelegate({required this.scrollable, required this.block})
    : super(repaint: scrollable.position);

  final ScrollableState scrollable;
  final BuildContext block;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      constraints.loosen();

  @override
  void paintChildren(FlowPaintingContext context) {
    final viewport = scrollable.context.findRenderObject()! as RenderBox;
    final box = block.findRenderObject()! as RenderBox;
    final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    final room = context.size.height - context.getChildSize(0)!.height;
    final shift = room <= 0 ? 0.0 : (-top + 4).clamp(0.0, room);
    context.paintChild(0, transform: Matrix4.translationValues(0, shift, 0));
  }

  @override
  bool shouldRepaint(_PinnedDelegate oldDelegate) =>
      scrollable != oldDelegate.scrollable || block != oldDelegate.block;
}
