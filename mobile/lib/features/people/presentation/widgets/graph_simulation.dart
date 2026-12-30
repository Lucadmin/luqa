import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

/// A live force-directed layout, in the shape d3-force made standard.
///
/// The graph used to be laid out once, by a loop that ran to a fixed iteration
/// count and handed back a map of points. That produced a ring: every person
/// sat at a radius set by their closeness, and since almost everybody is
/// linked to almost everybody, no group could pull itself away from the rest.
/// A relationship map where the shape means nothing is a decoration.
///
/// This runs continuously instead, so groups separate because the forces
/// actually resolve, and so dragging somebody drags their friends after them.
///
/// **It is deterministic.** No random numbers, and a step advances by one step
/// rather than by however long the last frame took, so the same graph settles
/// into the same picture on a phone, in a test, and in a golden. Frame-rate
/// independence is deliberately traded away for that: this is a layout, not a
/// physics toy, and a layout that depends on frame timing cannot be pinned.
class GraphSimulation {
  GraphSimulation({
    required this.nodes,
    required this.links,
    required this.center,
    required this.canvas,
    this.chargeStrength = -13000,
    this.chargeMaxDistance = 900,
    this.gravity = 0.004,
  }) {
    _index = {for (final node in nodes) node.id: node};
    _degree = {for (final node in nodes) node.id: 0};
    for (final link in links) {
      _degree[link.sourceId] = (_degree[link.sourceId] ?? 0) + 1;
      _degree[link.targetId] = (_degree[link.targetId] ?? 0) + 1;
    }
  }

  final List<GraphNode> nodes;
  final List<GraphLink> links;

  /// Where the owner sits and what everything drifts back towards.
  final Offset center;

  /// The area positions are kept inside, so a repelled node cannot sail off
  /// somewhere the viewport can never be panned to.
  final Size canvas;

  late final Map<String, GraphNode> _index;
  late final Map<String, int> _degree;

  /// How much heat is left. Every force scales with it, so the layout moves
  /// decisively at first and stops fidgeting at the end.
  double alpha = 1;

  /// Held above [alphaMin] while a node is being dragged, which is what keeps
  /// the rest of the graph responding for as long as the finger is down.
  double alphaTarget = 0;

  static const alphaMin = 0.002;

  /// Reaches [alphaMin] in about 190 steps — a couple of seconds of settling
  /// on screen, and a bounded number of frames in a test.
  static const alphaDecay = 0.0325;

  /// What is left of a velocity after a step. Low enough that the layout
  /// creeps to a stop rather than ringing around its resting shape.
  static const velocityRetained = 0.6;

  /// Repulsion between every pair. Negative is apart.
  ///
  /// This is the constant that decides whether the picture has groups in it.
  /// Too weak and everything collapses into one evenly packed disc; the
  /// springs alone cannot separate two groups, because a spring only knows
  /// about the pair it joins.
  final double chargeStrength;

  /// Nothing repels harder than this, so two nodes that land on top of each
  /// other are separated rather than fired across the canvas.
  static const chargeMinDistance = 34.0;

  /// Beyond this, repulsion is dropped, which keeps the cost of a step down.
  ///
  /// It has to be larger than the whole layout is wide, or groups stop pushing
  /// each other away at exactly the distance where they were starting to
  /// separate — which reads as one uniform blob.
  final double chargeMaxDistance;

  /// The pull back towards the middle. Weak on purpose: it exists to stop the
  /// graph wandering off, not to arrange it. Turned up, it crushes the groups
  /// back together and undoes what the repulsion is for.
  final double gravity;

  bool get isRunning => alpha > alphaMin || alphaTarget > 0;

  GraphNode? node(String id) => _index[id];

  /// Runs [steps] steps at once.
  ///
  /// Used to open the graph on a shape rather than on a blob that then
  /// untangles itself while somebody is trying to read it, and to lay out the
  /// whole thing in one go when animations are switched off.
  void warmUp(int steps) {
    for (var i = 0; i < steps && isRunning; i++) {
      step();
    }
  }

  /// Starts from where [previous] had got to, for a graph that changed rather
  /// than one being opened. Anybody it did not have keeps the place they were
  /// seeded at.
  void resumeFrom(GraphSimulation previous) {
    for (final node in nodes) {
      final was = previous.node(node.id);
      if (was == null || node.pinned) continue;
      node.position = _clamped(was.position - previous.center + center, node);
    }
    // Enough to absorb the change, and far less than it takes to untangle a
    // graph from nothing.
    alpha = 0.4;
  }

  /// Puts heat back in. Called when a drag starts, and again on release so the
  /// neighbours have time to follow.
  void reheat({double to = 0.4}) {
    alpha = math.max(alpha, to);
  }

  /// Pins a node under the finger. A pinned node is moved, never pushed.
  void hold(String id, Offset position) {
    final node = _index[id];
    if (node == null) return;
    node.pinned = true;
    node.velocity = Offset.zero;
    node.position = _clamped(position, node);
  }

  void release(String id) {
    _index[id]?.pinned = false;
  }

  /// One step of the simulation.
  void step() {
    alpha += (alphaTarget - alpha) * alphaDecay;
    _repel();
    _pull();
    _gravitate();
    _separate();
    _integrate();
  }

