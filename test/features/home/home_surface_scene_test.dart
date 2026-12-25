import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/theme/personalization_controller.dart';
import 'package:jxu_campus_hub/features/home/home_surface_scene.dart';
import 'package:jxu_campus_hub/features/home/models/example_campus_snapshot.dart';

void main() {
  Widget wrap(Widget child, {double width = 390, double height = 900}) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(width: width, height: height, child: child),
      ),
    );
  }

  testWidgets('真实 Home 组件渲染示例数据', (tester) async {
    // 默认测试视口只有 800x600，会把 900 高的外框截断；按真实手机尺寸渲染。
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrap(
        const HomeSurfaceScene(
          presentation: ExampleCampusSnapshot.presentation,
          scaleToFit: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('42 分钟后上课'), findsOneWidget);
    expect(find.text('高等数学 C2'), findsWidgets);
    expect(find.text('微观经济学'), findsOneWidget);
    final toggle = PersonalizationController.instance.fullDayCoursesEnabled;
    final initial = toggle.value;
    addTearDown(() => toggle.value = initial);
    expect(find.text('已上 1 / 3'), findsOneWidget);
    toggle.value = false;
    await tester.pump();
    expect(find.text('微观经济学'), findsNothing);
    expect(find.text('还剩 2 节课'), findsOneWidget);
    toggle.value = true;
    await tester.pump();
    expect(find.text('微观经济学'), findsOneWidget);
    expect(find.text('大学英语'), findsOneWidget);
    expect(find.text('¥32.50'), findsOneWidget);
    expect(find.text('18.4 度'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('预览缩放模式在小框内不溢出', (tester) async {
    await tester.pumpWidget(
      wrap(
        const HomeSurfaceScene(
          presentation: ExampleCampusSnapshot.presentation,
        ),
        width: 220,
        height: 420,
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
