import 'dart:io';

import 'package:prism_ui/campus.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jxu_campus_hub/features/grades/progress/academic_progress_model.dart';
import 'package:jxu_campus_hub/features/grades/progress/academic_progress_parser.dart';
import 'package:jxu_campus_hub/features/grades/progress/requirement_tree_canvas.dart';

List<RequirementNode> _plan(int count) => [
  RequirementNode(
    id: 'root',
    name: '主修',
    relation: RequirementRelation.any,
    children: [
      for (var i = 0; i < count; i++)
        RequirementNode(
          id: 'm$i',
          name: i == 0 ? '超长名称的跨学科课程模块实践教学与专业综合能力训练' : '模块$i',
          requiredCredits: 10,
          earnedCredits: i == 0 ? null : i - 1.0,
        ),
    ],
  ),
];

Future<void> _pump(
  WidgetTester tester,
  List<RequirementNode> roots, {
  bool reduced = false,
  bool appReduced = false,
  ValueChanged<RequirementNode>? onTap,
  double scale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 360,
            height: 520,
            child: MediaQuery(
              data: MediaQueryData(
                disableAnimations: reduced,
                textScaler: TextScaler.linear(scale),
              ),
              child: CampusMotionScope(
                reduceMotion: appReduced,
                child: RequirementTreeCanvas(
                  roots: roots,
                  onLeafTap: onTap ?? (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _node(int i) => find.byKey(ValueKey('m$i'));
Matrix4 _matrix(WidgetTester tester) => tester
    .widget<InteractiveViewer>(find.byType(InteractiveViewer))
    .transformationController!
    .value;

void main() {
  testWidgets('教务页面解析出的模块与独立根均可进入原始子树', (tester) async {
    final html = File(
      'test/fixtures/academic_progress/xsxyqk_index_excerpt.html',
    ).readAsStringSync();
    final roots = parseAcademicProgressIndex(html)!.roots;
    RequirementNode? tapped;
    await _pump(tester, roots, onTap: (node) => tapped = node);
    final hub = roots.first;
    await tester.tap(find.text(hub.name));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('必修课合计'), findsOneWidget);
    final midway = tester.getCenter(find.text('必修课合计'));
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.getCenter(find.text('必修课合计')), isNot(midway));
    await tester.pumpAndSettle();
    expect(find.text('必修课合计'), findsNothing);
    expect(find.text('其他课程'), findsOneWidget);
    await tester.tap(find.text(hub.name));
    await tester.pump();
    expect(
      (tester.getCenter(find.text('必修课合计')) -
              tester.getCenter(find.byKey(ValueKey(hub.id))))
          .distance,
      lessThan(1),
    );
    await tester.pumpAndSettle();
    for (final branch in hub.children) {
      await tester.tap(find.text(branch.name));
      await tester.pumpAndSettle();
    }
    expect(tapped, isNull);
    final visible = [...roots, ...hub.children, ...hub.leaves];
    for (final (i, node) in visible.indexed) {
      final rect = tester.getRect(find.byKey(ValueKey(node.id)));
      for (final other in visible.take(i)) {
        final b = tester.getRect(find.byKey(ValueKey(other.id)));
        expect(
          (rect.center - b.center).distance,
          greaterThan((rect.width + b.width) / 2),
        );
      }
    }
    for (final node in [...roots.skip(1), ...hub.leaves]) {
      await tester.tap(find.text(node.name));
      expect(tapped, same(node));
    }
    expect(tapped!.name, '自然科学类');
    await tester.tap(find.text('校通识课合计'));
    await tester.pumpAndSettle();
    expect(find.text('自然科学类'), findsNothing);
    expect(find.text('实践环节'), findsOneWidget);
    expect(find.text('70/120 学分'), findsOneWidget);
  });

  for (final count in [3, 5, 8]) {
    testWidgets('$count 个模块完整环绕，长名称不溢出，回调保留真实节点', (tester) async {
      final roots = _plan(count);
      RequirementNode? tapped;
      await _pump(tester, roots, scale: 2, onTap: (node) => tapped = node);
      final center = tester.getCenter(find.byKey(const ValueKey('root')));
      final viewport = tester.getRect(find.byType(InteractiveViewer));
      for (var i = 0; i < count; i++) {
        final p = tester.getCenter(_node(i));
        expect(viewport.contains(p), isTrue);
        expect((p - center).distance, greaterThan(85));
        for (var j = 0; j < i; j++) {
          expect((p - tester.getCenter(_node(j))).distance, greaterThan(80));
        }
        await tester.tap(_node(i));
        expect(tapped, same(roots.first.children[i]));
      }
      expect(find.text('--/10 学分'), findsOneWidget);
      expect(find.text('0/10 学分'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('节点相撞立即让位，松手后回弹并停止调度帧', (tester) async {
    await _pump(tester, _plan(5));
    final a = tester.getCenter(_node(0));
    final b = tester.getCenter(_node(1));
    final finger = await tester.startGesture(a);
    await finger.moveBy((b - a) * .7);
    await tester.pump();
    expect((tester.getCenter(_node(0)) - a).distance, greaterThan(30));
    expect((tester.getCenter(_node(1)) - b).distance, greaterThan(5));
    expect(_matrix(tester).isIdentity(), isTrue);
    await finger.up();
    await tester.pump();
    final released = tester.getCenter(_node(0));
    await tester.pump(const Duration(milliseconds: 40));
    expect(tester.getCenter(_node(0)), isNot(released));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 16),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 2),
    );
    expect(tester.getCenter(_node(0)), a);
    expect(tester.getCenter(_node(1)), b);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('仅应用开启减动效时关闭节点弹簧', (tester) async {
    await _pump(tester, _plan(3), appReduced: true);
    final node = find.descendant(
      of: _node(0),
      matching: find.byType(GestureDetector),
    );
    expect(tester.widget<GestureDetector>(node).onPanStart, isNull);
  });

  testWidgets('回弹中开启减动效立即归位，保留点击、缩放和复位', (tester) async {
    final roots = _plan(3);
    await _pump(tester, roots);
    final a = tester.getCenter(_node(0));
    await tester.drag(_node(0), const Offset(65, 0));
    await tester.pump();
    expect(tester.getCenter(_node(0)), isNot(a));
    RequirementNode? tapped;
    await _pump(tester, roots, reduced: true, onTap: (node) => tapped = node);
    expect(tester.getCenter(_node(0)), a);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.tap(_node(0));
    expect(tapped, same(roots.first.children.first));
    final center = tester.getCenter(find.byType(InteractiveViewer));
    final left = await tester.startGesture(center - const Offset(24, 0));
    final right = await tester.startGesture(center + const Offset(24, 0));
    await left.moveBy(const Offset(-40, 0));
    await right.moveBy(const Offset(40, 0));
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
    expect(_matrix(tester).getMaxScaleOnAxis(), greaterThan(1));
    await tester.tap(find.byTooltip('图谱复位'));
    await tester.pumpAndSettle();
    expect(_matrix(tester).isIdentity(), isTrue);
    expect(tester.getCenter(_node(0)), a);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('空树不生成学分或模块', (tester) async {
    await _pump(tester, const []);
    expect(find.text('暂无培养方案数据'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsNothing);
  });
}
