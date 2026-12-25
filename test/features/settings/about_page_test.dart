import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/logging/app_logger.dart';
import 'package:jxu_campus_hub/core/update/apk_download_route.dart';
import 'package:jxu_campus_hub/features/settings/about_page.dart';
import 'package:jxu_campus_hub/shared/widgets/plain_list.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await resetTestEnvironment();
  });

  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && !ready(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  void mockPathProvider(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async {
        if (call.method == 'getTemporaryDirectory') {
          return Directory.systemTemp.path;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      ),
    );
  }

  testWidgets('Android 线路与检查更新同组，位于贡献者下方、诊断上方，默认自动并保留选择', (tester) async {
    await pumpPage(tester, const AboutPage());
    expect(find.text('官网与下载'), findsOneWidget);
    expect(find.text('FHfanshu'), findsOneWidget);
    expect(find.text('ctliao123'), findsOneWidget);
    final contributorsY = tester.getTopLeft(find.text('贡献者')).dy;
    final updateY = tester.getTopLeft(find.text('检查更新')).dy;
    expect(contributorsY, lessThan(updateY));
    await tester.scrollUntilVisible(find.text('更新下载线路'), 200);
    await tester.ensureVisible(find.text('更新下载线路'));
    await tester.pumpAndSettle();
    final group = find.widgetWithText(PlainListGroup, '检查更新');
    final picker = find.byKey(const Key('update_route_dropdown'));
    expect(find.descendant(of: group, matching: picker), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('检查更新')).dy,
      lessThan(tester.getTopLeft(picker).dy),
    );
    expect(
      tester.getTopLeft(picker).dy,
      lessThan(tester.getTopLeft(find.text('诊断')).dy),
    );
    expect(await ApkDownloadRoutePreference.load(), ApkDownloadRoute.auto);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    await tester.tap(find.text('EdgeOne').last);
    await tester.pumpAndSettle();
    expect(await ApkDownloadRoutePreference.load(), ApkDownloadRoute.edgeone);
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpPage(tester, const AboutPage());
    await tester.scrollUntilVisible(find.text('更新下载线路'), 200);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: group, matching: find.text('EdgeOne')),
      findsOneWidget,
    );
  });

  testWidgets('iOS 关于页保留检查更新，不展示 APK 线路', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: const AboutPage(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.text('更新下载线路'), findsNothing);
  });

  testWidgets('关于页可导出 Markdown 诊断日志并包含认证轨迹', (tester) async {
    mockPathProvider(tester);
    Map<Object?, Object?>? shared;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/share'),
      (call) async {
        if (call.method == 'share') {
          shared = call.arguments as Map<Object?, Object?>;
          return 'dev.fluttercommunity.plus/share/success';
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/share'),
        null,
      ),
    );
    AppLogger.instance.auth(LogLevel.info, 'diagnostic-auth-line');

    await pumpPage(tester, const AboutPage());
    await tester.scrollUntilVisible(find.text('导出诊断报告'), 200);
    await tester.ensureVisible(find.text('导出诊断报告'));
    await tester.pumpAndSettle();
    expect(find.text('记录完整诊断日志'), findsOneWidget);

    await tester.tap(find.text('导出诊断报告'));
    await waitFor(tester, () => shared != null);

    final paths = (shared?['paths'] as List?)?.cast<String>();
    expect(paths, isNotNull);
    expect(paths, hasLength(1));
    expect(paths!.single, endsWith('.md'));
    final report = File(paths.single).readAsStringSync();
    expect(report, contains('# JXU 完整诊断日志'));
    expect(report, contains('diagnostic-auth-line'));
    expect(report, contains('## 认证轨迹'));
    File(paths.single).deleteSync();
  });

  testWidgets('系统分享不可用时回退复制完整诊断日志', (tester) async {
    mockPathProvider(tester);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/share'),
      (call) async {
        if (call.method == 'share') {
          return 'dev.fluttercommunity.plus/share/unavailable';
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/share'),
        null,
      );
    });
    AppLogger.instance.auth(LogLevel.info, 'fallback-auth-line');

    await pumpPage(tester, const AboutPage());
    await tester.scrollUntilVisible(find.text('导出诊断报告'), 200);
    await tester.ensureVisible(find.text('导出诊断报告'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出诊断报告'));
    await waitFor(tester, () => copied != null);

    expect(find.text('系统分享不可用，已复制到剪贴板'), findsOneWidget);
    expect(copied, contains('fallback-auth-line'));
    expect(copied, contains('# JXU 完整诊断日志'));
  });

  testWidgets('调试日志区默认隐藏，连点 5 下顶栏「关于」标题后显示', (tester) async {
    await pumpPage(tester, const AboutPage());

    expect(find.text('运行一次后台维护'), findsNothing);
    expect(find.text('调试'), findsNothing);
    expect(find.text('调试日志'), findsNothing);

    // 点 4 下不解锁
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('关于'));
      await tester.pump();
    }
    expect(find.text('调试'), findsNothing);
    expect(find.text('调试日志'), findsNothing);

    // 第 5 下解锁并提示
    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();
    expect(find.text('已显示调试选项'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('通知测试'), 200);
    expect(find.text('调试'), findsOneWidget);
    expect(find.text('调试日志'), findsOneWidget);
    expect(find.text('最低日志级别'), findsOneWidget);
    expect(find.text('WebView 生命周期日志'), findsOneWidget);
    expect(find.text('WebView 控制台日志'), findsOneWidget);
    expect(find.text('网络详细日志'), findsOneWidget);
    expect(find.text('运行一次后台维护'), findsOneWidget);
    expect(find.text('通知测试'), findsOneWidget);

    // 可以切换开关更新 AppLogger 状态
    await tester.ensureVisible(find.text('调试日志'));
    await tester.pumpAndSettle();
    final beforeEnabled = AppLogger.instance.loggingEnabled.value;
    await tester.tap(find.text('调试日志'));
    await tester.pumpAndSettle();
    expect(AppLogger.instance.loggingEnabled.value, !beforeEnabled);
  });

  testWidgets('关于页显示校园直连诊断入口并可打开底部诊断面板', (tester) async {
    await pumpPage(tester, const AboutPage());

    await tester.scrollUntilVisible(find.text('校园直连诊断'), 200);
    await tester.ensureVisible(find.text('校园直连诊断'));
    await tester.pumpAndSettle();

    expect(find.text('校园直连诊断'), findsOneWidget);
    await tester.tap(find.text('校园直连诊断'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('原生网络快照不可用'), findsOneWidget);
  });
}
