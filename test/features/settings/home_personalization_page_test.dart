import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/theme/glass_style_controller.dart';
import 'package:jxu_campus_hub/core/theme/personalization_controller.dart';
import 'package:jxu_campus_hub/features/settings/theme_material_page.dart';

import '../../helpers/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final personalization = PersonalizationController.instance;
  final glass = GlassStyleController.instance;

  setUp(() async {
    await resetTestEnvironment();
  });

  Future<void> pumpPersonalization(
    WidgetTester tester, {
    Size size = const Size(412, 900),
    double textScale = 1.0,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: ThemeMaterialPage(
          initialHome: true,
          homeSceneBuilder: (context) => const SizedBox(
            height: 1350,
            child: Column(children: [Text('真实首页场景'), Spacer(), Text('预览底部')]),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await scrollTo(tester, finder);
    await tester.tap(finder);
    await tester.pump();
  }

  testWidgets('首页预览跟随窗口比例，主题和首页可直接切换', (tester) async {
    for (final size in const [Size(390, 844), Size(720, 540), Size(540, 720)]) {
      await pumpPersonalization(tester, size: size);
      final preview = tester.getSize(
        find.byKey(const Key('personalization_preview_expand')),
      );
      expect(preview.aspectRatio, closeTo(size.aspectRatio, .001));
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.text('主题'));
    await tester.pumpAndSettle();
    expect(find.text('主题色彩'), findsOneWidget);
    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    expect(find.text('真实首页场景'), findsOneWidget);
  });

  testWidgets('预览与设置直接可见，图标已移至主题页', (tester) async {
    await pumpPersonalization(tester);
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('纯色').hitTestable(), findsOneWidget);
    expect(find.text('流体').hitTestable(), findsOneWidget);
    expect(find.text('校徽水印').hitTestable(), findsOneWidget);
    expect(find.text('应用图标'), findsNothing);
    expect(find.text('填充方式'), findsNothing);
    expect(find.byType(DraggableScrollableSheet), findsNothing);
  });

  testWidgets('开关写回对应控制器', (tester) async {
    await pumpPersonalization(tester);

    // 亚克力始终开启：设置页不再提供材质 / 课表卡片毛玻璃开关。
    expect(glass.enabled.value, isTrue);
    expect(find.byKey(const Key('personalization_acrylic')), findsNothing);
    expect(find.byKey(const Key('personalization_header_glass')), findsNothing);

    // 磨砂闪粉：用户开关已下线。
    expect(find.byKey(const Key('personalization_frost_grain')), findsNothing);

    expect(personalization.emblemWatermarkEnabled.value, isTrue);
    await tapKey(tester, 'personalization_emblem');
    expect(personalization.emblemWatermarkEnabled.value, isFalse);

    expect(personalization.fullDayCoursesEnabled.value, isTrue);
    await tapKey(tester, 'personalization_full_day');
    expect(personalization.fullDayCoursesEnabled.value, isFalse);

    expect(personalization.homeCampusNoticeEnabled.value, isFalse);
    await tapKey(tester, 'personalization_campus_notice');
    expect(personalization.homeCampusNoticeEnabled.value, isTrue);
  });

  testWidgets('五种背景单选，预设切换不打开相册', (tester) async {
    await pumpPersonalization(tester);
    for (final style in HomeBackgroundStyle.values) {
      expect(find.text(style.label), findsOneWidget);
      if (style == HomeBackgroundStyle.custom) continue;
      await tapKey(tester, 'background_${style.name}');
      expect(personalization.backgroundStyle.value, style);
      final tile = find.byKey(Key('background_${style.name}'));
      expect(
        find.descendant(of: tile, matching: find.byType(ClipRRect)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tile, matching: find.byIcon(Icons.check_rounded)),
        findsOneWidget,
      );
      final boxes = tester.widgetList<DecoratedBox>(
        find.descendant(of: tile, matching: find.byType(DecoratedBox)),
      );
      for (final box in boxes) {
        if (box.decoration case BoxDecoration(:final border)) {
          expect(border, isNull);
        }
      }
    }
    expect(find.byKey(const Key('personalization_shader')), findsNothing);
    for (final key in const [
      'personalization_shader_fps',
      'personalization_shader_speed',
      'personalization_shader_strength',
      'personalization_shader_opacity',
    ]) {
      expect(find.byKey(Key(key)), findsNothing);
    }
    expect(find.text('流体背景'), findsNothing);
    expect(find.text('耗电'), findsNothing);
  });

  testWidgets('无壁纸时不显示「移除壁纸」，有壁纸时移除并关闭 Shader', (tester) async {
    await pumpPersonalization(tester);
    expect(
      find.byKey(const Key('personalization_remove_wallpaper')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('personalization_edit_transform')),
      findsNothing,
    );

    await personalization.setBackgroundImagePath('/nonexistent/bg.jpg');
    await personalization.setBackgroundStyle(HomeBackgroundStyle.fluid);
    await tester.pump();
    expect(
      find.byKey(const Key('personalization_edit_transform')),
      findsNothing,
    );
    await tapKey(tester, 'background_custom');
    await tester.pump();
    await scrollTo(tester, find.text('自定义'));
    expect(find.text('自定义'), findsOneWidget);
    await scrollTo(
      tester,
      find.byKey(const Key('personalization_edit_transform')),
    );
    expect(
      find.byKey(const Key('personalization_edit_transform')),
      findsOneWidget,
    );

    await tapKey(tester, 'personalization_remove_wallpaper');
    expect(personalization.backgroundImagePath.value, isNull);
    expect(personalization.backgroundStyle.value, HomeBackgroundStyle.solid);
    expect(
      find.byKey(const Key('personalization_remove_wallpaper')),
      findsNothing,
    );
  });

  testWidgets('填充分段映射到 backgroundFit，旧档位显示为未选中', (tester) async {
    await personalization.setBackgroundImagePath('/nonexistent/bg.jpg');
    await pumpPersonalization(tester);

    final segmentsFinder = find.byKey(
      const Key('personalization_fit_segments'),
    );
    await scrollTo(tester, segmentsFinder);
    Iterable<String> selected() => tester
        .widgetList<CampusChip>(
          find.descendant(
            of: segmentsFinder,
            matching: find.byType(CampusChip),
          ),
        )
        .where((chip) => chip.selected)
        .map((chip) => chip.label);
    expect(selected(), ['铺满']);

    await tester.tap(find.text('适应'));
    await tester.pump();
    expect(personalization.backgroundFit.value, HomeBackgroundFit.contain);

    await tester.tap(find.text('居中').first);
    await tester.pump();
    expect(personalization.backgroundFit.value, HomeBackgroundFit.none);

    // 再点已选中档不会清空。
    await tester.tap(find.text('居中').first);
    await tester.pump();
    expect(personalization.backgroundFit.value, HomeBackgroundFit.none);

    await personalization.setBackgroundFit(HomeBackgroundFit.fitWidth);
    await tester.pump();
    expect(selected(), isEmpty);

    await tester.tap(find.text('铺满'));
    await tester.pump();
    expect(personalization.backgroundFit.value, HomeBackgroundFit.cover);
  });

  testWidgets('壁纸不透明度滑条已下线', (tester) async {
    await pumpPersonalization(tester);
    expect(find.byKey(const Key('personalization_bg_opacity')), findsNothing);
    expect(find.text('壁纸不透明度'), findsNothing);
  });

  for (final brightness in Brightness.values) {
    testWidgets('360 宽 1.3× 字号展开全部项无溢出（${brightness.name}）', (tester) async {
      await personalization.setBackgroundImagePath('/nonexistent/bg.jpg');
      await personalization.setBackgroundAlignment(const Alignment(0.4, 0));
      await pumpPersonalization(
        tester,
        size: const Size(360, 720),
        textScale: 1.3,
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);

      for (final key in [
        'personalization_fit_segments',
        'background_custom',
        'personalization_edit_transform',
        'personalization_reset_transform',
        'personalization_remove_wallpaper',
        'personalization_campus_notice',
      ]) {
        await scrollTo(tester, find.byKey(Key(key)));
        expect(tester.takeException(), isNull, reason: key);
      }
    });
  }

  testWidgets('收起时可在预览内上下滑，拖动不放大也不带走设置', (tester) async {
    await pumpPersonalization(tester);
    final preview = find.byKey(const Key('personalization_preview_expand'));
    final scene = find.text('真实首页场景');
    final start = tester.getTopLeft(scene).dy;
    final row = tester.getTopLeft(find.text('纯色'));
    await tester.drag(preview, const Offset(0, -140));
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.getTopLeft(scene).dy, lessThan(start));
    expect(tester.getTopLeft(find.text('纯色')), row);
    expect(find.text('收起预览'), findsNothing);
    await tester.drag(preview, const Offset(0, 200));
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.getTopLeft(scene).dy, closeTo(start, 1));
  });

  testWidgets('点按预览放大，关闭后回到编辑页', (tester) async {
    await pumpPersonalization(tester);
    await tapKey(tester, 'personalization_preview_expand');
    await tester.pumpAndSettle();
    expect(find.text('收起预览'), findsOneWidget);
    await tester.tap(find.text('收起预览'));
    await tester.pumpAndSettle();
    expect(find.text('收起预览'), findsNothing);
    expect(find.text('纯色'), findsOneWidget);
  });

  testWidgets('复原位置与缩放只在移动过壁纸后出现', (tester) async {
    await personalization.setBackgroundImagePath('/nonexistent/bg.jpg');
    await pumpPersonalization(tester);
    expect(
      find.byKey(const Key('personalization_reset_transform')),
      findsNothing,
    );

    await personalization.setBackgroundScale(1.4);
    await tester.pump();
    await tapKey(tester, 'personalization_reset_transform');
    await tester.pump();
    expect(personalization.backgroundScale.value, 1.0);
    expect(personalization.backgroundAlignment.value, Alignment.center);
    expect(
      find.byKey(const Key('personalization_reset_transform')),
      findsNothing,
    );
  });
}
