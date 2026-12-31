import 'dart:async';
import 'dart:io' as io;

import 'package:dio/dio.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as iaw;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jxu_campus_hub/core/auth/academic_cas_sso_adapter.dart';
import 'package:jxu_campus_hub/core/auth/academic_web_entry_preparer.dart';
import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/auth/auth_session_persistence.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';
import 'package:jxu_campus_hub/core/network/dio_client.dart';
import 'package:jxu_campus_hub/core/network/network_settings.dart';
import 'package:jxu_campus_hub/core/network/proxy_mode.dart';

import '../../helpers/mock_http_client_adapter.dart';

/// 最小 WebView 平台替身：只接管 CookieManager，让严格同步路径可被单测。
class _FakeInAppWebViewPlatform extends iaw.InAppWebViewPlatform {
  _FakeInAppWebViewPlatform()
    : cookieManager = _FakePlatformCookieManager(
        const iaw.PlatformCookieManagerCreationParams(),
      );

  final _FakePlatformCookieManager cookieManager;

  @override
  iaw.PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    iaw.PlatformInAppWebViewWidgetCreationParams params,
  ) {
    throw UnimplementedError('本测试不使用 WebView 控件');
  }

  @override
  iaw.PlatformCookieManager createPlatformCookieManager(
    iaw.PlatformCookieManagerCreationParams params,
  ) {
    return cookieManager;
  }
}

class _FakePlatformCookieManager extends iaw.PlatformCookieManager {
  _FakePlatformCookieManager(super.params) : super.implementation();

  final Map<String, Map<String, String>> _byHost = {};
  bool throwOnSet = false;
  bool throwOnDelete = false;
  bool throwOnGet = false;
  bool corruptOnGet = false;
  int setCalls = 0;

  void reset() {
    _byHost.clear();
    throwOnSet = false;
    throwOnDelete = false;
    throwOnGet = false;
    corruptOnGet = false;
    setCalls = 0;
  }

  @override
  Future<bool> setCookie({
    required iaw.WebUri url,
    required String name,
    required String value,
    String path = '/',
    String? domain,
    int? expiresDate,
    int? maxAge,
    bool? isSecure,
    bool? isHttpOnly,
    iaw.HTTPCookieSameSitePolicy? sameSite,
    @Deprecated('Use webViewController instead')
    iaw.PlatformInAppWebViewController? iosBelow11WebViewController,
    iaw.PlatformInAppWebViewController? webViewController,
  }) async {
    setCalls++;
    if (throwOnSet) throw StateError('setCookie failed');
    (_byHost[url.host] ??= <String, String>{})[name] = value;
    return true;
  }

  @override
  Future<List<iaw.Cookie>> getCookies({
    required iaw.WebUri url,
    @Deprecated('Use webViewController instead')
    iaw.PlatformInAppWebViewController? iosBelow11WebViewController,
    iaw.PlatformInAppWebViewController? webViewController,
  }) async {
    if (throwOnGet) throw StateError('getCookies failed');
    final map = _byHost[url.host] ?? const <String, String>{};
    return map.entries
        .map(
          (entry) => iaw.Cookie(
            name: entry.key,
            value: corruptOnGet ? 'corrupted' : entry.value,
            domain: url.host,
            path: '/',
          ),
        )
        .toList();
  }

  @override
  Future<bool> deleteCookie({
    required iaw.WebUri url,
    required String name,
    String path = '/',
    String? domain,
    @Deprecated('Use webViewController instead')
    iaw.PlatformInAppWebViewController? iosBelow11WebViewController,
    iaw.PlatformInAppWebViewController? webViewController,
  }) async {
    if (throwOnDelete) throw StateError('deleteCookie failed');
    _byHost[url.host]?.remove(name);
    return true;
  }
}

Future<void> _seedJar(String origin, String name, String value) async {
  await DioClient.instance.ensureInitialized();
  final uri = Uri.parse(origin);
  await DioClient.instance.zhengfangCookieJar.saveFromResponse(uri, [
    io.Cookie(name, value)
      ..domain = uri.host
      ..path = '/',
  ]);
}

const _trustedXs =
    'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=xs';

/// 严格命中 [looksLikeZhengfangLoginHtml] 的正方登录页 fixture。
const _zhengfangLoginHtml =
    '<html><form action="/jwglxt/xtgl/login_slogin.html">'
    '<input id="yhm" name="yhm" />'
    '<input id="mm" name="mm" />'
    '</form></html>';

