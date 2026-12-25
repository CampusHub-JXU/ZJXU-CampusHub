import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/features/grades/progress/requirement_graph_physics.dart';

typedef _Edge = ({Offset start, Offset end});

double _distance(Offset point, _Edge edge) {
  final v = edge.end - edge.start;
  final d = point - edge.start;
  final t = (v.dx * d.dx + v.dy * d.dy) / v.distanceSquared;
  return (d - v * t.clamp(0.0, 1.0)).distance;
}

bool _straddles(_Edge a, _Edge b) {
  final v = a.end - a.start;
  double side(Offset p) =>
      v.dx * (p.dy - a.start.dy) - v.dy * (p.dx - a.start.dx);
  return side(b.start) * side(b.end) < 0;
}

void main() {
  test('校通识课合计五球、双分支及密集扇区的可见线段互不相交、不穿球', () {
    for (final viewport in [const Size(360, 600), const Size(720, 360)]) {
      for (final other in [0, 4, 7]) {
        final names = [
          '主修',
          '必修课合计',
          '选修课合计',
          '校通识课合计',
          '其他课程',
          '创新创业情况',
          for (var i = 0; i < other; i++) '选修$i',
          '“四史”类',
          '艺术类',
          '人文社科类',
          '自然科学类',
          '健康与生活类',
        ];
        final parents = <int?>[
          null,
          0,
          0,
          0,
          null,
          null,
          ...List.filled(other, 2),
          ...List.filled(5, 3),
        ];
        final graph = RequirementGraphPhysics(parents, viewport);
        final points = graph.positions;
        double radius(int i) => graph.diameter(i) / 2;
        final edges = <String, _Edge>{};
        for (final (i, parent) in parents.indexed) {
          if (parent == null) continue;
          final edge = RequirementGraphPhysics.link(
            points[parent],
            radius(parent),
            points[i],
            radius(i),
          )!;
          final name = '${names[parent]} → ${names[i]}';
          expect(
            (edge.start - points[parent]).distance,
            closeTo(radius(parent), 1e-6),
          );
          expect((edge.end - points[i]).distance, closeTo(radius(i), 1e-6));
          for (final (j, point) in points.indexed) {
            if (j == parent || j == i) continue;
            expect(
              _distance(point, edge),
              greaterThan(radius(j)),
              reason: '$name 穿过 ${names[j]}',
            );
          }
          edges.forEach((label, prev) {
            final crosses = _straddles(edge, prev) && _straddles(prev, edge);
            expect(crosses, isFalse, reason: '$name 与 $label 相交');
            // 共线重叠或端点接触也算相交。
            for (final (a, b) in [(edge, prev), (prev, edge)]) {
              expect(_distance(a.start, b), greaterThan(1.6));
              expect(_distance(a.end, b), greaterThan(1.6));
            }
          });
          edges[name] = edge;
        }
        expect(edges.length, 8 + other);
      }
    }
  });
}