  /// Everything pushes everything else away, within reach.
  void _repel() {
    for (var i = 0; i < nodes.length; i++) {
      final first = nodes[i];
      for (var j = i + 1; j < nodes.length; j++) {
        final second = nodes[j];
        var dx = second.position.dx - first.position.dx;
        var dy = second.position.dy - first.position.dy;
        var distance = math.sqrt(dx * dx + dy * dy);
        if (distance > chargeMaxDistance) continue;
        if (distance < 0.01) {
          // Exactly coincident has no direction to push along, so a stable
          // one is invented from the pair's order rather than drawn at random.
          dx = (i - j).toDouble();
          dy = (i + j) % 3 - 1.0;
          distance = math.sqrt(dx * dx + dy * dy);
        }
        final effective = math.max(distance, chargeMinDistance);
        // Heavier nodes push harder, so a hub clears itself room to be read.
        final weight = first.charge * second.charge;
        final magnitude =
            chargeStrength * weight * alpha / (effective * effective);
        final push = Offset(
          dx / distance * magnitude,
          dy / distance * magnitude,
        );
        first.velocity += push;
        second.velocity -= push;
      }
    }
  }

  /// Every link is a spring wanting to be exactly its own length.
  ///
  /// The bias is d3's: the node with fewer links gives way, so a hub stays put
  /// while the people hanging off it arrange themselves around it.
  void _pull() {
    for (final link in links) {
      final source = _index[link.sourceId];
      final target = _index[link.targetId];
      if (source == null || target == null) continue;

      final dx =
          target.position.dx +
          target.velocity.dx -
          source.position.dx -
          source.velocity.dx;
      final dy =
          target.position.dy +
          target.velocity.dy -
          source.position.dy -
          source.velocity.dy;
      final distance = math.max(math.sqrt(dx * dx + dy * dy), 0.01);

      final sourceDegree = _degree[link.sourceId] ?? 1;
      final targetDegree = _degree[link.targetId] ?? 1;
      final shared = math.max(math.min(sourceDegree, targetDegree), 1);
      final strength = link.strength / shared;

      final amount = (distance - link.distance) / distance * alpha * strength;
      final pull = Offset(dx * amount, dy * amount);

      // Whichever end is better connected moves least — except that a pinned
      // end moves not at all, so its whole share would be thrown away. The
      // owner is both pinned and the best-connected node on the graph, which
      // made every tie to them a fraction of the strength it was set to.
      final double bias;
      if (source.pinned && !target.pinned) {
        bias = 0;
      } else if (target.pinned && !source.pinned) {
        bias = 1;
      } else {
        bias = sourceDegree / (sourceDegree + targetDegree);
      }
      target.velocity -= pull * (1 - bias);
      source.velocity += pull * bias;
    }
  }

  void _gravitate() {
    for (final node in nodes) {
      if (node.pinned) continue;
      node.velocity += (center - node.position) * gravity * alpha;
    }
  }

  /// Keeps node boxes, labels included, from sitting on top of each other.
  ///
  /// This is the force that makes the picture readable rather than correct:
  /// two names in the same place is two names nobody can read, however well
  /// the springs resolved.
  void _separate() {
    for (var pass = 0; pass < 2; pass++) {
      for (var i = 0; i < nodes.length; i++) {
        final first = nodes[i];
        for (var j = i + 1; j < nodes.length; j++) {
          final second = nodes[j];
          final ax = first.position.dx + first.velocity.dx;
          final ay = first.position.dy + first.velocity.dy;
          final bx = second.position.dx + second.velocity.dx;
          final by = second.position.dy + second.velocity.dy;
          var dx = bx - ax;
          var dy = by - ay;
          final minimum = first.radius + second.radius;
          var distance = math.sqrt(dx * dx + dy * dy);
          if (distance >= minimum) continue;
          if (distance < 0.01) {
            dx = (i - j).toDouble();
            dy = 1;
            distance = math.sqrt(dx * dx + dy * dy);
          }
          // Halved because both ends move, and eased so a deep overlap
          // resolves over a few steps instead of snapping apart.
          final correction = (minimum - distance) / distance * 0.5 * 0.7;
          final shift = Offset(dx * correction, dy * correction);
          if (!first.pinned) first.velocity -= shift;
          if (!second.pinned) second.velocity += shift;
        }
      }
    }
  }

  void _integrate() {
    for (final node in nodes) {
      if (node.pinned) {
        node.velocity = Offset.zero;
        continue;
      }
      node.velocity *= velocityRetained;
      node.position = _clamped(node.position + node.velocity, node);
    }
  }

  Offset _clamped(Offset position, GraphNode node) {
    final margin = node.radius + 8;
    return Offset(
      position.dx.clamp(margin, math.max(margin, canvas.width - margin)),
      position.dy.clamp(margin, math.max(margin, canvas.height - margin)),
    );
  }

  /// What the nodes actually occupy, which is what the view should fit — the
  /// canvas is only the room they were given to spread out in.
  Rect get occupied {
    if (nodes.isEmpty) return Offset.zero & canvas;
    var left = double.infinity;
    var top = double.infinity;
    var right = -double.infinity;
    var bottom = -double.infinity;
    for (final node in nodes) {
      left = math.min(left, node.position.dx - node.radius);
      top = math.min(top, node.position.dy - node.radius);
      right = math.max(right, node.position.dx + node.radius);
      bottom = math.max(bottom, node.position.dy + node.radius);
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }
}

class GraphNode {
  GraphNode({
    required this.id,
    required this.position,
    required this.radius,
    this.charge = 1,
    this.pinned = false,
  }) : velocity = Offset.zero;

  final String id;

  /// Half the space the node needs on screen, label included.
  final double radius;

  /// How hard this node pushes, relative to the others.
  final double charge;

  Offset position;
  Offset velocity;

  /// Held in place: by a finger, or because it is the owner at the centre.
  bool pinned;
}

class GraphLink {
  const GraphLink({
    required this.sourceId,
    required this.targetId,
    required this.distance,
    required this.strength,
  });

  final String sourceId;
  final String targetId;

  /// What this spring wants its length to be.
  final double distance;

  /// How insistent it is about that, before the degree normalisation.
  final double strength;
}
