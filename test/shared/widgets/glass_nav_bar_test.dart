import 'package:flutter/rendering.dart' show TransformLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/theme/glass_refraction.dart';
import 'package:jxu_campus_hub/core/theme/glass_style_controller.dart';
import 'package:jxu_campus_hub/core/theme/page_transition_activity.dart';
import 'package:jxu_campus_hub/shared/widgets/app_tile_surface.dart';
import 'package:jxu_campus_hub/shared/widgets/glass_nav_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/navigation_dock.dart' as prism;
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';

const labels = ['主页', '功能', '我的'];
const icons = [
  Icons.home_rounded,
  Icons.grid_view_rounded,
  Icons.person_rounded,
];
final lens = find
    .descendant(
      of: find.byType(prism.NavigationDock),
      matching: find.byType(PositionedDirectional),
    )
    .first;
final dock = find.byType(GlassNavBar);
final glass = find.descendant(
  of: dock,
  matching: find.byType(prism.LiquidGlass),
);

Future<void> pumpDock(
  WidgetTester tester, {
  double scale = 1,
  double width = 320,
  bool fourTabs = false,
  bool reduced = false,
  bool dark = false,
  bool enabled = true,
  prism.LiquidGlassQuality quality = prism.LiquidGlassQuality.standard,
  Widget? body,
  ValueChanged<int>? onSelected,
}) async {
  var index = 0;
  await tester.binding.setSurfaceSize(Size(width, 640));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? ThemeData.dark() : ThemeData.light(),
      home: MediaQuery(
        data: MediaQueryData(
          size: Size(width, 640),
          padding: const EdgeInsets.only(bottom: 24),
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduced,
        ),
        child: Scaffold(
          body: body,
          bottomNavigationBar: prism.LiquidGlassScope(
            enabled: enabled,
            quality: quality,
            child: StatefulBuilder(
              builder: (context, setState) => GlassNavBar(
                currentIndex: index,
                onDestinationSelected: (next) {
                  onSelected?.call(next);
                  setState(() => index = next);
                },
                destinations: [
                  if (fourTabs)
                    const GlassNavBarDestination(
                      icon: Icons.calendar_month,
                      selectedIcon: Icons.calendar_month,
                      label: '课表',
                    ),
                  for (var i = 0; i < labels.length; i++)
                    GlassNavBarDestination(
                      icon: icons[i],
                      selectedIcon: icons[i],
                      label: labels[i],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  final activity = PageTransitionActivity.instance;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    activity.debugReset();
    await GlassStyleController.instance.debugReset();
    LiquidGlass.debugReset();
  });
  tearDown(activity.debugReset);

  testWidgets('默认使用原生胶囊玻璃和凸透镜，按住透镜放大、松开复位', (tester) async {
    await pumpDock(tester);
    final panes = tester.widgetList<prism.LiquidGlass>(glass);
    expect(panes.first.style.haze, .72);
    expect(panes.first.style.hazeBlur, 15.6);
    expect(panes.first.style.refraction, 60);
    expect(panes, hasLength(1));
    final icon = find.byIcon(icons.first);
    final width = tester.getRect(lens).width;
    final gesture = await tester.startGesture(tester.getCenter(icon));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.getRect(lens).width, greaterThan(width));
    final raised = tester.widgetList<prism.LiquidGlass>(glass);
    expect(raised.last.style.refraction, lessThan(0));
    expect(raised, hasLength(2));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.getRect(lens).width, closeTo(width, 0.01));
  });

  testWidgets('拖选时透镜跟手，越界拉伸，松手只提交一次', (tester) async {
    final selected = <int>[];
    await pumpDock(
      tester,
      onSelected: selected.add,
      quality: prism.LiquidGlassQuality.ultra,
    );
    final start = tester.getCenter(lens);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(tester.getCenter(lens).dx - start.dx, closeTo(60, 2));
    expect(glass, findsNWidgets(3));
    expect(
      tester.widget<prism.LiquidGlass>(glass.last).style.dispersion,
      greaterThan(0),
    );
    // The dock stretches at paint time, keeping its layout and hit area stable.
    double stretch() => tester.layers
        .whereType<TransformLayer>()
        .map((l) {
          final matrix = l.transform!;
          return matrix.entry(0, 0) - matrix.entry(1, 1);
        })
        .reduce((a, b) => a > b ? a : b);
    final width = stretch();
    await gesture.moveBy(const Offset(190, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(stretch(), greaterThan(width));
    expect(selected, isEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(selected, [2]);
    expect(tester.getCenter(lens).dx, tester.getCenter(find.text('我的')).dx);
  });

  testWidgets('三栏图标和文字分别在同一高度对齐', (tester) async {
    await pumpDock(tester);
    final iconTop = tester.getTopLeft(find.byIcon(icons.first)).dy;
    final labelTop = tester.getTopLeft(find.text(labels.first)).dy;
    for (var i = 1; i < labels.length; i++) {
      expect(
        tester.getTopLeft(find.byIcon(icons[i])).dy,
        closeTo(iconTop, 0.5),
      );
      expect(
        tester.getTopLeft(find.text(labels[i])).dy,
        closeTo(labelTop, 0.5),
      );
    }
  });

  testWidgets('转场期间 Dock 保留静止胶囊玻璃、控件位置和状态', (tester) async {
    int? selected;
    await pumpDock(
      tester,
      body: const Center(
        child: SizedBox(
          width: 80,
          height: 80,
          child: AppTileSurface(child: Text('卡片')),
        ),
      ),
      onSelected: (index) => selected = index,
    );
    final cardFilter = find.descendant(
      of: find.byType(AppTileSurface),
      matching: find.byType(BackdropFilter),
    );
    final label = find.text('主页');
    final labelElement = tester.element(label);
    final labelRect = tester.getRect(label);
    final dockSize = tester.getSize(dock);
    expect(glass, findsOneWidget);
    expect(cardFilter, findsOneWidget);

    final panes = glass.evaluate().toList();
    activity.acquire();
    await tester.pump();
    expect(glass.evaluate(), orderedEquals(panes));
    expect(cardFilter, findsOneWidget);
    expect(tester.getSize(dock), dockSize);
    expect(tester.getRect(label), labelRect);
    expect(tester.element(label), same(labelElement));
    expect(find.byKey(const Key('glass_nav_bar_solid')), findsNothing);

    await tester.tap(label);
    expect(selected, 0);
    activity.release();
    await tester.pumpAndSettle();
    expect(glass, findsOneWidget);
    expect(tester.element(label), same(labelElement));
  });

  testWidgets('宽屏胶囊左右各留 16dp', (tester) async {
    await pumpDock(tester, width: 412);
    expect(
      tester.getRect(find.byType(prism.FloatingNavigationBar)),
      const Rect.fromLTWH(16, 542, 380, 74),
    );
    expect(tester.getSize(lens), const Size(364 / 3 + 8, 66));
  });

  testWidgets('四栏等宽且保留相同的安全区', (tester) async {
    await pumpDock(tester, width: 412, fourTabs: true);
    expect(tester.getRect(lens), const Rect.fromLTWH(20, 546, 99, 66));
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(tester.getRect(lens), const Rect.fromLTWH(293, 546, 99, 66));
  });

  testWidgets('三栏使用原生安全区与 4dp 透镜内缩', (tester) async {
    await pumpDock(tester);
    expect(glass, findsOneWidget);
    expect(
      tester.getRect(find.byType(prism.FloatingNavigationBar)),
      const Rect.fromLTWH(16, 542, 288, 74),
    );
    expect(tester.getRect(lens), const Rect.fromLTWH(20, 546, 272 / 3 + 8, 66));
    for (var i = 0; i < labels.length; i++) {
      final icon = find.byIcon(icons[i]);
      final label = find.text(labels[i]);
      expect(tester.getSize(icon), const Size.square(28));
      expect(tester.getCenter(icon).dx, closeTo(24 + (i + .5) * 272 / 3, .01));
      expect(tester.widget<Text>(label).style!.fontSize, 11);
      expect(tester.getCenter(label).dx, tester.getCenter(icon).dx);
      expect(
        tester.getTopLeft(label).dy,
        greaterThan(tester.getBottomLeft(icon).dy),
      );
    }
  });

  testWidgets('点击切换时透镜经过中间位置并对齐各栏', (tester) async {
    await pumpDock(tester, dark: true);
    for (final label in labels.reversed) {
      final start = tester.getCenter(lens).dx;
      final target = tester.getCenter(find.text(label)).dx;
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        (tester.getCenter(lens).dx - start) / (target - start),
        inExclusiveRange(0, 1),
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(lens).dx, closeTo(target, 0.01));
    }
  });

  for (final scale in [1.5, 2.0]) {
    testWidgets('窄屏 $scale 倍字体钳制到 1.1 倍且不溢出', (tester) async {
      await pumpDock(tester, scale: scale);
      for (final label in labels) {
        final context = tester.element(find.text(label));
        expect(
          MediaQuery.textScalerOf(context).scale(11.5),
          closeTo(12.65, 0.01),
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('转场开始不会打断透镜弹簧', (tester) async {
    await pumpDock(tester);
    await tester.tap(find.text('功能'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final rect = tester.getRect(lens);
    expect(rect.center.dx, inExclusiveRange(64, 160));
    activity.acquire();
    await tester.pump();
    expect(glass, findsNWidgets(2));
    expect(tester.getRect(lens), rect);
    await tester.pumpAndSettle();
    activity.release();
    await tester.pump();
    expect(glass, findsOneWidget);
    expect(tester.getCenter(lens).dx, tester.getCenter(find.text('功能')).dx);
  });

  testWidgets('关闭玻璃后长按不放大，松手重选一次', (tester) async {
    final selected = <int>[];
    await pumpDock(tester, enabled: false, onSelected: selected.add);
    final before = tester.getRect(lens);
    final pointer = await tester.startGesture(before.center);
    await tester.pumpAndSettle();
    expect(glass, findsNothing);
    expect(tester.getRect(lens), before);
    expect(selected, isEmpty);
    await pointer.up();
    expect(selected, [0]);
  });

  testWidgets('减弱动态效果时透镜立即就位，按压动画为零时长', (tester) async {
    await pumpDock(tester, reduced: true);
    expect(glass, findsNothing);
    await tester.tap(find.text('我的'));
    await tester.pump();
    expect(tester.getCenter(lens).dx, tester.getCenter(find.text('我的')).dx);
    for (final scale in tester.widgetList<AnimatedScale>(
      find.byType(AnimatedScale),
    )) {
      expect(scale.duration, Duration.zero);
    }
  });
}