/// 默认成功适配器：所有网络 / Cookie 副作用都被窄接口替身接管。
AcademicWebEntryPreparer _preparer({
  AcademicSessionProber? academicSessionProber,
  AcademicCookieSyncer? cookieSyncer,
  AcademicHeaderBuilder? headerBuilder,
  AcademicCasSsoEstablisher? casSsoEstablisher,
}) {
  return AcademicWebEntryPreparer(
    academicSessionProber:
        academicSessionProber ??
        (_, _, _) async => AcademicEntrySessionStatus.authenticated,
    cookieSyncer: cookieSyncer ?? (_, _) async {},
    headerBuilder: headerBuilder ?? (_, _) async => const {'Referer': 'test'},
    casSsoEstablisher:
        casSsoEstablisher ??
        (_) async => const AcademicCasSsoFailure(
          'CAS expired',
          kind: AuthFailureKind.casSessionExpired,
        ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeInAppWebViewPlatform webViewPlatform;

  setUpAll(() {
    webViewPlatform = _FakeInAppWebViewPlatform();
    iaw.InAppWebViewPlatform.instance = webViewPlatform;
  });

  setUp(() async {
    webViewPlatform.cookieManager.reset();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    NetworkSettings.instance.debugReset();
    UnifiedAuthService.instance.debugReset();
    ZhengfangAuth.instance.debugReset();
    DioClient.instance.debugReset();
    DioClient.instance.debugUseMemoryCookieStorage = true;
    DioClient.instance.debugCookieDirectoryPathProvider = (folderName) async {
      final dir = await io.Directory.systemTemp.createTemp(
        'academic_entry_test_',
      );
      return '${dir.path}/$folderName/';
    };
  });

  tearDown(() {
    UnifiedAuthService.instance.debugReset();
    ZhengfangAuth.instance.debugReset();
    DioClient.instance.debugReset();
    NetworkSettings.instance.debugReset();
  });

  group('受信入口校验', () {
    test('只允许受信 origin / path / jsdm 白名单', () {
      expect(AcademicWebEntryPreparer.isTrustedEntryUrl(_trustedXs), isTrue);
      expect(
        AcademicWebEntryPreparer.isTrustedEntryUrl(
          'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=query',
        ),
        isTrue,
      );

      // 异 origin / 协议 / path。
      expect(
        AcademicWebEntryPreparer.isTrustedEntryUrl(
          'https://evil.example.com/jwglxt/xtgl/index_initMenu.html?jsdm=xs',
        ),
        isFalse,
      );
      expect(
        AcademicWebEntryPreparer.isTrustedEntryUrl(
          'http://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=xs',
        ),
        isFalse,
      );
      expect(
        AcademicWebEntryPreparer.isTrustedEntryUrl(
          'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/login_slogin.html?jsdm=xs',
        ),
        isFalse,
      );
      expect(
        AcademicWebEntryPreparer.isTrustedEntryUrl(
          'https://jwzx.zjxu.edu.cn:8443/jwglxt/xtgl/index_initMenu.html?jsdm=xs',
        ),
        isFalse,
      );

      // 越权 query / ticket / 缺 jsdm。
      expect(
        AcademicWebEntryPreparer.isTrustedEntryUrl(
          'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html'
          '?jsdm=xs&ticket=ST-1',
        ),
        isFalse,
      );
      expect(
        AcademicWebEntryPreparer.isTrustedEntryUrl(
          'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=admin',
        ),
        isFalse,
      );
      expect(
        AcademicWebEntryPreparer.isTrustedEntryUrl(
          'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html',
        ),
        isFalse,
      );
      expect(
        AcademicWebEntryPreparer.isTrustedEntryUrl(
          'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=xs#x',
        ),
        isFalse,
      );
    });

    test('非法 jsdm 直接拒绝，不发起任何网络判定', () async {
      var proberCalled = false;
      final result = await _preparer(
        academicSessionProber: (_, _, _) async {
          proberCalled = true;
          return AcademicEntrySessionStatus.authenticated;
        },
      ).prepare(jsdm: 'admin');

      expect(result, isA<AcademicWebEntryDenied>());
      expect(proberCalled, isFalse);
    });

    test('trustedEntryUrl 只为白名单值返回受信 URL', () {
      expect(AcademicWebEntryPreparer.trustedEntryUrl(jsdm: 'xs'), _trustedXs);
      expect(
        AcademicWebEntryPreparer.trustedEntryUrl(jsdm: 'QUERY'),
        'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html?jsdm=query',
      );
      expect(AcademicWebEntryPreparer.trustedEntryUrl(jsdm: 'admin'), isNull);
    });
  });

  group('直连与 CAS 静默换票建立教务会话', () {
    for (final loggedIn in [false, true]) {
      test('直连入口 307 改道，CAS 登录状态 $loggedIn', () async {
        ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
        UnifiedAuthService.instance.debugSetSession(
          active: loggedIn,
          account: loggedIn ? 'U' : null,
        );
        final modes = <ZhengfangMode>[];
        final result = await AcademicWebEntryPreparer(
          academicSessionProber: (mode, url, _) async {
            modes.add(mode);
            if (mode == ZhengfangMode.webVpn) {
              return AcademicEntrySessionStatus.authenticated;
            }
            return classifyAcademicEntryResponse(
              requestUri: Uri.parse(url),
              status: 307,
              location: 'https://webvpn.zjxu.edu.cn/login',
              html: '',
            );
          },
          webVpnSsoEstablisher: (_) async => const AcademicCasSsoSuccess(
            studentId: 'A',
            receipt: SessionCommitResult(account: 'A', epoch: 1),
            selectedMode: ZhengfangMode.webVpn,
          ),
          cookieSyncer: (mode, _) async => expect(mode, ZhengfangMode.webVpn),
          headerBuilder: (_, _) async => {},
        ).prepare();
        if (loggedIn) {
          expect(modes, [ZhengfangMode.direct, ZhengfangMode.webVpn]);
          expect(
            (result as AcademicWebEntryReady).selectedMode,
            ZhengfangMode.webVpn,
          );
          expect(Uri.parse(result.url).host, 'webvpn.zjxu.edu.cn');
        } else {
          expect(modes, [ZhengfangMode.direct]);
          expect(result, isA<AcademicWebEntryNeedsUnifiedLogin>());
        }
      });
    }
    test('直连探测通过后返回直连 Ready', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');

      final modes = <ZhengfangMode>[];
      final urls = <String>[];
      final result = await _preparer(
        academicSessionProber: (mode, url, _) async {
          expect(mode, ZhengfangMode.direct);
          expect(url, _trustedXs);
          return AcademicEntrySessionStatus.authenticated;
        },
        cookieSyncer: (mode, _) async => modes.add(mode),
        headerBuilder: (mode, url) async {
          urls.add(url);
          return const {'Referer': 'direct'};
        },
      ).prepare();

      final ready = result as AcademicWebEntryReady;
      expect(ready.selectedMode, ZhengfangMode.direct);
      expect(ready.url, _trustedXs);
      expect(ready.headers['Referer'], 'direct');
      expect(modes, [ZhengfangMode.direct]);
      expect(urls, [_trustedXs]);
    });

    test('直连探测到强制学生评教 -> NeedsEvaluation，并同步评教页请求头', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');

      final modes = <ZhengfangMode>[];
      final urls = <String>[];
      final result = await _preparer(
        academicSessionProber: (mode, url, _) async {
          expect(mode, ZhengfangMode.direct);
          expect(url, _trustedXs);
          return AcademicEntrySessionStatus.studentEvaluationRequired;
        },
        cookieSyncer: (mode, _) async => modes.add(mode),
        headerBuilder: (mode, url) async {
          urls.add(url);
          return const {'Referer': 'eval'};
        },
      ).prepare();

      final evaluation = result as AcademicWebEntryNeedsEvaluation;
      expect(evaluation.selectedMode, ZhengfangMode.direct);
      expect(
        evaluation.url,
        'https://jwzx.zjxu.edu.cn/jwglxt/xspjgl/xspj_cxXspjIndex.html'
        '?gnmkdm=index&layout=default',
      );
      expect(evaluation.headers['Referer'], 'eval');
      expect(modes, [ZhengfangMode.direct]);
      expect(urls, [evaluation.url]);
      expect(ZhengfangAuth.instance.studentEvaluationRequired, isTrue);
    });

    test('教务会话缺失且 CAS 已登录：自动走 CAS SSO 换票后探测并就绪', () async {
      ZhengfangAuth.instance.debugSetSession(active: false, studentId: null);
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');

      var ssoCalls = 0;
      var probeCalls = 0;
      final result = await _preparer(
        casSsoEstablisher: (_) async {
          ssoCalls++;
          ZhengfangAuth.instance.debugSetSession(
            active: true,
            studentId: '2025000001',
            forceRevision: true,
          );
          return const AcademicCasSsoSuccess(
            studentId: '2025000001',
            receipt: SessionCommitResult(account: '2025000001', epoch: 1),
          );
        },
        academicSessionProber: (mode, url, _) async {
          probeCalls++;
          expect(mode, ZhengfangMode.direct);
          expect(url, _trustedXs);
          return AcademicEntrySessionStatus.authenticated;
        },
      ).prepare();

      expect(ssoCalls, 1);
      expect(probeCalls, 1);
      expect(result, isA<AcademicWebEntryReady>());
      expect((result as AcademicWebEntryReady).url, _trustedXs);
    });

    test('教务直连探测发现登录失效但 CAS 已登录：静默换票后复查并就绪', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');

      var ssoCalls = 0;
      var probeCalls = 0;
      final result = await _preparer(
        casSsoEstablisher: (_) async {
          ssoCalls++;
          ZhengfangAuth.instance.debugSetSession(
            active: true,
            studentId: 'A',
            forceRevision: true,
          );
          return const AcademicCasSsoSuccess(
            studentId: 'A',
            receipt: SessionCommitResult(account: 'A', epoch: 1),
          );
        },
        academicSessionProber: (_, _, _) async {
          probeCalls++;
          return probeCalls == 1
              ? AcademicEntrySessionStatus.academicLoginRequired
              : AcademicEntrySessionStatus.authenticated;
        },
      ).prepare();

      expect(ssoCalls, 1);
      expect(probeCalls, 2);
      expect(result, isA<AcademicWebEntryReady>());
    });
  });

  group('统一认证 / 教务登录判定', () {
    test('教务与统一认证均未登录 -> needsAcademicLogin，不联网', () async {
      ZhengfangAuth.instance.debugSetSession(active: false, studentId: null);
      UnifiedAuthService.instance.debugSetSession(active: false, account: null);

      var probeCalls = 0;
      var ssoCalls = 0;
      final result = await _preparer(
        casSsoEstablisher: (_) async {
          ssoCalls++;
          return const AcademicCasSsoFailure(
            'expired',
            kind: AuthFailureKind.casSessionExpired,
          );
        },
        academicSessionProber: (_, _, _) async {
          probeCalls++;
          return AcademicEntrySessionStatus.authenticated;
        },
      ).prepare();

      expect(result, isA<AcademicWebEntryNeedsAcademicLogin>());
      expect(probeCalls, 0);
      expect(ssoCalls, 0);
    });

    test('教务缺失且 CAS 已过期 -> needsUnifiedLogin', () async {
      ZhengfangAuth.instance.debugSetSession(active: false, studentId: null);
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');

      var probeCalls = 0;
      final result = await _preparer(
        casSsoEstablisher: (_) async => const AcademicCasSsoFailure(
          'CAS expired',
          kind: AuthFailureKind.casSessionExpired,
        ),
        academicSessionProber: (_, _, _) async {
          probeCalls++;
          return AcademicEntrySessionStatus.authenticated;
        },
      ).prepare();

      expect(result, isA<AcademicWebEntryNeedsUnifiedLogin>());
      expect(probeCalls, 0);
    });

    test('教务入口回跳登录页且无 CAS 会话 -> needsAcademicLogin，不登出', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      UnifiedAuthService.instance.debugSetSession(active: false, account: null);
      final result = await _preparer(
        academicSessionProber: (mode, url, _) async {
          expect(mode, ZhengfangMode.direct);
          expect(url, _trustedXs);
          return AcademicEntrySessionStatus.academicLoginRequired;
        },
      ).prepare();

      expect(result, isA<AcademicWebEntryNeedsAcademicLogin>());
      expect(ZhengfangAuth.instance.isLoggedIn, isTrue);
    });

    test('探测到统一认证登录 -> needsUnifiedLogin，不误判教务登录', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');
      final result = await _preparer(
        academicSessionProber: (_, _, _) async =>
            AcademicEntrySessionStatus.unifiedLoginRequired,
      ).prepare();

      expect(result, isA<AcademicWebEntryNeedsUnifiedLogin>());
    });
  });

  group('网络未知不判失效', () {
    test('直连探测 unknown -> unavailable 且保留教务会话', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      final result = await _preparer(
        academicSessionProber: (_, _, _) async =>
            AcademicEntrySessionStatus.unknown,
      ).prepare();

      expect(result, isA<AcademicWebEntryUnavailable>());
      expect(ZhengfangAuth.instance.isLoggedIn, isTrue);
      expect(ZhengfangAuth.instance.currentStudentId, 'A');
    });

    test('CAS SSO 换票遇到网络异常 -> unavailable，双方会话都不动', () async {
      ZhengfangAuth.instance.debugSetSession(active: false, studentId: null);
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');
      final result = await _preparer(
        casSsoEstablisher: (_) async => const AcademicCasSsoFailure(
          '连接失败',
          kind: AuthFailureKind.dnsOrConnectionFailed,
        ),
      ).prepare();

      expect(result, isA<AcademicWebEntryUnavailable>());
      expect(UnifiedAuthService.instance.isLoggedIn, isTrue);
    });
  });

  group('身份变化 / 取消 / 预算', () {
    test('CAS SSO 期间换号 -> stale(identityChanged)', () async {
      ZhengfangAuth.instance.debugSetSession(active: false, studentId: null);
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');

      final started = Completer<void>();
      final release = Completer<void>();
      final preparer = _preparer(
        casSsoEstablisher: (_) async {
          started.complete();
          await release.future;
          return const AcademicCasSsoSuccess(
            studentId: 'A',
            receipt: SessionCommitResult(account: 'A', epoch: 1),
          );
        },
      );

      final future = preparer.prepare();
      await started.future;
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U2');
      release.complete();

      final result = await future;
      expect(result, isA<AcademicWebEntryStale>());
      expect(
        (result as AcademicWebEntryStale).reason,
        AcademicWebEntryStaleReason.identityChanged,
      );
      expect(UnifiedAuthService.instance.currentAccount, 'U2');
    });

    test('探测等待期间统一认证换号 -> stale(identityChanged)', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');

      final started = Completer<void>();
      final release = Completer<void>();
      final preparer = _preparer(
        academicSessionProber: (_, _, _) async {
          started.complete();
          await release.future;
          return AcademicEntrySessionStatus.authenticated;
        },
      );

      final future = preparer.prepare();
      await started.future;
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U2');
      release.complete();

      final result = await future;
      expect(result, isA<AcademicWebEntryStale>());
      expect(
        (result as AcademicWebEntryStale).reason,
        AcademicWebEntryStaleReason.identityChanged,
      );
    });

    test('Cookie 同步 await 期间教务换号 -> stale(identityChanged)', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');

      final started = Completer<void>();
      final release = Completer<void>();
      bool? guardAfterChange;
      final preparer = _preparer(
        cookieSyncer: (_, guard) async {
          started.complete();
          await release.future;
          guardAfterChange = guard();
        },
      );

      final future = preparer.prepare();
      await started.future;
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'B');
      release.complete();

      final result = await future;
      expect(result, isA<AcademicWebEntryStale>());
      expect(
        (result as AcademicWebEntryStale).reason,
        AcademicWebEntryStaleReason.identityChanged,
      );
      expect(guardAfterChange, isFalse);
    });

    test('总预算到期真实取消传输，而不是只丢弃 Future', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      CancelToken? captured;
      final preparer = _preparer(
        academicSessionProber: (_, _, token) async {
          captured = token;
          await token.whenCancel;
          return AcademicEntrySessionStatus.unknown;
        },
      );

      final result = await preparer.prepare(
        totalBudget: const Duration(milliseconds: 50),
      );

      expect(result, isA<AcademicWebEntryStale>());
      expect(
        (result as AcademicWebEntryStale).reason,
        AcademicWebEntryStaleReason.cancelled,
      );
      expect(captured, isNotNull);
      expect(captured!.isCancelled, isTrue);
    });

    test('调用方取消 -> stale(cancelled) 且传输被取消', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      final cancelToken = CancelToken();
      final started = Completer<void>();
      CancelToken? captured;
      final preparer = _preparer(
        academicSessionProber: (_, _, token) async {
          captured = token;
          started.complete();
          await token.whenCancel;
          return AcademicEntrySessionStatus.unknown;
        },
      );

      final future = preparer.prepare(cancelToken: cancelToken);
      await started.future;
      cancelToken.cancel('user cancelled');

      final result = await future;
      expect(result, isA<AcademicWebEntryStale>());
      expect(
        (result as AcademicWebEntryStale).reason,
        AcademicWebEntryStaleReason.cancelled,
      );
      expect(captured!.isCancelled, isTrue);
    });
  });

  group('Cookie 同步守卫', () {
    test('Cookie 同步收到直连 mode 与身份守卫', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');
      ZhengfangMode? seenMode;
      bool? guardResult;
      final result = await _preparer(
        cookieSyncer: (mode, guard) async {
          seenMode = mode;
          guardResult = guard();
        },
      ).prepare();

      expect(result, isA<AcademicWebEntryReady>());
      expect(seenMode, ZhengfangMode.direct);
      expect(guardResult, isTrue);
    });
  });

  group('probeTrustedEntrySession（生产探测实现）', () {
    Future<MockHttpClientAdapter> prepareDirectAdapter() async {
      await DioClient.instance.ensureInitialized();
      final adapter = MockHttpClientAdapter();
      DioClient.instance.dio.httpClientAdapter = adapter;
      return adapter;
    }

    test('302 回跳正方登录入口 -> academicLoginRequired，且不登出会话', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '',
        statusCode: 302,
        headers: {
          'location': ['/jwglxt/xtgl/login_slogin.html'],
        },
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.academicLoginRequired);
      expect(ZhengfangAuth.instance.isLoggedIn, isTrue);
      expect(ZhengfangAuth.instance.currentStudentId, 'A');
    });

    test('302 跳转强制学生评教页 -> studentEvaluationRequired 并记录标记', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '',
        statusCode: 302,
        headers: {
          'location': [
            '/jwglxt/xspjgl/xspj_cxXspjIndex.html?gnmkdm=index&layout=default',
          ],
        },
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.studentEvaluationRequired);
      expect(ZhengfangAuth.instance.studentEvaluationRequired, isTrue);
      expect(
        ZhengfangAuth.instance.studentEvaluationUrl,
        contains('xspj_cxXspjIndex.html'),
      );
      expect(ZhengfangAuth.instance.isLoggedIn, isTrue);
    });

    test('200 正常学生菜单含评教链接 -> authenticated，不误判为评教拦截', () async {
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '<html><body><form id="requestMap">'
            '<input type="hidden" id="sessionUserKey" value="x" />'
            '<input type="hidden" id="gnmkdmKey" value="N105515" />'
            '</form>'
            '<a data-url="/kbcx/xskbcx_cxXskbcxIndex.html">学生课表查询</a>'
            '<a data-url="/xspjgl/xspj_cxXspjIndex.html">学生评教</a>'
            '</body></html>',
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.authenticated);
      expect(ZhengfangAuth.instance.studentEvaluationRequired, isFalse);
    });

    test('200 强制评教跳转页 -> studentEvaluationRequired', () async {
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '<html><body><form id="requestMap">'
            '<input type="hidden" id="sessionUserKey" value="x" />'
            '<input type="hidden" id="gnmkdmKey" value="N105515" />'
            '</form><script>window.location.href='
            '"/jwglxt/xspjgl/xspj_cxXspjIndex.html";</script></body></html>',
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.studentEvaluationRequired);
    });

    test('302 跳转受信 origin 的已认证教务页面 -> authenticated', () async {
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '',
        statusCode: 302,
        headers: {
          'location': ['/jwglxt/xtgl/index_initMenu.html?jsdm=xs'],
        },
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.authenticated);
    });

    // 合成 fixture，结构对齐 2026-09-30 直连设备实测的已登录学生菜单页
    // （200、标题「教学管理信息服务平台」、页面级 sessionUserKey + 学生菜单链接）。
    test('200 已登录学生菜单页（sessionUserKey + 学生菜单）-> authenticated', () async {
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '<html><head><title>教学管理信息服务平台</title></head><body>'
            '<input type="hidden" id="sessionUserKey" value="x"/>'
            '<a data-url="/kbcx/xskbcx_cxXskbcxIndex.html">'
            '学生课表查询</a><a href="#">退出</a></body></html>',
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.authenticated);
    });

    test('200 只有 sessionUserKey 而无学生菜单 -> unknown', () async {
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '<html><head><title>教学管理信息服务平台</title></head><body>'
            '<input type="hidden" id="sessionUserKey" value="x"/></body></html>',
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.unknown);
    });

    test('302 跳转跨域任意地址 -> unknownRedirect，绝不判就绪', () async {
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '',
        statusCode: 302,
        headers: {
          'location': ['https://evil.example.com/anything'],
        },
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.unknownRedirect);
    });

    test('302 跳转同源但不可识别路径 -> unknown', () async {
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '',
        statusCode: 302,
        headers: {
          'location': ['/some/random/page.html'],
        },
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.unknown);
    });

    test('302 回跳统一认证 CAS 登录页 -> unifiedLoginRequired', () async {
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '',
        statusCode: 302,
        headers: {
          'location': ['https://newca.zjxu.edu.cn/cas/login?service=x'],
        },
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.unifiedLoginRequired);
    });

    test('200 正方登录 HTML -> academicLoginRequired', () async {
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        _zhengfangLoginHtml,
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.academicLoginRequired);
    });

    test('200 带已认证签名 -> authenticated', () async {
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '<html><a href="/xtgl/index_initMenu.html?jsdm=xs">首页</a></html>',
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.authenticated);
    });

    test('200 无成功签名的任意页面 -> unknown（fail closed）', () async {
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        '<html>ok</html>',
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.unknown);
    });

    test('5xx 服务端错误 -> schoolBackendError', () async {
      final adapter = await prepareDirectAdapter();
      adapter.registerText(
        'GET',
        '/jwglxt/xtgl/index_initMenu.html',
        'oops',
        statusCode: 500,
      );

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.schoolBackendError);
    });

    test('传输异常 -> connectionFailed', () async {
      debugSystemProxyLookup = (_) => 'DIRECT';
      addTearDown(() => debugSystemProxyLookup = null);
      final adapter = await prepareDirectAdapter();
      adapter.register('GET', '/jwglxt/xtgl/index_initMenu.html', (
        options,
      ) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      });

      final result = await ZhengfangAuth.instance.probeTrustedEntrySession(
        mode: ZhengfangMode.direct,
        requestUrl: _trustedXs,
      );

      expect(result, AcademicEntrySessionStatus.connectionFailed);
    });
  });

  group('严格 Cookie 同步（fail closed，仅入口准备使用）', () {
    test('代理教务和 CAS 分别写入各自的 WebView 域', () async {
      await DioClient.instance.ensureInitialized();
      final gateway = Uri.https('webvpn.zjxu.edu.cn', '/');
      final cas = Uri.https('newca.zjxu.edu.cn', '/cas/login');
      final jar = DioClient.instance.unifiedAuthCookieJar;
      await jar.saveFromResponse(gateway, [
        io.Cookie('vpn', 'active')..path = '/',
      ]);
      await jar.saveFromResponse(cas, [
        io.Cookie('TGC', 'active')..path = '/cas',
      ]);
      await ZhengfangAuth.instance.syncCookiesToWebViewForMode(
        ZhengfangMode.webVpn,
        strict: true,
      );
      final hosts = webViewPlatform.cookieManager._byHost;
      expect(hosts[gateway.host], {'vpn': 'active'});
      expect(hosts[cas.host], {'TGC': 'active'});
    });
    test('严格同步成功：写入并校验通过，不抛错', () async {
      await _seedJar('https://jwzx.zjxu.edu.cn/', 'JSESSIONID', 'abc');

      await ZhengfangAuth.instance.syncCookiesToWebViewForMode(
        ZhengfangMode.direct,
        strict: true,
      );

      expect(webViewPlatform.cookieManager.setCalls, greaterThan(0));
    });

    test('严格同步：无任何 Cookie -> 抛错，不得判 Ready', () async {
      await expectLater(
        ZhengfangAuth.instance.syncCookiesToWebViewForMode(
          ZhengfangMode.direct,
          strict: true,
        ),
        throwsA(isA<AcademicCookieSyncException>()),
      );
    });

    test('严格同步：写失败 -> 抛错', () async {
      await _seedJar('https://jwzx.zjxu.edu.cn/', 'JSESSIONID', 'abc');
      webViewPlatform.cookieManager.throwOnSet = true;

      await expectLater(
        ZhengfangAuth.instance.syncCookiesToWebViewForMode(
          ZhengfangMode.direct,
          strict: true,
        ),
        throwsA(isA<AcademicCookieSyncException>()),
      );
    });

    test('严格同步：校验读失败 -> 抛错', () async {
      await _seedJar('https://jwzx.zjxu.edu.cn/', 'JSESSIONID', 'abc');
      webViewPlatform.cookieManager.throwOnGet = true;

      await expectLater(
        ZhengfangAuth.instance.syncCookiesToWebViewForMode(
          ZhengfangMode.direct,
          strict: true,
        ),
        throwsA(isA<AcademicCookieSyncException>()),
      );
    });

    test('严格同步：校验值不一致 -> 抛错', () async {
      await _seedJar('https://jwzx.zjxu.edu.cn/', 'JSESSIONID', 'abc');
      webViewPlatform.cookieManager.corruptOnGet = true;

      await expectLater(
        ZhengfangAuth.instance.syncCookiesToWebViewForMode(
          ZhengfangMode.direct,
          strict: true,
        ),
        throwsA(isA<AcademicCookieSyncException>()),
      );
    });

    test('严格同步：清理删除失败 -> 抛错', () async {
      await _seedJar('https://jwzx.zjxu.edu.cn/', 'JSESSIONID', 'abc');
      webViewPlatform.cookieManager.throwOnDelete = true;

      await expectLater(
        ZhengfangAuth.instance.syncCookiesToWebViewForMode(
          ZhengfangMode.direct,
          strict: true,
        ),
        throwsA(isA<AcademicCookieSyncException>()),
      );
    });

    test('旧最佳努力语义：非严格写失败不抛错', () async {
      await _seedJar('https://jwzx.zjxu.edu.cn/', 'JSESSIONID', 'abc');
      webViewPlatform.cookieManager.throwOnSet = true;

      await ZhengfangAuth.instance.syncCookiesToWebViewForMode(
        ZhengfangMode.direct,
      );
    });

    test('旧 syncDirectCookiesToWebView 保留最佳努力行为', () async {
      await _seedJar('https://jwzx.zjxu.edu.cn/', 'JSESSIONID', 'abc');
      webViewPlatform.cookieManager.throwOnSet = true;

      await ZhengfangAuth.instance.syncDirectCookiesToWebView();
    });

    test('入口准备走生产严格同步：写失败 -> 不返回 Ready', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');
      await _seedJar('https://jwzx.zjxu.edu.cn/', 'JSESSIONID', 'abc');
      webViewPlatform.cookieManager.throwOnSet = true;

      final result = await AcademicWebEntryPreparer(
        academicSessionProber: (_, _, _) async =>
            AcademicEntrySessionStatus.authenticated,
        // 不注入 cookieSyncer：走生产严格实现。
      ).prepare();

      expect(result, isNot(isA<AcademicWebEntryReady>()));
      expect(result, isA<AcademicWebEntryUnavailable>());
    });

    test('入口准备走生产严格同步：无 Cookie -> 不返回 Ready', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');

      final result = await AcademicWebEntryPreparer(
        academicSessionProber: (_, _, _) async =>
            AcademicEntrySessionStatus.authenticated,
      ).prepare();

      expect(result, isNot(isA<AcademicWebEntryReady>()));
      expect(result, isA<AcademicWebEntryUnavailable>());
    });

    test('准备期间物理网络世代变化 -> 返回 networkChanged stale', () async {
      ZhengfangAuth.instance.debugSetSession(active: true, studentId: 'A');
      UnifiedAuthService.instance.debugSetSession(active: true, account: 'U');
      final gate = Completer<AcademicEntrySessionStatus>();

      final preparer = AcademicWebEntryPreparer(
        academicSessionProber: (_, _, _) => gate.future,
        cookieSyncer: (_, _) async {},
      );

      final future = preparer.prepare();
      await Future<void>.delayed(Duration.zero);
      CampusNetworkController.instance.debugApplySnapshot(
        CampusNetworkSnapshot(
          generation: CampusNetworkController.instance.generation + 1,
          hasPhysicalNetwork: true,
          transportType: 'wifi',
          validated: true,
          vpnActive: false,
          defaultNetworkIsVpn: false,
          hasIpv4: true,
          hasIpv6: false,
          privateDnsActive: false,
          privateDnsServerName: null,
          vpnBypassPolicyStatus: 'allowed',
        ),
      );
      gate.complete(AcademicEntrySessionStatus.authenticated);

      final result = await future;
      expect(
        result,
        isA<AcademicWebEntryStale>().having(
          (r) => r.reason,
          'reason',
          AcademicWebEntryStaleReason.networkChanged,
        ),
      );
      CampusNetworkController.instance.debugReset();
    });
  });
}
