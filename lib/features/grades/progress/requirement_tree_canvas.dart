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
    _ticker.stop();
    setState(() {
      if (!_expanded.add(node.id)) _expanded.remove(node.id);
      _layout();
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
    final moving = _physics.step((elapsed - _last).inMicroseconds / 1e6);
    _last = elapsed;
    // 极端拖拽可能将多个圆挤在一起，给接触约束设置收敛上限。
    if (!moving || elapsed >= const Duration(seconds: 3)) _stop();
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
                      if (_physics.held != j) j,
                    ?_physics.held,
                  ])
                    Positioned.fromRect(
                      key: ValueKey(nodes[i].id),
                      rect: Rect.fromCircle(
                        center: positions[i],
                        radius: _physics.diameter(i) / 2,
                      ),
                      child: _node(i),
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
    final movable = i != 0 && !widget.reduced;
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
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: hub ? cs.primaryContainer : cs.surfaceContainerHigh,
        border: Border.all(color: hub ? cs.primary : cs.outlineVariant),
      ),
      child: Center(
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
      ),
    );
  }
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
      ..strokeWidth = 1.6;
    for (var i = 1; i < positions.length; i++) {
      final parent = parents[i];
      if (parent == null) continue;
      final start = positions[parent];
      final end = positions[i];
      if (nodes[parent].relation == RequirementRelation.all ||
          nodes[parent].children.length == 1) {
        canvas.drawLine(start, end, paint);
      } else {
        final length = (end - start).distance;
        final axis = (end - start) / length;
        for (var d = 0.0; d < length; d += 8) {
          canvas.drawLine(
            start + axis * d,
            start + axis * math.min(d + 4, length),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_Links oldDelegate) => true;
}
