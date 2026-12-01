import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';

import 'domain.dart';
import 'store.dart';
import 'widgets.dart';

class GraphPage extends StatefulWidget {
  final AppStore store;
  final bool relation;
  final (String, int)? target;
  const GraphPage({
    super.key,
    required this.store,
    required this.relation,
    this.target,
  });
  @override
  State<GraphPage> createState() => _GraphPageState();
}

class _GraphPageState extends State<GraphPage> {
  final transform = TransformationController();
  final undo = <Json>[], redo = <Json>[];
  bool connecting = false, locking = false;
  String? source;
  String? selectedPlotNode, plotInteractionMode;
  final relationOffsets = <String, Offset>{};
  Size? framedViewport;
  bool plotFramed = false;
  String? locatedPlotNode;
  Size? locatedPlotViewport;
  String? framedFocus, priorFocus;
  RelationLayout? relationLayout;
  List<_GraphEdge> sceneEdges = const [];
  (String, int)? handledTarget;
  Size viewport = const Size(400, 600);
  AppStore get s => widget.store;
  Json get p => s.current;
  bool get rel => widget.relation;
  double get toolbarIconWidth => viewport.width < 340 ? 36 : 40;
  String get nodeKey => rel ? 'people' : 'plotNodes';
  String get edgeKey => rel ? 'relations' : 'plotEdges';
  String get viewKey => rel ? 'relationView' : 'plotView';
  List<Json> get nodes => objects(p, nodeKey);
  List<Json> get edges => objects(p, edgeKey);
  String get mode =>
      rel ? '全部' : p[viewKey]['mode'] ?? s.settings['defaultMode'];
  String get lineStyle =>
      rel ? 'straight' : s.settings['graphLineStyle'] ?? 'curve';
  String? get focusId {
    final stored = p[viewKey]['focus'];
    return nodes.any((n) => n['id'] == stored)
        ? stored
        : nodes.firstOrNull?['id'];
  }

  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  Json snapshot() => {
    nodeKey: clone<List>(p[nodeKey]),
    edgeKey: clone<List>(p[edgeKey]),
    if (rel) ...{
      'focus': focusId,
      'offsets': Map<String, Offset>.of(relationOffsets),
    },
    'links': {
      for (final t in objects(p, 'tools'))
        for (final e in objects(t, 'entries'))
          e['id'] as String: clone<List>(e['links']),
    },
  };
  void checkpoint() {
    undo.add(snapshot());
    if (undo.length > 40) undo.removeAt(0);
    redo.clear();
  }

  void restore(Json state) {
    final before = nodes.map((n) => n['id']).toSet();
    p[nodeKey] = state[nodeKey];
    p[edgeKey] = state[edgeKey];
    if (rel && state['focus'] == focusId) {
      relationOffsets
        ..clear()
        ..addAll(state['offsets'] as Map<String, Offset>);
    }
    final restored = nodes.map((n) => n['id']).toSet().difference(before);
    final valid = {
      ...objects(p, 'plotNodes').map((n) => n['id']),
      ...objects(p, 'people').map((n) => n['id']),
    };
    for (final t in objects(p, 'tools')) {
      for (final e in objects(t, 'entries')) {
        final links = state['links'][e['id']];
        e['links'] = <dynamic>{
          ...(e['links'] as List).where(valid.contains),
          if (links is List) ...links.where(restored.contains),
        }.toList();
      }
    }
    source = null;
    connecting = false;
    locking = false;
    s.changed();
    setState(() {});
  }

  void history(bool backward) {
    final from = backward ? undo : redo, to = backward ? redo : undo;
    if (from.isEmpty) return;
    to.add(snapshot());
    restore(from.removeLast());
  }

  void saveView({bool force = false}) {
    final v = transform.value;
    final old = p[viewKey] as Json;
    final x = v.storage[12], y = v.storage[13], scale = v.getMaxScaleOnAxis();
    if (!force &&
        old['x'] == x &&
        old['y'] == y &&
        old['scale'] == scale &&
        old['mode'] == mode) {
      return;
    }
    p[viewKey] = {...old, 'x': x, 'y': y, 'scale': scale, 'mode': mode};
    s.changed();
  }

  Color color(String type) => rel
      ? Theme.of(context).colorScheme.primary
      : palette[plotTypes.indexOf(type).clamp(0, 2)];

  Rect get plotFrame => Rect.fromLTRB(
    16,
    math.min(78.0, viewport.height / 3),
    math.max(16.0, viewport.width - 16),
    viewport.height - math.min(58.0, viewport.height / 3),
  );

  void fit({bool persist = true}) {
    if (rel) {
      relationOffsets.clear();
      frameRelation();
      return;
    }
    locatedPlotNode = null;
    if (nodes.isEmpty) {
      transform.value = Matrix4.identity();
      if (persist) saveView();
      return;
    }
    final minX = nodes.map((n) => (n['x'] as num).toDouble()).reduce(math.min),
        minY = nodes.map((n) => (n['y'] as num).toDouble()).reduce(math.min),
        maxX = nodes
            .map((n) => (n['x'] as num).toDouble() + 180)
            .reduce(math.max),
        maxY = nodes
            .map((n) => (n['y'] as num).toDouble() + 100)
            .reduce(math.max);
    final frame = plotFrame;
    final scale = math
        .min(frame.width / (maxX - minX), frame.height / (maxY - minY))
        .clamp(.1, 1.0);
    transform.value = Matrix4.identity()
      ..translateByDouble(
        frame.center.dx - (minX + maxX) / 2 * scale,
        frame.center.dy - (minY + maxY) / 2 * scale,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, scale, 1);
    if (persist) saveView();
    setState(() {});
  }

  void locate(Json n) {
    if (rel) {
      priorFocus = focusId;
      p[viewKey]['focus'] = n['id'];
      relationOffsets.clear();
      frameRelation();
      return;
    }
    final typeChanged = mode != n['type'];
    p[viewKey]['mode'] = n['type'];
    selectedPlotNode = null;
    connecting = false;
    locking = false;
    source = null;
    locatedPlotNode = n['id'];
    frameLocatedPlotNode(n, forceSave: typeChanged);
  }

  void frameLocatedPlotNode(Json n, {bool forceSave = false}) {
    locatedPlotViewport = viewport;
    final frame = plotFrame;
    final maxScale = math
        .min(
          frame.width / graphNodeSize.width,
          frame.height / graphNodeSize.height,
        )
        .clamp(.1, 3.0);
    final scale = math
        .max(.72, transform.value.getMaxScaleOnAxis())
        .clamp(.1, maxScale);
    framePlotNode(n, scale, frame.center);
    saveView(force: forceSave);
    setState(() {});
  }

  void framePlotNode(Json n, double scale, Offset anchor) {
    transform.value = Matrix4.identity()
      ..translateByDouble(
        anchor.dx - ((n['x'] as num) + 90) * scale,
        anchor.dy - ((n['y'] as num) + 50) * scale,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, scale, 1);
  }

  void frameRelation({bool persist = true}) {
    final focusChanged = framedFocus != focusId;
    framedViewport = viewport;
    framedFocus = focusId;
    final center = relationScreenCenter(viewport);
    transform.value = Matrix4.translationValues(
      center.dx - relationOrigin.dx,
      center.dy - relationOrigin.dy,
      0,
    );
    if (persist) saveView(force: focusChanged);
    setState(() {});
  }

  Future<void> find() async {
    final graphEdges = edges;
    final selected = await showSearch<String?>(
      context: context,
      delegate: NodeSearch(
        rel ? nodes : plotSearchOrder(nodes, graphEdges),
        relation: rel,
        roots: rel
            ? const {}
            : (graphEdges.map((edge) => edge['from'] as String).toSet()
                ..removeAll(graphEdges.map((edge) => edge['to']))),
      ),
    );
    if (!mounted || selected == null) return;
    final node = nodes.where((n) => n['id'] == selected).firstOrNull;
    if (node != null) locate(node);
  }

