import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import 'academic_progress_model.dart';
import 'requirement_graph_physics.dart';

String formatProgressCredits(double? value) => value == null
    ? '--'
    : value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);

/// 分支可展开，只有末节点打开课程明细。
class RequirementTreeCanvas extends StatelessWidget {
  const RequirementTreeCanvas({
    super.key,
    required this.roots,
    required this.onLeafTap,
  });

  final List<RequirementNode> roots;
  final ValueChanged<RequirementNode> onLeafTap;

  @override
  Widget build(BuildContext context) {
    if (roots.isEmpty) return const Center(child: Text('暂无培养方案数据'));
    final root =
        roots.where((n) => n.children.isNotEmpty).firstOrNull ?? roots.first;
    final nodes = [
      root,
      for (final other in roots)
        if (other != root) other,
    ];
    final reduced = CampusMotion.reduced(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return _Graph(
          key: ValueKey('graph-${root.id}'),
          nodes: nodes,
          viewport: size,
          reduced: reduced,
          onTap: onLeafTap,
        );
      },
    );
  }
}

class _Graph extends StatefulWidget {
  const _Graph({
    super.key,
    required this.nodes,
    required this.viewport,
    required this.reduced,
    required this.onTap,
  });
  final List<RequirementNode> nodes;
  final Size viewport;
  final bool reduced;
  final ValueChanged<RequirementNode> onTap;

  @override
  State<_Graph> createState() => _GraphState();
}

class _GraphState extends State<_Graph> with SingleTickerProviderStateMixin {
  final _view = TransformationController();
  late final _expanded = {widget.nodes.first.id};
  late List<RequirementNode> _nodes;
  late List<int?> _parents;
  late RequirementGraphPhysics _physics;
  _BranchMotion? _branch;

  @override
  void initState() {
    super.initState();
    _layout();
  }

  void _layout() {
    final hub = widget.nodes.first;
    _nodes = [hub];
    _parents = [null];
    // 按层加入，独立根占用第一圈但不连到主修。
    for (var i = 0; i < _nodes.length; i++) {
      final node = _nodes[i];
      if (_expanded.contains(node.id)) {
        for (final child in node.children) {
          _nodes.add(child);
          _parents.add(i);
        }
      }
      if (i == 0) {
        for (final other in widget.nodes.skip(1)) {
          _nodes.add(other);
          _parents.add(null);
        }
      }
    }
    _physics = RequirementGraphPhysics(_parents, widget.viewport);
  }

  void _tap(RequirementNode node) {
    if (node.children.isEmpty) return widget.onTap(node);
    final current = _branch;
    if (current != null) {
      if (_nodes[current.source] == node) {
        setState(() {
          current.opening = !current.opening;
          if (!_expanded.add(node.id)) _expanded.remove(node.id);
        });
      }
      return;
    }
    final old = (_nodes, _parents, _physics);
    _ticker.stop();
    setState(() {
      final opening = _expanded.add(node.id);
      if (!opening) _expanded.remove(node.id);
      _layout();
      if (widget.reduced) return;
      final compact = opening ? old : (_nodes, _parents, _physics);
      if (!opening) {
        _nodes = old.$1;
        _parents = old.$2;
        _physics = old.$3;
      }
      _branch = _BranchMotion(
        opening,
        _nodes.indexOf(node),
        widget.viewport,
        _nodes,
        _physics,
        compact.$1,
        compact.$3,
      )..advance(0);
      _last = Duration.zero;
      _ticker.start();
    });
  }

  late final Ticker _ticker = createTicker(_step);
  Duration _last = Duration.zero;
  int _revision = 0;

