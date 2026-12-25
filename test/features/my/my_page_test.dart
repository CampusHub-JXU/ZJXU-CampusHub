import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/app/theme.dart';
import 'package:jxu_campus_hub/core/auth/academic_cas_sso_adapter.dart';
import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/auth/auth_recovery_state_store.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/credential_store.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/webview_cookie_bridge.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/network/network_settings.dart';
import 'package:jxu_campus_hub/core/profile/user_profile_controller.dart';
import 'package:jxu_campus_hub/core/theme/app_colors.dart';
import 'package:jxu_campus_hub/core/theme/page_transition_activity.dart';
import 'package:jxu_campus_hub/features/settings/settings_page.dart';
import 'package:jxu_campus_hub/core/theme/personalization_controller.dart';
import 'package:jxu_campus_hub/features/my/my_page.dart';
import 'package:jxu_campus_hub/features/schedule/schedule_service.dart';
import 'package:prism_ui/campus.dart';

import '../../helpers/in_memory_file_io.dart';
import '../../helpers/mock_http_client_adapter.dart';
import '../../helpers/fake_inappwebview.dart';

/// 推进「我的」页显式登出链直至自然结束（或 [until] 成立）。
///
/// 登出链的持久化走内存文件系统替身（见 `initAcademicLivenessMock`），其
/// future 只靠 microtask 完成，因此纯假时钟 `pump` 即可确定性推进，不再需要
/// `runAsync` 的真实事件窗口去赌磁盘读写在预算内完成（那种赌法在 CI 高负载下
/// 会输，见 docs/agents/testing.md）。
///
/// [rounds] 是有界上限而非固定等待：[until] 成立即返回。
Future<void> _settleLogout(
  WidgetTester tester, {
  int rounds = 300,
  bool Function()? until,
}) async {
  for (var i = 0; i < rounds; i++) {
    if (until != null && until()) return;
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// 登出链完成判定：两域「显式用户登出」都落账 + 两域会话都清掉。
bool _logoutFullyDone() {
  final store = AuthRecoveryStateStore.instance.debugSnapshot;
  return store.recordFor(AuthRecoveryDomain.cas).revoked &&
      store.recordFor(AuthRecoveryDomain.academic).revoked &&
      !UnifiedAuthService.instance.isLoggedIn &&
      !ZhengfangAuth.instance.isLoggedIn;
}

/// 冲刷替身：立刻返回 unavailable，不产生 5s 超时定时器。
class _NoopFlushBackend implements WebViewCookieFlushBackend {
  const _NoopFlushBackend();

  @override
  Future<WebViewCookieFlushResult> flush({
    List<String> probeUrls = const [],
  }) async => WebViewCookieFlushResult.unavailable;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    // 进门户前的 syncCookiesToWebView 需要 WebView Cookie 平台实现；
    // 测试用内存假实现（与 webview_page_test 等同一模式）。
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform(
      cookieMode: FakeCookieManagerMode.inMemory,
    );
  });

  setUp(() async {
    PageTransitionActivity.instance.debugReset();
    SharedPreferences.setMockInitialValues({});
    // 一卡通弹层无条件读取已保存凭据证据，存储替身必须在 setUp 就绪。
    FlutterSecureStorage.setMockInitialValues({});
    // 流体 Shader 默认开且不依赖壁纸：持续动画会让 pumpAndSettle 永不收敛。
    PersonalizationController.instance.backgroundStyle.value =
        HomeBackgroundStyle.solid;
    UnifiedAuthService.instance.debugReset();
    ZhengfangAuth.instance.debugReset();
    await ScheduleService.instance.debugClearCache();
  });

  tearDown(() {
    PersonalizationController.instance.debugReset();
    UnifiedAuthService.instance.debugReset();
    ZhengfangAuth.instance.debugReset();
    UserProfileController.instance.debugReset();
  });

  /// 教务手动诊断行走真实 `ZhengfangAuth.validateSession` → Dio 链路：
  /// 按仓库惯例用 MockHttpClientAdapter 在 Dio 层伪造测活响应。
  /// widget 测试跑在 fake-async 区，Cookie 目录注入纯字符串 + 内存
  /// Cookie 存储，全程不触文件 IO。Phase 2 起页面进入**不发**任何测活，
  /// 请求只可能来自弹层里的「检测会话状态」。
  Future<MockHttpClientAdapter> initAcademicLivenessMock() async {
    FlutterSecureStorage.setMockInitialValues({});
    AuthSessionPersistence.instance
      ..debugReset()
      ..debugDisableFileLock = true;
    NetworkSettings.instance.debugReset();
    DioClient.instance.debugReset();
    DioClient.instance.debugCookieDirectoryPathProvider = (folderName) async =>
        '/my_page_test/$folderName/';
    DioClient.instance.debugUseMemoryCookieStorage = true;
    // 登出会冲刷 WebView Cookie：默认后端走原生通道并挂 5s 超时定时器，
    // widget 测试里该定时器会一直悬着（`pumpAndSettle` 不推进纯定时器），
    // 触发「A Timer is still pending」。替身立刻返回，语义与测试环境的
    // MissingPluginException 一致（unavailable），且不残留定时器。
    WebViewCookieBridge.instance.debugBackendOverride =
        const _NoopFlushBackend();
    addTearDown(WebViewCookieBridge.instance.debugReset);
    await DioClient.instance.ensureInitialized();
    final adapter = MockHttpClientAdapter();
    DioClient.instance.dio.httpClientAdapter = adapter;
    return adapter;
  }

  /// 显式登出用例的公共现场：两域已登录、离线网络/存储替身、
  /// AuthRecoveryStateStore 走内存文件系统替身（纯 microtask 完成）。
  Future<void> initLogoutStage() async {
    final adapter = await initAcademicLivenessMock();
    adapter.register(
      'GET',
      '/jwglxt/xtgl/index_initMenu.html',
      (options) async => ResponseBody.fromString(
        '<html><a href="/xtgl/index_initMenu.html">教务首页</a></html>',
        200,
      ),
    );
    UnifiedAuthService.instance.debugSetSession(
      active: true,
      account: '2025001',
    );
    UnifiedAuthService.instance.debugSessionValidator = (_) async => true;
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: '20250001');

    // 持久化移入内存文件系统：假时钟 pump 即可确定性放行，不再赌真实磁盘
    // IO 在 _settleLogout 预算内完成（机器忙 / CI 高负载下会输，见
    // docs/agents/testing.md 与 test/helpers/in_memory_file_io.dart）。
    // 跨进程文件锁在单 isolate 测试里无意义且 POSIX 路径走 FFI 绕过
    // IOOverrides，故一并禁用（与 AuthSessionPersistence 同款测试缝）。
    final memoryIo = InMemoryFileIo()..install();
    final storeRoot = memoryIo.createRoot('my_page_logout_test');
    addTearDown(() {
      AuthRecoveryStateStore.instance.debugReset();
      memoryIo.uninstall();
    });
    AuthRecoveryStateStore.instance.debugReset();
    AuthRecoveryStateStore.instance.debugDisableFileLock = true;
    AuthRecoveryStateStore.instance.debugDirectoryProvider = () async =>
        storeRoot;
  }

  /// 长按打开教务管理弹层。
  Future<void> openAcademicSheet(WidgetTester tester) async {
    await tester.longPress(find.text('教务系统'));
    await tester.pumpAndSettle();
  }

  group('page entry (local session only, zero network probing)', () {
    testWidgets('entering the page issues no liveness probes at all', (
      tester,
    ) async {
      final adapter = await initAcademicLivenessMock();
      var campusValidations = 0;
      UnifiedAuthService.instance.debugSessionValidator = (_) async {
        campusValidations++;
        return true;
      };
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '20250001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pump();
      await tester.pumpAndSettle();

      // Phase 2：页面绘制只读本地会话与缓存，绝不主动测活。
      expect(adapter.requestLog, isEmpty);
      expect(campusValidations, 0);
      expect(
        tester.widget<Text>(find.byKey(const Key('my_campus_status'))).data,
        isNot('去登录'),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('my_academic_status'))).data,
        '已登录',
      );
    });

    testWidgets('local session state renders honestly without validation', (
      tester,
    ) async {
      // 即使测活会失败，进入页面也按本地会话渲染——失效判定交给业务管线。
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );
      UnifiedAuthService.instance.debugSessionValidator = (_) async => false;

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pump();
      await tester.pump();

      expect(find.text('一卡通'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('my_campus_status'))).data,
        isNot('去登录'),
      );
    });

    testWidgets('settings push and return does not probe the network', (
      tester,
    ) async {
      final adapter = await initAcademicLivenessMock();
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );
      UnifiedAuthService.instance.debugSessionValidator = (_) async => false;

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            name: 'my',
            builder: (context, state) => const MyPage(),
          ),
          GoRoute(
            path: '/settings',
            name: 'settings',
            pageBuilder: (context, state) => MaterialPage<void>(
              key: state.pageKey,
              child: const SettingsPage(),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp.router(
          theme: AppTheme.darkThemeFor(AppColors.primary)
              .copyWith(platform: TargetPlatform.android),
          routerConfig: router,
        ),
      );
      await tester.pump();
      await tester.pump();

      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pump();
      await tester.pump();
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(PageTransitionActivity.instance.isBusy, isTrue);

      router.pop();
      await tester.pumpAndSettle();

      // 返回后同样零测活：状态仍是本地会话的「已登录」。
      expect(adapter.requestLog, isEmpty);
      expect(
        tester.widget<Text>(find.byKey(const Key('my_campus_status'))).data,
        isNot('去登录'),
      );
      expect(tester.takeException(), isNull);
      router.dispose();
    });
  });

  group('identity display', () {
    test('number visibility survives a restart', () async {
      final profile = UserProfileController.instance;
      await profile.toggleNumbers();
      profile.debugReset();
      await profile.init();
      expect(profile.hideNumbers, isTrue);
      await profile.toggleNumbers();
      profile.debugReset();
      await profile.init();
      expect(profile.hideNumbers, isFalse);
    });

    testWidgets(
      'shows verified student id and enrollment year when logged in',
      (tester) async {
        UnifiedAuthService.instance.debugSetSession(
          active: true,
          account: '2025001',
        );
        ZhengfangAuth.instance.debugSetSession(
          active: true,
          studentId: '20250001',
        );
        UserProfileController.instance.autoEnrollmentYear.value = 2025;

        await tester.pumpWidget(const MaterialApp(home: MyPage()));
        await tester.pump();

        final id = find.text('一卡通号 2025001');
        expect(id, findsOneWidget);
        final title = tester.getTopLeft(find.text('一卡通'));
        expect(tester.getTopLeft(id).dx, title.dx);
        expect(tester.getTopLeft(id).dy, greaterThan(title.dy));
        expect(
          tester
              .getRect(find.byKey(const Key('my_campus_card')))
              .contains(tester.getCenter(id)),
          isTrue,
        );
        expect(find.bySemanticsLabel('一卡通，已登录，一卡通号 2025001'), findsOneWidget);
        expect(find.textContaining('2025 级'), findsOneWidget);
      },
    );

    testWidgets('shows separate numbers and masks both together', (
      tester,
    ) async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '20250001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pump();

      expect(find.textContaining('2025001'), findsOneWidget);
      expect(find.text('学号 20250001'), findsOneWidget);
      expect(find.text('学习概览'), findsNothing);
      final toggle = find.byKey(const Key('my_numbers'));
      await tester.tap(toggle);
      await tester.pump();
      for (final number in ['2025001', '20250001']) {
        expect(find.textContaining(number), findsNothing);
        expect(find.bySemanticsLabel(RegExp(number)), findsNothing);
      }
      expect(find.bySemanticsLabel('一卡通，已登录，一卡通号 已隐藏'), findsOneWidget);
      final blurred = find.descendant(
        of: find.byType(ImageFiltered),
        matching: find.byType(Text),
      );
      final numbers = tester
          .widgetList<Text>(blurred)
          .map((t) => t.data!)
          .toList();
      expect(numbers.map((s) => (s.split('')..sort()).join()), [
        '0001225',
        '00001225',
      ]);
      for (final card in ['my_campus_card', 'my_academic_card']) {
        await tester.longPress(find.byKey(Key(card)));
        await tester.pumpAndSettle();
        expect(find.text('已隐藏'), findsOneWidget);
        expect(find.textContaining('2025001'), findsNothing);
        expect(find.textContaining('20250001'), findsNothing);
        Navigator.of(tester.element(find.text('已隐藏'))).pop();
        await tester.pumpAndSettle();
      }
      await tester.tap(toggle);
      await tester.pump();
      expect(find.text('一卡通号 2025001'), findsOneWidget);
      expect(find.text('学号 20250001'), findsOneWidget);
    });

    testWidgets('falls back to academic student id without unified auth', (
      tester,
    ) async {
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '20250001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pump();

      expect(
        tester.getTopLeft(find.text('学号 20250001')).dy,
        greaterThan(tester.getTopLeft(find.text('教务系统')).dy),
      );
    });

    testWidgets('hidden entirely when logged out', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pump();
      expect(find.textContaining('学号 '), findsNothing);
    });

    testWidgets('omits enrollment year when it cannot be derived', (
      tester,
    ) async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pump();

      expect(find.textContaining('2025001'), findsOneWidget);
      // 年级没有可靠来源时不展示、不猜测。
      expect(find.textContaining('级'), findsNothing);
    });

    testWidgets('no overflow at 360x640 with 1.5x text scale', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '20250001',
      );
      UserProfileController.instance.autoEnrollmentYear.value = 2025;
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(360, 640),
              textScaler: TextScaler.linear(1.5),
            ),
            child: MyPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('renders on small screen (360x640) without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: MyPage()));
    await tester.pumpAndSettle();

    expect(find.textContaining('学号 '), findsNothing);
    expect(find.text('一卡通'), findsOneWidget);
    expect(find.text('教务系统'), findsOneWidget);
    expect(find.text('账号'), findsNothing);
    expect(find.text('通用'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('账号卡等高并排，状态在各自卡内右对齐', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: MyPage()));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.text('我的')).dx, 16);
    expect(find.text('账号'), findsNothing);
    expect(find.text('统一身份认证 · 主账号'), findsNothing);
    expect(find.text('由一卡通统一认证派生'), findsNothing);

    final primaryTop = tester.getTopLeft(find.text('一卡通')).dy;
    final secondaryTop = tester.getTopLeft(find.text('教务系统')).dy;
    expect(primaryTop, secondaryTop);
    final campus = tester.getRect(find.byKey(const Key('my_campus_card')));
    final academic = tester.getRect(find.byKey(const Key('my_academic_card')));
    expect(campus.size, academic.size);
    expect(campus.top, academic.top);
    expect(academic.left - campus.right, 8);
    final left = tester.getTopLeft(find.text('设置')).dx;
    for (final title in ['意见反馈', '关于', '支持作者']) {
      expect(tester.getTopLeft(find.text(title)).dx, left, reason: title);
    }
    for (final (id, rect, title) in [
      ('campus', campus, '一卡通'),
      ('academic', academic, '教务系统'),
    ]) {
      expect(
        rect.right - tester.getTopRight(find.byKey(Key('my_${id}_status'))).dx,
        tester.getTopLeft(find.text(title)).dx - rect.left,
      );
      final semantics = tester
          .widget<Semantics>(find.byKey(Key('my_${id}_card')))
          .properties;
      expect(semantics.onTap, isNotNull);
      expect(semantics.onLongPress, id == 'campus' ? isNull : isNotNull);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('logged-in academic row shows status without a subtitle', (
    tester,
  ) async {
    ZhengfangAuth.instance.debugSetSession(active: true, studentId: '20250001');

    await tester.pumpWidget(const MaterialApp(home: MyPage()));
    await tester.pumpAndSettle();

    expect(find.text('已关联一卡通认证'), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('my_academic_status'))).data,
      '已登录',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders with large text scale (1.5x) without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: MyPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('学号 '), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders in dark mode with unified icon colors', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: const MyPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('学号 '), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('我的页可直接查看赞赏码和关于页', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const MyPage()),
        GoRoute(
          path: '/about',
          name: 'about',
          builder: (_, _) => const Scaffold(body: Text('关于页')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final support = find.text('支持作者');
    final code = find.image(const AssetImage('assets/brand/wechat_reward.png'));
    expect(code, findsNothing);
    await tester.ensureVisible(support);
    await tester.tap(support);
    await tester.pumpAndSettle();
    expect(code, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(code, findsNothing);
    final about = find.textContaining('关于');
    await tester.ensureVisible(about);
    await tester.tap(about);
    await tester.pumpAndSettle();
    expect(find.text('关于页'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('campus tile and sheet', () {
    testWidgets('logged-out campus tile prompts unified auth login', (
      tester,
    ) async {
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            name: 'my',
            builder: (context, state) => const MyPage(),
          ),
          GoRoute(
            path: '/campus-card',
            name: 'campus-card',
            builder: (context, state) => const Scaffold(body: Text('校园卡一卡通页')),
          ),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pump();
      await tester.pump();

      await tester.tap(find.text('一卡通'));
      await tester.pumpAndSettle();

      // 未登录先弹统一认证登录，不直接进一卡通页。
      expect(find.text('登录一卡通'), findsWidgets);
      expect(find.text('校园卡一卡通页'), findsNothing);
    });

    testWidgets(
      'long press on logged-in campus tile opens the evidence sheet',
      (tester) async {
        await initAcademicLivenessMock();
        UnifiedAuthService.instance.debugSetSession(
          active: true,
          account: '2025001',
        );

        await tester.pumpWidget(const MaterialApp(home: MyPage()));
        await tester.pumpAndSettle();

        await tester.longPress(find.text('一卡通'));
        await tester.pumpAndSettle();

        // 三证据分行展示：本地会话记录 / 已验证账号 / 凭据存在性。
        expect(find.byKey(const Key('my_sheet_cas_session')), findsOneWidget);
        expect(find.text('已登录（本地记录）'), findsOneWidget);
        // 学号出现在身份摘要与弹层证据行两处（同一身份的如实呈现）。
        expect(find.textContaining('2025001'), findsWidgets);
        expect(
          find.byKey(const Key('my_sheet_cas_credential')),
          findsOneWidget,
        );
        expect(find.text('打开一卡通'), findsOneWidget);
        expect(find.text('检测会话状态'), findsOneWidget);
        // 弹层已打开但没有直接导航。
        expect(find.text('校园卡一卡通页'), findsNothing);
      },
    );

    testWidgets('credential evidence reflects saved state without exposing '
        'contents', (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'zjxu_unified_username': '2025001',
        'zjxu_unified_password': 'secret',
      });
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('一卡通'));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<Text>(find.byKey(const Key('my_sheet_cas_credential')))
            .data,
        '已保存（不展示内容）',
      );
      // 凭据内容本身绝不展示。
      expect(find.text('secret'), findsNothing);
    });

    testWidgets('credential evidence shows unsaved honestly', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('一卡通'));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<Text>(find.byKey(const Key('my_sheet_cas_credential')))
            .data,
        '未保存',
      );
    });

    testWidgets('sheet primary action navigates to campus card and back', (
      tester,
    ) async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            name: 'my',
            builder: (context, state) => const MyPage(),
          ),
          GoRoute(
            path: '/campus-card',
            name: 'campus-card',
            builder: (context, state) => const Scaffold(body: Text('校园卡一卡通页')),
          ),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pump();
      await tester.pump();

      await tester.longPress(find.text('一卡通'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('my_sheet_cas_open')));
      await tester.pumpAndSettle();

      // 弹层先收起再导航；落在一卡通页。
      expect(find.text('校园卡一卡通页'), findsOneWidget);
      expect(find.byKey(const Key('my_sheet_cas_open')), findsNothing);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(MyPage), findsOneWidget);
      router.dispose();
    });
  });

  group('account tile taps', () {
    for (final tile in ['一卡通', '教务系统']) {
      testWidgets('logged-in $tile navigates on one tap', (tester) async {
        UnifiedAuthService.instance.debugSetSession(
          active: true,
          account: '2025001',
        );
        ZhengfangAuth.instance.debugSetSession(
          active: true,
          studentId: '2025001',
        );
        final campus = tile == '一卡通';
        final router = GoRouter(
          routes: [
            GoRoute(path: '/', builder: (_, _) => const MyPage()),
            GoRoute(
              path: '/campus-card',
              name: 'campus-card',
              builder: (_, _) => const Text('校园卡页面'),
            ),
            GoRoute(
              path: '/external-webview',
              name: 'external-webview',
              builder: (_, state) => Text(
                (state.extra as Map)['academicEntry'] == true ? '教务门户' : '其他网页',
              ),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        await tester.tap(find.text(tile));
        await tester.pumpAndSettle();
        expect(find.text(campus ? '校园卡页面' : '教务门户'), findsOneWidget);
      });
    }

    testWidgets('academic tap syncs via CAS before navigating', (tester) async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );
      var syncCalls = 0;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => MyPage(
              academicLoginPrompt: (_) async => fail('unexpected login prompt'),
              academicCasSyncHandler: () async {
                syncCalls++;
                ZhengfangAuth.instance.debugSetSession(
                  active: true,
                  studentId: '2025001',
                );
                return const AcademicCasSsoSuccess(
                  studentId: '2025001',
                  receipt: SessionCommitResult(account: '2025001', epoch: 1),
                );
              },
            ),
          ),
          GoRoute(
            path: '/external-webview',
            name: 'external-webview',
            builder: (_, _) => const Text('教务门户'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await tester.tap(find.text('教务系统'));
      await tester.pumpAndSettle();
      expect(syncCalls, 1);
      expect(find.text('教务门户'), findsOneWidget);
    });

    testWidgets(
      'repeated academic taps while CAS sync is pending open no login dialog',
      (tester) async {
        UnifiedAuthService.instance.debugSetSession(
          active: true,
          account: '2025001',
        );
        final pending = Completer<AcademicCasSsoResult>();
        var syncCalls = 0;
        var prompts = 0;
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => MyPage(
                academicCasSyncHandler: () {
                  syncCalls++;
                  return pending.future;
                },
                academicLoginPrompt: (_) async {
                  prompts++;
                  return false;
                },
              ),
            ),
            GoRoute(
              path: '/external-webview',
              name: 'external-webview',
              builder: (_, _) => const Text('教务门户'),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        await tester.tap(find.text('教务系统'));
        await tester.pump();
        await tester.tap(find.text('教务系统'));
        await tester.pump();
        expect(syncCalls, 1);
        expect(prompts, 0);

        ZhengfangAuth.instance.debugSetSession(
          active: true,
          studentId: '2025001',
        );
        pending.complete(
          const AcademicCasSsoSuccess(
            studentId: '2025001',
            receipt: SessionCommitResult(account: '2025001', epoch: 1),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('教务门户'), findsOneWidget);
        expect(prompts, 0);
      },
    );

    testWidgets('academic tap without either session prompts login directly', (
      tester,
    ) async {
      var prompts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MyPage(
            academicCasSyncHandler: () async => fail('unexpected CAS sync'),
            academicLoginPrompt: (_) async {
              prompts++;
              return false;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('教务系统'));
      await tester.pumpAndSettle();
      expect(prompts, 1);
      expect(find.byKey(const Key('my_sheet_academic_relogin')), findsNothing);
    });
  });

  group('academic sheet', () {
    testWidgets('logged-in academic tile opens sheet with evidence and portal '
        'action', (tester) async {
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '20250001',
      );

      var loginPromptCount = 0;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            name: 'my',
            builder: (context, state) => MyPage(
              academicLoginPrompt: (context) async {
                loginPromptCount++;
                return true;
              },
            ),
          ),
          GoRoute(
            path: '/portal',
            name: 'external-webview',
            builder: (context, state) => const Scaffold(body: Text('教务系统门户')),
          ),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.byKey(const Key('my_academic_status'))).data,
        '已登录',
      );

      await openAcademicSheet(tester);

      // 两证据 + 主操作；不经过登录弹窗。
      expect(
        find.byKey(const Key('my_sheet_academic_session')),
        findsOneWidget,
      );
      expect(find.text('已登录（本地记录）'), findsOneWidget);
      expect(find.text('打开教务系统'), findsOneWidget);
      expect(
        find.byKey(const Key('my_sheet_academic_diagnose')),
        findsOneWidget,
      );
      expect(loginPromptCount, 0);

      await tester.tap(find.byKey(const Key('my_sheet_academic_open')));
      await tester.pumpAndSettle();

      // 弹层收起后直达教务门户。
      expect(find.text('教务系统门户', skipOffstage: false), findsOneWidget);
      expect(loginPromptCount, 0);
    });

    testWidgets('logged-out academic tile opens sheet; relogin prompts login '
        'and sheet reflects success', (tester) async {
      await initAcademicLivenessMock();

      var loginPromptCount = 0;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            name: 'my',
            builder: (context, state) => MyPage(
              // 替代真实教务登录弹窗（LoginWidget 无法离线驱动到登录成功）：
              // 弹出登录界面，「模拟登录成功」落好会话后以 true 关闭。
              academicLoginPrompt: (context) async {
                loginPromptCount++;
                final result = await showDialog<bool>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('登录教务系统'),
                    actions: [
                      TextButton(
                        onPressed: () async {
                          await AuthSessionPersistence.instance.commit(
                            CredentialSessionDomain.academic,
                            account: '20250001',
                            expectedEpoch: 0,
                          );
                          await ZhengfangAuth.instance.restoreSession();
                          if (dialogContext.mounted) {
                            Navigator.of(dialogContext).pop(true);
                          }
                        },
                        child: const Text('模拟登录成功'),
                      ),
                    ],
                  ),
                );
                return result ?? false;
              },
            ),
          ),
          GoRoute(
            path: '/portal',
            name: 'external-webview',
            builder: (context, state) => const Scaffold(body: Text('教务系统门户')),
          ),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.byKey(const Key('my_academic_status'))).data,
        '去登录',
      );

      // 未登录长按打开弹层，层内可重新登录。
      await openAcademicSheet(tester);
      expect(find.text('登录教务系统'), findsNothing);
      expect(loginPromptCount, 0);
      expect(
        find.byKey(const Key('my_sheet_academic_relogin')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('my_sheet_academic_relogin')));
      await tester.pumpAndSettle();
      expect(find.text('登录教务系统'), findsOneWidget);
      expect(loginPromptCount, 1);

      await tester.tap(find.text('模拟登录成功'));
      // commit/restore 走 AuthSessionPersistence 的真实文件 IO，fake-async
      // 区内不会完成（同 _settleLogout 的处境）：runAsync 窗口放行。
      await _settleLogout(
        tester,
        until: () => ZhengfangAuth.instance.isLoggedIn,
      );
      await tester.pumpAndSettle();

      // 登录成功后留在本页：弹层随父页重建为已登录态，绝不自动进门户。
      expect(ZhengfangAuth.instance.isLoggedIn, isTrue);
      expect(find.text('教务系统门户', skipOffstage: false), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('my_academic_status'))).data,
        '已登录',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(
                const Key('my_sheet_academic_session'),
                skipOffstage: false,
              ),
            )
            .data,
        '已登录（本地记录）',
      );
      router.dispose();
    });
  });

  group('manual diagnostics', () {
    testWidgets('academic diagnose reports valid session on demand', (
      tester,
    ) async {
      final adapter = await initAcademicLivenessMock();
      adapter.register(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        (options) async => ResponseBody.fromString(
          '<html><a href="/xtgl/index_initMenu.html">教务首页</a></html>',
          200,
        ),
      );
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '20250001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pumpAndSettle();

      // 进入页面零请求；检测按钮是唯一的测活来源。
      expect(adapter.requestLog, isEmpty);

      await openAcademicSheet(tester);
      await tester.tap(find.byKey(const Key('my_sheet_academic_diagnose')));
      await tester.pumpAndSettle();

      expect(adapter.requestLog, ['GET /jwglxt/xtgl/index_initMenu.html']);
      expect(find.text('会话有效'), findsOneWidget);
      expect(ZhengfangAuth.instance.isLoggedIn, isTrue);
    });

    testWidgets('academic diagnose surfaces expiry and revokes the local '
        'session honestly', (tester) async {
      final adapter = await initAcademicLivenessMock();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '',
        statusCode: 901,
      );
      // 撤销是持久条件撤销（fail-closed）：纯内存 debug 会话没有 durable
      // epoch 时顶多清内存；这里按真实登录链路提交持久会话再恢复。
      final committed = await AuthSessionPersistence.instance.commit(
        CredentialSessionDomain.academic,
        account: '20250001',
        expectedEpoch: 0,
      );
      expect(committed, isNotNull);
      await ZhengfangAuth.instance.restoreSession();

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pumpAndSettle();

      await openAcademicSheet(tester);
      await tester.tap(find.byKey(const Key('my_sheet_academic_diagnose')));
      // 失效撤销走持久链文件 IO，FakeAsync 区内不会完成（同 _settleLogout）；
      // 无 until 跑满窗口，因为诊断结果文案在撤销完成后才 setState。
      await _settleLogout(tester, rounds: 60);

      // 明确失效如实反馈；用户显式点了「检测」，默认撤销本地会话。
      expect(find.text('会话已失效，请重新登录'), findsOneWidget);
      expect(ZhengfangAuth.instance.isLoggedIn, isFalse);
      expect(
        tester.widget<Text>(find.byKey(const Key('my_academic_status'))).data,
        '去登录',
      );
    });

    testWidgets('academic diagnose reports inconclusive on network error '
        'without revoking', (tester) async {
      final adapter = await initAcademicLivenessMock();
      adapter.register('GET', '/jwglxt/xtgl/index_initMenu.html', (
        options,
      ) async {
        throw Exception('模拟网络异常');
      });
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '20250001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pumpAndSettle();

      await openAcademicSheet(tester);
      await tester.tap(find.byKey(const Key('my_sheet_academic_diagnose')));
      await tester.pumpAndSettle();

      // 网络异常无法下结论：如实说「无法确认」，绝不撤销本地会话。
      expect(find.text('网络异常，无法确认，请稍后再试'), findsOneWidget);
      expect(ZhengfangAuth.instance.isLoggedIn, isTrue);
      expect(
        tester.widget<Text>(find.byKey(const Key('my_academic_status'))).data,
        '已登录',
      );
    });

    testWidgets('campus diagnose validates via unified auth on demand', (
      tester,
    ) async {
      var validations = 0;
      UnifiedAuthService.instance.debugSessionValidator = (_) async {
        validations++;
        return true;
      };
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pumpAndSettle();
      expect(validations, 0);

      await tester.longPress(find.text('一卡通'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('my_sheet_cas_diagnose')));
      await tester.pumpAndSettle();

      expect(validations, 1);
      expect(find.text('会话有效'), findsOneWidget);
    });

    testWidgets('campus diagnose invalid revokes the session and refreshes '
        'the tile', (tester) async {
      UnifiedAuthService.instance.debugSessionValidator = (_) async => false;
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pumpAndSettle();

      await tester.longPress(find.text('一卡通'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('my_sheet_cas_diagnose')));
      // 失效撤销走持久链文件 IO，FakeAsync 区内不会完成（同 _settleLogout）；
      // 无 until 跑满窗口，因为诊断结果文案在撤销完成后才 setState。
      await _settleLogout(tester, rounds: 60);

      expect(find.text('会话已失效，请重新登录'), findsOneWidget);
      expect(UnifiedAuthService.instance.isLoggedIn, isFalse);
      expect(
        tester.widget<Text>(find.byKey(const Key('my_campus_status'))).data,
        '去登录',
      );
    });

    testWidgets('campus diagnose inconclusive keeps the local session', (
      tester,
    ) async {
      UnifiedAuthService.instance.debugSessionValidator = (_) async => null;
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pumpAndSettle();

      await tester.longPress(find.text('一卡通'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('my_sheet_cas_diagnose')));
      await tester.pumpAndSettle();

      expect(find.text('网络异常，无法确认，请稍后再试'), findsOneWidget);
      expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
    });
  });

  group('sync academic via cas', () {
    testWidgets('sync button lives in the academic sheet and handles failure '
        'then success honestly', (tester) async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );
      var syncCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: MyPage(
            academicCasSyncHandler: () async {
              syncCalls++;
              if (syncCalls == 1) {
                return const AcademicCasSsoFailure(
                  '同步教务失败，请稍后重试',
                  kind: AuthFailureKind.networkUnavailable,
                );
              }
              ZhengfangAuth.instance.debugSetSession(
                active: true,
                studentId: '2025000001',
              );
              return const AcademicCasSsoSuccess(
                studentId: '2025000001',
                receipt: SessionCommitResult(account: '2025000001', epoch: 1),
              );
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      // Phase 2：同步入口从页面磁贴移入教务弹层，页面上不再直接出现。
      expect(find.byKey(const Key('my_sync_academic_via_cas')), findsNothing);

      // 教务未登录点开弹层：重新登录 + 同步（一卡通已登录）两个次级操作。
      await openAcademicSheet(tester);
      expect(
        find.byKey(const Key('my_sheet_academic_relogin')),
        findsOneWidget,
      );
      final syncFinder = find.byKey(const Key('my_sync_academic_via_cas'));
      expect(syncFinder, findsOneWidget);
      expect(find.text('从一卡通同步教务会话'), findsOneWidget);

      // 第一次失败：如实提示，按钮仍在弹层内可重试。
      await tester.tap(syncFinder);
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(syncCalls, 1);
      expect(find.text('同步教务失败，请稍后重试'), findsOneWidget);
      expect(syncFinder, findsOneWidget);

      // 第二次成功：toast 反馈、教务转已登录、同步按钮按条件收起。
      await tester.tap(syncFinder);
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(syncCalls, 2);
      expect(find.text('已从一卡通同步教务会话'), findsOneWidget);
      expect(syncFinder, findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('my_academic_status'))).data,
        '已登录',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(
                const Key('my_sheet_academic_session'),
                skipOffstage: false,
              ),
            )
            .data,
        '已登录（本地记录）',
      );
    });

    testWidgets('sync button is hidden when academic already logged in', (
      tester,
    ) async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );
      ZhengfangAuth.instance.debugSetSession(
        active: true,
        studentId: '20250001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pumpAndSettle();
      await openAcademicSheet(tester);

      expect(find.byKey(const Key('my_sync_academic_via_cas')), findsNothing);
    });

    testWidgets('sync button is hidden when campus is logged out', (
      tester,
    ) async {
      // 教务未登录、一卡通也未登录：只有重新登录，没有同步。
      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pumpAndSettle();
      await openAcademicSheet(tester);

      expect(
        find.byKey(const Key('my_sheet_academic_relogin')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('my_sync_academic_via_cas')), findsNothing);
    });
  });

  group('logout', () {
    testWidgets('logout action is hidden when both rows are logged out', (
      tester,
    ) async {
      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pumpAndSettle();

      expect(find.textContaining('学号 '), findsNothing);
      expect(find.byKey(const Key('my_logout')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'logout action is visible when either unified auth or academic is '
      'logged in',
      (tester) async {
        // 仅教务已登录 → 显示登出入口。
        ZhengfangAuth.instance.debugSetSession(
          active: true,
          studentId: '20250001',
        );
        await tester.pumpWidget(const MaterialApp(home: MyPage()));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('my_logout')), findsOneWidget);

        // 仅统一认证已登录 → 同样显示。
        ZhengfangAuth.instance.debugReset();
        UnifiedAuthService.instance.debugSetSession(
          active: true,
          account: '2025001',
        );
        await tester.pumpWidget(const MaterialApp(home: MyPage()));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('my_logout')), findsOneWidget);
      },
    );

    testWidgets(
      'logout action renders without overflow on small screen at 1.5x text '
      'scale',
      (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        UnifiedAuthService.instance.debugSetSession(
          active: true,
          account: '2025001',
        );

        await tester.pumpWidget(
          const MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
              child: MyPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('my_logout')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('logout confirmation cancel keeps both sessions logged in', (
      tester,
    ) async {
      UnifiedAuthService.instance.debugSetSession(
        active: true,
        account: '2025001',
      );

      await tester.pumpWidget(const MaterialApp(home: MyPage()));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('my_logout')));
      await tester.pumpAndSettle();

      // 确认框：平实中文，确认=退出登录，取消=返回。
      expect(find.byType(CampusDialog), findsOneWidget);
      expect(find.widgetWithText(CampusButton, '退出登录'), findsOneWidget);
      expect(find.text('返回'), findsOneWidget);

      // Issue #46：短确认框必须 shrink-wrap，玻璃表面不能撑到接近整屏。
      final surface = tester.getRect(
        find
            .descendant(
              of: find.byType(CampusDialog),
              matching: find.byType(Material),
            )
            .first,
      );
      final viewportHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(tester.takeException(), isNull);
      expect(
        surface.height,
        lessThan(viewportHeight * 0.5),
        reason: '短登出确认框不应接近整屏（表面 ${surface.height}, 视口 $viewportHeight）',
      );

      await tester.tap(find.text('返回'));
      await tester.pumpAndSettle();

      // 取消 = 返回：不登出，会话保持。
      expect(find.text('返回'), findsNothing);
      expect(find.byType(CampusDialog), findsNothing); // 对话框已关闭
      expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
      expect(
        tester.widget<Text>(find.byKey(const Key('my_campus_status'))).data,
        isNot('去登录'),
      );
      expect(find.byKey(const Key('my_logout')), findsOneWidget);
    });

    testWidgets(
      'logout confirmation records explicit user logout for both domains and '
      'stays on my page',
      (tester) async {
        await initLogoutStage();

        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              name: 'my',
              builder: (context, state) => const MyPage(),
            ),
            GoRoute(
              path: '/campus-card',
              name: 'campus-card',
              builder: (context, state) =>
                  const Scaffold(body: Text('校园卡一卡通页')),
            ),
            GoRoute(
              path: '/portal',
              name: 'external-webview',
              builder: (context, state) => const Scaffold(body: Text('教务系统门户')),
            ),
          ],
        );
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        // 初始：两行已登录，登出入口可见。
        expect(find.byKey(const Key('my_logout')), findsOneWidget);

        await tester.tap(find.byKey(const Key('my_logout')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(CampusButton, '退出登录'));
        await tester.pump();
        await _settleLogout(
          tester,
          until: () => find.byKey(const Key('my_logout')).evaluate().isEmpty,
        );
        await tester.pumpAndSettle();

        // 停留在「我的」页：不跳一卡通页、不进教务门户。
        expect(find.text('一卡通'), findsOneWidget);
        expect(find.text('教务系统'), findsOneWidget);
        expect(find.text('校园卡一卡通页', skipOffstage: false), findsNothing);
        expect(find.text('教务系统门户', skipOffstage: false), findsNothing);
        expect(find.text('退出登录'), findsNothing); // 确认框已关闭

        // 两行状态刷新为未登录，登出入口隐藏。
        expect(
          tester.widget<Text>(find.byKey(const Key('my_campus_status'))).data,
          '去登录',
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('my_academic_status'))).data,
          '去登录',
        );
        expect(find.byKey(const Key('my_logout')), findsNothing);

        // 两个会话都已撤销。
        expect(UnifiedAuthService.instance.isLoggedIn, isFalse);
        expect(ZhengfangAuth.instance.isLoggedIn, isFalse);

        // 两域都落了「显式用户登出」语义：revoked、关闭 opt-in、epoch 推进。
        final casRecord = AuthRecoveryStateStore.instance.debugSnapshot
            .recordFor(AuthRecoveryDomain.cas);
        expect(casRecord.revoked, isTrue);
        expect(casRecord.optIn, isFalse);
        expect(casRecord.epoch, 1);
        final academicRecord = AuthRecoveryStateStore.instance.debugSnapshot
            .recordFor(AuthRecoveryDomain.academic);
        expect(academicRecord.revoked, isTrue);
        expect(academicRecord.optIn, isFalse);
        expect(academicRecord.epoch, 1);
      },
    );

    testWidgets(
      'dispose mid-logout still completes both domain revocations and session '
      'cleanups',
      (tester) async {
        await initLogoutStage();

        var academicRecordHeld = false;
        final release = Completer<void>();
        final stepCalls = <LogoutStep, int>{};
        Future<void> gate(LogoutStep step) async {
          stepCalls[step] = (stepCalls[step] ?? 0) + 1;
          if (step == LogoutStep.academicRecord) {
            academicRecordHeld = true;
            await release.future;
          }
        }

        await tester.pumpWidget(
          MaterialApp(home: MyPage(logoutStepGate: gate)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('my_logout')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(CampusButton, '退出登录'));
        await _settleLogout(tester, until: () => academicRecordHeld);

        // 登出进行到一半（统一认证域已记账、教务域记账挂起）时页面被销毁。
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        release.complete();
        await _settleLogout(tester, until: _logoutFullyDone);

        // 四步效果与 mounted 无关：两域「显式用户登出」都落账、两会话都撤销，
        // 绝不允许只撤销一域的半套登出。
        final store = AuthRecoveryStateStore.instance.debugSnapshot;
        expect(store.recordFor(AuthRecoveryDomain.cas).revoked, isTrue);
        expect(store.recordFor(AuthRecoveryDomain.cas).epoch, 1);
        expect(store.recordFor(AuthRecoveryDomain.academic).revoked, isTrue);
        expect(store.recordFor(AuthRecoveryDomain.academic).epoch, 1);
        expect(UnifiedAuthService.instance.isLoggedIn, isFalse);
        expect(ZhengfangAuth.instance.isLoggedIn, isFalse);
        expect(stepCalls[LogoutStep.casRecord], 1);
        expect(stepCalls[LogoutStep.academicRecord], 1);
        expect(stepCalls[LogoutStep.casSession], 1);
        expect(stepCalls[LogoutStep.academicSession], 1);
        // dispose 之后不得有 setState / context 崩溃。
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'duplicate logout interactions run each effect exactly once and row '
      'actions stay inert while logout is in flight',
      (tester) async {
        await initLogoutStage();

        var academicRecordHeld = false;
        final release = Completer<void>();
        final stepCalls = <LogoutStep, int>{};
        Future<void> gate(LogoutStep step) async {
          stepCalls[step] = (stepCalls[step] ?? 0) + 1;
          if (step == LogoutStep.academicRecord) {
            academicRecordHeld = true;
            await release.future;
          }
        }

        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              name: 'my',
              builder: (context, state) => MyPage(logoutStepGate: gate),
            ),
            GoRoute(
              path: '/campus-card',
              name: 'campus-card',
              builder: (context, state) =>
                  const Scaffold(body: Text('校园卡一卡通页')),
            ),
            GoRoute(
              path: '/portal',
              name: 'external-webview',
              builder: (context, state) => const Scaffold(body: Text('教务系统门户')),
            ),
          ],
        );
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        // 在同一位置连点两次；第一次打开弹层后，第二次可能命中遮罩。
        final logout = find.byKey(const Key('my_logout'));
        final position = tester.getCenter(logout);
        await tester.tap(logout);
        await tester.tapAt(position);
        await tester.pumpAndSettle();
        expect(find.text('返回'), findsOneWidget);
        expect(find.byType(CampusDialog), findsOneWidget);
        expect(find.widgetWithText(CampusButton, '退出登录'), findsOneWidget);

        await tester.tap(find.widgetWithText(CampusButton, '退出登录'));
        await _settleLogout(tester, until: () => academicRecordHeld);

        // 登出进行中：再点登出按钮不弹二次确认、不跑第二遍登出。
        await tester.tap(find.byKey(const Key('my_logout')));
        await tester.pumpAndSettle();
        expect(find.text('返回'), findsNothing);

        // 登出进行中：两行点按不弹登录、不开弹层、不导航。
        await tester.tap(find.text('一卡通'));
        await tester.pumpAndSettle();
        expect(find.text('登录一卡通'), findsNothing);
        expect(find.byKey(const Key('my_sheet_cas_open')), findsNothing);
        expect(find.text('校园卡一卡通页', skipOffstage: false), findsNothing);

        await tester.tap(find.text('教务系统'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('my_sheet_academic_open')), findsNothing);
        expect(find.text('教务系统门户', skipOffstage: false), findsNothing);

        release.complete();
        await _settleLogout(tester, until: _logoutFullyDone);

        // 每步效果恰好执行一次：重复交互没有造成第二遍登出（epoch 不叠到 2）。
        expect(stepCalls[LogoutStep.casRecord], 1);
        expect(stepCalls[LogoutStep.academicRecord], 1);
        expect(stepCalls[LogoutStep.casSession], 1);
        expect(stepCalls[LogoutStep.academicSession], 1);
        final store = AuthRecoveryStateStore.instance.debugSnapshot;
        expect(store.recordFor(AuthRecoveryDomain.cas).epoch, 1);
        expect(store.recordFor(AuthRecoveryDomain.academic).epoch, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a failed logout step is reported honestly with retry while later steps '
      'still run',
      (tester) async {
        await initLogoutStage();

        var failAcademicRecord = true;
        final stepCalls = <LogoutStep, int>{};
        Future<void> gate(LogoutStep step) async {
          stepCalls[step] = (stepCalls[step] ?? 0) + 1;
          if (step == LogoutStep.academicRecord && failAcademicRecord) {
            throw Exception('模拟登出步骤失败');
          }
        }

        await tester.pumpWidget(
          MaterialApp(home: MyPage(logoutStepGate: gate)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('my_logout')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(CampusButton, '退出登录'));
        await _settleLogout(
          tester,
          until: () => find.textContaining('退出登录未完全完成').evaluate().isNotEmpty,
        );
        // SnackBar 入场动画未结束时其动作按钮仍在屏外，直接 tap 会 miss；
        // 先推进动画到落位再点「重试」。
        await tester.pump(const Duration(milliseconds: 400));

        // 失败绝不静默当作成功：如实提示「未完全完成」+ 可重试动作。
        expect(find.textContaining('退出登录未完全完成'), findsOneWidget);
        expect(find.text('重试'), findsOneWidget);

        // 后续步骤仍 best-effort 走完：教务域记账失败，但两域会话照常撤销。
        final store = AuthRecoveryStateStore.instance.debugSnapshot;
        expect(store.recordFor(AuthRecoveryDomain.cas).revoked, isTrue);
        expect(store.recordFor(AuthRecoveryDomain.academic).revoked, isFalse);
        expect(UnifiedAuthService.instance.isLoggedIn, isFalse);
        expect(ZhengfangAuth.instance.isLoggedIn, isFalse);

        // 重试把失败的那步补上。
        failAcademicRecord = false;
        await tester.tap(find.text('重试'));
        await _settleLogout(
          tester,
          until: () => AuthRecoveryStateStore.instance.debugSnapshot
              .recordFor(AuthRecoveryDomain.academic)
              .revoked,
        );
        await tester.pumpAndSettle();

        // 重试成功后不再留着「未完全完成」的旧提示。
        expect(find.textContaining('退出登录未完全完成'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a newer login landing mid-logout is preserved instead of revoked',
      (tester) async {
        await initLogoutStage();

        var academicRecordHeld = false;
        final release = Completer<void>();
        final stepCalls = <LogoutStep, int>{};
        Future<void> gate(LogoutStep step) async {
          stepCalls[step] = (stepCalls[step] ?? 0) + 1;
          if (step == LogoutStep.academicRecord) {
            academicRecordHeld = true;
            await release.future;
          }
        }

        await tester.pumpWidget(
          MaterialApp(home: MyPage(logoutStepGate: gate)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('my_logout')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(CampusButton, '退出登录'));
        await _settleLogout(tester, until: () => academicRecordHeld);

        // 登出等待期间落成一次「同账号新登录」：内存身份与 revision 不变，
        // 只有持久 epoch 前进——这正是只看 revision 会误杀的情形。
        final epochBefore = await AuthSessionPersistence.instance.readEpoch(
          CredentialSessionDomain.unified,
        );
        final commitResult = await AuthSessionPersistence.instance.commit(
          CredentialSessionDomain.unified,
          account: '2025001',
          expectedEpoch: epochBefore,
        );
        expect(commitResult, isNotNull);

        release.complete();
        // 等待条件覆盖下方全部断言：提示已出现 + 教务域撤销真正走完。
        await _settleLogout(
          tester,
          until: () =>
              find.textContaining('已保留新会话').evaluate().isNotEmpty &&
              !ZhengfangAuth.instance.isLoggedIn &&
              stepCalls[LogoutStep.academicSession] == 1,
        );

        // 新登录被保留：统一认证会话没被误撤销；教务域照常撤销。
        expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
        expect(ZhengfangAuth.instance.isLoggedIn, isFalse);
        expect(stepCalls[LogoutStep.casSession] ?? 0, 0); // 闸门前即判定变化 → 未进闸门
        expect(stepCalls[LogoutStep.academicSession], 1);
        expect(find.textContaining('已保留新会话'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a newer login landing while the revoke gate is held is preserved '
      '(identity is re-checked after the gate await)',
      (tester) async {
        await initLogoutStage();

        var casSessionHeld = false;
        final release = Completer<void>();
        final stepCalls = <LogoutStep, int>{};
        Future<void> gate(LogoutStep step) async {
          stepCalls[step] = (stepCalls[step] ?? 0) + 1;
          if (step == LogoutStep.casSession) {
            casSessionHeld = true;
            await release.future;
          }
        }

        await tester.pumpWidget(
          MaterialApp(home: MyPage(logoutStepGate: gate)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('my_logout')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(CampusButton, '退出登录'));
        await _settleLogout(tester, until: () => casSessionHeld);

        // 统一认证撤销已经过「闸门之前」的复核、正卡在闸门里；此刻落成一次
        // 同账号新登录（只有持久 epoch 前进，内存 revision/身份不变）。若只在
        // 闸门之前复核，放行后会无条件撤销这个新会话——必须被保留。
        final epochBefore = await AuthSessionPersistence.instance.readEpoch(
          CredentialSessionDomain.unified,
        );
        final commitResult = await AuthSessionPersistence.instance.commit(
          CredentialSessionDomain.unified,
          account: '2025001',
          expectedEpoch: epochBefore,
        );
        expect(commitResult, isNotNull);

        release.complete();
        // 等待条件覆盖下方全部断言：提示已出现 + 教务域撤销真正走完。
        await _settleLogout(
          tester,
          until: () =>
              find.textContaining('已保留新会话').evaluate().isNotEmpty &&
              !ZhengfangAuth.instance.isLoggedIn &&
              stepCalls[LogoutStep.academicSession] == 1,
        );

        // 闸门之后的复核拦住了旧退出：新登录被保留，教务域照常撤销。
        expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
        expect(ZhengfangAuth.instance.isLoggedIn, isFalse);
        expect(stepCalls[LogoutStep.casSession], 1); // 进了闸门但复核后跳过效果
        expect(stepCalls[LogoutStep.academicSession], 1);
        expect(find.textContaining('已保留新会话'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'dispose while the revoke gate is held still completes both domain '
      'revocations after the gate is released',
      (tester) async {
        await initLogoutStage();

        var casSessionHeld = false;
        final release = Completer<void>();
        final stepCalls = <LogoutStep, int>{};
        Future<void> gate(LogoutStep step) async {
          stepCalls[step] = (stepCalls[step] ?? 0) + 1;
          if (step == LogoutStep.casSession) {
            casSessionHeld = true;
            await release.future;
          }
        }

        await tester.pumpWidget(
          MaterialApp(home: MyPage(logoutStepGate: gate)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('my_logout')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(CampusButton, '退出登录'));
        await _settleLogout(tester, until: () => casSessionHeld);

        // 已确认的持久撤销进行到会话撤销一半（正卡在统一认证撤销闸门）时销毁页面。
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        release.complete();
        await _settleLogout(tester, until: _logoutFullyDone);

        // 撤销效果与 mounted 无关：两域都撤销，绝不允许停在半套登出。
        final store = AuthRecoveryStateStore.instance.debugSnapshot;
        expect(store.recordFor(AuthRecoveryDomain.cas).revoked, isTrue);
        expect(store.recordFor(AuthRecoveryDomain.academic).revoked, isTrue);
        expect(UnifiedAuthService.instance.isLoggedIn, isFalse);
        expect(ZhengfangAuth.instance.isLoggedIn, isFalse);
        expect(stepCalls[LogoutStep.casSession], 1);
        expect(stepCalls[LogoutStep.academicSession], 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
