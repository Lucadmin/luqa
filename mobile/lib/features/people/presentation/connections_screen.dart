import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:luqa/design_system/luqa_section_header.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/money/presentation/widgets/person_avatar.dart';
import 'package:luqa/features/people/application/people_controller.dart';
import 'package:luqa/features/people/domain/person.dart';
import 'package:luqa/features/people/presentation/widgets/graph_simulation.dart';
import 'package:luqa/features/people/presentation/widgets/person_row.dart';

/// The relationship map, as its own route.
///
/// Kept for deep links; the graph itself is the same widget the People tab
/// shows under its Circle lens.
class ConnectionsScreen extends ConsumerWidget {
  const ConnectionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unplaced = [
      for (final person in ref.watch(peopleControllerProvider).listed)
        if (person.closeness == null) person,
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Connections'),
        actions: [
          if (unplaced.isNotEmpty)
            IconButton(
              key: const ValueKey('connections-place-action'),
              tooltip: 'Place someone',
              onPressed: () =>
                  ConnectionsView.placeSomeone(context, ref, unplaced),
              icon: const Icon(Icons.person_add_alt_1_outlined),
            ),
          IconButton(
            tooltip: 'Refresh people',
            onPressed: ref.read(peopleControllerProvider.notifier).refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: const SafeArea(top: false, child: ConnectionsView()),
    );
  }
}

/// The owner's deliberately curated relationship map.
///
/// Nothing here is inferred. Bills, messages, and time together can be useful
/// context, but they cannot decide what a relationship means to somebody.
///
/// The graph has the whole lens: no frame around it and nothing written over
/// it. What it means is said while it is still empty, which is the one time
/// somebody is asking.
class ConnectionsView extends ConsumerWidget {
  const ConnectionsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(peopleControllerProvider);
    final people = state.listed;
    final placed = [
      for (final person in people)
        if (person.closeness != null) person,
    ];
    final unplaced = [
      for (final person in people)
        if (person.closeness == null) person,
    ];

    if (state.isLoading && !state.loaded) {
      return const Center(child: CircularProgressIndicator());
    }

    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: Column(
        children: [
          Expanded(
            child: placed.isEmpty
                ? _EmptyGraph(
                    hasPeople: people.isNotEmpty,
                    onPlace: people.isEmpty
                        ? null
                        : () => placeSomeone(context, ref, unplaced),
                  )
                : _ConnectionGraph(
                    people: placed,
                    allPeople: people,
                    onPersonEdit: (person) =>
                        editPerson(context, ref, person.id),
                    unplacedCount: unplaced.length,
                    onPlace: () => placeSomeone(context, ref, unplaced),
                  ),
          ),
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.all(LuqaSpacing.lg),
              child: Text(
                state.error!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
        ],
      ),
    );
  }

  static Future<void> placeSomeone(
    BuildContext context,
    WidgetRef ref,
    List<Person> people,
  ) async {
    final personId = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => _PersonPicker(people: people),
    );
    if (personId == null || !context.mounted) return;
    await editPerson(context, ref, personId);
  }

  static Future<void> editPerson(
    BuildContext context,
    WidgetRef ref,
    String personId,
  ) => showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (context) => _RelationshipEditor(personId: personId),
  );
}

class _EmptyGraph extends StatelessWidget {
  const _EmptyGraph({required this.hasPeople, required this.onPlace});