  Future<void> editNode([Json? original, Offset? at]) async {
    final position = original == null ? availablePosition(at) : null;
    if (original == null && position == null) {
      message(context, '添加失败：当前屏幕没有能容纳节点的空位');
      return;
    }
    final draft = clone<Json>(
      original ??
          {
            'id': uid(),
            'title': '',
            'body': '',
            'chapter': '',
            'role': '',
            'age': '',
            'type': rel ? '未知' : mode,
            'x': position!.dx,
            'y': position.dy,
            'created': now(),
            'updated': now(),
          },
    );
    final result = await Navigator.push<Json>(
      context,
      MaterialPageRoute(
        builder: (_) => NodeEditor(
          draft: draft,
          relation: rel,
          connections: original == null
              ? 0
              : edges
                    .where(
                      (e) =>
                          e['from'] == original['id'] ||
                          e['to'] == original['id'],
                    )
                    .length,
          existing: original != null,
          materials: original == null
              ? const []
              : [
                  for (final tool in objects(p, 'tools'))
                    for (final entry in objects(tool, 'entries'))
                      if ((entry['links'] as List).contains(original['id']))
                        (library: tool['name'] as String, entry: entry),
                ],
        ),
      ),
    );
    if (!mounted || result == null || mapEquals(result, original)) return;
    final next = original == null ? availablePosition(at) : null;
    if (original == null) {
      if (next == null) {
        message(context, '添加失败：当前屏幕没有能容纳节点的空位');
        return;
      }
      result['x'] = next.dx.clamp(0.0, 4800.0);
      result['y'] = next.dy.clamp(0.0, 4800.0);
    }
    checkpoint();
    if (result['delete'] == true) {
      removeNode(p, result['id'], rel);
    } else if (original == null) {
      final focus = rel ? focusId : null;
      nodes.add(result);
      if (rel && focus != null) {
        final id = result['id'] as String;
        final layout = buildRelationLayout(
          viewport,
          nodes,
          edges,
          focus,
          relationOffsets,
          priorFocus,
        );
        final card = layout.cards[id]!;
        relationOffsets[id] = next! - card.topLeft;
      }
    } else {
      result['updated'] = now();
      nodes[nodes.indexOf(original)] = result;
    }
    if (!rel &&
        result['delete'] != true &&
        result['type'] != original?['type']) {
      p[viewKey]['mode'] = result['type'];
    }
    await saveEdit();
  }

  Offset? availablePosition(Offset? at) {
    final top = connecting || locking ? 78.0 : 54.0;
    if (viewport.width <= 12 || viewport.height <= top + 6) return null;
    final visible = Rect.fromPoints(
      transform.toScene(Offset(6, top)),
      transform.toScene(Offset(viewport.width - 6, viewport.height - 6)),
    );
    final historyLeft = leftHanded(s.settings) ? 0.0 : viewport.width - 108;
    final historyButtons = Rect.fromPoints(
      transform.toScene(Offset(historyLeft, viewport.height - 60)),
      transform.toScene(Offset(historyLeft + 108, viewport.height)),
    );
    final layout = relationLayout;
    return findNodeSpace(
      visible,
      [
        if (layout != null)
          for (final card in layout.cards.values) card.inflate(8),
        ?layout?.more,
        if (layout == null)
          for (final n in nodes)
            Rect.fromLTWH(
              (n['x'] as num).toDouble(),
              (n['y'] as num).toDouble(),
              graphNodeSize.width,
              graphNodeSize.height,
            ),
        historyButtons,
      ],
      at ?? visible.center,
      size: rel ? _relationCardSize(viewport) : graphNodeSize,
    );
  }

  Future<void> saveEdit() async {
    s.changed();
    setState(() {});
    if (!await s.save() && mounted) {
      message(context, '自动保存失败，编辑内容仍在当前项目');
    }
  }

  Future<void> tapped(Json node) async {
    if (locking) {
      checkpoint();
      if (node['locked'] == true) {
        node.remove('locked');
      } else {
        node['locked'] = true;
      }
      node['updated'] = now();
      locking = false;
      await saveEdit();
      return;
    }
    if (!connecting) {
      if (rel && node['id'] != focusId) {
        locate(node);
        return;
      }
      if (!rel && node['type'] != mode) {
        if (selectedPlotNode != node['id']) {
          setState(() {
            selectedPlotNode = node['id'];
          });
          return;
        }
        p[viewKey]['mode'] = node['type'];
        s.changed();
      }
      if (selectedPlotNode != null) {
        setState(() => selectedPlotNode = null);
      }
      await editNode(node);
      return;
    }
    if (source == null) {
      setState(() => source = node['id']);
      return;
    }
    final edge = {
      'id': uid(),
      'from': source,
      'to': node['id'],
      if (rel) ...{
        'forward': '',
        'reverse': '',
      } else ...{
        'type': mode,
        'note': '',
      },
    };
    if (rel) {
      if (edge['from'] == edge['to']) {
        message(context, '不能连接自身');
        return;
      }
      final existing = edges
          .where((e) => sameRelationPair(e, edge))
          .firstOrNull;
      await editEdge(existing ?? edge, isNew: existing == null);
      return;
    }
    try {
      validateEdge(p, edge, rel);
      checkpoint();
      edges.add(edge);
      s.changed();
      setState(() => source = null);
    } on FormatException catch (e) {
      message(context, e.message.toString());
    }
  }

  Future<void> editEdge(Json original, {bool isNew = false}) async {
    final result = await Navigator.push<Json>(
      context,
      MaterialPageRoute(
        builder: (_) => EdgeEditor(
          draft: clone<Json>(original),
          project: p,
          relation: rel,
          isNew: isNew,
        ),
      ),
    );
    if (!mounted || result == null || (!isNew && mapEquals(result, original))) {
      return;
    }
    if (result['delete'] != true) {
      try {
        validateEdge(p, result, rel, excluding: isNew ? null : original['id']);
      } on FormatException catch (e) {
        if (mounted) message(context, e.message.toString());
        return;
      }
    }
    checkpoint();
    if (result['delete'] == true) {
      edges.removeWhere((e) => e['id'] == result['id']);
    } else if (isNew) {
      edges.add(result);
    } else {
      edges[edges.indexOf(original)] = result;
    }
    if (rel && (isNew || result['delete'] == true)) {
      final focus = focusId;
      if (original['from'] == focus) relationOffsets.remove(original['to']);
      if (original['to'] == focus) relationOffsets.remove(original['from']);
    }
    setState(() => source = null);
    await saveEdit();
  }

  void edgeHit(Offset at) {
    if (selectedPlotNode != null) {
      setState(() => selectedPlotNode = null);
    }
    Json? found;
    double best = 16 / transform.value.getMaxScaleOnAxis();
    for (final geometry in sceneEdges) {
      if (!geometry.bounds.inflate(best).contains(at)) continue;
      final distance = distanceToEdge(geometry.path, at, radius: best);
      if (distance < best) {
        best = distance;
        found = geometry.edge;
      }
    }
    if (found != null) editEdge(found);
  }

