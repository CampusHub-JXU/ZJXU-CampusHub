import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/app/routes.dart';
import 'package:jxu_campus_hub/core/storage/app_preferences_store.dart';
import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';
import 'package:jxu_campus_hub/core/theme/app_icon_style.dart';
import 'package:jxu_campus_hub/core/theme/app_preferences_controller.dart';
import 'package:jxu_campus_hub/core/theme/app_theme_controller.dart';
import 'package:jxu_campus_hub/features/settings/theme_material_page.dart';
import 'package:jxu_campus_hub/shared/widgets/app_brand_icon.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await resetTestEnvironment();
  });

  testWidgets('Dev 保留 CampusUI 样板页入口及命名路由', (tester) async {
    await pumpPage(tester, const ThemeMaterialPage());
    expect(find.text('组件库样板页（CampusUI）'), findsOneWidget);
    expect(appRouter.namedLocation('ui-gallery'), '/ui-gallery');
  });

  Finder option(AppIconStyle style) =>
      find.byKey(Key('personalization_icon_${style.name}'));

  testWidgets('主题设置在手机上占满宽度，在宽屏上居中限宽并保留内容边距', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final scroll = find.byKey(const Key('theme_material_scroll'));
    for (final width in [360.0, 1024.0]) {
      await tester.binding.setSurfaceSize(Size(width, 900));
      await pumpPage(tester, const ThemeMaterialPage());
      final rect = tester.getRect(scroll);
      expect(rect.width, width > 640 ? 640 : width);
      expect(rect.center.dx, width / 2);
      final padding = tester.widget<SliverPadding>(
        find.descendant(of: scroll, matching: find.byType(SliverPadding)).first,
      );
      expect(padding.padding, const EdgeInsets.fromLTRB(16, 12, 16, 32));
    }
  });

  testWidgets('液态玻璃默认标准，关闭隐藏通透度，减弱动态保留选择', (tester) async {
    await pumpPage(tester, const ThemeMaterialPage());
    final controller = AppPreferencesController.instance;
    expect(controller.state.liquidGlassMode, LiquidGlassMode.standard);
    for (final (label, mode) in [
      ('无', LiquidGlassMode.off),
      ('标准', LiquidGlassMode.standard),
      ('极致', LiquidGlassMode.ultra),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(controller.state.liquidGlassMode, mode);
      expect((await AppPreferencesStore.instance.load()).liquidGlassMode, mode);
      expect(
        find.text('玻璃通透度'),
        mode == LiquidGlassMode.off ? findsNothing : findsOneWidget,
      );
    }
    await controller.setReduceMotion(true);
    await tester.pumpAndSettle();
    expect(find.text('玻璃通透度'), findsNothing);
    expect(
      (await AppPreferencesStore.instance.load()).liquidGlassMode,
      LiquidGlassMode.ultra,
    );
  });

  testWidgets('玻璃通透度默认均衡，三档选择立即生效并持久化', (tester) async {
    await pumpPage(tester, const ThemeMaterialPage());
    final controller = AppPreferencesController.instance;
    final pane = find.byKey(const Key('glass_preview'));
    await Scrollable.ensureVisible(tester.element(pane), alignment: 0.7);
    final start = tester.getCenter(pane);
    await tester.drag(pane, const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(tester.getCenter(pane).dx, greaterThan(start.dx));
    expect(controller.state.glassLevel, CampusGlassLevel.balanced);
    for (final (label, level) in [
      ('清透', CampusGlassLevel.clear),
      ('磨砂', CampusGlassLevel.frosted),
      ('均衡', CampusGlassLevel.balanced),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(controller.state.glassLevel, level);
      expect((await AppPreferencesStore.instance.load()).glassLevel, level);
    }
  });

  testWidgets('减弱动态效果默认关闭，切换后立即生效并持久化', (tester) async {
    await pumpPage(tester, const ThemeMaterialPage());
    final row = find.text('减弱动态效果');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(AppMotion.reduced(tester.element(row)), isFalse);
    for (final enabled in [true, false]) {
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(AppMotion.reduced(tester.element(row)), enabled);
      expect((await AppPreferencesStore.instance.load()).reduceMotion, enabled);
    }
  });

  testWidgets('文本缩放滑块调整后持久化，恢复默认并关闭时收起', (tester) async {
    await pumpPage(tester, const ThemeMaterialPage());
    final toggle = find.text('文本缩放');
    final slider = find.byType(CampusSlider);
    expect(find.byType(CampusSwitchTile), findsNWidgets(3));
    expect(slider, findsNothing);
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final reset = find.text('恢复默认缩放');
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    await tester.tap(slider);
    await tester.pumpAndSettle();
    expect(find.text('95%'), findsOneWidget);
    expect((await AppPreferencesStore.instance.load()).textScale, .95);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect((await AppPreferencesStore.instance.load()).textScale, .9);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(slider, findsNothing);
  });

  testWidgets('应用图标紧接主题色彩，位于显示与排版之前', (tester) async {
    await pumpPage(tester, const ThemeMaterialPage());

    expect(find.text('外观'), findsOneWidget);
    expect(find.text('主题模式'), findsOneWidget);
    expect(find.text('主题色彩'), findsOneWidget);

    // 「首页卡片文字」选择器已下线。
    expect(find.text('首页卡片文字'), findsNothing);
    expect(find.text('深色主题纯黑背景'), findsOneWidget);
    expect(find.text('文本缩放'), findsOneWidget);

    expect(find.text('壁纸'), findsNothing);
    expect(find.text('效果'), findsNothing);
    expect(find.text('应用图标'), findsOneWidget);
    final top = tester.getTopLeft(find.text('应用图标')).dy;
    expect(
      top,
      greaterThan(
        tester
            .getBottomLeft(
              find.byKey(const ValueKey('custom-theme-color-button')),
            )
            .dy,
      ),
    );
    expect(top, lessThan(tester.getTopLeft(find.text('显示与排版')).dy));
    expect(find.byKey(const Key('personalization_icon_preview')), findsNothing);
    expect(find.textContaining('三款图标均'), findsNothing);
    expect(
      find.byType(AppBrandIcon),
      findsNWidgets(AppIconStyle.values.length),
    );
  });

  testWidgets('应用图标选择立即更新并持久化，无深浅翻转开关', (tester) async {
    await pumpPage(tester, const ThemeMaterialPage());
    expect(
      find.byKey(const Key('personalization_icon_dark_invert')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('personalization_icon_follow_theme')),
      findsNothing,
    );
    for (final style in [
      AppIconStyle.crimsonClassic,
      AppIconStyle.followTheme,
    ]) {
      await tester.ensureVisible(option(style));
      await tester.pumpAndSettle();
      await tester.tap(option(style));
      await tester.pump();
      expect(AppPreferencesController.instance.state.appIconStyle, style);
      expect(
        find.descendant(of: option(style), matching: find.byIcon(Icons.check)),
        findsOneWidget,
      );
    }
    await tester.pumpAndSettle();
    expect(
      (await AppPreferencesStore.instance.load()).appIconStyle,
      AppIconStyle.followTheme,
    );
  });

  testWidgets('窄屏双倍字号下图标同排，读屏可识别名称、操作和选中状态', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpPage(
      tester,
      const MediaQuery(
        data: MediaQueryData(
          size: Size(360, 720),
          textScaler: TextScaler.linear(2),
        ),
        child: ThemeMaterialPage(),
      ),
    );
    final selected = option(AppIconStyle.crimsonClassic);
    await tester.ensureVisible(selected);
    await tester.pumpAndSettle();
    await tester.tap(selected);
    await tester.pumpAndSettle();
    final centers = <Offset>[];
    for (final style in AppIconStyle.values) {
      final icon = find.descendant(
        of: option(style),
        matching: find.byType(AppBrandIcon),
      );
      expect(tester.widget<AppBrandIcon>(icon).style, style);
      centers.add(tester.getCenter(icon));
      expect(
        find.descendant(of: option(style), matching: find.text(style.label)),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(option(style)),
        isSemantics(
          label: style.label,
          isButton: true,
          hasTapAction: true,
          hasSelectedState: true,
          isSelected: style == AppIconStyle.crimsonClassic,
        ),
      );
    }
    expect(centers.map((p) => p.dy).toSet(), hasLength(1));
    expect(
      centers.map((p) => p.dx).toSet(),
      hasLength(AppIconStyle.values.length),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('自定义主题色弹层保存后应切换到 custom 色源', (tester) async {
    await pumpPage(tester, const ThemeMaterialPage());

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('custom-theme-color-button')),
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('theme_material_scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('custom-theme-color-button')));
    await tester.pumpAndSettle();
    expect(find.text('自定义主题色'), findsOneWidget);

    final colorPlane = find.byKey(const ValueKey('hsv-color-plane'));
    await tester.tapAt(tester.getTopLeft(colorPlane) + const Offset(220, 24));
    await tester.pump();

    // 弹层内容在 800×600 测试窗口里比可视区略高（可滚动），先滚到保存按钮。
    await tester.ensureVisible(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final state = AppPreferencesController.instance.state;
    expect(state.colorSource, AppColorPreference.custom);
    expect(
      state.customSeedColor,
      isNot(AppThemeController.defaultCustomSeedColor),
    );
    expect(state.seedColor, state.customSeedColor);
  });
}
