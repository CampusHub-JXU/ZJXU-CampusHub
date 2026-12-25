import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/theme/glass_style_controller.dart';
import 'package:jxu_campus_hub/core/theme/page_transition_activity.dart';
import 'package:jxu_campus_hub/shared/widgets/glass_top_bar.dart';

import '../../helpers/test_setup.dart';

void main() {
  final activity = PageTransitionActivity.instance;

  setUp(() async {
    activity.debugReset();
    await resetTestEnvironment();
  });
  tearDown(activity.debugReset);

  Future<void> pumpBar(WidgetTester tester, {PreferredSizeWidget? bar}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: bar ?? const GlassTopBar(title: Text('标题')),
          body: const Center(child: Text('内容')),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('窄屏和常规宽度保留顶栏两侧安全距离及操作间距', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final width in [280.0, 320.0, 360.0, 412.0]) {
      await tester.binding.setSurfaceSize(Size(width, 700));
      await pumpBar(
        tester,
        bar: GlassTopBar(
          leading: const BackButton(),
          title: const Text('成绩'),
          actions: [
            CampusGlassIconButton(
              icon: Icons.search,
              label: '搜索',
              onPressed: () {},
            ),
            CampusGlassIconButton(
              icon: Icons.refresh,
              label: '刷新',
              onPressed: () {},
            ),
          ],
        ),
      );
      expect(
        tester.widget<AppBar>(find.byType(AppBar)).clipBehavior,
        Clip.none,
      );
      final buttons = find.byType(CampusGlassIconButton);
      final back = tester.getRect(buttons.first);
      final title = tester.getRect(find.text('成绩'));
      final search = tester.getRect(buttons.at(1));
      final refresh = tester.getRect(buttons.last);
      expect(back.left, greaterThanOrEqualTo(12));
      expect(title.left, greaterThan(back.right));
      expect(title.right, lessThan(search.left));
      expect(refresh.left - search.right, greaterThanOrEqualTo(8));
      expect(width - refresh.right, greaterThanOrEqualTo(12));
    }
  });

  testWidgets('玻璃按钮下沿阴影穿过顶栏边界，不留水平截断线', (tester) async {
    final boundary = GlobalKey();
    // 固定阴影探针，避免测试环境禁用系统投影后错误通过。
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: boundary,
          child: Scaffold(
            backgroundColor: Colors.white,
            appBar: GlassTopBar(
              automaticallyImplyLeading: false,
              actions: [
                Transform.translate(
                  offset: const Offset(0, 8),
                  child: const SizedBox.square(
                    dimension: 48,
                    child: ColoredBox(color: Colors.black),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.byType(AppBar));
    final layer =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await layer.toImage();
      try {
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        int red(int y) =>
            bytes.getUint8(4 * (image.width * y + rect.right.round() - 36));
        final edge = rect.bottom.round();
        expect(red(edge - 1), 0);
        expect(red(edge + 1), 0);
        expect(red(edge + 10), 255);
      } finally {
        image.dispose();
      }
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('顶栏使用透明画布，不绘制独立底色、模糊或阴影', (tester) async {
    await pumpBar(tester);
    final bar = tester.widget<AppBar>(find.byType(AppBar));
    expect(bar.flexibleSpace, isNull);
    expect(bar.backgroundColor, Colors.transparent);
    expect(bar.surfaceTintColor, Colors.transparent);
    expect(bar.elevation, 0);
    expect(bar.scrolledUnderElevation, 0);
    expect(find.byType(BackdropFilter), findsNothing);
  });
  testWidgets('关闭亚克力时顶栏保持透明', (tester) async {
    await GlassStyleController.instance.setEnabled(false);
    await pumpBar(tester);

    expect(find.text('标题'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('转场期间顶栏保持透明且操作按钮位置稳定', (tester) async {
    var taps = 0;
    await pumpBar(
      tester,
      bar: GlassTopBar(
        title: const Text('标题'),
        actions: [
          IconButton(onPressed: () => taps++, icon: const Icon(Icons.add)),
        ],
      ),
    );
    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    final action = find.byIcon(Icons.add);
    final actionRect = tester.getRect(action);
    expect(appBar.flexibleSpace, isNull);

    activity.acquire();
    activity.acquire();
    await tester.pump();
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.widget<AppBar>(find.byType(AppBar)), same(appBar));
    expect(tester.getRect(action), actionRect);
    await tester.tap(action);
    expect(taps, 1);

    activity.release();
    await tester.pump();
    expect(find.byType(BackdropFilter), findsNothing);

    activity.release();
    await tester.pump();
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('显式 backgroundColor 跳过玻璃层', (tester) async {
    await pumpBar(
      tester,
      bar: GlassTopBar(title: const Text('扫码'), backgroundColor: Colors.black),
    );

    expect(find.text('扫码'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('preferredSize 计入 bottom 高度', (tester) async {
    final bar = GlassTopBar(
      title: const Text('标题'),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(48),
        child: Container(),
      ),
    );
    expect(bar.preferredSize.height, kToolbarHeight + 48);
  });

  testWidgets('默认顶栏按主题亮度指定状态栏图标颜色', (tester) async {
    await pumpBar(tester);
    expect(
      tester
          .widget<AppBar>(find.byType(AppBar))
          .systemOverlayStyle
          ?.statusBarIconBrightness,
      Brightness.dark,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          appBar: const GlassTopBar(title: Text('标题')),
          body: const Center(child: Text('内容')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<AppBar>(find.byType(AppBar))
          .systemOverlayStyle
          ?.statusBarIconBrightness,
      Brightness.light,
    );
  });

  testWidgets('显式 backgroundColor 时交由 AppBar 推导状态栏样式', (tester) async {
    await pumpBar(
      tester,
      bar: GlassTopBar(title: const Text('扫码'), backgroundColor: Colors.black),
    );

    expect(
      tester.widget<AppBar>(find.byType(AppBar)).systemOverlayStyle,
      isNull,
    );
  });
}
