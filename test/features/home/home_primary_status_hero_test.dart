import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';
import 'package:prism_ui/liquid_glass.dart' as prism;

import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';
import 'package:jxu_campus_hub/core/theme/app_theme_builder.dart';
import 'package:jxu_campus_hub/core/theme/app_theme_controller.dart';
import 'package:jxu_campus_hub/core/theme/personalization_controller.dart';
import 'package:jxu_campus_hub/features/home/models/home_presentation.dart';
import 'package:jxu_campus_hub/features/home/widgets/home_primary_status_hero.dart';

void main() {
  setUp(AppThemeController.instance.debugReset);
  tearDown(AppThemeController.instance.debugReset);

  const sampleHero = HomeHeroPresentation(
    kind: HomeHeroKind.noCourseToday,
    headline: '今天没有课',
    timeText: '好好休息',
  );

  Future<void> pumpHero(
    WidgetTester tester, {
    ThemeData? theme,
    CampusGlassLevel glassLevel = CampusGlassLevel.balanced,
    HomeHeroPresentation hero = sampleHero,
    String envDateText = '9月11日 周五',
    String envStatusText = '第 3 周',
    bool canShowUpdateAction = false,
    int unreadNoticeCount = 0,
    VoidCallback? onNotificationTap,
    VoidCallback? onOpenSchedule,
    VoidCallback? onUpdateTap,
    MediaQueryData? mediaQueryData,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme:
            theme ??
            AppThemeBuilder.light(AppThemeController.defaultCustomSeedColor),
        themeAnimationDuration: Duration.zero,
        builder: (_, child) =>
            CampusGlassScope(level: glassLevel, child: child!),
        home: MediaQuery(
          data: mediaQueryData ?? MediaQueryData.fromView(tester.view),
          child: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(AppSpacing.pageMargin),
              child: HomePrimaryStatusHero(
                hero: hero,
                envDateText: envDateText,
                envStatusText: envStatusText,
                canShowUpdateAction: canShowUpdateAction,
                unreadNoticeCount: unreadNoticeCount,
                onOpenSchedule: onOpenSchedule ?? () {},
                onNotificationTap: onNotificationTap ?? () {},
                onUpdateTap: onUpdateTap,
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('常规手机首页主标题与日期栏之间留白，校徽使用实际可用空间', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpHero(
      tester,
      mediaQueryData: const MediaQueryData(size: Size(390, 844)),
      hero: const HomeHeroPresentation(
        kind: HomeHeroKind.currentCourse,
        headline: '正在上课',
        courseName: '大学英语',
        timeText: '08:00',
      ),
    );
    final bell = tester.getRect(
      find.byKey(const Key('home_notification_glass')),
    );
    final kicker = tester.getRect(find.text('正在上课'));
    expect(kicker.top - bell.bottom, inInclusiveRange(44, 52));
    expect(tester.widget<Text>(find.text('大学英语')).style!.fontSize, 39);
    final mark = find.image(const AssetImage('assets/brand/jxu_emblem.png'));
    expect(tester.getSize(mark).width, greaterThan(128));
  });

  testWidgets('校徽按 Hero 可用宽度与状态分档，宽屏限制最大尺寸', (tester) async {
    const course = HomeHeroPresentation(
      kind: HomeHeroKind.currentCourse,
      headline: '正在上课',
      courseName: '大学英语',
      timeText: '08:00',
    );
    const holiday = HomeHeroPresentation(
      kind: HomeHeroKind.holiday,
      headline: '放假啦',
      timeText: '',
    );
    final emblem = find.image(const AssetImage('assets/brand/jxu_emblem.png'));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final (hero, env, fraction, limit, alpha) in const [
      (holiday, '第 3 周', .42, 162.0, .075),
      (sampleHero, '第 3 周', .43, 166.0, .085),
      (course, '第 3 周', .39, 150.0, .065),
      (course, '正在上课', .41, 158.0, .08),
    ]) {
      await pumpHero(tester, hero: hero, envStatusText: env);
      final image = tester.widget<Image>(emblem);
      expect(image.width, limit);
      expect(image.color!.a, closeTo(alpha, .001));
      await tester.binding.setSurfaceSize(const Size(360, 640));
      await tester.pump();
      expect(
        tester.widget<Image>(emblem).width,
        (360 - 2 * AppSpacing.pageMargin) * fraction,
      );
      await tester.binding.setSurfaceSize(null);
    }
  });

  testWidgets('窄屏大字号假期和长课名下，背景校徽开关不改变正文或铃铛布局', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final enabled = PersonalizationController.instance.emblemWatermarkEnabled;
    final original = enabled.value;
    addTearDown(() => enabled.value = original);
    final emblem = find.image(const AssetImage('assets/brand/jxu_emblem.png'));
    final bell = find.byKey(const Key('home_notification_glass'));
    for (final hero in const [
      HomeHeroPresentation(
        kind: HomeHeroKind.holiday,
        headline: '放假啦，好好休息',
        timeText: '',
      ),
      HomeHeroPresentation(
        kind: HomeHeroKind.currentCourse,
        headline: '正在上课',
        courseName: '计算机网络原理与应用综合实践课程',
        timeText: '08:00',
      ),
    ]) {
      enabled.value = true;
      await pumpHero(
        tester,
        hero: hero,
        mediaQueryData: MediaQueryData.fromView(tester.view)
            .copyWith(textScaler: const TextScaler.linear(1.5)),
      );
      expect(emblem, findsOneWidget);
      for (final type in [IgnorePointer, ExcludeSemantics, Positioned]) {
        expect(
          find.ancestor(of: emblem, matching: find.byType(type)),
          findsWidgets,
        );
      }
      expect(
        find.ancestor(of: emblem, matching: find.byType(Row)),
        findsNothing,
      );
      final title = find.text(hero.courseName ?? '放假啦，\n好好休息');
      final rect = tester.getRect(title);
      final bellRect = tester.getRect(bell);
      enabled.value = false;
      await tester.pump();
      expect(emblem, findsNothing);
      expect(tester.getRect(title), rect);
      expect(tester.getRect(bell), bellRect);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('无更新时环境行与 Hero 主体均为无框排版，保留未读数字角标与 48dp 点击范围', (tester) async {
    var notificationTapped = 0;
    await pumpHero(
      tester,
      canShowUpdateAction: false,
      unreadNoticeCount: 3,
      onNotificationTap: () => notificationTapped++,
    );

    // 整个 Hero 仅通知按钮允许使用液态玻璃。
    expect(find.byType(prism.LiquidGlass), findsOneWidget);
    expect(find.textContaining('第 3 周'), findsOneWidget);
    expect(find.textContaining('9月11日 周五'), findsOneWidget);

    final notificationFinder = find.byType(CampusGlassIconButton);
    expect(notificationFinder, findsOneWidget);
    expect(find.byKey(const Key('home_notification_glass')), findsOneWidget);
    final buttonSize = tester.getSize(notificationFinder);
    expect(buttonSize.width, greaterThanOrEqualTo(48));
    expect(buttonSize.height, greaterThanOrEqualTo(48));

    expect(find.text('3'), findsOneWidget);
    final badge = tester.widget<Badge>(find.byType(Badge));
    expect(badge.isLabelVisible, isTrue);

    await tester.tap(find.byIcon(Icons.notifications_outlined));
    await tester.pump();
    expect(notificationTapped, 1);
  });

  testWidgets('有更新时展示更新红点按钮与通知铃，通知铃为液态玻璃底且均保持 48dp 点击范围', (tester) async {
    var updateTapped = 0;
    var notificationTapped = 0;
    await pumpHero(
      tester,
      canShowUpdateAction: true,
      unreadNoticeCount: 0,
      onUpdateTap: () => updateTapped++,
      onNotificationTap: () => notificationTapped++,
    );

    final buttons = find.byWidgetPredicate(
      (w) => w is IconButton || w is CampusGlassIconButton,
    );
    expect(buttons, findsNWidgets(2));
    for (var i = 0; i < 2; i++) {
      final size = tester.getSize(buttons.at(i));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }

    final updateButton = find.ancestor(
      of: find.byIcon(Icons.system_update_outlined),
      matching: find.byType(IconButton),
    );
    expect(
      find.descendant(
        of: updateButton,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).shape == BoxShape.circle,
        ),
      ),
      findsOneWidget,
    );

    final badge = tester.widget<Badge>(find.byType(Badge));
    expect(badge.isLabelVisible, isFalse);

    await tester.tap(find.byIcon(Icons.system_update_outlined));
    await tester.tap(find.byIcon(Icons.notifications_outlined));
    await tester.pump();
    expect(updateTapped, 1);
    expect(notificationTapped, 1);
  });

  testWidgets('onUpdateTap 为空时即使 canShowUpdateAction 为真也不显示更新按钮', (
    tester,
  ) async {
    await pumpHero(tester, canShowUpdateAction: true, onUpdateTap: null);

    expect(find.byType(CampusGlassIconButton), findsOneWidget);
    expect(find.byIcon(Icons.system_update_outlined), findsNothing);
  });

  testWidgets('通知铃使用单层玻璃，语义包含未读数', (tester) async {
    await pumpHero(tester, unreadNoticeCount: 3);
    expect(
      find.descendant(
        of: find.byType(CampusGlassIconButton),
        matching: find.byType(prism.LiquidGlass),
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('通知中心，3 条未读'), findsOneWidget);
  });

  testWidgets('首页铃铛直接使用全局玻璃档位，不额外淡化', (tester) async {
    final bell = find.byKey(const Key('home_notification_glass'));
    final styles = <CampusGlassLevel, prism.LiquidGlassStyle>{};
    for (final level in CampusGlassLevel.values) {
      await pumpHero(tester, glassLevel: level, unreadNoticeCount: 3);
      expect(
        find.descendant(of: bell, matching: find.byType(prism.LiquidGlassFade)),
        findsNothing,
      );
      styles[level] = tester
          .widget<prism.LiquidGlass>(
            find.descendant(of: bell, matching: find.byType(prism.LiquidGlass)),
          )
          .style;
    }
    for (final level in CampusGlassLevel.values) {
      expect(styles[level], level.apply(styles[CampusGlassLevel.balanced]!));
    }
  });

  testWidgets('减弱动态效果下通知铃不触发 prism 按压缩放动画', (tester) async {
    await pumpHero(
      tester,
      unreadNoticeCount: 3,
      mediaQueryData: MediaQueryData.fromView(tester.view)
          .copyWith(disableAnimations: true),
    );
    final glassFinder = find.byKey(const Key('home_notification_glass'));
    final gesture = await tester.press(
      find.byIcon(Icons.notifications_outlined),
    );
    await tester.pump(const Duration(milliseconds: 90));
    expect(
      find.descendant(
        of: glassFinder,
        matching: find.byType(prism.LiquidGlass),
      ),
      findsNothing,
    );
    expect(tester.getRect(find.byIcon(Icons.notifications_outlined)).width, 22);
    await gesture.up();
  });

  testWidgets('历史强制文字色偏好下铃铛按主题表面色保持可读对比', (tester) async {
    Future<Color> notificationIconColor(ThemeData theme) async {
      await pumpHero(tester, theme: theme, unreadNoticeCount: 3);
      await tester.pumpAndSettle();
      return IconTheme.of(
        tester.element(find.byIcon(Icons.notifications_outlined)),
      ).color!;
    }

    final lightTheme = AppThemeBuilder.light(
      AppThemeController.defaultCustomSeedColor,
    );
    final darkTheme = AppThemeBuilder.dark(
      AppThemeController.defaultCustomSeedColor,
    );

    // 系统模式保留主题原文字色。
    AppThemeController.instance.updateHomeTextColorMode(
      HomeTextColorMode.system,
    );
    final lightSystem = await notificationIconColor(lightTheme);
    expect(lightSystem, lightTheme.colorScheme.onSurface);
    final darkSystem = await notificationIconColor(darkTheme);
    expect(darkSystem, darkTheme.colorScheme.onSurface);

    // 浅色主题 + 旧偏好强制白字：白对白不可读，铃铛局部退回 onSurface。
    AppThemeController.instance.updateHomeTextColorMode(
      HomeTextColorMode.light,
    );
    final lightForced = await notificationIconColor(lightTheme);
    expect(lightForced, lightTheme.colorScheme.onSurface);
    expect(lightForced.computeLuminance(), lessThan(0.3));

    // 深色主题 + 旧偏好强制近黑字：黑对黑不可读，铃铛局部退回 onSurface。
    AppThemeController.instance.updateHomeTextColorMode(HomeTextColorMode.dark);
    final darkForced = await notificationIconColor(darkTheme);
    expect(darkForced, darkTheme.colorScheme.onSurface);
    expect(darkForced.computeLuminance(), greaterThan(0.5));
  });

  testWidgets('超长周次日期文案在窄屏下省略不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpHero(
      tester,
      envStatusText: '第 18 周 超级无敌长学期状态标签',
      envDateText: '12月31日 星期四 额外补充文本',
      canShowUpdateAction: true,
      onUpdateTap: () {},
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('近期无课 Hero 点击触发进入课表回调', (tester) async {
    var opened = 0;
    await pumpHero(
      tester,
      hero: const HomeHeroPresentation(
        kind: HomeHeroKind.noCourseToday,
        headline: '近期无课',
        timeText: '',
      ),
      onOpenSchedule: () => opened++,
    );

    await tester.tap(find.text('近期无课'));
    expect(opened, 1);
  });
}
