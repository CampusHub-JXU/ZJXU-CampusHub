import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';
import 'package:jxu_campus_hub/core/theme/widgets/home_fluid_background.dart';
import 'package:prism_ui/campus.dart';
import 'package:prism_ui/liquid_glass.dart';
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
    this.showBackground = true,
    this.headerBelowToolbar,
  });

  final List<RequirementNode> roots;
  final ValueChanged<RequirementNode> onLeafTap;

  /// 当外层页面已统一铺设 [GraphAuroraBackground] 时设为 false，避免双层叠加和接缝。
  final bool showBackground;

  /// 紧跟搜索工具栏下方渲染的悬浮头（如主修 GPA 胶囊）。
  final Widget? headerBelowToolbar;

  @override
  Widget build(BuildContext context) {
    if (roots.isEmpty) {
      if (headerBelowToolbar == null) {
        return const Center(child: Text('暂无培养方案数据'));
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          headerBelowToolbar!,
          const Expanded(child: Center(child: Text('暂无培养方案数据'))),
        ],
      );
    }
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
        return Stack(
          fit: StackFit.expand,
          children: [
            if (showBackground)
              const IgnorePointer(child: GraphAuroraBackground()),
            RepaintBoundary(
              child: LiquidGlassGroup(
                child: _Graph(
                  key: ValueKey('graph-${root.id}'),
                  nodes: nodes,
                  viewport: size,
                  reduced: reduced,
                  onTap: onLeafTap,
                  headerBelowToolbar: headerBelowToolbar,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 浅/深色学业进度极光背景（顶部柔和渐隐，无水平硬接缝）。
class GraphAuroraBackground extends StatelessWidget {
  const GraphAuroraBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fallback = ColoredBox(color: cs.surface);
    if (!CampusPrismTheme.glassEnabled(context)) return fallback;
    final dark = cs.brightness == Brightness.dark;
    final seed = HSLColor.fromColor(cs.primary);
    Color tone(double shift, double lightness) => seed
        .withHue((seed.hue + shift) % 360)
        .withSaturation(
          seed.saturation.clamp(dark ? .38 : .24, dark ? .72 : .48),
        )
        .withLightness(lightness)
        .toColor();
    return ColoredBox(
      color: dark ? cs.surface : Colors.white,
      child: Stack(
        fit: StackFit.expand,
        children: [
          HomeFluidBackground(
            themeColor: tone(0, dark ? .24 : .82),
            monetColors: [
              tone(16, dark ? .16 : .90),
              tone(-24, dark ? .28 : .79),
              tone(4, dark ? .12 : .85),
            ],
            isDarkMode: dark,
            intensity: dark ? .65 : .44,
            opacity: dark ? 1 : .62,
            animationSpeed: .45,
            targetFps: 15,
            idleFps: 12,
            fallback: fallback,
          ),
          // 顶部柔和渐隐，消除浅/深色下与上方顶栏区域的水平硬接缝。
          Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: dark ? 112 : 96,
              width: double.infinity,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      cs.surface,
                      cs.surface.withValues(alpha: dark ? .62 : .52),
                      cs.surface.withValues(alpha: 0),
                    ],
                    stops: const [0, .42, 1],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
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
    this.headerBelowToolbar,
  });
  final List<RequirementNode> nodes;
  final Size viewport;
  final bool reduced;
  final ValueChanged<RequirementNode> onTap;
  final Widget? headerBelowToolbar;

  @override
  State<_Graph> createState() => _GraphState();
}

class _GraphState extends State<_Graph> with SingleTickerProviderStateMixin {
  final _view = TransformationController();
  final _searchController = TextEditingController();
  String _query = '';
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
    _searchController.dispose();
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

  List<RequirementNode> _branchNodes() {
    final result = <RequirementNode>[];
    void walk(RequirementNode node) {
      if (node.children.isEmpty) return;
      result.add(node);
      for (final child in node.children) {
        walk(child);
      }
    }

    for (final root in widget.nodes) {
      walk(root);
    }
    return result;
  }

  bool get _allExpanded {
    final branches = _branchNodes();
    return branches.isNotEmpty &&
        branches.every((n) => _expanded.contains(n.id));
  }

  void _toggleExpandAll() {
    final branches = _branchNodes();
    if (branches.isEmpty) return;
    final expand = !_allExpanded;
    _ticker.stop();
    _branch = null;
    _expanded.clear();
    if (expand) {
      _expanded.addAll(branches.map((n) => n.id));
    } else {
      _expanded.add(widget.nodes.first.id);
    }
    _layout();
    _view.value = Matrix4.identity();
    setState(() => _revision++);
  }

  List<String>? _ancestorIds(List<RequirementNode> list, String targetId) {
    for (final node in list) {
      if (node.id == targetId) return <String>[node.id];
      final childPath = _ancestorIds(node.children, targetId);
      if (childPath != null) return <String>[node.id, ...childPath];
    }
    return null;
  }

  void _focusBranch(RequirementNode node) {
    FocusScope.of(context).unfocus();
    final path = _ancestorIds(widget.nodes, node.id) ?? <String>[node.id];
    _ticker.stop();
    _branch = null;
    _expanded.addAll(path);
    _searchController.clear();
    _query = '';
    _layout();
    _view.value = Matrix4.identity();
    setState(() => _revision++);
  }

  (
    List<RequirementNode>,
    List<({RequirementNode leaf, AcademicProgressCourse course})>,
  )
  _searchMatches(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return (const [], const []);
    final nodes = <RequirementNode>[];
    final courses = <({RequirementNode leaf, AcademicProgressCourse course})>[];
    void walk(RequirementNode node) {
      if (node.name.toLowerCase().contains(q)) {
        nodes.add(node);
      }
      if (node.children.isEmpty) {
        for (final course in node.courses) {
          if (course.courseName.toLowerCase().contains(q) ||
              course.courseCode.toLowerCase().contains(q)) {
            courses.add((leaf: node, course: course));
          }
        }
      } else {
        for (final child in node.children) {
          walk(child);
        }
      }
    }

    for (final root in widget.nodes) {
      walk(root);
    }
    return (nodes, courses);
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
    final hasBranches = _branchNodes().isNotEmpty;
    final allExpanded = hasBranches && _allExpanded;
    final searching = _query.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.pageMargin,
            AppSpacing.xs,
            AppSpacing.sm,
            AppSpacing.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: CampusGlassSearchBar(
                  key: const ValueKey('progress-search-bar'),
                  controller: _searchController,
                  compact: true,
                  hint: '搜索课程或模块',
                  onChanged: (value) => setState(() => _query = value),
                  onClear: () => setState(() {
                    _searchController.clear();
                    _query = '';
                  }),
                ),
              ),
              if (hasBranches) ...[
                const SizedBox(width: 6),
                CampusGlassIconButton(
                  key: const ValueKey('progress-toggle-expand-all'),
                  label: allExpanded ? '全部收起' : '全部展开',
                  icon: allExpanded
                      ? Icons.unfold_less_rounded
                      : Icons.unfold_more_rounded,
                  onPressed: _toggleExpandAll,
                ),
              ],
              const SizedBox(width: 6),
              CampusGlassIconButton(
                label: '图谱复位',
                icon: Icons.center_focus_strong_rounded,
                onPressed: _reset,
              ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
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
                              cs.primary.withValues(alpha: .30),
                              [
                                for (var i = 0; i < nodes.length; i++)
                                  _physics.diameter(i) /
                                      2 *
                                      (_branch?.scales[i] ?? 1),
                              ],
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
              if (widget.headerBelowToolbar != null && !searching)
                Align(
                  alignment: Alignment.topLeft,
                  child: widget.headerBelowToolbar!,
                ),
              if (searching) _buildSearchResults(context),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchResults(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (matchedNodes, matchedCourses) = _searchMatches(_query);
    final total = matchedNodes.length + matchedCourses.length;
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.pageMargin,
          0,
          AppSpacing.pageMargin,
          AppSpacing.md,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (widget.viewport.height - 64).clamp(120, 420),
          ),
          child: CampusGlassCard(
            radius: CampusRadius.lg,
            child: total == 0
                ? Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Text(
                      '未找到匹配的课程或模块',
                      style: TextStyle(
                        fontSize: 14,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.xs,
                    ),
                    children: [
                      for (final node in matchedNodes)
                        _SearchResultRow(
                          title: node.name,
                          meta: node.children.isEmpty
                              ? '${formatProgressCredits(node.earnedCredits)}/${formatProgressCredits(node.requiredCredits)} 学分'
                              : '模块 ${formatProgressCredits(node.earnedCredits)}/${formatProgressCredits(node.requiredCredits)} 学分',
                          trailing: node.children.isEmpty
                              ? Icons.chevron_right_rounded
                              : Icons.account_tree_outlined,
                          onTap: () => node.children.isEmpty
                              ? widget.onTap(node)
                              : _focusBranch(node),
                        ),
                      for (final hit in matchedCourses)
                        _SearchResultRow(
                          title: hit.course.courseName,
                          meta: '${hit.leaf.name}（${hit.course.status.label}）',
                          trailing: Icons.chevron_right_rounded,
                          onTap: () {
                            FocusScope.of(context).unfocus();
                            widget.onTap(hit.leaf);
                          },
                        ),
                    ],
                  ),
          ),
        ),
      ),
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
        child: _NodeFace(
          node: node,
          hub: i == 0,
          radius: _physics.diameter(i) / 2,
        ),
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
    required this.radius,
  });
  final double radius;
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
    final color = hub
        ? Color.lerp(cs.onSurface, cs.primary, .65)!
        : cs.onSurface;
    final meta =
        node.id == RequirementNode.innovationId &&
            node.courses.isEmpty &&
            req == null &&
            earned == null
        ? '尚无数据'
        : '${formatProgressCredits(earned)}/${formatProgressCredits(req)} 学分';
    final glass = CampusPrismTheme.glassEnabled(context);
    final base = hub
        ? Color.lerp(cs.surface, cs.primary, .10)!
        : cs.surfaceContainerLowest;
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
                    color: cs.onSurface.withValues(alpha: .80),
                  ),
                ),
              ),
              if (progress != null) ...[
                const SizedBox(height: AppSpacing.xs),
                SizedBox(
                  width: 56,
                  child: CampusProgressBar(
                    value: progress,
                    height: 2.5,
                    color: cs.primary.withValues(alpha: .85),
                  ),
                ),
              ],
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
    final ultra = CampusPrismTheme.ultra(context);
    final dark = cs.brightness == Brightness.dark;
    final tint = hub
        ? Color.lerp(
            dark ? cs.surface : Colors.white,
            cs.primary,
            dark ? .44 : .26,
          )!
        : (dark ? cs.surfaceContainerLowest : Colors.white);
    return LiquidGlass(
      borderRadius: BorderRadius.circular(radius),
      style: CampusGlassScope.of(context).apply(
        LiquidGlassStyle(
          tint: tint.withValues(
            alpha: dark ? (hub ? .32 : .18) : (hub ? .46 : .52),
          ),
          blur: 2,
          bevel: radius * (ultra ? .69 : .52),
          refraction: radius * (ultra ? .84 : .58),
          saturation: dark ? 1.08 : 1.22,
          rim: dark ? .38 : .92,
          rimWidth: ultra ? 1.7 : 1.25,
          rimTail: .18,
          rimFocus: .6,
          dispersion: ultra ? 3.6 : 0,
        ),
      ),
      shadows: [
        BoxShadow(
          color: cs.shadow.withValues(alpha: dark ? .28 : .06),
          blurRadius: dark ? 12 : 16,
          offset: Offset(0, dark ? 5 : 6),
        ),
      ],
      child: face,
    );
  }
}

class _Links extends CustomPainter {
  const _Links(
    this.positions,
    this.parents,
    this.nodes,
    this.color,
    this.radii,
  );
  final List<Offset> positions;
  final List<int?> parents;
  final List<RequirementNode> nodes;
  final Color color;
  final List<double> radii;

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
      final link = RequirementGraphPhysics.link(
        positions[parent],
        radii[parent],
        positions[i],
        radii[i],
      );
      if (link == null) continue;
      final solid =
          nodes[parent].relation == RequirementRelation.all ||
          nodes[parent].children.length == 1;
      if (solid) {
        canvas.drawLine(link.start, link.end, paint);
        continue;
      }
      final delta = link.end - link.start;
      final length = delta.distance;
      final direction = delta / length;
      for (var d = 0.0; d < length; d += 8) {
        canvas.drawLine(
          link.start + direction * d,
          link.start + direction * math.min(d + 4, length),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Links oldDelegate) => true;
}

class _SearchResultRow extends StatelessWidget {
  const _SearchResultRow({
    required this.title,
    required this.meta,
    required this.trailing,
    required this.onTap,
  });

  final String title;
  final String meta;
  final IconData trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm + 2,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Icon(trailing, size: 18, color: cs.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}