  @override
  void didUpdateWidget(_Graph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.viewport != oldWidget.viewport ||
        !listEquals(widget.nodes, oldWidget.nodes)) {
      _ticker.stop();
      _branch = null;
      _layout();
    }
    if (widget.reduced && !oldWidget.reduced) _stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _view.dispose();
    super.dispose();
  }

  void _stop() {
    _ticker.stop();
    if (_branch != null) {
      _branch = null;
      _layout();
    }
    _physics.reset();
  }

  void _reset() {
    _stop();
    _view.value = Matrix4.identity();
    // 丢弃 InteractiveViewer 尚未结束的惯性平移。
    setState(() => _revision++);
  }

  void _release(int i, Offset velocity) {
    if (_physics.held != i || widget.reduced) return;
    _physics.release(velocity);
    _last = Duration.zero;
    _ticker.start();
  }

  void _step(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    final moving = _branch?.advance(dt) ?? _physics.step(dt);
    _last = elapsed;
    // 极端拖拽可能将多个圆挤在一起，给接触约束设置收敛上限。
    if (!moving || (_branch == null && elapsed >= const Duration(seconds: 3))) {
      _stop();
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final nodes = _nodes;
    final positions = _physics.positions;
    return Stack(
      fit: StackFit.expand,
      children: [
        InteractiveViewer(
          key: ValueKey(_revision),
          transformationController: _view,
          minScale: .75,
          maxScale: 4,
          boundaryMargin: EdgeInsets.all(widget.viewport.longestSide / 2),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox.fromSize(
              size: _physics.size,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _Links(
                        List.of(positions),
                        _parents,
                        nodes,
                        cs.outlineVariant,
                      ),
                    ),
                  ),
                  for (final i in [
                    for (var j = 0; j < nodes.length; j++)
                      if (_physics.held != j && _branch?.source != j) j,
                    ?_branch?.source,
                    ?_physics.held,
                  ])
                    Positioned.fromRect(
                      key: ValueKey(nodes[i].id),
                      rect: Rect.fromCircle(
                        center: positions[i],
                        radius: _physics.diameter(i) / 2,
                      ),
                      child: _branch == null
                          ? _node(i)
                          : Transform.scale(
                              scale: _branch!.scales[i],
                              child: IgnorePointer(
                                ignoring: i != _branch!.source,
                                child: _node(i),
                              ),
                            ),
                    ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          top: 4,
          right: 8,
          child: CampusGlassIconButton(
            label: '图谱复位',
            icon: Icons.center_focus_strong_rounded,
            onPressed: _reset,
          ),
        ),
      ],
    );
  }

  Widget _node(int i) {
    final node = _nodes[i];
    final expanded = node.children.isEmpty ? null : _expanded.contains(node.id);
    // 中心留给画布平移、捏合，模块拖动使用变换后的场景坐标。
    final movable = i != 0 && !widget.reduced && _branch == null;
    return Semantics(
      button: true,
      expanded: expanded,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _tap(node),
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: !movable
            ? null
            : (_) {
                _ticker.stop();
                _physics.drag(i, Offset.zero);
              },
        onPanUpdate: !movable
            ? null
            : (event) {
                if (_physics.held == i) {
                  setState(() => _physics.drag(i, event.delta));
                }
              },
        onPanEnd: !movable
            ? null
            : (event) => _release(i, event.velocity.pixelsPerSecond),
        onPanCancel: !movable ? null : () => _release(i, Offset.zero),
        child: _NodeFace(node: node, hub: i == 0, expanded: expanded),
      ),
    );
  }
}

/// Keep the larger tree mounted in both directions. Convert the compact scene
/// through the same centered BoxFit.scaleDown as the viewer, so even the hub
/// stays continuous when a new ring changes the canvas bounds.
class _BranchMotion {
  _BranchMotion(
    this.opening,
    this.source,
    Size viewport,
    List<RequirementNode> nodes,
    this.graph,
    List<RequirementNode> compact,
    RequirementGraphPhysics small,
  ) : t = opening ? 0 : 1 {
    double fit(Size s) => math.min(
      1,
      math.min(viewport.width / s.width, viewport.height / s.height),
    );
    ratio = fit(small.size) / fit(graph.size);
    final origin = graph.size.center(Offset.zero);
    final center = small.size.center(Offset.zero);
    final points = {
      for (final (i, n) in compact.indexed)
        n.id: origin + (small.positions[i] - center) * ratio,
    };
    for (final (i, node) in nodes.indexed) {
      final point = points[node.id];
      if (point == null) sprouts.add(i);
      starts.add(point ?? points[nodes[source].id]!);
      scales.add(1);
    }
  }
  bool opening;
  final int source;
  final RequirementGraphPhysics graph;
  final starts = <Offset>[];
  final scales = <double>[];
  final sprouts = <int>{};
  late final double ratio;
  double t;

  bool advance(double dt) {
    t = (t + dt / (opening ? .56 : -.42)).clamp(0.0, 1.0);
    final travel = Curves.easeInOutCubic.transform(t);
    for (final (i, start) in starts.indexed) {
      graph.positions[i] = Offset.lerp(start, graph.rest[i], travel)!;
      scales[i] = ratio + (1 - ratio) * travel;
    }
    for (final (order, i) in sprouts.indexed) {
      final delay = .16 * order / math.max(1, sprouts.length - 1);
      final phase = ((t - delay) / (1 - delay)).clamp(0.0, 1.0);
      final spring = Curves.easeOutBack.transform(phase);
      graph.positions[i] =
          graph.positions[source] +
          (graph.rest[i] - graph.rest[source]) * spring;
      scales[i] = spring;
    }
    graph.separateBranch(scales, source, sprouts);
    return opening ? t < 1 : t > 0;
  }
}