  Future<void> showMorePeople(List<Json> people) async {
    final focus = focusId;
    final links = {
      for (final edge in edges)
        if (edge['from'] == focus)
          edge['to']: edge
        else if (edge['to'] == focus)
          edge['from']: edge,
    };
    final selected = await showModalBottomSheet<({Json person, Json? edge})>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .65,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  '更多相连角色（${people.length}）',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: people.length,
                  itemBuilder: (context, index) {
                    final person = people[index];
                    final edge = links[person['id']];
                    final names = [
                      if (edge?['forward'] case final String label
                          when label.isNotEmpty)
                        label,
                      if (edge?['reverse'] case final String label
                          when label.isNotEmpty)
                        label,
                    ];
                    return ListTile(
                      title: Text(person['title']),
                      subtitle: names.isEmpty
                          ? null
                          : Text(
                              names.join(' / '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                      onTap: () => Navigator.pop<({Json person, Json? edge})>(
                        context,
                        (person: person, edge: null),
                      ),
                      trailing: connecting || edge == null
                          ? null
                          : IconButton(
                              tooltip: '编辑与${person['title']}的关系',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () =>
                                  Navigator.pop<({Json person, Json? edge})>(
                                    context,
                                    (person: person, edge: edge),
                                  ),
                            ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || selected == null) return;
    if (selected.edge case final edge?) {
      await editEdge(edge);
    } else {
      await tapped(selected.person);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!rel && plotInteractionMode != mode) {
      plotInteractionMode = mode;
      selectedPlotNode = null;
      connecting = false;
      locking = false;
      source = null;
    }
    final focused = rel ? focusId : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      child: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (ctx, c) {
            viewport = Size(c.maxWidth, c.maxHeight);
            if (!rel && !plotFramed && !viewport.isEmpty) {
              plotFramed = true;
              if (nodes.isNotEmpty) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) fit(persist: false);
                });
              }
            }
            final graphNodes = nodes;
            final located = locatedPlotNode;
            if (located != null &&
                locatedPlotViewport != viewport &&
                !viewport.isEmpty) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted ||
                    locatedPlotNode != located ||
                    locatedPlotViewport == viewport) {
                  return;
                }
                final node = nodes
                    .where((node) => node['id'] == located)
                    .firstOrNull;
                if (node != null) frameLocatedPlotNode(node);
              });
            }
            final sourceNode = connecting && source != null
                ? graphNodes.where((node) => node['id'] == source).firstOrNull
                : null;
            final sourceTitle = sourceNode?['title'];
            final graphEdges = edges;
            final labelStyle = Theme.of(context).textTheme.bodyMedium!
                .copyWith(fontSize: 11, fontWeight: FontWeight.w600);
            RelationLayout? layout;
            var geometry = const <_GraphEdge>[];
            var labels = const <_RelationLabel>[];
            if (rel) {
              final frame =
                  (relationOrigin - relationScreenCenter(viewport)) & viewport;
              final manuallyPlaced = relationOffsets.isNotEmpty;
              final previous = relationLayout;
              var slotLimit =
                  manuallyPlaced &&
                      previous != null &&
                      previous.hidden.isNotEmpty &&
                      previous.ringSlots > 0
                  ? previous.ringSlots
                  : 16;
              while (true) {
                layout = buildRelationLayout(
                  viewport,
                  graphNodes,
                  graphEdges,
                  focused,
                  relationOffsets,
                  priorFocus,
                  slotLimit,
                );
                geometry = _graphEdges(
                  graphNodes,
                  graphEdges,
                  layout.cards,
                  lineStyle,
                );
                labels = _relationLabels(
                  geometry,
                  layout,
                  focused,
                  frame,
                  labelStyle,
                  MediaQuery.textScalerOf(context),
                  Directionality.of(context),
                ).toList();
                if (manuallyPlaced ||
                    layout.ringSlots <= 2 ||
                    !_focusLabelsOverlap(labels, focused, layout)) {
                  break;
                }
                slotLimit = layout.ringSlots - 1;
              }
            } else {
              geometry = _graphEdges(graphNodes, graphEdges, null, lineStyle);
            }
            relationLayout = layout;
            if (rel &&
                (framedViewport != viewport || framedFocus != focused) &&
                !viewport.isEmpty) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted &&
                    (framedViewport != viewport || framedFocus != focusId)) {
                  relationOffsets.clear();
                  frameRelation(persist: false);
                }
              });
            }
            final target = widget.target;
            if (target != null &&
                target != handledTarget &&
                !viewport.isEmpty) {
              handledTarget = target;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || widget.target != target) return;
                final node = nodes
                    .where((n) => n['id'] == target.$1)
                    .firstOrNull;
                if (node == null) return;
                source = null;
                connecting = false;
                selectedPlotNode = null;
                locate(node);
              });
            }
            final cards = <String, Rect>{
              if (layout == null)
                for (final n in graphNodes)
                  n['id'] as String:
                      Offset(
                        (n['x'] as num).toDouble(),
                        (n['y'] as num).toDouble(),
                      ) &
                      graphNodeSize
              else
                ...layout.cards,
            };
            sceneEdges = geometry;
            final sceneWidth =
                layout?.cards.values.fold(
                  5000.0,
                  (width, card) => math.max(width, card.right + 24),
                ) ??
                5000.0;
            return Stack(
              children: [
                InteractiveViewer.builder(
                  transformationController: transform,
                  minScale: .1,
                  maxScale: 3,
                  boundaryMargin: const EdgeInsets.all(5000),
                  panEnabled: true,
                  onInteractionStart: rel
                      ? null
                      : (_) => locatedPlotNode = null,
                  onInteractionEnd: (_) => saveView(),
                  builder: (context, _) {
                    final visible = Rect.fromPoints(
                      transform.toScene(Offset.zero),
                      transform.toScene(viewport.bottomRight(Offset.zero)),
                    );
                    final near = visible.inflate(
                      100 / transform.value.getMaxScaleOnAxis(),
                    );
                    return SizedBox(
                      width: sceneWidth,
                      height: 5000,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapUp: (d) => edgeHit(d.localPosition),
                              onLongPressStart: (d) =>
                                  editNode(null, d.localPosition),
                              child: CustomPaint(
                                painter: GraphPainter._(
                                  geometry,
                                  visible: visible,
                                  mode: mode,
                                  relation: rel,
                                  focusId: focused,
                                  relationCards: layout?.cards,
                                  ringRadius: layout?.ringRadius,
                                  more: layout?.more,
                                  dark:
                                      Theme.of(context).brightness ==
                                      Brightness.dark,
                                ),
                              ),
                            ),
                          ),
                          for (final label in labels)
                            if (near.overlaps(label.rect))
                              Positioned.fromRect(
                                rect: label.rect,
                                child: Center(
                                  child: Tooltip(
                                    message: label.text,
                                    child: InkWell(
                                      onTap: () => editEdge(label.edge),
                                      borderRadius: BorderRadius.circular(8),
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .surface,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .outlineVariant,
                                          ),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          child: Text(
                                            label.text,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: labelStyle,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          for (final n in graphNodes)
                            if (cards[n['id']] case final rect?
                                when rect.overlaps(near))
                              Positioned.fromRect(
                                key: ValueKey(n['id']),
                                rect: rect,
                                child: GestureDetector(
                                  dragStartBehavior: DragStartBehavior.down,
                                  onTap: () => tapped(n),
                                  onPanStart: !canDrag(n)
                                      ? null
                                      : (_) {
                                          locatedPlotNode = null;
                                          checkpoint();
                                        },
                                  onPanUpdate: !canDrag(n)
                                      ? null
                                      : (d) {
                                          setState(() {
                                            if (rel) {
                                              final id = n['id'] as String;
                                              relationOffsets[id] =
                                                  (relationOffsets[id] ??
                                                      Offset.zero) +
                                                  d.delta;
                                              return;
                                            }
                                            n['x'] =
                                                ((n['x'] as num) + d.delta.dx)
                                                    .clamp(0, 4800)
                                                    .toDouble();
                                            n['y'] =
                                                ((n['y'] as num) + d.delta.dy)
                                                    .clamp(0, 4800)
                                                    .toDouble();
                                          });
                                        },
                                  onPanEnd: !canDrag(n)
                                      ? null
                                      : (_) {
                                          if (rel) return;
                                          n['updated'] = now();
                                          s.changed();
                                        },
                                  child: Opacity(
                                    opacity:
                                        rel ||
                                            n['type'] == mode ||
                                            selectedPlotNode == n['id']
                                        ? 1
                                        : .32,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: rel && n['id'] == focused
                                            ? Theme.of(context)
                                                  .colorScheme
                                                  .primaryContainer
                                            : Theme.of(context)
                                                  .colorScheme
                                                  .surface,
                                        shape: rel
                                            ? BoxShape.circle
                                            : BoxShape.rectangle,
                                        borderRadius: rel
                                            ? null
                                            : BorderRadius.circular(16),
                                        border: Border.all(
                                          color:
                                              n['id'] == source ||
                                                  n['id'] == focused ||
                                                  selectedPlotNode == n['id']
                                              ? (rel ? color(n['type']) : green)
                                              : color(n['type']).withValues(
                                                  alpha: rel ? .65 : 1,
                                                ),
                                          width:
                                              n['id'] == source ||
                                                  n['id'] == focused ||
                                                  selectedPlotNode == n['id']
                                              ? 2.5
                                              : 1.2,
                                        ),
                                      ),
                                      child: Stack(
                                        children: [
                                          if (!rel)
                                            Positioned(
                                              left: 1,
                                              top: 14,
                                              bottom: 14,
                                              child: Container(
                                                width: 3,
                                                decoration: BoxDecoration(
                                                  color: color(n['type']),
                                                  borderRadius:
                                                      BorderRadius.circular(3),
                                                ),
                                              ),
                                            ),
                                          if (!rel || n['locked'] == true)
                                            Positioned(
                                              right: 12,
                                              top: 12,
                                              child: n['locked'] == true
                                                  ? Icon(
                                                      Icons.lock_outline,
                                                      size: 13,
                                                      color: color(n['type']),
                                                      semanticLabel: '节点已锁定',
                                                    )
                                                  : Container(
                                                      width: 6,
                                                      height: 6,
                                                      decoration: BoxDecoration(
                                                        color: color(n['type']),
                                                        shape: BoxShape.circle,
                                                      ),
                                                    ),
                                            ),
                                          if (rel)
                                            Center(
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                    ),
                                                child: Column(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Flexible(
                                                      child: Text(
                                                        n['title'],
                                                        maxLines: 1,
                                                        textAlign:
                                                            TextAlign.center,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          fontSize:
                                                              n['id'] == focused
                                                              ? 16
                                                              : 12,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                    ),
                                                    if (n['id'] == focused &&
                                                        layout!
                                                                .cards[n['id']]!
                                                                .height >=
                                                            68)
                                                      Flexible(
                                                        child: Text(
                                                          '聚焦角色',
                                                          maxLines: 1,
                                                          style: Theme.of(
                                                            context,
                                                          ).textTheme.bodySmall,
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            )
                                          else
                                            Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    16,
                                                    16,
                                                    20,
                                                    12,
                                                  ),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    n['title'],
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 15,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                  const Spacer(),
                                                  Text(
                                                    n['chapter'] == ''
                                                        ? n['type']
                                                        : n['chapter'],
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color: Theme.of(context)
                                                          .colorScheme
                                                          .onSurfaceVariant,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          if (layout?.more case final more?
                              when more.overlaps(near))
                            Positioned.fromRect(
                              rect: more,
                              child: FilledButton.tonal(
                                style: FilledButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                ),
                                onPressed: () => showMorePeople(layout!.hidden),
                                child: const Text('更多'),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
                if (nodes.isEmpty)
                  Center(
                    child: TextButton.icon(
                      onPressed: () => editNode(),
                      icon: const Icon(Icons.add),
                      label: Text(rel ? '新建人物' : '新建剧情节点'),
                    ),
                  ),
                Positioned(
                  left: 10,
                  right: 10,
                  top: 10,
                  child: Row(
                    children: [
                      canvasAction(
                        Icons.add,
                        rel ? '人物' : '节点',
                        () => editNode(),
                      ),
                      const SizedBox(width: 7),
                      canvasAction(
                        connecting ? Icons.close : Icons.link,
                        connecting ? '取消' : '连线',
                        () => setState(() {
                          connecting = !connecting;
                          locking = false;
                          source = null;
                        }),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: '锁定或解锁节点',
                        isSelected: locking,
                        padding: EdgeInsets.zero,
                        constraints: BoxConstraints.tightFor(
                          width: toolbarIconWidth,
                          height: 40,
                        ),
                        onPressed: nodes.isEmpty
                            ? null
                            : () => setState(() {
                                locking = !locking;
                                connecting = false;
                                source = null;
                              }),
                        icon: const Icon(Icons.lock_outline, size: 20),
                        selectedIcon: const Icon(Icons.lock, size: 20),
                      ),
                      IconButton(
                        tooltip: '定位节点',
                        style: IconButton.styleFrom(
                          fixedSize: const Size(36, 36),
                          minimumSize: const Size(36, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        constraints: BoxConstraints.tightFor(
                          width: toolbarIconWidth,
                          height: 40,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: find,
                        icon: const Icon(Icons.search, size: 20),
                      ),
                      IconButton(
                        tooltip: rel ? '回到聚焦角色' : '适应全部内容',
                        style: IconButton.styleFrom(
                          fixedSize: const Size(36, 36),
                          minimumSize: const Size(36, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        constraints: BoxConstraints.tightFor(
                          width: toolbarIconWidth,
                          height: 40,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: fit,
                        icon: const Icon(Icons.fit_screen, size: 20),
                      ),
                    ],
                  ),
                ),
                if (connecting || locking)
                  Positioned(
                    top: 60,
                    left: 18,
                    right: 18,
                    child: IgnorePointer(
                      child: Text(
                        locking
                            ? '选择节点以锁定或解锁'
                            : '${rel ? '' : '$mode · '}${sourceTitle == null ? '选择起点' : '$sourceTitle → 选择终点'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: green),
                      ),
                    ),
                  ),
                Positioned(
                  left: leftHanded(s.settings) ? 8 : null,
                  right: leftHanded(s.settings) ? null : 8,
                  bottom: 8,
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '撤销',
                        onPressed: undo.isEmpty ? null : () => history(true),
                        icon: const Icon(Icons.undo, size: 19),
                      ),
                      IconButton(
                        tooltip: '重做',
                        onPressed: redo.isEmpty ? null : () => history(false),
                        icon: const Icon(Icons.redo, size: 19),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget canvasAction(IconData icon, String label, VoidCallback onPressed) {
    final style = _canvasButton(context);
    final glyph = Icon(icon, size: 17);
    if (viewport.width < 340 ||
        MediaQuery.textScalerOf(context).scale(14) > 22) {
      return Tooltip(
        message: label,
        child: TextButton(style: style, onPressed: onPressed, child: glyph),
      );
    }
    return TextButton.icon(
      style: style,
      onPressed: onPressed,
      icon: glyph,
      label: Text(label),
    );
  }

  ButtonStyle _canvasButton(BuildContext context) => TextButton.styleFrom(
    backgroundColor: Theme.of(context).colorScheme.primaryContainer,
    foregroundColor: green,
    minimumSize: const Size(60, 36),
    padding: EdgeInsets.symmetric(horizontal: viewport.width < 340 ? 6 : 12),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
  );

  bool canDrag(Json n) =>
      !connecting &&
      !locking &&
      n['locked'] != true &&
      (rel || n['type'] == mode || selectedPlotNode == n['id']);
}

List<Json> plotSearchOrder(List<Json> nodes, List<Json> edges) {
  final outgoing = edges.map((e) => e['from']).toSet();
  final incoming = edges.map((e) => e['to']).toSet();
  return [
    ...nodes.where(
      (n) => outgoing.contains(n['id']) && !incoming.contains(n['id']),
    ),
    ...nodes.where(
      (n) => !outgoing.contains(n['id']) && !incoming.contains(n['id']),
    ),
    ...nodes.where((n) => incoming.contains(n['id'])),
  ];
}

const graphNodeSize = Size(180, 100);

const relationOrigin = Offset(2500, 2500);

Offset relationScreenCenter(Size viewport) =>
    Offset(viewport.width / 2, viewport.height / 2 + 6);

double _relationScale(Size viewport) => math
    .min(viewport.width / 290, (viewport.height - 128) / 220)
    .clamp(.25, 1.0);

Size _relationCardSize(Size viewport) =>
    Size.square(58 * _relationScale(viewport));

class RelationLayout {
  final Map<String, Rect> cards;
  final Rect? more;
  final List<Json> hidden;
  final int ringSlots;
  final double? ringRadius;

  const RelationLayout(
    this.cards,
    this.more,
    this.hidden,
    this.ringSlots, {
    this.ringRadius,
  });
}

RelationLayout buildRelationLayout(
  Size viewport,
  List<Json> people,
  List<Json> edges,
  String? focus,
  Map<String, Offset> offsets, [
  String? priorFocus,
  int slotLimit = 16,
]) {
  if (focus == null) return const RelationLayout({}, null, [], 0);
  final neighbors = <String>{
    for (final e in edges)
      if (e['from'] == focus)
        e['to'] as String
      else if (e['to'] == focus)
        e['from'] as String,
  };
  final nearby = people
      .where((person) => neighbors.contains(person['id']))
      .toList();
  final previous = nearby.indexWhere((person) => person['id'] == priorFocus);
  if (previous > 0) nearby.insert(0, nearby.removeAt(previous));
  final scale = _relationScale(viewport);
  final main = Rect.fromCenter(
    center: relationOrigin,
    width: 108 * scale,
    height: 108 * scale,
  );
  final size = _relationCardSize(viewport);
  final maxRadius = math.max(
    0.0,
    math.min(
      (viewport.width - size.width) / 2 - 12,
      (viewport.height - size.height) / 2 - 74,
    ),
  );
  List<Rect> slots = [];
  for (var count = math.min(nearby.length, slotLimit); count > 0; count--) {
    final radius = count >= 6 ? maxRadius : math.min(maxRadius, 122 * scale);
    final ring = <Rect>[];
    for (var i = 0; i < count; i++) {
      final angle = -math.pi / 2 + 2 * math.pi * i / count;
      final card = Rect.fromCenter(
        center:
            relationOrigin + Offset(math.cos(angle), math.sin(angle)) * radius,
        width: size.width,
        height: size.height,
      );
      if ((card.center - main.center).distance <
              (main.width + size.width) / 2 + 6 * scale ||
          ring.any(
            (other) =>
                (card.center - other.center).distance < size.width + 6 * scale,
          )) {
        break;
      }
      ring.add(card);
    }
    if (ring.length == count) {
      slots = ring;
      break;
    }
  }
  final count = nearby.length > slots.length
      ? math.max(0, slots.length - 1)
      : nearby.length;
  final hidden = nearby.skip(count).toList();
  // A shallow viewport may have room for a list button but no full card.
  final more = hidden.isEmpty
      ? null
      : Rect.fromCenter(
          center:
              slots.lastOrNull?.center ??
              relationOrigin + Offset(0, main.height / 2 + 19),
          width: size.width,
          height: 34 * scale,
        );
  final cards = <String, Rect>{focus: main};
  for (var i = 0; i < count; i++) {
    cards[nearby[i]['id']] = slots[i];
  }
  var peripheral = 0;
  for (final person in people) {
    final id = person['id'] as String;
    if (id == focus || neighbors.contains(id)) continue;
    // Keep other components near the focus view, but outside its first frame.
    final row = (peripheral ~/ 3) % 28;
    final column = (peripheral % 3) + (peripheral ~/ 84) * 3;
    cards[id] = Rect.fromLTWH(
      relationOrigin.dx + viewport.width / 2 + 32 + column * (size.width + 18),
      relationOrigin.dy - maxRadius + row * (size.height + 18),
      size.width,
      size.height,
    );
    peripheral++;
  }
  return RelationLayout(
    {
      for (final entry in cards.entries)
        entry.key: entry.value.shift(offsets[entry.key] ?? Offset.zero),
    },
    more,
    hidden,
    slots.length,
    ringRadius: slots.length < 2
        ? null
        : (slots.first.center - relationOrigin).distance,
  );
}

Path relationEdgePath(Rect a, Rect b, int parallel) {
  final delta = b.center - a.center;
  final twoCircles = a.width == a.height && b.width == b.height;
  if (delta == Offset.zero ||
      (twoCircles
          ? delta.distance <= (a.width + b.width) / 2
          : a.overlaps(b))) {
    return Path();
  }
  final u = delta / delta.distance;
  final flip = u.dx < 0 || u.dx == 0 && u.dy < 0 ? -1.0 : 1.0;
  final lane = parallel == 0
      ? 0
      : ((parallel + 1) ~/ 2) * (parallel.isOdd ? 1 : -1);
  final limit = math.min(a.shortestSide, b.shortestSide) / 3;
  final shift = Offset(-u.dy, u.dx) * (flip * (lane * 8).clamp(-limit, limit));
  Offset boundary(Rect rect, Offset direction) {
    final center = rect.center + shift;
    if (rect.width == rect.height) {
      final radius = rect.width / 2;
      return center +
          direction * math.sqrt(radius * radius - shift.distanceSquared);
    }
    final x = direction.dx == 0
        ? double.infinity
        : ((direction.dx > 0 ? rect.right : rect.left) - center.dx) /
              direction.dx;
    final y = direction.dy == 0
        ? double.infinity
        : ((direction.dy > 0 ? rect.bottom : rect.top) - center.dy) /
              direction.dy;
    return center + direction * math.min(x, y);
  }

  final start = boundary(a, u);
  final end = boundary(b, -u);
  if ((end - start).dx * u.dx + (end - start).dy * u.dy <= 0) return Path();
  return Path()
    ..moveTo(start.dx, start.dy)
    ..lineTo(end.dx, end.dy);
}

/// Free rectangles can be found at the viewport or obstacle boundaries.
Offset? findNodeSpace(
  Rect visible,
  List<Rect> occupied,
  Offset preferredCenter, {
  Size size = graphNodeSize,
}) {
  final area = visible.intersect(const Rect.fromLTWH(0, 0, 4980, 4900));
  final maxX = area.right - size.width;
  final maxY = area.bottom - size.height;
  if (maxX < area.left || maxY < area.top) return null;
  final target = preferredCenter - size.center(Offset.zero);
  final preferredX = target.dx.clamp(area.left, maxX);
  final preferredY = target.dy.clamp(area.top, maxY);
  final obstacles = occupied.where(area.overlaps).toList();
  final ys = <double>{area.top, maxY, preferredY};
  for (final obstacle in obstacles) {
    ys.add(obstacle.bottom.clamp(area.top, maxY));
    ys.add((obstacle.top - size.height).clamp(area.top, maxY));
  }
  Offset? best;
  var distance = double.infinity;
  for (final y in ys) {
    if ((y - target.dy) * (y - target.dy) >= distance) continue;
    final row = obstacles
        .where((rect) => rect.top < y + size.height && rect.bottom > y)
        .toList();
    final xs = <double>{area.left, maxX, preferredX};
    for (final obstacle in row) {
      xs.add(obstacle.right.clamp(area.left, maxX));
      xs.add((obstacle.left - size.width).clamp(area.left, maxX));
    }
    for (final x in xs) {
      final point = Offset(x, y);
      final nextDistance = (point - target).distanceSquared;
      if (nextDistance < distance &&
          !row.any((rect) => rect.left < x + size.width && rect.right > x)) {
        best = point;
        distance = nextDistance;
        if (distance == 0) return best;
      }
    }
  }
  return best;
}

Path edgePath(Json a, Json b, int parallel, {String style = 'curve'}) {
  var start = Offset(
        (a['x'] as num).toDouble() + 90,
        (a['y'] as num).toDouble() + 50,
      ),
      end = Offset(
        (b['x'] as num).toDouble() + 90,
        (b['y'] as num).toDouble() + 50,
      );
  final delta = end - start;
  if (style == 'straight' || style == 'orthogonal') {
    if (delta == Offset.zero) return Path();
    final horizontal =
        delta.dx.abs() * graphNodeSize.height >=
        delta.dy.abs() * graphNodeSize.width;
    final direction = horizontal ? delta.dx.sign : delta.dy.sign;
    final half = horizontal
        ? graphNodeSize.width / 2
        : graphNodeSize.height / 2;
    final side = horizontal
        ? graphNodeSize.height / 2
        : graphNodeSize.width / 2;
    final shift = (parallel * 12.0).clamp(0.0, side - 8) * direction;
    final available = (horizontal ? delta.dx : delta.dy).abs();
    final gap = (available - 2 * half).clamp(0.0, 6.0);
    if (horizontal) {
      start += Offset(direction * half, shift);
      end += Offset(-direction * (half + gap), shift);
    } else {
      start += Offset(-shift, direction * half);
      end += Offset(-shift, -direction * (half + gap));
    }
    final path = Path()..moveTo(start.dx, start.dy);
    if (style == 'orthogonal') {
      if (horizontal) {
        final x = (start.dx + end.dx) / 2;
        path
          ..lineTo(x, start.dy)
          ..lineTo(x, end.dy);
      } else {
        final y = (start.dy + end.dy) / 2;
        path
          ..lineTo(start.dx, y)
          ..lineTo(end.dx, y);
      }
    }
    return path..lineTo(end.dx, end.dy);
  }
  final normal = delta.distance == 0
      ? Offset.zero
      : Offset(-delta.dy / delta.distance, delta.dx / delta.distance) *
            (parallel * 12.0);
  start += normal;
  end += normal;
  final p = Path();
  if (delta.dy.abs() >= delta.dx.abs() * .6) {
    final sign = delta.dy >= 0 ? 1.0 : -1.0;
    start += Offset(0, sign * 50);
    end -= Offset(0, sign * 56);
    final bend = (end.dy - start.dy).abs() * .55;
    p.moveTo(start.dx, start.dy);
    p.cubicTo(
      start.dx,
      start.dy + sign * bend,
      end.dx,
      end.dy - sign * bend,
      end.dx,
      end.dy,
    );
  } else {
    final sign = delta.dx >= 0 ? 1.0 : -1.0;
    start += Offset(sign * 90, 0);
    end -= Offset(sign * 96, 0);
    final bend = (end.dx - start.dx).abs() * .55;
    p.moveTo(start.dx, start.dy);
    p.cubicTo(
      start.dx + sign * bend,
      start.dy,
      end.dx - sign * bend,
      end.dy,
      end.dx,
      end.dy,
    );
  }
  return p;
}

/// Segment projection avoids gaps between samples on long, magnified edges.
double distanceToEdge(Path path, Offset at, {double radius = double.infinity}) {
  if (radius.isFinite && !path.getBounds().inflate(radius).contains(at)) {
    return double.infinity;
  }
  var nearest = double.infinity;
  for (final metric in path.computeMetrics()) {
    if (metric.length <= 0) continue;
    final first = metric.getTangentForOffset(0)?.position;
    if (first == null) continue;
    Offset previous = first;
    final steps = (metric.length / 8).ceil().clamp(2, 1024);
    for (var i = 1; i <= steps; i++) {
      final point = metric
          .getTangentForOffset(metric.length * i / steps)
          ?.position;
      if (point == null) continue;
      final delta = point - previous;
      final relative = at - previous;
      final fraction = delta.distanceSquared == 0
          ? 0.0
          : ((relative.dx * delta.dx + relative.dy * delta.dy) /
                    delta.distanceSquared)
                .clamp(0.0, 1.0);
      nearest = math.min(
        nearest,
        (at - (previous + delta * fraction)).distance,
      );
      previous = point;
    }
  }
  return nearest;
}

class _GraphEdge {
  final Json edge;
  final Path path;
  final Rect bounds;
  late final metrics = path.computeMetrics().toList(growable: false);
  late final Path dashes = _dashedPath(metrics);

  _GraphEdge(this.edge, this.path) : bounds = path.getBounds();
}

Path _dashedPath(List<PathMetric> metrics) {
  final path = Path();
  for (final metric in metrics) {
    for (double i = 0; i < metric.length; i += 14) {
      path.addPath(
        metric.extractPath(i, math.min(i + 7, metric.length)),
        Offset.zero,
      );
    }
  }
  return path;
}

List<_GraphEdge> _graphEdges(
  List<Json> nodes,
  List<Json> edges,
  Map<String, Rect>? cards,
  String lineStyle,
) {
  final index = {for (final n in nodes) n['id']: n};
  final multiple = <(String, String), int>{};
  final result = <_GraphEdge>[];
  for (final edge in edges) {
    final from = edge['from'] as String, to = edge['to'] as String;
    final a = index[from], b = index[to];
    if (a == null || b == null) continue;
    final ra = cards?[from], rb = cards?[to];
    if (cards != null && (ra == null || rb == null)) continue;
    final key = from.compareTo(to) < 0 ? (from, to) : (to, from);
    final count = multiple.update(key, (value) => value + 1, ifAbsent: () => 0);
    result.add(
      _GraphEdge(
        edge,
        cards == null
            ? edgePath(a, b, count, style: lineStyle)
            : relationEdgePath(ra!, rb!, count),
      ),
    );
  }
  return result;
}

class GraphPainter extends CustomPainter {
  final List<_GraphEdge> _geometry;
  final Rect visible;
  final String mode;
  final bool relation, dark;
  final String? focusId;
  final Map<String, Rect>? relationCards;
  final Rect? more;
  final double? ringRadius;
  GraphPainter._(
    this._geometry, {
    required this.visible,
    required this.mode,
    required this.relation,
    required this.dark,
    this.focusId,
    this.relationCards,
    this.more,
    this.ringRadius,
  });
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = green.withValues(alpha: dark ? .18 : .10);
    final clip = canvas
        .getLocalClipBounds()
        .intersect(Offset.zero & size)
        .intersect(visible);
    if (clip.isEmpty) return;
    for (double x = (clip.left / 32).floor() * 32.0; x < clip.right; x += 32) {
      for (
        double y = (clip.top / 32).floor() * 32.0;
        y < clip.bottom;
        y += 32
      ) {
        canvas.drawCircle(Offset(x, y), 1, grid);
      }
    }
    if (ringRadius case final radius?) {
      canvas.drawCircle(
        relationOrigin,
        radius,
        Paint()
          ..color = (dark ? const Color(0xff85d7bb) : green).withValues(
            alpha: .28,
          )
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }
    for (final item in _geometry) {
      if (!item.bounds.inflate(16).overlaps(clip)) continue;
      final e = item.edge, path = item.path;
      final c = relation
          ? (dark ? const Color(0xff85d7bb) : green)
          : palette[plotTypes.indexOf(e['type']).clamp(0, 3)];
      final pen = Paint()
        ..color = c.withValues(
          alpha: relation
              ? (focusId == null || e['from'] == focusId || e['to'] == focusId
                    ? .9
                    : .42)
              : (mode == e['type'] ? .85 : .18),
        )
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke;
      if (relation &&
          (e['forward'] as String? ?? '').trim().isNotEmpty &&
          (e['reverse'] as String? ?? '').trim().isNotEmpty) {
        for (final metric in item.metrics) {
          final start = metric.getTangentForOffset(0);
          final end = metric.getTangentForOffset(metric.length);
          if (start == null || end == null) continue;
          drawReversible(canvas, pen, start.position, end.position, end.vector);
        }
        continue;
      }
      canvas.drawPath(!relation && e['type'] != '主线' ? item.dashes : path, pen);
      if (relation) continue;
      for (final metric in item.metrics) {
        final end = metric.getTangentForOffset(metric.length);
        if (end != null) drawArrow(canvas, pen, end.position, end.vector);
      }
    }
    final focus = relationCards?[focusId];
    if (more != null && focus != null) {
      canvas.drawPath(
        relationEdgePath(focus, more!, 0),
        Paint()
          ..color = green.withValues(alpha: .45)
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke,
      );
    }
  }

  void drawReversible(
    Canvas canvas,
    Paint pen,
    Offset start,
    Offset end,
    Offset direction,
  ) {
    var up = Offset(direction.dy, -direction.dx);
    if (up.dy > 0 || (up.dy == 0 && up.dx > 0)) up = -up;
    final shift = up * 3.5;
    final first = end + shift;
    final second = start - shift;
    canvas.drawLine(start + shift, first, pen);
    canvas.drawLine(end - shift, second, pen);
    final head = math.min(10.0, (end - start).distance / 3);
    canvas.drawLine(first, first - direction * head + up * 4, pen);
    canvas.drawLine(second, second + direction * head - up * 4, pen);
  }

  void drawArrow(Canvas canvas, Paint pen, Offset point, Offset direction) {
    final normal = Offset(-direction.dy, direction.dx);
    final a = point - direction * 11 + normal * 5;
    final b = point - direction * 11 - normal * 5;
    canvas.drawPath(
      Path()
        ..moveTo(a.dx, a.dy)
        ..lineTo(point.dx, point.dy)
        ..lineTo(b.dx, b.dy),
      pen,
    );
  }

  @override
  bool shouldRepaint(covariant GraphPainter oldDelegate) =>
      visible != oldDelegate.visible ||
      !identical(_geometry, oldDelegate._geometry) ||
      mode != oldDelegate.mode ||
      dark != oldDelegate.dark ||
      focusId != oldDelegate.focusId ||
      ringRadius != oldDelegate.ringRadius ||
      more != oldDelegate.more;
}

typedef _RelationLabel = ({Json edge, String text, Rect rect});

bool _focusLabelsOverlap(
  List<_RelationLabel> labels,
  String? focus,
  RelationLayout layout,
) {
  final placed = <Rect>[];
  for (final label in labels) {
    if (label.edge['from'] != focus && label.edge['to'] != focus) continue;
    if (placed.any(label.rect.overlaps)) return true;
    if (layout.more?.overlaps(label.rect) ?? false) return true;
    for (final card in layout.cards.values) {
      if (!card.overlaps(label.rect)) continue;
      final center = card.center;
      final closest = Offset(
        center.dx.clamp(label.rect.left, label.rect.right),
        center.dy.clamp(label.rect.top, label.rect.bottom),
      );
      if ((closest - center).distance < card.width / 2) return true;
    }
    placed.add(label.rect);
  }
  return false;
}

const _labelShifts = [
  Offset.zero,
  Offset(12, 0),
  Offset(-12, 0),
  Offset(24, 0),
  Offset(-24, 0),
  Offset(0, 12),
  Offset(0, -12),
  Offset(12, 12),
  Offset(-12, 12),
  Offset(12, -12),
  Offset(-12, -12),
  Offset(24, 12),
  Offset(-24, 12),
  Offset(24, -12),
  Offset(-24, -12),
  Offset(36, 0),
  Offset(-36, 0),
  Offset(0, 24),
  Offset(0, -24),
];

Iterable<_RelationLabel> _relationLabels(
  List<_GraphEdge> geometry,
  RelationLayout layout,
  String? focus,
  Rect frame,
  TextStyle style,
  TextScaler scaler,
  TextDirection direction,
) sync* {
  final occupied = [
    for (final card in layout.cards.values)
      if (frame.overlaps(card)) card,
    ?layout.more,
  ];
  final sizes = <String, Size>{};
  Size labelSize(String text) => sizes.putIfAbsent(text, () {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      ellipsis: '…',
      textScaler: scaler,
      textDirection: direction,
    )..layout(maxWidth: 100);
    final size = Size(painter.width.ceilToDouble() + 12, painter.height + 4);
    painter.dispose();
    return size;
  });

  for (final item in geometry) {
    final edge = item.edge;
    final forward = (edge['forward'] as String? ?? '').trim();
    final reverse = (edge['reverse'] as String? ?? '').trim();
    if (forward.isEmpty && reverse.isEmpty) continue;
    final metric = item.metrics.firstOrNull;
    if (metric == null) continue;
    final middle = metric.getTangentForOffset(metric.length / 2)!;
    final vertical = middle.vector.dy.abs() > .65;
    final side = middle.position.dx < relationOrigin.dx ? -1.0 : 1.0;
    final texts = [
      if (forward.isNotEmpty) (forward, -1, labelSize(forward)),
      if (reverse.isNotEmpty) (reverse, 1, labelSize(reverse)),
    ];
    final width = texts.map((label) => label.$3.width).reduce(math.max);
    final onFocus = edge['from'] == focus || edge['to'] == focus;
    var best = <_RelationLabel>[];
    var bestCost = double.infinity;
    for (final fraction
        in onFocus ? [.5, .68, .32, .83, .17, 1.0, 0.0] : [.5]) {
      final point = metric
          .getTangentForOffset(metric.length * fraction)!
          .position;
      for (final shift in onFocus ? _labelShifts : [Offset.zero]) {
        final candidates = <_RelationLabel>[];
        var cost = (fraction - .5).abs() * 12 + shift.distance / 8;
        for (final (text, row, size) in texts) {
          final center =
              point +
              Offset(
                side * ((vertical ? width / 2 + 5 : 0) + shift.dx),
                row * (size.height / 2 + 3) + shift.dy,
              );
          final rect = Rect.fromCenter(
            center: center,
            width: size.width,
            height: size.height,
          );
          candidates.add((edge: edge, text: text, rect: rect));
          if (!onFocus) continue;
          if (frame.contains(middle.position)) {
            final inside = frame.intersect(rect);
            cost +=
                2 *
                (rect.width * rect.height -
                    math.max(0, inside.width) * math.max(0, inside.height));
          }
          for (final obstacle in occupied) {
            final overlap = obstacle.inflate(2).intersect(rect);
            if (!overlap.isEmpty) cost += overlap.width * overlap.height;
          }
        }
        if (cost < bestCost) {
          bestCost = cost;
          best = candidates;
        }
        if (cost == 0) break;
      }
      if (bestCost == 0) break;
    }
    if (onFocus) {
      occupied.addAll(best.map((label) => label.rect));
    }
    yield* best;
  }
}

class NodeSearch extends SearchDelegate<String?> {
  final List<Json> nodes;
  final bool relation;
  final Set<String> roots;
  NodeSearch(this.nodes, {required this.relation, required this.roots})
    : super(searchFieldLabel: relation ? '搜索姓名或备注' : '搜索事件、章节或正文');
  @override
  List<Widget> buildActions(BuildContext context) => [
    IconButton(
      tooltip: '清空搜索',
      onPressed: () {
        query = '';
      },
      icon: const Icon(Icons.clear),
    ),
  ];
  @override
  Widget buildLeading(BuildContext context) => IconButton(
    tooltip: '返回画布',
    onPressed: () => close(context, null),
    icon: const Icon(Icons.arrow_back),
  );
  @override
  Widget buildResults(BuildContext context) => buildSuggestions(context);
  @override
  Widget buildSuggestions(BuildContext context) {
    final keyword = query.trim().toLowerCase();
    final terms = keyword.split(RegExp(r'\s+'));
    final matches = keyword.isEmpty
        ? nodes
        : nodes.where((n) {
            final text =
                '${n['title']} ${n['body']} ${relation ? n['role'] : n['chapter']}'
                    .toLowerCase();
            return terms.every(text.contains);
          }).toList();
    if (matches.isEmpty) {
      return Center(child: Text(relation ? '没有匹配的人物' : '没有匹配的剧情节点'));
    }
    return ListView.builder(
      itemCount: matches.length,
      itemBuilder: (context, index) {
        final n = matches[index];
        final subtitle = [
          if (!relation) n['chapter'] as String,
          n['body'] as String,
        ].where((part) => part.trim().isNotEmpty).join(' · ');
        return ListTile(
          title: Text(n['title']),
          subtitle: subtitle.isEmpty
              ? null
              : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: relation
              ? null
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      n['type'],
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    if (roots.contains(n['id']))
                      Text('根节点', style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
          onTap: () => close(context, n['id']),
        );
      },
    );
  }
}

class NodeEditor extends StatefulWidget {
  final Json draft;
  final bool relation, existing;
  final int connections;
  final List<({String library, Json entry})> materials;
  const NodeEditor({
    super.key,
    required this.draft,
    required this.relation,
    required this.connections,
    required this.existing,
    this.materials = const [],
  });
  @override
  State<NodeEditor> createState() => _NodeEditorState();
}

class _NodeEditorState extends State<NodeEditor> {
  late Json d = widget.draft;
  late final fields = {
    for (final k in ['title', 'body', 'chapter', 'role', 'age'])
      k: TextEditingController(text: d[k]),
  };
  String? error;
  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  void save() {
    if (fields['title']!.text.trim().isEmpty) {
      setState(() => error = '名称不能为空');
      return;
    }
    if (widget.relation &&
        fields['age']!.text.trim().isNotEmpty &&
        (int.tryParse(fields['age']!.text) == null ||
            int.parse(fields['age']!.text) < 0)) {
      setState(() => error = '年龄需为非负整数');
      return;
    }
    for (final e in fields.entries) {
      d[e.key] = e.value.text;
    }
    Navigator.pop(context, d);
  }

  void back() {
    if (!widget.existing &&
        fields.values.every((field) => field.text.trim().isEmpty)) {
      Navigator.pop(context);
      return;
    }
    save();
  }

  void openMaterials() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('关联资料')),
          body: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: widget.materials.length,
            itemBuilder: (context, index) {
              final material = widget.materials[index];
              final entry = material.entry;
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.menu_book_outlined),
                  title: Text(entry['title']),
                  subtitle: Text('${material.library} · ${entry['category']}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (context) => Scaffold(
                        appBar: AppBar(title: Text(entry['title'])),
                        body: ListView(
                          padding: const EdgeInsets.all(20),
                          children: [
                            Text(
                              '${material.library} · ${entry['category']}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 12),
                            SelectableText(entry['body']),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => EditorShell(
    title: widget.relation ? '人物资料' : '剧情节点',
    error: error,
    onBack: back,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.materials.isNotEmpty)
          TextButton.icon(
            onPressed: openMaterials,
            icon: const Icon(Icons.menu_book_outlined),
            label: Text('查看关联资料 · ${widget.materials.length} 条'),
          ),
        TextField(
          controller: fields['title'],
          decoration: InputDecoration(
            labelText: widget.relation ? '姓名 *' : '事件标题 *',
          ),
        ),
        const SizedBox(height: 16),
        if (!widget.relation) ...[
          section('线路类型'),
          Wrap(
            spacing: 8,
            children: plotTypes
                .map(
                  (type) => ChoiceChip(
                    label: Text(type),
                    selected: d['type'] == type,
                    onSelected: (_) => setState(() => d['type'] = type),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: fields['chapter'],
            decoration: const InputDecoration(labelText: '章节'),
          ),
        ] else ...[
          TextField(
            controller: fields['role'],
            decoration: const InputDecoration(labelText: '角色说明'),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: fields['age'],
            decoration: const InputDecoration(labelText: '年龄（可空）'),
            keyboardType: TextInputType.number,
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: fields['body'],
          decoration: InputDecoration(
            labelText: widget.relation ? '人物备注' : '事件正文',
          ),
          minLines: 8,
          maxLines: null,
        ),
        const SizedBox(height: 16),
        Text(
          '${widget.connections} 条关联连线 · ${widget.connections == 0 ? '孤立节点' : '已连接'}',
        ),
        if (widget.existing)
          TextButton.icon(
            onPressed: () async {
              if (await confirm(
                    context,
                    '删除${widget.relation ? '人物' : '节点'}？',
                    '同时删除 ${widget.connections} 条关联连线，并解除知识库关联。其他对象保留，可在画布中撤销。',
                  ) &&
                  context.mounted) {
                Navigator.pop(context, {'id': d['id'], 'delete': true});
              }
            },
            icon: const Icon(Icons.delete_outline),
            label: const Text('删除'),
          ),
      ],
    ),
  );
}

class EdgeEditor extends StatefulWidget {
  final Json draft, project;
  final bool relation, isNew;
  const EdgeEditor({
    super.key,
    required this.draft,
    required this.project,
    required this.relation,
    required this.isNew,
  });
  @override
  State<EdgeEditor> createState() => _EdgeEditorState();
}

class _EdgeEditorState extends State<EdgeEditor> {
  late Json d = widget.draft;
  late final note = TextEditingController(text: d['note']);
  late final forward = TextEditingController(text: d['forward']);
  late final reverse = TextEditingController(text: d['reverse']);
  String? error;
  String name(String id) => objects(
    widget.project,
    widget.relation ? 'people' : 'plotNodes',
  ).firstWhere((n) => n['id'] == id)['title'];
  @override
  void dispose() {
    note.dispose();
    forward.dispose();
    reverse.dispose();
    super.dispose();
  }

  void save() {
    if (widget.relation) {
      d['forward'] = forward.text.trim();
      d['reverse'] = reverse.text.trim();
    } else {
      d['note'] = note.text;
    }
    try {
      validateEdge(
        widget.project,
        d,
        widget.relation,
        excluding: widget.isNew ? null : d['id'],
      );
      Navigator.pop(context, d);
    } on FormatException catch (e) {
      setState(() => error = e.message.toString());
    }
  }

  @override
  Widget build(BuildContext context) => EditorShell(
    title: widget.relation ? '编辑人物关系' : '编辑剧情连线',
    error: error,
    onBack: save,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.relation) ...[
          Text(
            '${name(d['from'])} ↔ ${name(d['to'])}',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 20),
          relationName('A → B', name(d['from']), name(d['to']), forward),
          const SizedBox(height: 18),
          relationName('B → A', name(d['to']), name(d['from']), reverse),
          const SizedBox(height: 12),
        ] else ...[
          PageHeading('${name(d['from'])} → ${name(d['to'])}', '连线方向与线路类型'),
          Wrap(
            spacing: 8,
            children: [
              for (final type in plotTypes)
                ChoiceChip(
                  label: Text(type),
                  selected: d['type'] == type,
                  onSelected: (_) => setState(() => d['type'] = type),
                ),
            ],
          ),
          const SizedBox(height: 20),
          TextField(
            controller: note,
            decoration: const InputDecoration(labelText: '连接说明'),
            minLines: 3,
            maxLines: 6,
          ),
        ],
        if (widget.isNew)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消新建'),
          )
        else
          TextButton.icon(
            onPressed: () async {
              if (await confirm(context, '删除连线？', '只取消连接，保留两端对象。') &&
                  context.mounted) {
                Navigator.pop(context, {'id': d['id'], 'delete': true});
              }
            },
            icon: const Icon(Icons.link_off),
            label: const Text('删除连线'),
          ),
      ],
    ),
  );

  Widget relationName(
    String direction,
    String from,
    String to,
    TextEditingController controller,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('$from → $to', style: Theme.of(context).textTheme.bodyMedium),
      const SizedBox(height: 6),
      TextField(
        controller: controller,
        decoration: InputDecoration(labelText: '$direction 关系名称'),
        textInputAction: TextInputAction.next,
      ),
    ],
  );
}
