import 'dart:math' as math;
import 'dart:ui';

/// 场景坐标不随 InteractiveViewer 缩放。首项为中心节点。
class RequirementGraphPhysics {
  RequirementGraphPhysics(int count, Size viewport) {
    final n = count - 1;
    // 相邻圆心的弦长至少为直径加间隙。长边有余量时拉伸成椭圆。
    final radius = n < 2 ? 124.0 : math.max(124.0, 55 / math.sin(math.pi / n));
    final rx = radius + ((viewport.width - viewport.height) / 4).clamp(0, 42);
    final ry = radius + ((viewport.height - viewport.width) / 4).clamp(0, 42);
    size = Size(rx * 2 + 124, ry * 2 + 124);
    final center = size.center(Offset.zero);
    rest = [center];
    for (var i = 0; i < n; i++) {
      final angle = 2 * math.pi * i / n;
      rest.add(center + Offset(rx * math.sin(angle), -ry * math.cos(angle)));
    }
    positions = List.of(rest);
    _velocity = List.filled(count, Offset.zero);
  }

  late final Size size;
  late final List<Offset> rest;
  late final List<Offset> positions;
  late final List<Offset> _velocity;
  int? held;

  double diameter(int i) => i == 0 ? 112 : 100;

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
      final hub = positions.first - rest.first;
      var reaction = Offset.zero;
      for (var i = 1; i < rest.length; i++) {
        final d = positions[i] - rest[i];
        final spring = (d - hub) * 36;
        reaction += spring;
        _velocity[i] -= (d * 105 + _velocity[i] * 16 + spring) * h;
      }
      _velocity[0] += (reaction - hub * 105 - _velocity[0] * 16) * h;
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

  void _separate() {
    for (var pass = 0; pass < 8; pass++) {
      var touching = false;
      for (var i = 0; i < rest.length; i++) {
        for (var j = i + 1; j < rest.length; j++) {
          final d = positions[i] - positions[j];
          final clearance = (diameter(i) + diameter(j)) / 2 + 3;
          if (d.distanceSquared >= clearance * clearance) continue;
          touching = true;
          final axis = d.distance < .001 ? rest[i] - rest[j] : d;
          final push = axis * ((clearance - d.distance) / axis.distance);
          final share = i == held
              ? .15
              : j == held
              ? .85
              : .5;
          positions[i] = _bounded(i, positions[i] + push * share);
          positions[j] = _bounded(j, positions[j] - push * (1 - share));
        }
      }
      if (!touching) break;
    }
  }
}
