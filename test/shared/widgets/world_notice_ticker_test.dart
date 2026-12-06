import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jxu_campus_hub/shared/widgets/world_notice_ticker.dart';

void main() {
  test('默认夜间公告提示自动切换 WebVPN', () {
    expect(
      const WorldNoticeTicker().message,
      '校园夜间时段（23:00–06:00）：校外直连教务将自动切换至 WebVPN 访问，请保持一卡通已登录',
    );
  });
  Future<void> mount(
    WidgetTester tester,
    DateTime Function() clock, {
    bool reduced = false,
    Widget? child,
    String? message,
  }) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              disableAnimations: reduced,
              padding: const EdgeInsets.only(top: 24),
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: WorldNoticeTicker(
                nowProvider: clock,
                message: message ?? '校园维护公告',
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }

  for (final time in [
    DateTime(2026, 12, 6, 23, 15),
    DateTime(2026, 12, 7, 2, 30),
  ]) {
    testWidgets('$time：360dp 下公告平滑滚动，关闭后不占位', (tester) async {
      await mount(tester, () => time);
      final text = find.text('校园维护公告').first;
      final start = tester.getTopLeft(text);
      expect(start.dy, greaterThanOrEqualTo(24));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getTopLeft(text).dx, lessThan(start.dx));
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('关闭公告'));
      await tester.pumpAndSettle();
      expect(find.text('校园维护公告'), findsNothing);
      expect(tester.getSize(find.byType(WorldNoticeTicker)).height, 0);
    });
  }

  testWidgets('14:00 不占用高度（含状态栏留白）', (tester) async {
    await mount(tester, () => DateTime(2026, 12, 6, 14));
    expect(find.byTooltip('关闭公告'), findsNothing);
    expect(tester.getSize(find.byType(WorldNoticeTicker)).height, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('减少动态效果时静态省略，跨两个边界时内容只避让一次', (tester) async {
    var now = DateTime(2026, 12, 6, 22, 59);
    const body = Key('shell-body');
    final message = '校园夜间维护公告' * 15;
    await mount(
      tester,
      () => now,
      reduced: true,
      message: message,
      child: const SafeArea(child: SizedBox.expand(key: body)),
    );
    expect(tester.getTopLeft(find.byKey(body)).dy, 24);
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.text(message)).overflow,
      TextOverflow.ellipsis,
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.getTopLeft(find.byKey(body)).dy, 54);
    now = now.add(const Duration(hours: 7));
    await tester.pump(const Duration(hours: 7));
    expect(find.text(message), findsNothing);
    expect(tester.getTopLeft(find.byKey(body)).dy, 24);
    await tester.pumpWidget(const SizedBox());
  });
}
