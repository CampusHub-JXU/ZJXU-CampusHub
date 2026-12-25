import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';
import 'package:jxu_campus_hub/shared/widgets/app_bento_tile.dart';
import 'package:jxu_campus_hub/shared/widgets/app_card.dart';
import 'package:jxu_campus_hub/shared/widgets/app_surface_style.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/test_setup.dart';

void main() {
  setUp(() async {
    await resetTestEnvironment();
  });

  /// 卡面 Container（卡片文案的直接祖先，单层平色装饰）。
  ShapeDecoration surfaceOf(WidgetTester tester) {
    final container = tester.widget<Container>(
      find
          .ancestor(of: find.text('卡片'), matching: find.byType(Container))
          .first,
    );
    return container.decoration! as ShapeDecoration;
  }

  testWidgets('双列竖卡等宽，图标在标题上方，点击只触发对应操作', (tester) async {
    var taps = 0;
    await pumpApp(
      tester,
      SizedBox(
        width: 320,
        child: Row(
          children: [
            Expanded(
              child: AppBentoTile(
                icon: Icons.person,
                title: '账号',
                subtitle: const Text('已登录'),
                onTap: () => taps++,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: AppBentoTile(icon: Icons.settings, title: '设置'),
            ),
          ],
        ),
      ),
    );
    final tiles = find.byType(AppBentoTile);
    expect(tester.getSize(tiles.first).width, tester.getSize(tiles.last).width);
    expect(
      tester.getBottomLeft(find.byIcon(Icons.person)).dy,
      lessThan(tester.getTopLeft(find.text('账号')).dy),
    );
    await tester.tap(find.text('已登录'));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('渲染实色卡片且不创建玻璃层', (tester) async {
    await pumpApp(tester, const AppCard(child: Text('卡片')));

    final element = tester.element(find.text('卡片'));
    final cs = Theme.of(element).colorScheme;

    final surface = surfaceOf(tester);
    expect(surface.color, cs.surfaceContainerLowest);
    expect(surface.gradient, isNull);
    // 视觉做减法：卡面无描边，仅剩平色填充。
    final shape = surface.shape as RoundedSuperellipseBorder;
    expect(shape.side, BorderSide.none);
    expect(shape.borderRadius, AppRadius.cardBorder);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('浅色卡面使用与轮廓一致的柔影', (tester) async {
    await pumpApp(tester, const AppCard(child: Text('卡片')));

    final decorBox = tester.widget<DecoratedBox>(
      find
          .ancestor(of: find.text('卡片'), matching: find.byType(DecoratedBox))
          .last,
    );
    final decoration = decorBox.decoration as ShapeDecoration;
    expect(
      (decoration.shape as RoundedSuperellipseBorder).borderRadius,
      AppRadius.cardBorder,
    );
    expect(decoration.shadows, appSurfaceShadows(isDark: false));
    expect(decoration.shadows!.single.color.a, inExclusiveRange(0, .1));
  });

  testWidgets('onTap 回调保持可用', (tester) async {
    var tapped = 0;
    await pumpApp(
      tester,
      AppCard(onTap: () => tapped++, child: const Text('卡片')),
    );

    await tester.tap(find.text('卡片'));
    expect(tapped, 1);
  });
}
