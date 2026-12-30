import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:luqa/features/people/presentation/widgets/graph_simulation.dart';

/// Two groups of four who all know each other, and one person who knows
/// somebody in each — the shape a real contact book keeps making.
GraphSimulation _twoClusters({Size canvas = const Size(900, 900)}) {
  const groupOne = ['a1', 'a2', 'a3', 'a4'];
  const groupTwo = ['b1', 'b2', 'b3', 'b4'];
  final ids = [...groupOne, ...groupTwo, 'bridge'];

  // Deliberately started stacked in a small ring, so the test is measuring
  // what the forces do rather than where the seeding happened to put things.
  final center = Offset(canvas.width / 2, canvas.height / 2);
  final nodes = [
    for (var i = 0; i < ids.length; i++)
      GraphNode(
        id: ids[i],
        position:
            center +
            Offset(
              math.cos(i * 2 * math.pi / ids.length) * 40,
              math.sin(i * 2 * math.pi / ids.length) * 40,
            ),
        radius: 44,
      ),
  ];

  final links = <GraphLink>[
    for (final group in [groupOne, groupTwo])
      for (var i = 0; i < group.length; i++)
        for (var j = i + 1; j < group.length; j++)
          GraphLink(
            sourceId: group[i],
            targetId: group[j],
            distance: 100,
            strength: 0.8,
          ),
    const GraphLink(
      sourceId: 'a1',
      targetId: 'bridge',
      distance: 100,
      strength: 0.8,
    ),
    const GraphLink(
      sourceId: 'b1',
      targetId: 'bridge',
      distance: 100,
      strength: 0.8,
    ),
  ];

  return GraphSimulation(
    nodes: nodes,
    links: links,
    center: center,
    canvas: canvas,
  );
}

double _distance(GraphSimulation simulation, String first, String second) =>
    (simulation.node(first)!.position - simulation.node(second)!.position)
        .distance;

double _meanDistance(
  GraphSimulation simulation,
  List<String> from,
  List<String> to,
) {
  var total = 0.0;
  var count = 0;
  for (final first in from) {
    for (final second in to) {
      if (first == second) continue;
      total += _distance(simulation, first, second);
      count += 1;
    }
  }
  return total / count;
}

void main() {
  test('people who know each other end up nearer than people who do not', () {
    final simulation = _twoClusters()..warmUp(400);

    final withinOne = _meanDistance(simulation, [
      'a1',
      'a2',
      'a3',
      'a4',
    ], const ['a1', 'a2', 'a3', 'a4']);
    final withinTwo = _meanDistance(simulation, [
      'b1',
      'b2',
      'b3',
      'b4',
    ], const ['b1', 'b2', 'b3', 'b4']);
    final between = _meanDistance(simulation, [
      'a1',
      'a2',
      'a3',
      'a4',
    ], const ['b1', 'b2', 'b3', 'b4']);

    // The whole point of the rework: the two groups have to read as two
    // groups. A ring layout scores 1.0 here.
    expect(between / math.max(withinOne, withinTwo), greaterThan(1.8));
  });

  test('nobody ends up sitting on top of anybody', () {
    final simulation = _twoClusters()..warmUp(400);

    for (final first in simulation.nodes) {
      for (final second in simulation.nodes) {
        if (identical(first, second)) continue;
        expect(
          (first.position - second.position).distance,
          greaterThan((first.radius + second.radius) * 0.72),
          reason: '${first.id} and ${second.id} overlap',
        );
      }
    }
  });

  test('the same graph settles into the same picture every time', () {
    // What the goldens rest on, and what a frame-timed simulation could not
    // promise.
    final first = _twoClusters()..warmUp(400);
    final second = _twoClusters()..warmUp(400);

    for (final node in first.nodes) {
      expect(second.node(node.id)!.position, node.position);
    }
  });

  test('it stops, rather than fidgeting for ever', () {
    final simulation = _twoClusters()..warmUp(600);
    expect(simulation.isRunning, isFalse);

    // And a drag puts the heat back.
    simulation.reheat();
    expect(simulation.isRunning, isTrue);
  });

  test('a held node stays exactly where it is put', () {
    final simulation = _twoClusters()..warmUp(200);
    const held = Offset(700, 200);

    simulation
      ..hold('a1', held)
      ..reheat();
    for (var i = 0; i < 40; i++) {
      simulation.step();
    }

    expect(simulation.node('a1')!.position, held);
    // And their group follows them across, which is the reason to drag one.
    expect(_distance(simulation, 'a1', 'a2'), lessThan(220));
  });

  test('the graph stays inside the canvas it was given', () {
    final simulation = _twoClusters(canvas: const Size(600, 600))
      ..warmUp(400);
    final occupied = simulation.occupied;

    expect(occupied.left, greaterThanOrEqualTo(0));
    expect(occupied.top, greaterThanOrEqualTo(0));
    expect(occupied.right, lessThanOrEqualTo(600));
    expect(occupied.bottom, lessThanOrEqualTo(600));
  });
}
