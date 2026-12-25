import 'dart:math' as math;
import 'dart:ui';

/// 场景坐标不随 InteractiveViewer 缩放。首项为中心节点。
class RequirementGraphPhysics {
  RequirementGraphPhysics(this.parents, Size viewport) {
    final count = parents.length;
    final n = parents.skip(1).takeWhile((p) => p == null || p == 0).length;
    // 相邻圆心的弦长至少为直径加间隙。长边有余量时拉伸成椭圆。
    final radius = n < 2 ? 124.0 : math.max(124.0, 55 / math.sin(math.pi / n));
    final rx = radius + ((viewport.width - viewport.height) / 4).clamp(0, 42);
    final ry = radius + ((viewport.height - viewport.width) / 4).clamp(0, 42);
    var bounds = Rect.fromLTRB(-rx, -ry, rx, ry);
    final points = [Offset.zero];
    final angles = [0.0];
    final sectors = [0.0];
    for (var i = 0; i < n; i++) {
      final angle = 2 * math.pi * i / n + .12;
      angles.add(angle);
      sectors.add(2 * math.pi / n);
      points.add(Offset(rx * math.sin(angle), -ry * math.cos(angle)));
    }
    // 每组平分父扇区，按相邻圆心最小弦长确定半径，避免跨组相交。
    final counts = List.filled(count, 0);
    for (final parent in parents.skip(n + 1)) {
      counts[parent!]++;
    }
    final next = List.filled(count, 0);
    var outer = math.max(rx, ry);
    var end = n + 1;
    for (var i = end; i < count;) {
      final start = i;
      var ring = outer + 124;
      while (i < count && parents[i]! < end) {
        final p = parents[i++]!;
        final step = math.min(.52, sectors[p] / counts[p]);
        angles.add(angles[p] + (next[p]++ - (counts[p] - 1) / 2) * step);
        sectors.add(step);
        if (counts[p] > 1) ring = math.max(ring, 55 / math.sin(step / 2));
      }
      for (var j = start; j < i; j++) {
        // 父球在圆内，同圈的子球从父球看仍按极角单调排列。
        final point = Offset(math.sin(angles[j]), -math.cos(angles[j])) * ring;
        points.add(point);
        bounds = bounds.expandToInclude(point & Size.zero);
      }
      outer = ring;
      end = i;
    }
    bounds = bounds.inflate(62);
    size = bounds.size;
    rest = [for (final p in points) p - bounds.topLeft];
    positions = List.of(rest);
    _velocity = List.filled(count, Offset.zero);
  }

  final List<int?> parents;
  late final Size size;
  late final List<Offset> rest;
  late final List<Offset> positions;
  late final List<Offset> _velocity;
  int? held;

  double diameter(int i) => i == 0 ? 112 : 100;

  /// 沿圆心射线裁到两球边缘。动画中尚未分离的球没有可见线段。
  static ({Offset start, Offset end})? link(
    Offset parent,
    double parentRadius,
    Offset child,
    double childRadius,
  ) {
    final delta = child - parent;
    final distance = delta.distance;
    if (distance <= parentRadius + childRadius || childRadius == 0) return null;
    final axis = delta / distance;
    return (
      start: parent + axis * parentRadius,
      end: child - axis * childRadius,
    );
  }

  void reset() {
    held = null;
    positions.setAll(0, rest);
    _velocity.fillRange(0, rest.length, Offset.zero);
  }

  void drag(int i, Offset delta) {
    held = i;
    _velocity[i] = Offset.zero;
    positions[i] = _bounded(i, positions[i] + delta);
    _separate();
  }

  Offset _bounded(int i, Offset p) {
    final r = diameter(i) / 2;
    return Offset(
      p.dx.clamp(r, size.width - r),
      p.dy.clamp(r, size.height - r),
    );
  }

  void release(Offset velocity) {
    _velocity[held!] = velocity.distance > 700
        ? velocity * (700 / velocity.distance)
        : velocity;
    held = null;
  }

  /// 小步积分，避免掉帧时弹簧发散。返回是否仍需要下一帧。
  bool step(double seconds) {
    var dt = math.min(seconds, .055);
    while (dt > 0) {
      final h = math.min(dt, 1 / 120);
      dt -= h;
      for (var i = 0; i < rest.length; i++) {
        final d = positions[i] - rest[i];
        _velocity[i] -= (d * 105 + _velocity[i] * 16) * h;
        final parent = parents[i];
        if (parent == null) continue;
        final impulse = (d - (positions[parent] - rest[parent])) * (36 * h);
        _velocity[i] -= impulse;
        _velocity[parent] += impulse;
      }
      for (var i = 0; i < rest.length; i++) {
        positions[i] = _bounded(i, positions[i] + _velocity[i] * h);
      }
      _separate();
    }
    for (var i = 0; i < rest.length; i++) {
      if (_velocity[i].distance >= 1 ||
          (positions[i] - rest[i]).distance >= .45) {
        return true;
      }
    }
    return false;
  }

  // During branching, coordinates may extend beyond the fitted scene as the
  // old and new layouts have different scales. Only the sprouts may overlap
  // their source while crossing its rim.
  void separateBranch(List<double> scales, int source, Set<int> sprouts) =>
      _separate(scales: scales, source: source, sprouts: sprouts);

  void _separate({List<double>? scales, int? source, Set<int>? sprouts}) {
    for (var pass = 0; pass < 8; pass++) {
      var touching = false;
      for (var i = 0; i < rest.length; i++) {
        for (var j = i + 1; j < rest.length; j++) {
          if (scales != null && (scales[i] == 0 || scales[j] == 0)) continue;
          final d = positions[i] - positions[j];
          if (sprouts != null && i == source && sprouts.contains(j)) continue;
          final clearance =
              (diameter(i) * (scales?[i] ?? 1) +
                      diameter(j) * (scales?[j] ?? 1)) /
                  2 +
              3;
          if (d.distanceSquared >= clearance * clearance) continue;
          touching = true;
          final axis = d.distance < .001 ? rest[i] - rest[j] : d;
          final push = axis * ((clearance - d.distance) / axis.distance);
          final share = i == held
              ? .15
              : j == held
              ? .85
              : .5;
          final a = positions[i] + push * share;
          final b = positions[j] - push * (1 - share);
          positions[i] = scales == null ? _bounded(i, a) : a;
          positions[j] = scales == null ? _bounded(j, b) : b;
        }
      }
      if (!touching) break;
    }
  }
}