class _NodeFace extends StatelessWidget {
  const _NodeFace({
    required this.node,
    required this.hub,
    required this.expanded,
  });
  final bool? expanded;
  final RequirementNode node;
  final bool hub;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final req = node.requiredCredits;
    final earned = node.earnedCredits;
    final progress = req != null && req > 0 && earned != null
        ? (earned / req).clamp(0.0, 1.0)
        : null;
    final color = hub ? cs.onPrimaryContainer : cs.onSurface;
    final meta =
        node.id == RequirementNode.innovationId &&
            node.courses.isEmpty &&
            req == null &&
            earned == null
        ? '尚无数据'
        : '${formatProgressCredits(earned)}/${formatProgressCredits(req)} 学分';
    final glass = CampusPrismTheme.glassEnabled(context);
    final base = hub ? cs.primaryContainer : cs.surfaceContainerHigh;
    final face = Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: hub ? 88 : 80,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                node.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: hub ? 16 : 14,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  meta,
                  style: TextStyle(
                    fontSize: 12,
                    color: hub ? color : cs.onSurfaceVariant,
                  ),
                ),
              ),
              if (progress != null) ...[
                const SizedBox(height: AppSpacing.xs),
                SizedBox(
                  width: 56,
                  child: LinearProgressIndicator(
                    value: progress,
                    color: progress >= 1 ? cs.primary : cs.tertiary,
                    backgroundColor: cs.outlineVariant,
                    borderRadius: BorderRadius.circular(AppRadius.control),
                  ),
                ),
              ],
              if (expanded != null)
                Icon(
                  expanded! ? Icons.expand_less : Icons.expand_more,
                  size: 16,
                  color: color,
                ),
            ],
          ),
        ),
      ),
    );
    if (!glass) {
      return DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: base,
          border: Border.all(color: hub ? cs.primary : cs.outlineVariant),
        ),
        child: face,
      );
    }
    return RepaintBoundary(
      child: CustomPaint(
        painter: _Bead(
          base,
          hub || progress == null || progress >= 1 ? cs.primary : cs.tertiary,
          progress,
          cs.brightness == Brightness.dark,
          CampusPrismTheme.ultra(context),
        ),
        child: face,
      ),
    );
  }
}

class _Bead extends CustomPainter {
  const _Bead(this.base, this.ink, this.progress, this.dark, this.ultra);
  final Color base, ink;
  final double? progress;
  final bool dark, ultra;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final c = bounds.center;
    final r = size.shortestSide / 2;
    final sphere = Path()..addOval(bounds);
    canvas.drawShadow(
      sphere,
      Colors.black.withValues(alpha: dark ? .55 : .23),
      ultra ? 5 : 3,
      false,
    );
    final white = Colors.white;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.24, -.34),
          radius: .7,
          colors: [
            Color.lerp(base, white, dark ? .09 : .93)!,
            base,
            Color.lerp(base, ink, ultra ? .43 : .28)!,
            Color.lerp(base, white, .42)!,
          ],
          stops: const [0, .61, .91, 1],
        ).createShader(bounds),
    );
    canvas.save();
    canvas.clipPath(sphere);
    if (progress case final p? when p > 0) {
      final y = size.height * (1 - p);
      final water = Path()
        ..moveTo(0, y)
        ..cubicTo(r * .8, y - 10, r * 1.2, y + 10, 2 * r, y)
        ..lineTo(2 * r, 2 * r)
        ..lineTo(0, 2 * r)
        ..close();
      canvas.drawPath(
        water,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              ink.withValues(alpha: .14),
              ink.withValues(alpha: .07),
              ink.withValues(alpha: ultra ? .45 : .29),
            ],
            stops: const [0, .55, 1],
          ).createShader(water.getBounds()),
      );
    }
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(r * .8, r * .25),
        width: r * .83,
        height: r * .24,
      ),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            white.withValues(alpha: dark ? .36 : .96),
            white.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTWH(0, r * .13, 2 * r, r * .24)),
    );
    canvas.restore();
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = ultra ? 2 : 1
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          white,
          ink.withValues(alpha: .36),
          white.withValues(alpha: .88),
        ],
      ).createShader(bounds);
    canvas.drawCircle(c, r - 1, rim);
    if (ultra) {
      canvas.drawArc(bounds.deflate(4), .42, 1.05, false, rim);
      canvas.drawArc(bounds.deflate(4), 3.55, .61, false, rim);
    }
  }

  @override
  bool shouldRepaint(_Bead old) =>
      old.base != base ||
      old.ink != ink ||
      old.progress != progress ||
      old.dark != dark ||
      old.ultra != ultra;
}

class _Links extends CustomPainter {
  const _Links(this.positions, this.parents, this.nodes, this.color);
  final List<Offset> positions;
  final List<int?> parents;
  final List<RequirementNode> nodes;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.6;
    for (var i = 1; i < positions.length; i++) {
      final parent = parents[i];
      if (parent == null) continue;
      final start = positions[parent];
      final end = positions[i];
      final delta = end - start;
      final bend = Offset(-delta.dy, delta.dx) * (i.isEven ? .18 : -.18);
      final control = start + delta / 2 + bend;
      final path = Path()
        ..moveTo(start.dx, start.dy)
        ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
      if (nodes[parent].relation == RequirementRelation.all ||
          nodes[parent].children.length == 1) {
        canvas.drawPath(path, paint);
      } else {
        for (final metric in path.computeMetrics()) {
          for (var d = 0.0; d < metric.length; d += 8) {
            canvas.drawPath(metric.extractPath(d, d + 4), paint);
          }
        }
      }
    }
  }

  @override
  bool shouldRepaint(_Links oldDelegate) => true;
}
