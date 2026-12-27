import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 页面外壳只能通过统一组件实现，避免新模块另起一套顶栏或视觉体系。
const _intentionalScaffoldExceptions = <String>{
  // 底部 Tab 壳：本身不渲染顶栏，首页/我的由内部自定义页头承担视觉。
  'lib/app/app_shell_page.dart',
  'lib/features/home/home_page.dart',
  'lib/features/my/my_page.dart',
  // 启动、欢迎、强制更新与启动恢复的全屏页面。
  'lib/features/welcome/welcome_page.dart',
  'lib/features/update/mandatory_update_page.dart',
  'lib/features/update/startup_recovery_page.dart',
};

void main() {
  test('lib 下禁止绕过 GlassTopBar 直接使用 AppBar', () {
    final violations = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll('\\', '/');
      if (path == 'lib/shared/widgets/glass_top_bar.dart') continue;
      final source = entity.readAsStringSync();
      if (RegExp(r'\bAppBar\(').hasMatch(source)) {
        violations.add(path);
      }
    }
    expect(
      violations,
      isEmpty,
      reason: '页面必须使用 GlassTopBar 或 WebViewPage/UnifiedAuthProtectedWebViewPage 统一外壳',
    );
  });

  test('业务页面 Scaffold 都使用统一顶栏或 WebView 外壳', () {
    final violations = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll('\\', '/');
      if (_intentionalScaffoldExceptions.contains(path)) continue;
      final source = entity.readAsStringSync();
      if (!RegExp(r'\bScaffold\(').hasMatch(source)) continue;
      final usesUnifiedShell =
          source.contains('GlassTopBar') ||
          source.contains('WebViewPage(') ||
          source.contains('UnifiedAuthProtectedWebViewPage');
      if (!usesUnifiedShell) violations.add(path);
    }
    expect(
      violations,
      isEmpty,
      reason: '所有可进入的业务页面都应使用统一顶栏或统一 WebView 外壳；特殊页面请明确加入设计规范例外',
    );
  });
}
