// Preview scenes use test-only fixture hooks.
// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/theme/app_design_tokens.dart';
import 'package:jxu_campus_hub/features/library/library_login_help.dart';
import 'package:jxu_campus_hub/shared/widgets/glass_dialog_route.dart';

import '../../test/helpers/preview_support.dart';

/// 图书馆登录说明弹层预览（Issue 54）。
///
/// 使用 `flutter test tools/previews/ --update-goldens` 渲染。
/// `preview/render/library_login_help_<brightness>.png`；普通 `flutter test`
void main() {
  setUpAll(() async {
    await setUpPreviewEnvironment();
  });

  void previewTest(String name, Future<void> Function(WidgetTester) body) {
    testWidgets('preview: $name', (tester) async {
      await body(tester);
    });
  }

  for (final brightness in Brightness.values) {
    previewTest('library_login_help_${brightness.name}', (tester) async {
      await pumpPreviewScene(
        tester,
        (_) => const _HelpSheetScene(),
        brightness: brightness,
      );
      await expectPreviewGolden(
        tester,
        'library_login_help_${brightness.name}',
      );
    });
  }
}

/// 按弹层真实观感摆放：底部贴边 + 顶部 squircle 圆角 + overlay 档玻璃面。
class _HelpSheetScene extends StatelessWidget {
  const _HelpSheetScene();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      body: Align(
        alignment: Alignment.bottomCenter,
        child: GlassOverlaySurface(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.sheet),
          ),
          child: const SafeArea(top: false, child: LibraryLoginHelpSheet()),
        ),
      ),
    );
  }
}
