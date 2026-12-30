import 'dart:async';

import 'package:prism_ui/campus.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/academic_web_entry_preparer.dart';
import 'package:jxu_campus_hub/core/auth/academic_cas_sso_adapter.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/maintenance_window.dart';
import 'package:jxu_campus_hub/core/network/webview_direct_route.dart';
import 'package:jxu_campus_hub/shared/widgets/app_error_view.dart';
import 'package:jxu_campus_hub/shared/widgets/login_widget.dart';
import 'package:jxu_campus_hub/shared/widgets/auth_required_view.dart';
import 'package:jxu_campus_hub/shared/widgets/webview_page.dart';
import 'package:jxu_campus_hub/shared/widgets/academic_evaluation_page.dart';
import 'package:jxu_campus_hub/shared/widgets/academic_web_entry_page.dart';

import '../../helpers/test_setup.dart';

import 'package:jxu_campus_hub/core/network/webvpn_compat.dart';

import '../../helpers/fake_inappwebview.dart';

const _directUrl =
    'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=xs';

// ── fake InAppWebView 平台（同 webview_main_frame_failure_test 结构）─────────

PlatformInAppWebViewWidgetCreationParams _boundParams(WidgetTester tester) =>
    boundInAppWebViewParams(tester);

InAppWebViewController _testController() {
  return InAppWebViewController.fromPlatformCreationParams(
    params: const PlatformInAppWebViewControllerCreationParams(
      id: 'academic-web-entry-controller',
    ),
  );
}

// ── fake 准备器 ──────────────────────────────────────────────────────────────

class _FakePreparer extends AcademicWebEntryPreparer {
  _FakePreparer(this.steps);

  final List<Future<AcademicWebEntryResult> Function()> steps;
  final List<CancelToken?> tokens = <CancelToken?>[];
  void Function()? onPrepare;
  int calls = 0;
  final selectedProxy = <bool>[];

  @override
  Future<AcademicWebEntryResult> prepare({
    bool useWebVpn = false,
    String jsdm = 'xs',
    CancelToken? cancelToken,
    Duration totalBudget = AcademicWebEntryPreparer.defaultTotalBudget,
  }) {
    onPrepare?.call();
    selectedProxy.add(useWebVpn);
    tokens.add(cancelToken);
    final index = calls < steps.length ? calls : steps.length - 1;
    calls++;
    return steps[index]();
  }
}

AcademicWebEntryReady _ready(
  String url, {
  Map<String, String> headers = const <String, String>{},
  ZhengfangMode mode = ZhengfangMode.direct,
}) {
  return AcademicWebEntryReady(url: url, headers: headers, selectedMode: mode);
}

class _FakeProxyBackend implements WebViewProxyBackend {
  _FakeProxyBackend({this.supported = true, List<String>? log})
    : log = log ?? <String>[];

  final bool supported;
  final List<String> log;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<void> setDirect() async => log.add('set');

  @override
  Future<void> clear() async => log.add('clear');
}

// ── driver ───────────────────────────────────────────────────────────────────

