import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';

import 'dart:math' as math;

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

/// 展示主修的一级模块和独立根节点，点击后由页面按原层级展示明细。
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
      ...root.children,
      for (final other in roots)
        if (other != root) other,
    ];
    final reduced = CampusMotion.reduced(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return _Graph(
          key: ValueKey((roots, size)),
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
  late final _physics = RequirementGraphPhysics(
    widget.nodes.length,
    widget.viewport,
  );
  late final Ticker _ticker = createTicker(_step);
  Duration _last = Duration.zero;
  int _revision = 0;

  @override
  void didUpdateWidget(_Graph oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    final nodes = widget.nodes;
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
                        nodes.first.children.length,
                        nodes.first.relation,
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
    final node = widget.nodes[i];
    // 中心留给画布平移、捏合，模块拖动使用变换后的场景坐标。
    final movable = i != 0 && !widget.reduced;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onTap(node),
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
        child: _NodeFace(node: node, hub: i == 0),
      ),
    );
  }
}

class _NodeFace extends StatelessWidget {
  const _NodeFace({required this.node, required this.hub});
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
                const SizedBox(height: 3),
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
                  const SizedBox(height: 5),
                  SizedBox(
                    width: 54,
                    child: LinearProgressIndicator(
                      value: progress,
                      color: progress >= 1 ? cs.primary : cs.tertiary,
                      backgroundColor: cs.outlineVariant,
                      borderRadius: BorderRadius.circular(AppRadius.control),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Links extends CustomPainter {
  const _Links(this.positions, this.childCount, this.relation, this.color);
  final List<Offset> positions;
  final int childCount;
  final RequirementRelation relation;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.6;
    final start = positions.first;
    for (var i = 1; i <= childCount; i++) {
      final end = positions[i];
      if (relation == RequirementRelation.all || childCount == 1) {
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