  final bool hasPeople;
  final VoidCallback? onPlace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Center(
      key: const ValueKey('connections-empty'),
      // Scrolls, because large text on a short phone needs more than it has.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(LuqaSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                shape: BoxShape.circle,
              ),
              child: Text(
                'You',
                textScaler: TextScaler.noScaling,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onPrimary,
                ),
              ),
            ),
            const SizedBox(height: LuqaSpacing.lg),
            Text(
              hasPeople
                  ? 'Start with who feels closest'
                  : 'Nobody to place yet',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: LuqaSpacing.sm),
            Text(
              hasPeople
                  ? 'Place one person, then build the map at your own pace.'
                  : 'Add someone in People before building your map.',
              textAlign: TextAlign.center,
              style: muted,
            ),
            const SizedBox(height: LuqaSpacing.sm),
            Text(
              'Every line is one of your choices. Luqa never infers a '
              'relationship.',
              textAlign: TextAlign.center,
              style: muted,
            ),
            if (onPlace != null) ...[
              const SizedBox(height: LuqaSpacing.xl),
              FilledButton.icon(
                key: const ValueKey('connections-start'),
                onPressed: onPlace,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Place someone'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

const _ownerNodeId = '__owner__';

class _ConnectionGraph extends StatefulWidget {
  const _ConnectionGraph({
    required this.people,
    required this.allPeople,
    required this.onPersonEdit,
    required this.unplacedCount,
    required this.onPlace,
  });

  final List<Person> people;
  final List<Person> allPeople;
  final ValueChanged<Person> onPersonEdit;
  final int unplacedCount;
  final VoidCallback onPlace;

  @override
  State<_ConnectionGraph> createState() => _ConnectionGraphState();
}

class _ConnectionGraphState extends State<_ConnectionGraph>
    with SingleTickerProviderStateMixin {
  static const _minimumScale = 0.35;
  static const _maximumScale = 2.4;

  /// Below this, names are more clutter than label, so they go.
  static const _labelScaleThreshold = 0.62;

  final TransformationController _transformation = TransformationController();

  /// Made up front rather than on first use: with animations off the first use
  /// was [dispose], and a ticker cannot be made while its widget is going away.
  late final Ticker _ticker;

  /// The graph's own surface, for turning a touch on the glass into a point
  /// among the nodes whatever the view has been panned or zoomed to.
  final GlobalKey _canvasKey = GlobalKey();

  GraphSimulation? _simulation;
  List<_GraphEdge> _graphEdges = const [];
  List<_RelationshipEdge> _relationships = const [];
  Map<String, int> _connectionCounts = const {};

  Size _viewportSize = Size.zero;
  Size _canvasSize = Size.zero;
  String? _layoutSignature;
  String? _selectedPersonId;

  /// Once somebody has panned or zoomed, the view is theirs and stops being
  /// re-framed underneath them.
  bool _viewAdjusted = false;

  bool _labelsVisible = true;

  bool _reduceMotion = false;

  /// Whoever the finger came down on, until it is clear whether it will drag.
  String? _touchedId;

  /// Whoever is being dragged, and where in them the finger has hold.
  String? _draggedId;
  Offset _grip = Offset.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _transformation.addListener(_onViewChanged);
  }

  @override
  void dispose() {
    _ticker.dispose();
    _transformation.removeListener(_onViewChanged);
    _transformation.dispose();
    super.dispose();
  }

  void _onViewChanged() {
    final visible =
        _transformation.value.getMaxScaleOnAxis() >= _labelScaleThreshold;
    if (visible != _labelsVisible) setState(() => _labelsVisible = visible);
  }

  void _onTick(Duration _) {
    final simulation = _simulation;
    if (simulation == null || !simulation.isRunning) {
      _ticker.stop();
      // One last framing, now that the shape has stopped changing.
      if (!_viewAdjusted) _fitGraph();
      return;
    }
    setState(simulation.step);
    if (!_viewAdjusted) _fitGraph();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final canvas = _graphCanvasSize(viewport, widget.people.length);
        final reduceMotion = MediaQuery.disableAnimationsOf(context);
        _reduceMotion = reduceMotion;
        _ensureLayout(viewport, canvas);

        final relationships = _relationships;
        final graphEdges = _graphEdges;
        final positions = {
          for (final node in _simulation!.nodes) node.id: node.position,
        };

        final selected = _selectedPersonId == null
            ? null
            : widget.people
                  .where((person) => person.id == _selectedPersonId)
                  .firstOrNull;
        final highlightedIds = <String>{};
        if (selected != null) {
          highlightedIds.add(selected.id);
          for (final edge in graphEdges) {
            if (edge.firstId == selected.id) highlightedIds.add(edge.secondId);
            if (edge.secondId == selected.id) highlightedIds.add(edge.firstId);
          }
        }

        return Semantics(
          container: true,
          label:
              'Interactive relationship graph with ${widget.people.length} '
              'people and ${relationships.length} connections between them. '
              'Pan or zoom the graph, then select a person to inspect their '
              'connections.',
          child: ClipRect(
            key: const ValueKey('connections-graph'),
            child: Stack(
              children: [
                Positioned.fill(
                  child: InteractiveViewer(
                    key: const ValueKey('connections-interactive-viewer'),
                    transformationController: _transformation,
                    constrained: false,
                    boundaryMargin: const EdgeInsets.all(240),
                    minScale: _minimumScale,
                    maxScale: _maximumScale,
                    panEnabled: true,
                    scaleEnabled: true,
                    // The graph re-frames itself while it is still settling.
                    // The moment somebody moves the view themselves, it is
                    // theirs and nothing moves it again.
                    onInteractionStart: (_) {
                      if (!_viewAdjusted) setState(() => _viewAdjusted = true);
                    },
                    child: SizedBox.fromSize(
                      key: _canvasKey,
                      size: canvas,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (details) =>
                            switch (_personAt(details.globalPosition)) {
                              final String near => _select(near),
                              null => _clearSelection(),
                            },
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fill(
                              child: ExcludeSemantics(
                                child: CustomPaint(
                                  painter: _ConnectionsPainter(
                                    positions: positions,
                                    edges: graphEdges,
                                    selectedPersonId: selected?.id,
                                    lineColor: Theme.of(
                                      context,
                                    ).colorScheme.onSurface,
                                    selectedLineColor: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                  ),
                                ),
                              ),
                            ),
                            _OwnerGraphNode(
                              position: positions[_ownerNodeId]!,
                              dimmed:
                                  selected != null &&
                                  !highlightedIds.contains(_ownerNodeId),
                              reduceMotion: reduceMotion,
                            ),
                            for (final person in widget.people)
                              _GraphPersonNode(
                                person: person,
                                position: positions[person.id]!,
                                connectionCount:
                                    _connectionCounts[person.id] ?? 0,
                                selected: selected?.id == person.id,
                                dimmed:
                                    selected != null &&
                                    !highlightedIds.contains(person.id),
                                // A name on every node at every zoom is what
                                // made the graph unreadable; zoomed out, the
                                // shape is the information.
                                showLabel:
                                    _labelsVisible ||
                                    selected?.id == person.id ||
                                    highlightedIds.contains(person.id),
                                reduceMotion: reduceMotion,
                                onSelect: () => _select(person.id),
                                onTouch: (at) =>
                                    _touchedId = _personAt(at) ?? person.id,
                                onTap: (at) =>
                                    _select(_personAt(at) ?? person.id),
                                onDragStart: (at) =>
                                    _startDrag(_touchedId ?? person.id, at),
                                onDragUpdate: _moveNode,
                                onDragEnd: _endDrag,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                // What is on the glass, said quietly, and how to move it until
                // somebody has.
                Positioned(
                  left: LuqaSpacing.lg,
                  right: LuqaSpacing.lg,
                  top: LuqaSpacing.sm,
                  child: IgnorePointer(
                    child: Text(
                      [
                        '${widget.people.length} '
                            '${widget.people.length == 1 ? 'person' : 'people'}'
                            ' · ${relationships.length} '
                            '${relationships.length == 1 ? 'link' : 'links'}',
                        if (!_viewAdjusted && selected == null)
                          'Drag people · Pinch to explore',
                      ].join('\n'),
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                // Everything that is pressed, along the bottom where a thumb
                // already is.
                Positioned(
                  left: LuqaSpacing.lg,
                  right: LuqaSpacing.lg,
                  bottom: LuqaSpacing.md,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: widget.unplacedCount == 0
                                ? const SizedBox.shrink()
                                : Align(
                                    alignment: Alignment.bottomLeft,
                                    child: TextButton.icon(
                                      key: const ValueKey(
                                        'connections-place-someone',
                                      ),
                                      onPressed: widget.onPlace,
                                      icon: const Icon(
                                        Icons.person_add_alt_1_outlined,
                                      ),
                                      label: Text(
                                        'Place ${widget.unplacedCount} more',
                                      ),
                                    ),
                                  ),
                          ),
                          _ViewControls(
                            onZoomIn: () => _zoomBy(1.25),
                            onFit: () {
                              // Asking for the frame back hands the view back
                              // with it.
                              setState(() => _viewAdjusted = false);
                              _fitGraph();
                            },
                            onZoomOut: () => _zoomBy(0.8),
                          ),
                        ],
                      ),
                      if (selected != null) ...[
                        const SizedBox(height: LuqaSpacing.sm),
                        _SelectedPersonBar(
                          person: selected,
                          connectionCount: _connectionCounts[selected.id] ?? 0,
                          onEdit: () => widget.onPersonEdit(selected),
                          onClose: _clearSelection,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Builds the graph and its simulation, and only when something about the
  /// graph actually changed — a rebuild per frame must not restart the layout.
  void _ensureLayout(Size viewport, Size canvas) {
    // Cheap enough to compute on every frame of the settling animation, which
    // is what this runs on: reading the people, not walking the edge list and
    // filtering it, and certainly not rebuilding the layout.
    final signature = [
      canvas.width.toStringAsFixed(0),
      canvas.height.toStringAsFixed(0),
      for (final person in widget.allPeople)
        '${person.id}:${person.closeness?.value}:'
            '${person.connections.map((c) => '${c.personId}${c.closeness.value}').join(',')}',
    ].join('|');

    final resized = _viewportSize != viewport;
    _viewportSize = viewport;
    _canvasSize = canvas;
    if (_reduceMotion && _ticker.isActive) {
      // Switched off while it was still settling: finish now, out of sight.
      _ticker.stop();
      _simulation?.warmUp(400);
    }
    if (_layoutSignature == signature) {
      if (resized) _fitAfterFrame(signature);
      return;
    }
    _layoutSignature = signature;

    final ids = {for (final person in widget.people) person.id};
    final relationships = _relationshipEdges(widget.allPeople)
        .where(
          (edge) => ids.contains(edge.first.id) && ids.contains(edge.second.id),
        )
        .toList(growable: false);

    _relationships = relationships;
    _graphEdges = [
      for (final person in widget.people)
        _GraphEdge(
          firstId: _ownerNodeId,
          secondId: person.id,
          closeness: person.closeness!,
          isOwnerRelationship: true,
        ),
      for (final relationship in relationships)
        _GraphEdge(
          firstId: relationship.first.id,
          secondId: relationship.second.id,
          closeness: relationship.closeness,
        ),
    ];
    _connectionCounts = {
      for (final person in widget.people)
        person.id: relationships
            .where((edge) => edge.contains(person.id))
            .length,
    };

    final previous = _simulation;
    final simulation = _simulation = _buildSimulation(canvas);
    if (previous == null) {
      // Opens on a shape rather than on a knot that untangles itself while
      // somebody is trying to read it. With animations off there is no settling
      // to watch, so the whole thing is resolved before the first frame.
      simulation.warmUp(_reduceMotion ? 400 : 55);
    } else {
      // One link changed, or one person arrived. Everybody else is where the
      // owner last saw them — and quite possibly where the owner put them — so
      // the change settles from there instead of dealing the graph again.
      simulation.resumeFrom(previous);
      if (_reduceMotion) simulation.warmUp(400);
      _followCanvas(simulation.center - previous.center, signature);
    }

    if (!widget.people.any((person) => person.id == _selectedPersonId)) {
      _selectedPersonId = null;
    }
    if (!widget.people.any((person) => person.id == _draggedId)) {
      _draggedId = null;
    }

    _wake();
    _fitAfterFrame(signature);
  }

  /// Runs the layout until it settles, unless the phone has been asked not to
  /// move things about.
  void _wake() {
    if (!_reduceMotion && !_ticker.isActive) _ticker.start();
  }

  void _fitAfterFrame(String signature) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_viewAdjusted && _layoutSignature == signature) {
        _fitGraph();
      }
    });
  }

  /// Keeps an adjusted view on what it was showing when the room around it
  /// grows. An unadjusted one is framed afresh anyway.
  void _followCanvas(Offset moved, String signature) {
    if (moved == Offset.zero || !_viewAdjusted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _layoutSignature != signature) return;
      final view = _transformation.value;
      final scale = view.getMaxScaleOnAxis();
      final at = view.getTranslation();
      _transformation.value = _viewMatrix(
        scale: scale,
        translation: Offset(at.x, at.y) - moved * scale,
      );
    });
  }

  /// Turns the roster into nodes and springs.
  ///
  /// The two numbers that decide whether this reads as clusters or as a ring:
  /// a link between two people pulls hard, and a link to the owner barely
  /// pulls at all. The owner's links are what every person has in common, so
  /// letting them set the layout is exactly what flattened it into a ring —
  /// they set a rough radius, and the friendships do the arranging.
  GraphSimulation _buildSimulation(Size canvas) {
    final center = Offset(canvas.width / 2, canvas.height / 2);
    final ordered = [...widget.people]
      ..sort((a, b) {
        final order = a.order.compareTo(b.order);
        return order != 0 ? order : a.id.compareTo(b.id);
      });

    const goldenAngle = math.pi * (3 - 2.23606797749979);
    final nodes = <GraphNode>[
      GraphNode(
        id: _ownerNodeId,
        position: center,
        radius: 34,
        charge: 2.4,
        // The one fixed point. Everything else is relative to it, and a
        // wandering "you" would make the picture harder to read every time.
        pinned: true,
      ),
      for (var i = 0; i < ordered.length; i++)
        GraphNode(
          id: ordered[i].id,
          // Seeded on a spiral rather than at random: a deterministic start is
          // what lets the same graph settle into the same picture twice.
          position:
              center +
              Offset.fromDirection(
                -math.pi / 2 + goldenAngle * i,
                96.0 + (4 - ordered[i].closeness!.value) * 22,
              ),
          // Sized to the avatar, not to the label. A radius that reserved
          // room for the name was the single thing keeping the graph from
          // having groups in it: with sixteen people, label-sized collision
          // circles pack the canvas solid and no group can pull itself
          // together. Names are allowed to overlap; faces are not.
          radius: 30,
          charge: 1 + (ordered[i].closeness!.value - 1) * 0.12,
        ),
    ];

    // Somebody with no friendships on the graph has only the one tie, so it
    // is the tie that has to place them — otherwise the repulsion exiles them
    // to the far edge and the whole picture shrinks to fit them in.
    final connected = <String>{
      for (final relationship in _relationships) ...[
        relationship.first.id,
        relationship.second.id,
      ],
    };

    final links = <GraphLink>[
      for (final person in ordered)
        GraphLink(
          sourceId: _ownerNodeId,
          targetId: person.id,
          distance: 112.0 + (4 - person.closeness!.value) * 44,
          strength: connected.contains(person.id) ? 0.12 : 0.55,
        ),
      for (final relationship in _relationships)
        GraphLink(
          sourceId: relationship.first.id,
          targetId: relationship.second.id,
          distance: 50.0 + (4 - relationship.closeness.value) * 26,
          strength: 0.85,
        ),
    ];

    return GraphSimulation(
      nodes: nodes,
      links: links,
      center: center,
      canvas: canvas,
    );
  }

  void _select(String personId) {
    if (_selectedPersonId == personId) return;
    setState(() => _selectedPersonId = personId);
  }

  void _clearSelection() {
    if (_selectedPersonId == null) return;
    setState(() => _selectedPersonId = null);
  }

  /// A point on the glass, as a point on the graph.
  Offset? _onCanvas(Offset global) =>
      switch (_canvasKey.currentContext?.findRenderObject()) {
        final RenderBox canvas => canvas.globalToLocal(global),
        _ => null,
      };

  /// Whose face a touch at [global] was meant for, if it was near any.
  ///
  /// Decided by distance rather than by whichever box is on top. The boxes are
  /// larger than the faces, so in a group they overlap and the last one drawn
  /// answered for its neighbours' edges; and zoomed out they are smaller than
  /// a fingertip, so a touch just beside somebody was a touch on nothing.
  String? _personAt(Offset global) {
    final point = _onCanvas(global);
    if (point == null) return null;
    // The avatar grows with the text setting, up to the same limit.
    final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
    final scale = _transformation.value.getMaxScaleOnAxis();
    final fingertip = kMinInteractiveDimension / 2 / scale;

    String? nearest;
    var shortest = double.infinity;
    for (final person in widget.people) {
      final position = _simulation?.node(person.id)?.position;
      if (position == null) continue;
      final face = _avatarSize(person.closeness!) * textScale;
      final centre = position + Offset(0, _faceTop + face / 2);
      final distance = (point - centre).distance;
      // Out to the corner of the square, or a fingertip if that is further.
      if (distance > math.max(face * 0.71, fingertip)) continue;
      if (distance < shortest) {
        shortest = distance;
        nearest = person.id;
      }
    }
    return nearest;
  }

  void _startDrag(String personId, Offset global) {
    final node = _simulation?.node(personId);
    final point = _onCanvas(global);
    if (node == null || point == null) return;
    _draggedId = personId;
    _grip = node.position - point;
    setState(() {
      _selectedPersonId = personId;
      _simulation!.hold(personId, node.position);
    });
    // Dragging is the one time the graph is expected to move under the view,
    // so the view stops chasing it.
    _viewAdjusted = true;
    _stir(0.4);
  }

  /// Puts the dragged person back under the finger, wherever it is now.
  void _moveNode(Offset global) {
    final personId = _draggedId;
    final point = _onCanvas(global);
    if (personId == null || point == null) return;
    setState(() => _simulation?.hold(personId, point + _grip));
    _stir(0.32);
  }

  /// Also what is called when a touch turns out to have been a tap, in which
  /// case nobody was being dragged and nothing should stir.
  void _endDrag() {
    final personId = _draggedId;
    _touchedId = null;
    _draggedId = null;
    if (personId == null) return;
    setState(() => _simulation?.release(personId));
    // Enough heat left for their friends to catch up with them.
    _stir(0.25);
  }

  void _stir(double heat) {
    if (_reduceMotion) return;
    _simulation?.reheat(to: heat);
    _wake();
  }

  void _zoomBy(double factor) {
    _viewAdjusted = true;
    if (_viewportSize.isEmpty || _canvasSize.isEmpty) return;
    final currentScale = _transformation.value.getMaxScaleOnAxis();
    final nextScale = (currentScale * factor).clamp(
      _minimumScale,
      _maximumScale,
    );
    final viewportCenter = Offset(
      _viewportSize.width / 2,
      _viewportSize.height / 2,
    );
    final sceneCenter = _transformation.toScene(viewportCenter);
    _transformation.value = _viewMatrix(
      scale: nextScale,
      translation: Offset(
        viewportCenter.dx - sceneCenter.dx * nextScale,
        viewportCenter.dy - sceneCenter.dy * nextScale,
      ),
    );
  }

  /// Frames what the graph actually occupies, not the canvas it was given.
  ///
  /// Fitting the canvas was why the graph opened small and far away: the room
  /// the nodes have to spread into is much larger than the room they end up
  /// using, and the empty margin was being fitted along with them.
  void _fitGraph() {
    final simulation = _simulation;
    if (simulation == null || _viewportSize.isEmpty) return;

    final occupied = simulation.occupied.inflate(LuqaSpacing.lg);
    if (occupied.width <= 0 || occupied.height <= 0) return;

    // Framed into what the count above and the controls below leave clear,
    // so nobody opens underneath them — and in from the edges, which no frame
    // marks any more.
    const above = 40.0;
    const below = 64.0;
    const side = LuqaSpacing.md;
    final room = Size(
      math.max(1, _viewportSize.width - side * 2),
      math.max(1, _viewportSize.height - above - below),
    );

    final scale = math
        .min(room.width / occupied.width, room.height / occupied.height)
        .clamp(_minimumScale, 1.0);

    _transformation.value = _viewMatrix(
      scale: scale,
      translation: Offset(
        side +
            (room.width - occupied.width * scale) / 2 -
            occupied.left * scale,
        above +
            (room.height - occupied.height * scale) / 2 -
            occupied.top * scale,
      ),
    );
  }
}

/// Zoom and fit, one quiet stack.
class _ViewControls extends StatelessWidget {
  const _ViewControls({
    required this.onZoomIn,
    required this.onFit,
    required this.onZoomOut,
  });

  final VoidCallback onZoomIn;
  final VoidCallback onFit;
  final VoidCallback onZoomOut;

  @override
  Widget build(BuildContext context) => Material(
    color: LuqaPalette.of(context).raised,
    borderRadius: BorderRadius.circular(LuqaRadii.control),
    clipBehavior: Clip.antiAlias,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const ValueKey('connections-zoom-in'),
          tooltip: 'Zoom in',
          onPressed: onZoomIn,
          icon: const Icon(Icons.add_rounded),
        ),
        IconButton(
          key: const ValueKey('connections-fit-view'),
          tooltip: 'Fit graph',
          onPressed: onFit,
          icon: const Icon(Icons.center_focus_strong_outlined),
        ),
        IconButton(
          key: const ValueKey('connections-zoom-out'),
          tooltip: 'Zoom out',
          onPressed: onZoomOut,
          icon: const Icon(Icons.remove_rounded),
        ),
      ],
    ),
  );
}

Matrix4 _viewMatrix({required double scale, required Offset translation}) {
  final matrix = Matrix4.identity();
  matrix
    ..setEntry(0, 0, scale)
    ..setEntry(1, 1, scale)
    ..setEntry(2, 2, scale)
    ..setTranslationRaw(translation.dx, translation.dy, 0);
  return matrix;
}

Size _graphCanvasSize(Size viewport, int peopleCount) {
  final aspectRatio = (viewport.width / viewport.height).clamp(0.66, 1.6);
  final area = math.max(
    viewport.width * viewport.height * 1.25,
    (peopleCount + 1) * 32000.0,
  );
  final densityWidth = math.sqrt(area * aspectRatio);
  return Size(
    math.max(520.0, densityWidth),
    math.max(720.0, densityWidth / aspectRatio),
  );
}

class _OwnerGraphNode extends StatelessWidget {
  const _OwnerGraphNode({
    required this.position,
    required this.dimmed,
    required this.reduceMotion,
  });

  final Offset position;
  final bool dimmed;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: position.dx - 34,
      top: position.dy - 34,
      width: 68,
      height: 68,
      child: AnimatedOpacity(
        duration: reduceMotion ? Duration.zero : LuqaMotion.state,
        curve: LuqaMotion.curve,
        opacity: dimmed ? 0.45 : 1,
        child: Semantics(
          label: 'You, connected to every person in this graph',
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                'You',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.onPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Where a face starts, measured up from the point its node is laid out at.
const _faceTop = -40.0 + 5;

double _avatarSize(Closeness closeness) => 38.0 + closeness.value * 3;

class _GraphPersonNode extends StatelessWidget {
  const _GraphPersonNode({
    required this.person,
    required this.position,
    required this.connectionCount,
    required this.selected,
    required this.dimmed,
    required this.showLabel,
    required this.reduceMotion,
    required this.onSelect,
    required this.onTouch,
    required this.onTap,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final Person person;
  final Offset position;
  final int connectionCount;
  final bool selected;
  final bool dimmed;
  final bool showLabel;
  final bool reduceMotion;

  /// Chosen by something that knows exactly who it means: a screen reader, or
  /// a pointer hovering.
  final VoidCallback onSelect;

  /// The rest are touches, and say where on the glass they were.
  final ValueChanged<Offset> onTouch;
  final ValueChanged<Offset> onTap;
  final ValueChanged<Offset> onDragStart;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    final level = person.closeness!;
    final avatarSize = _avatarSize(level);
    final duration = reduceMotion ? Duration.zero : LuqaMotion.state;
    // Large text needs a wider name and more room below the face; the face
    // itself stays where the layout put it.
    final grown = (MediaQuery.textScalerOf(context).scale(1) - 1)
        .clamp(0.0, 2.0)
        .toDouble();
    final width = 100 + grown * 60;
    return Positioned(
      left: position.dx - width / 2,
      top: position.dy - 40,
      width: width,
      height: 80 + grown * 60,
      child: AnimatedScale(
        duration: duration,
        curve: LuqaMotion.curve,
        scale: selected ? 1.08 : 1,
        child: Semantics(
          button: true,
          selected: selected,
          label:
              '${person.displayName}, ${level.label}, '
              '$connectionCount '
              '${connectionCount == 1 ? 'connection' : 'connections'}',
          hint: 'Tap to show their network. Drag to rearrange.',
          onTap: onSelect,
          child: MouseRegion(
            cursor: SystemMouseCursors.grab,
            onEnter: (_) => onSelect(),
            child: GestureDetector(
              key: ValueKey('connection-node-${person.id}'),
              behavior: HitTestBehavior.translucent,
              // A screen reader's tap has no position to go by, so it is
              // answered above instead.
              excludeFromSemantics: true,
              onTapUp: (details) => onTap(details.globalPosition),
              onPanDown: (details) => onTouch(details.globalPosition),
              onPanStart: (details) => onDragStart(details.globalPosition),
              onPanUpdate: (details) => onDragUpdate(details.globalPosition),
              onPanEnd: (_) => onDragEnd(),
              onPanCancel: onDragEnd,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Somebody outside the chosen network steps back by their
                  // face, not by their name: a name faded with it could not
                  // be read.
                  AnimatedOpacity(
                    duration: duration,
                    curve: LuqaMotion.curve,
                    opacity: dimmed ? 0.35 : 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        // Follows the face at the distance of its padding.
                        borderRadius: BorderRadius.circular(
                          LuqaRadii.compact + 5,
                        ),
                        border: Border.all(
                          color: selected
                              ? Theme.of(context).colorScheme.primary
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        // Opaque behind the tint, so the lines meeting here
                        // stop at the face instead of crossing it.
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Theme.of(context).scaffoldBackgroundColor,
                            borderRadius: BorderRadius.circular(
                              LuqaRadii.compact,
                            ),
                          ),
                          child: PersonAvatar(
                            name: person.name,
                            colorValue: person.colorValue,
                            emoji: person.emoji,
                            size: avatarSize,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: LuqaSpacing.xxs),
                  AnimatedOpacity(
                    duration: duration,
                    curve: LuqaMotion.curve,
                    opacity: showLabel ? 1 : 0,
                    child: Text(
                      person.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: dimmed
                            ? Theme.of(context).colorScheme.onSurfaceVariant
                            : null,
                        fontWeight: selected ? FontWeight.w700 : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GraphEdge {
  const _GraphEdge({
    required this.firstId,
    required this.secondId,
    required this.closeness,
    this.isOwnerRelationship = false,
  });

  final String firstId;
  final String secondId;
  final Closeness closeness;
  final bool isOwnerRelationship;

  bool contains(String nodeId) => firstId == nodeId || secondId == nodeId;
}

class _ConnectionsPainter extends CustomPainter {
  const _ConnectionsPainter({
    required this.positions,
    required this.edges,
    required this.selectedPersonId,
    required this.lineColor,
    required this.selectedLineColor,
  });

  final Map<String, Offset> positions;
  final List<_GraphEdge> edges;
  final String? selectedPersonId;
  final Color lineColor;
  final Color selectedLineColor;

  @override
  void paint(Canvas canvas, Size size) {
    // One paint, reconfigured per line: this repaints every frame while the
    // layout is settling, so an allocation per edge per frame is real work.
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    // Ties to the owner last, over the top of nothing: they are the least
    // informative lines on the graph — everybody has one — and drawing them
    // first keeps them behind the friendships that carry the shape.
    final ordered = [
      for (final edge in edges)
        if (edge.isOwnerRelationship) edge,
      for (final edge in edges)
        if (!edge.isOwnerRelationship) edge,
    ];

    for (final edge in ordered) {
      final first = positions[edge.firstId];
      final second = positions[edge.secondId];
      if (first == null || second == null) continue;

      final strength = edge.closeness.value;
      final selected =
          selectedPersonId != null && edge.contains(selectedPersonId!);
      final unrelated = selectedPersonId != null && !selected;

      final double alpha;
      if (selected) {
        alpha = 0.75;
      } else if (unrelated) {
        alpha = 0.08;
      } else if (edge.isOwnerRelationship) {
        // Just enough to read as attached, not enough to add to the tangle.
        alpha = 0.055 + strength * 0.012;
      } else {
        alpha = 0.10 + strength * 0.055;
      }

      line
        ..strokeWidth = selected
            ? 1.5 + strength * 0.7
            : (edge.isOwnerRelationship ? 0.7 : 0.75 + strength * 0.35)
        ..color = (selected ? selectedLineColor : lineColor).withValues(
          alpha: alpha,
        );
      canvas.drawLine(first, second, line);
    }
  }

  @override
  bool shouldRepaint(covariant _ConnectionsPainter oldDelegate) =>
      oldDelegate.positions != positions ||
      oldDelegate.edges != edges ||
      oldDelegate.selectedPersonId != selectedPersonId ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.selectedLineColor != selectedLineColor;
}

class _SelectedPersonBar extends StatelessWidget {
  const _SelectedPersonBar({
    required this.person,
    required this.connectionCount,
    required this.onEdit,
    required this.onClose,
  });

  final Person person;
  final int connectionCount;
  final VoidCallback onEdit;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey('connections-selection'),
      color: LuqaPalette.of(context).raised,
      borderRadius: BorderRadius.circular(LuqaRadii.control),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          LuqaSpacing.sm,
          LuqaSpacing.xs,
          LuqaSpacing.xs,
          LuqaSpacing.xs,
        ),
        child: Row(
          children: [
            PersonAvatar(
              name: person.name,
              colorValue: person.colorValue,
              emoji: person.emoji,
              size: 36,
            ),
            const SizedBox(width: LuqaSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    person.displayName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  Text(
                    '$connectionCount '
                    '${connectionCount == 1 ? 'connection' : 'connections'} · '
                    '${person.closeness!.label} to you',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              key: const ValueKey('connections-edit-selected'),
              tooltip: 'Edit relationships',
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              tooltip: 'Clear selection',
              onPressed: onClose,
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

class _PersonPicker extends StatelessWidget {
  const _PersonPicker({required this.people});

  final List<Person> people;

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (context, scrollController) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              LuqaSpacing.lg,
              LuqaSpacing.sm,
              LuqaSpacing.lg,
              LuqaSpacing.md,
            ),
            child: Text(
              'Place someone',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          const Divider(),
          Expanded(
            child: ListView.separated(
              controller: scrollController,
              padding: EdgeInsets.only(
                bottom: LuqaSpacing.lg + MediaQuery.paddingOf(context).bottom,
              ),
              itemCount: people.length,
              separatorBuilder: (context, index) => const Divider(),
              itemBuilder: (context, index) {
                final person = people[index];
                return ListTile(
                  key: ValueKey('connections-place-${person.id}'),
                  leading: PersonAvatar(
                    name: person.name,
                    colorValue: person.colorValue,
                    emoji: person.emoji,
                  ),
                  title: Text(person.displayName),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).pop(person.id),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _RelationshipEditor extends ConsumerStatefulWidget {
  const _RelationshipEditor({required this.personId});

  final String personId;

  @override
  ConsumerState<_RelationshipEditor> createState() =>
      _RelationshipEditorState();
}

class _RelationshipEditorState extends ConsumerState<_RelationshipEditor> {
  String? _newPersonId;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(peopleControllerProvider);
    final person = state.byId(widget.personId);
    if (person == null) return const SizedBox.shrink();

    final people = state.listed;
    final edges = _relationshipEdges(people);
    final connected = [
      for (final edge in edges)
        if (edge.contains(person.id)) edge,
    ];
    final connectedIds = {
      for (final edge in connected) edge.other(person.id).id,
    };
    final candidates = [
      for (final other in people)
        if (other.id != person.id &&
            other.closeness != null &&
            !connectedIds.contains(other.id))
          other,
    ];
    // Somebody chosen a moment ago can be linked, unplaced or deleted by a
    // sync before a level is picked, and a dropdown may not be set to somebody
    // it does not list.
    final newPersonId = candidates.any((other) => other.id == _newPersonId)
        ? _newPersonId
        : null;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.82,
      minChildSize: 0.55,
      maxChildSize: 0.96,
      builder: (context, scrollController) => ListView(
        controller: scrollController,
        padding: EdgeInsets.fromLTRB(
          LuqaSpacing.lg,
          LuqaSpacing.sm,
          LuqaSpacing.lg,
          LuqaSpacing.xl + MediaQuery.viewInsetsOf(context).bottom,
        ),
        children: [
          Row(
            children: [
              PersonAvatar(
                name: person.name,
                colorValue: person.colorValue,
                emoji: person.emoji,
                size: 48,
              ),
              const SizedBox(width: LuqaSpacing.md),
              Expanded(
                child: Text(
                  person.displayName,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: 'Open profile',
                onPressed: () {
                  Navigator.of(context).pop();
                  context.push('/people/${person.id}');
                },
                icon: const Icon(Icons.open_in_new_rounded),
              ),
            ],
          ),
          const SizedBox(height: LuqaSpacing.xl),
          Text(
            'How close are you?',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: LuqaSpacing.sm),
          Wrap(
            spacing: LuqaSpacing.sm,
            runSpacing: LuqaSpacing.sm,
            children: [
              for (final level in Closeness.values.reversed)
                ChoiceChip(
                  key: ValueKey(
                    'connections-closeness-${person.id}-${level.value}',
                  ),
                  label: Text(level.label),
                  selected: person.closeness == level,
                  onSelected: (_) => ref
                      .read(peopleControllerProvider.notifier)
                      .setCloseness(person.id, level),
                ),
            ],
          ),
          if (person.closeness != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: ValueKey('connections-unplace-${person.id}'),
                onPressed: () async {
                  await ref
                      .read(peopleControllerProvider.notifier)
                      .setCloseness(person.id, null);
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: const Text('Remove from graph'),
              ),
            ),
          ],
          const SizedBox(height: LuqaSpacing.xl),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Connected to',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text(
                '${connected.length}',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: LuqaSpacing.sm),
          if (connected.isEmpty)
            Text(
              'No links yet. Add the people they are close to.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            )
          else
            for (final edge in connected)
              _ConnectionRow(
                edge: edge,
                person: person,
                onChanged: (level) => ref
                    .read(peopleControllerProvider.notifier)
                    .setConnection(
                      firstPersonId: person.id,
                      secondPersonId: edge.other(person.id).id,
                      closeness: level,
                    ),
              ),
          const SizedBox(height: LuqaSpacing.lg),
          if (candidates.isEmpty)
            Text(
              people.length <= 1
                  ? 'Place another person before adding a link.'
                  : 'Everyone placed in the graph is already connected here.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            )
          else ...[
            DropdownButtonFormField<String>(
              key: const ValueKey('connections-add-person'),
              initialValue: newPersonId,
              decoration: const InputDecoration(labelText: 'Add a connection'),
              items: [
                for (final candidate in candidates)
                  DropdownMenuItem(
                    value: candidate.id,
                    child: Text(candidate.displayName),
                  ),
              ],
              onChanged: (value) => setState(() => _newPersonId = value),
            ),
            if (newPersonId != null) ...[
              const SizedBox(height: LuqaSpacing.md),
              Text(
                'How close are they to each other?',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: LuqaSpacing.sm),
              Wrap(
                spacing: LuqaSpacing.sm,
                runSpacing: LuqaSpacing.sm,
                children: [
                  for (final level in Closeness.values.reversed)
                    ActionChip(
                      key: ValueKey('connections-add-level-${level.value}'),
                      label: Text(level.label),
                      onPressed: () async {
                        final saved = await ref
                            .read(peopleControllerProvider.notifier)
                            .setConnection(
                              firstPersonId: person.id,
                              secondPersonId: newPersonId,
                              closeness: level,
                            );
                        if (saved && mounted) {
                          setState(() => _newPersonId = null);
                        }
                      },
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _ConnectionRow extends StatelessWidget {
  const _ConnectionRow({
    required this.edge,
    required this.person,
    required this.onChanged,
  });

  final _RelationshipEdge edge;
  final Person person;
  final ValueChanged<Closeness?> onChanged;

  @override
  Widget build(BuildContext context) {
    final other = edge.other(person.id);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: PersonAvatar(
        name: other.name,
        colorValue: other.colorValue,
        emoji: other.emoji,
      ),
      title: Text(other.displayName),
      subtitle: Text(edge.closeness.label),
      // Wrapped, because a menu takes a null choice to mean it was dismissed
      // and tells nobody — which made removing a link the one item that did
      // nothing.
      trailing: PopupMenuButton<({Closeness? level})>(
        key: ValueKey('connection-edit-${person.id}-${other.id}'),
        tooltip: 'Edit connection',
        onSelected: (choice) => onChanged(choice.level),
        itemBuilder: (context) => [
          for (final level in Closeness.values.reversed)
            PopupMenuItem(value: (level: level), child: Text(level.label)),
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: (level: null),
            child: Text('Remove connection'),
          ),
        ],
      ),
    );
  }
}

class _RelationshipEdge {
  const _RelationshipEdge({
    required this.first,
    required this.second,
    required this.closeness,
  });

  final Person first;
  final Person second;
  final Closeness closeness;

  bool contains(String personId) =>
      first.id == personId || second.id == personId;

  Person other(String personId) => first.id == personId ? second : first;
}

/// Who somebody is connected to, on their own page. The links are the ones
/// drawn in the graph, and are changed in the same editor.
class PersonConnectionsSection extends ConsumerWidget {
  const PersonConnectionsSection({required this.person, super.key});

  final Person person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listed = ref.watch(peopleControllerProvider).listed;
    final connected = [
      for (final edge in _relationshipEdges([
        ...listed,
        // An archived person is not listed, and still has their own links.
        if (person.archived) person,
      ]))
        if (edge.contains(person.id)) edge,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LuqaSectionHeader(
          'Connections',
          actionLabel: connected.isEmpty ? 'Connect' : 'Edit',
          onAction: () => ConnectionsView.editPerson(context, ref, person.id),
        ),
        ...dividedRows([
          for (final edge in connected)
            PersonRow(
              key: ValueKey('linked-${edge.other(person.id).id}'),
              person: edge.other(person.id),
              detail: edge.closeness.label,
              onTap: () => context.push('/people/${edge.other(person.id).id}'),
            ),
        ]),
      ],
    );
  }
}

List<_RelationshipEdge> _relationshipEdges(List<Person> people) {
  final byId = {for (final person in people) person.id: person};
  final byPair = <String, _RelationshipEdge>{};
  for (final owner in people) {
    for (final connection in owner.connections) {
      final other = byId[connection.personId];
      if (other == null || other.id == owner.id) continue;
      final ids = [owner.id, other.id]..sort();
      final key = '${ids.first}\u0000${ids.last}';
      final existing = byPair[key];
      if (existing == null ||
          connection.closeness.value > existing.closeness.value) {
        byPair[key] = _RelationshipEdge(
          first: owner,
          second: other,
          closeness: connection.closeness,
        );
      }
    }
  }
  final edges = byPair.values.toList(growable: false);
  edges.sort((a, b) {
    final first = a.first.displayName.compareTo(b.first.displayName);
    return first != 0
        ? first
        : a.second.displayName.compareTo(b.second.displayName);
  });
  return edges;
}