Future<void> _pumpPage(
  WidgetTester tester, {
  required _FakePreparer preparer,
  WebViewDirectRoute? webViewDirectRoute,
  bool autoPromptLogin = false,
  Future<bool> Function(BuildContext context)? unifiedLoginPrompt,
  Future<bool> Function(BuildContext context)? academicLoginPrompt,
  Key? key,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AcademicWebEntryPage(
        key: key,
        title: '教务系统',
        preparer: preparer,
        // 默认注入「Dart 已走代理」的 fake，避免未 mock 的真实平台通道在 fake
        // async 下悬挂；直连覆盖行为由专用 group 覆盖。
        webViewDirectRoute:
            webViewDirectRoute ??
            WebViewDirectRoute(
              backend: _FakeProxyBackend(),
              isDartRouteDirect: () async => false,
            ),
        autoPromptLogin: autoPromptLogin,
        unifiedLoginPrompt: unifiedLoginPrompt,
        academicLoginPrompt: academicLoginPrompt,
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<({_FakePreparer preparer, GlobalKey<AcademicWebEntryPageState> key})>
_bootReady(WidgetTester tester) async {
  final preparer = _FakePreparer([() async => _ready(_directUrl)]);
  final key = GlobalKey<AcademicWebEntryPageState>();
  await _pumpPage(tester, preparer: preparer, key: key);
  expect(find.byType(WebViewPage), findsOneWidget);
  return (preparer: preparer, key: key);
}

void _emitError(
  WidgetTester tester, {
  String url = _directUrl,
  String? method = 'GET',
  bool? isForMainFrame = true,
  WebResourceErrorType? type,
}) {
  final onReceivedError = _boundParams(tester).onReceivedError;
  expect(onReceivedError, isNotNull);
  onReceivedError!(
    _testController(),
    WebResourceRequest(
      url: WebUri(url),
      method: method,
      isForMainFrame: isForMainFrame,
    ),
    WebResourceError(
      description: 'connection dropped',
      type: type ?? WebResourceErrorType.CANNOT_CONNECT_TO_HOST,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    InAppWebViewPlatform.instance = FakeInAppWebViewPlatform(
      cookieMode: FakeCookieManagerMode.acceptOnly,
      withController: true,
    );
  });

  setUp(() async {
    await resetTestEnvironment();
    debugMaintenanceNowOverride = () => DateTime(2026, 11, 15, 10, 0);
  });

  tearDown(() {
    debugMaintenanceNowOverride = null;
  });

  for (final result in [
    const AcademicWebEntryNeedsUnifiedLogin(),
    const AcademicWebEntryUnavailable('统一认证连接超时'),
  ]) {
    testWidgets('${result.runtimeType}：直连按钮直接打开学号密码表单', (tester) async {
      await _pumpPage(tester, preparer: _FakePreparer([() async => result]));
      await tester.tap(find.text('使用学号密码直连教务'));
      await tester.pump();
      expect(
        tester.widget<LoginWidget>(find.byType(LoginWidget)).initialLegacyMode,
        isTrue,
      );
    });
  }

  group('WebView 直连覆盖', () {
    testWidgets('先于准备 / 载入取得租约，页面销毁时释放', (tester) async {
      final log = <String>[];
      final backend = _FakeProxyBackend(log: log);
      final route = WebViewDirectRoute(
        backend: backend,
        isDartRouteDirect: () async => true,
      );
      final preparer = _FakePreparer([() async => _ready(_directUrl)])
        ..onPrepare = () => log.add('prepare');

      await _pumpPage(tester, preparer: preparer, webViewDirectRoute: route);
      expect(find.byType(WebViewPage), findsOneWidget);
      expect(log, ['set', 'prepare'], reason: '覆盖必须先于 Cookie 同步 / 首次载入');
      expect(route.debugApplied, isTrue);

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await _settle(tester);
      expect(log, ['set', 'prepare', 'clear']);
      expect(route.debugApplied, isFalse);
      expect(route.debugLeaseCount, 0);
    });

    testWidgets('Dart 已走代理：不覆盖、不提示', (tester) async {
      final log = <String>[];
      final route = WebViewDirectRoute(
        backend: _FakeProxyBackend(log: log),
        isDartRouteDirect: () async => false,
      );
      final preparer = _FakePreparer([() async => _ready(_directUrl)]);

      await _pumpPage(tester, preparer: preparer, webViewDirectRoute: route);
      expect(find.byType(WebViewPage), findsOneWidget);
      expect(log, isEmpty);
      expect(find.textContaining('无法让网页绕过系统代理'), findsNothing);
    });

    testWidgets('不支持覆盖：不阻塞入口，就绪后给一次非阻塞提示', (tester) async {
      final log = <String>[];
      final route = WebViewDirectRoute(
        backend: _FakeProxyBackend(supported: false, log: log),
        isDartRouteDirect: () async => true,
      );
      final preparer = _FakePreparer([() async => _ready(_directUrl)]);

      await _pumpPage(tester, preparer: preparer, webViewDirectRoute: route);
      await tester.pump();
      expect(find.byType(WebViewPage), findsOneWidget);
      expect(find.textContaining('无法让网页绕过系统代理'), findsOneWidget);
      expect(log, isEmpty);

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await _settle(tester);
      expect(log, isEmpty, reason: '未生效的覆盖不得 clear');
      expect(route.debugLeaseCount, 0);
    });
  });

  testWidgets('Ready 用 result.url + result.headers 载入 WebView', (tester) async {
    final preparer = _FakePreparer([
      () async => _ready(_directUrl, headers: {'Cookie': 'JSESSIONID=fixture'}),
    ]);
    await _pumpPage(tester, preparer: preparer);

    final request = _boundParams(tester).initialUrlRequest!;
    expect(request.url.toString(), _directUrl);
    expect(request.headers?['Cookie'], 'JSESSIONID=fixture');
    expect(preparer.calls, 1);
  });

  testWidgets('NeedsUnifiedLogin：自动弹统一认证弹窗，成功后重准备一次', (tester) async {
    var unifiedCalls = 0;
    var academicCalls = 0;
    final preparer = _FakePreparer([
      () async => const AcademicWebEntryNeedsUnifiedLogin(),
      () async => _ready(_directUrl),
    ]);
    await _pumpPage(
      tester,
      preparer: preparer,
      autoPromptLogin: true,
      unifiedLoginPrompt: (context) async {
        unifiedCalls++;
        return true;
      },
      academicLoginPrompt: (context) async {
        academicCalls++;
        return true;
      },
    );

    expect(unifiedCalls, 1);
    expect(academicCalls, 0, reason: '统一认证需求绝不能走教务登录');
    expect(preparer.calls, 2);
    final page = tester.widget<WebViewPage>(find.byType(WebViewPage));
    expect(page.url, _directUrl);
  });

  testWidgets('NeedsUnifiedLogin：不自动弹时停在原生认证视图', (tester) async {
    final preparer = _FakePreparer([
      () async => const AcademicWebEntryNeedsUnifiedLogin(),
    ]);
    await _pumpPage(tester, preparer: preparer);

    expect(find.byType(AuthRequiredView), findsOneWidget);
    expect(find.text('需要统一认证后继续'), findsOneWidget);
    expect(find.text('登录统一认证'), findsOneWidget);
    expect(find.byType(AppErrorView), findsNothing);
  });

  testWidgets('NeedsAcademicLogin：自动弹教务登录弹窗，成功后重准备一次', (tester) async {
    var unifiedCalls = 0;
    var academicCalls = 0;
    final preparer = _FakePreparer([
      () async => const AcademicWebEntryNeedsAcademicLogin(),
      () async => _ready(_directUrl),
    ]);
    await _pumpPage(
      tester,
      preparer: preparer,
      autoPromptLogin: true,
      unifiedLoginPrompt: (context) async {
        unifiedCalls++;
        return true;
      },
      academicLoginPrompt: (context) async {
        academicCalls++;
        return true;
      },
    );

    expect(academicCalls, 1);
    expect(unifiedCalls, 0);
    expect(preparer.calls, 2);
    expect(find.byType(WebViewPage), findsOneWidget);
  });

  testWidgets('NeedsAcademicLogin：不自动弹时停在教务认证视图', (tester) async {
    final preparer = _FakePreparer([
      () async => const AcademicWebEntryNeedsAcademicLogin(),
    ]);
    await _pumpPage(tester, preparer: preparer);

    expect(find.byType(AuthRequiredView), findsOneWidget);
    expect(find.text('需要登录后继续'), findsOneWidget);
    expect(find.text('登录教务系统'), findsOneWidget);
  });

  testWidgets('NeedsEvaluation：自动进入学生评教页并展示学校必填说明', (tester) async {
    final preparer = _FakePreparer([
      () async => AcademicWebEntryNeedsEvaluation(
        url:
            'https://jwzx.zjxu.edu.cn/jwglxt/xspjgl/xspj_cxXspjIndex.html'
            '?gnmkdm=index&layout=default',
        headers: const {'Referer': 'test'},
      ),
    ]);
    final key = GlobalKey<AcademicWebEntryPageState>();
    await _pumpPage(tester, preparer: preparer, key: key);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(find.byType(AcademicEvaluationPage), findsOneWidget);
    expect(find.textContaining('不是 App 故障'), findsOneWidget);
    expect(
      key.currentState!.debugStatus,
      AcademicEntryPageStatus.needsStudentEvaluation,
    );
    expect(find.byType(AppErrorView), findsNothing);
  });

  testWidgets('Unavailable：错误视图可重试，无自动 WebVPN 兜底', (tester) async {
    final preparer = _FakePreparer([
      () async => const AcademicWebEntryUnavailable('无法确认教务会话状态'),
      () async => _ready(_directUrl),
    ]);
    await _pumpPage(tester, preparer: preparer);

    expect(find.byType(AppErrorView), findsOneWidget);
    expect(find.text('无法确认教务会话状态'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await _settle(tester);
    expect(preparer.calls, 2);
    expect(find.byType(WebViewPage), findsOneWidget);

    // 主框架加载失败后直接显示错误页，不再切换或回退到 WebVPN。
    _emitError(tester);
    await _settle(tester);
    expect(preparer.calls, 2);
    expect(find.text('页面加载失败'), findsOneWidget);
  });

  testWidgets('Denied：错误视图无重试入口', (tester) async {
    final preparer = _FakePreparer([
      () async => const AcademicWebEntryDenied('非受信教务入口'),
    ]);
    await _pumpPage(tester, preparer: preparer);

    expect(find.byType(AppErrorView), findsOneWidget);
    expect(find.text('非受信教务入口'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('Stale：静默丢弃，不切成错误 / 登录视图', (tester) async {
    final preparer = _FakePreparer([
      () async => const AcademicWebEntryStale(
        AcademicWebEntryStaleReason.identityChanged,
      ),
    ]);
    await _pumpPage(tester, preparer: preparer);

    expect(preparer.calls, 1);
    expect(find.byType(AppErrorView), findsNothing);
    expect(find.byType(AuthRequiredView), findsNothing);
    expect(find.byType(CampusSpinner), findsOneWidget);
  });

  testWidgets('主框架失败后显示错误页而不回退 WebVPN（已移除 WebVPN 兜底）', (tester) async {
    final boot = await _bootReady(tester);
    expect(boot.preparer.calls, 1);

    _emitError(tester);
    await _settle(tester);

    expect(boot.preparer.calls, 1);
    expect(find.text('页面加载失败'), findsOneWidget);
    expect(find.byType(InAppWebView), findsNothing);
  });

  testWidgets('非主框架失败不触发错误页', (tester) async {
    final boot = await _bootReady(tester);
    _emitError(tester, isForMainFrame: false);
    await _settle(tester);
    expect(boot.preparer.calls, 1);
    expect(find.byType(InAppWebView), findsOneWidget);
    expect(find.text('页面加载失败'), findsNothing);
  });

  testWidgets('dispose 取消在途准备，且不再 setState', (tester) async {
    final completer = Completer<AcademicWebEntryResult>();
    final preparer = _FakePreparer([() => completer.future]);
    await tester.pumpWidget(
      MaterialApp(
        home: AcademicWebEntryPage(title: '教务系统', preparer: preparer),
      ),
    );
    await tester.pump();
    final token = preparer.tokens.single;
    expect(token, isNotNull);
    expect(token!.isCancelled, isFalse);

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    expect(token.isCancelled, isTrue);

    completer.complete(const AcademicWebEntryUnavailable('late'));
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  group('WebView 正向校验、有界恢复与路由不匹配', () {
    testWidgets('直连主框架切换至教务代理，随后代理导航放行', (tester) async {
      final url = WebVpnCompat.instance
          .buildProxyUrl(_directUrl)
          .replaceFirst('/jwglxt/', '//jwglxt/');
      final preparer = _FakePreparer([
        () async => _ready(_directUrl),
        () async => _ready(url, mode: ZhengfangMode.webVpn),
      ]);
      await _pumpPage(tester, preparer: preparer);
      Future<NavigationActionPolicy?> navigate(String url) =>
          _boundParams(tester).shouldOverrideUrlLoading!(
            _testController(),
            NavigationAction(
              request: URLRequest(url: WebUri(url)),
              isForMainFrame: true,
            ),
          );
      expect(await navigate(url), NavigationActionPolicy.CANCEL);
      await _settle(tester);
      expect(await navigate(url), NavigationActionPolicy.ALLOW);
      expect(
        await navigate('https://webvpn.zjxu.edu.cn/login'),
        NavigationActionPolicy.CANCEL,
      );
      await _settle(tester);
      expect(preparer.selectedProxy, [false, true]);
    });
    testWidgets('导航跳转到 WebVPN 代理时：先有界重准备 1 次，仍不匹配则如实报错', (tester) async {
      final preparer = _FakePreparer([
        () async => _ready(_directUrl),
        () async => _ready(_directUrl),
      ]);
      await _pumpPage(tester, preparer: preparer);
      expect(preparer.calls, 1);

      final shouldOverride = _boundParams(tester).shouldOverrideUrlLoading;
      expect(shouldOverride, isNotNull);

      final policy1 = await shouldOverride!(
        _testController(),
        NavigationAction(
          request: URLRequest(
            url: WebUri(
              'https://webvpn.zjxu.edu.cn/https/77726476706e69737468656265737421fa/jwglxt/',
            ),
          ),
          isForMainFrame: true,
        ),
      );
      expect(policy1, NavigationActionPolicy.CANCEL);
      await _settle(tester);
      expect(preparer.calls, 2);

      // 第二次仍被重定向到 WebVPN：有界恢复耗尽，如实提示直连路由不一致。
      final shouldOverride2 = _boundParams(tester).shouldOverrideUrlLoading;
      final policy2 = await shouldOverride2!(
        _testController(),
        NavigationAction(
          request: URLRequest(
            url: WebUri(
              'https://webvpn.zjxu.edu.cn/https/77726476706e69737468656265737421fa/jwglxt/',
            ),
          ),
          isForMainFrame: true,
        ),
      );
      expect(policy2, NavigationActionPolicy.CANCEL);
      await _settle(tester);
      expect(preparer.calls, 2);
      expect(find.byType(AppErrorView), findsOneWidget);
      expect(find.textContaining('直连路由不一致'), findsOneWidget);
    });

    testWidgets('正方登录回跳后在 WebView 内走一次 CAS，再次回跳显示登录引导', (tester) async {
      final auth = UnifiedAuthService.instance;
      auth.debugSyncCookiesToWebViewForUrlOverride = (url) async {
        expect(url, AcademicCasSsoAdapter.entryUri.toString());
      };
      addTearDown(() => auth.debugSyncCookiesToWebViewForUrlOverride = null);
      final preparer = _FakePreparer([
        () async => _ready(_directUrl),
        () async => _ready(_directUrl),
      ]);
      await _pumpPage(tester, preparer: preparer);

      final policy1 = await _boundParams(tester).shouldOverrideUrlLoading!(
        _testController(),
        NavigationAction(
          request: URLRequest(
            url: WebUri(
              'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/login_slogin.html',
            ),
          ),
          isForMainFrame: true,
        ),
      );
      expect(policy1, NavigationActionPolicy.CANCEL);
      await _settle(tester);
      expect(
        tester.widget<WebViewPage>(find.byType(WebViewPage)).url,
        AcademicCasSsoAdapter.entryUri.toString(),
      );
      expect(preparer.calls, 1);

      final policy2 = await _boundParams(tester).shouldOverrideUrlLoading!(
        _testController(),
        NavigationAction(
          request: URLRequest(
            url: WebUri(
              'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/login_slogin.html',
            ),
          ),
          isForMainFrame: true,
        ),
      );
      expect(policy2, NavigationActionPolicy.CANCEL);
      await _settle(tester);
      expect(preparer.calls, 1);
      expect(find.byType(AuthRequiredView), findsOneWidget);
    });

    testWidgets('已认证业务页 onLoadStop 落地后确认正向证据并揭开遮罩', (tester) async {
      final boot = await _bootReady(tester);
      final state = tester.state<AcademicWebEntryPageState>(
        find.byType(AcademicWebEntryPage),
      );
      expect(state.debugWebViewPositiveConfirmed, isFalse);

      final loadStop = _boundParams(tester).onLoadStop;
      expect(loadStop, isNotNull);
      loadStop!(
        _testController(),
        WebUri(
          'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=xs',
        ),
      );
      await _settle(tester);

      expect(boot.preparer.calls, 1);
      expect(state.debugWebViewPositiveConfirmed, isTrue);
    });
  });
}
