import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/cas_auth_broker.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/network/webvpn_compat.dart';
import 'package:jxu_campus_hub/features/library/library_page.dart';

/// 图书馆入口落地的成功判据：`prepareEntry` 只返回真实图书馆页面。
///
/// 背景：此前只确认「网关就绪 + CAS service 有效」就把代理站点根交给
/// WebView；若网关票据实际没生效，站点会经 `ssoFromDingDing` →
/// CAS `oauth/forward` 无限回跳（用户报告的登录循环）。这里用纯函数覆盖
/// 真实最终地址 / 业务正文判定。
void main() {
  final proxiedRoot = WebVpnCompat.instance.buildProxyUrl(
    LibraryPage.libraryUrl,
  );

  setUp(() {
    LibraryPage.debugPrepareEntryOverride = null;
    LibraryPage.debugPreparerOverride = null;
    LibraryPage.debugLandingFetcher = null;
  });

  tearDown(() {
    LibraryPage.debugPrepareEntryOverride = null;
    LibraryPage.debugPreparerOverride = null;
    LibraryPage.debugLandingFetcher = null;
    UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride = null;
  });

  test('代理站点根 + 图书馆正文：判为成功', () {
    LibraryPage.ensureLibraryLanding(
      requestedUrl: proxiedRoot,
      realUrl: '$proxiedRoot#/User/Index/login',
      html: '<html><head><title>嘉兴大学图书馆</title></head></html>',
    );
    expect(LibraryPage.isLibraryLandingUrl(proxiedRoot), isTrue);
    expect(LibraryPage.isLibraryLandingUrl(LibraryPage.libraryUrl), isTrue);
  });

  test('最终落到 CAS 登录页：认证失效，不把 H5 登录页交给 WebView', () {
    expect(
      () => LibraryPage.ensureLibraryLanding(
        requestedUrl: proxiedRoot,
        realUrl:
            'https://newca.zjxu.edu.cn/cas/login?service='
            'https%3A%2F%2Flibapp.zjxu.edu.cn%2FInfo%2FThirdparty%2FssoFromDingDing',
        html: '<html><body><form id="fm1"></form></body></html>',
      ),
      throwsA(isA<CasAuthExpiredException>()),
    );
  });

  test('最终落到 WebVPN 网关登录页：认证失效', () {
    expect(
      () => LibraryPage.ensureLibraryLanding(
        requestedUrl: proxiedRoot,
        realUrl: 'https://webvpn.zjxu.edu.cn/login?cas_login=true',
        html: '<html><body>login</body></html>',
      ),
      throwsA(isA<CasAuthExpiredException>()),
    );
  });

  test('最终停在 CAS oauth/forward 中间页：可重试错误，不再进回跳循环', () {
    expect(
      () => LibraryPage.ensureLibraryLanding(
        requestedUrl: proxiedRoot,
        realUrl:
            'https://webvpn.zjxu.edu.cn/https/77726476706e69737468656265737421'
            'fcfe439d3720264a74109ce29d51367b2b47/oauth/forward/token-1',
        html: '',
      ),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('空正文里出现钉钉 OAuth 拒绝（errorCode 3）：可重试错误', () {
    expect(
      () => LibraryPage.ensureLibraryLanding(
        requestedUrl: proxiedRoot,
        realUrl: proxiedRoot,
        html: '{"errorCode":3,"errorMessage":"not supported"}',
      ),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('HTTP 200 的 wengine 拒绝页不能当作图书馆页面', () {
    expect(
      () => LibraryPage.ensureLibraryLanding(
        requestedUrl: proxiedRoot,
        realUrl: 'https://webvpn.zjxu.edu.cn/wengine-vpn/denied',
        html: '<html><body>访问被拒绝</body></html>',
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(
      () => LibraryPage.ensureLibraryLanding(
        requestedUrl: proxiedRoot,
        realUrl: proxiedRoot,
        html: '<script>location="/wengine-vpn/denied"</script>',
      ),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('最终落到非图书馆 host：可重试错误', () {
    expect(
      () => LibraryPage.ensureLibraryLanding(
        requestedUrl: proxiedRoot,
        realUrl: 'https://example.com/',
        html: '<html><body>ok</body></html>',
      ),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('读者站点地址正确也不能把 502 当作业务页面', () async {
    LibraryPage.debugLandingFetcher = (url) async => Response<List<int>>(
      requestOptions: RequestOptions(path: url),
      statusCode: 502,
      data: utf8.encode('Bad Gateway'),
    );
    await expectLater(
      LibraryPage.verifyPreparedLanding(proxiedRoot),
      throwsStateError,
    );
  });

  test('verifyPreparedLanding 读取真实响应并拒绝 CAS 登录响应', () async {
    LibraryPage.debugLandingFetcher = (url) async => Response<List<int>>(
      data: utf8.encode(
        '<html><body><form id="fm1"><input name="execution"/></form></body></html>',
      ),
      requestOptions: RequestOptions(
        path:
            'https://newca.zjxu.edu.cn/cas/login?service='
            'https%3A%2F%2Flibapp.zjxu.edu.cn%2FInfo%2FThirdparty%2FssoFromDingDing',
      ),
      statusCode: 200,
    );

    await expectLater(
      LibraryPage.verifyPreparedLanding(proxiedRoot),
      throwsA(isA<CasAuthExpiredException>()),
    );
  });

  test('prepareEntry 不返回会进入 SSO 回跳的入口', () async {
    UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride = (
      _,
    ) async {};
    LibraryPage.debugPreparerOverride = () async => proxiedRoot;
    LibraryPage.debugLandingFetcher = (url) async => Response<List<int>>(
      data: const <int>[],
      requestOptions: RequestOptions(
        path:
            'https://webvpn.zjxu.edu.cn/https/77726476706e69737468656265737421'
            'fcfe439d3720264a74109ce29d51367b2b47/Info/Thirdparty/ssoFromDingDing',
      ),
      statusCode: 302,
      headers: Headers.fromMap(<String, List<String>>{
        'location': <String>[
          'https://newca.zjxu.edu.cn/cas/oauth/forward/token-1',
        ],
      }),
    );

    await expectLater(
      LibraryPage.prepareEntry(),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('prepareEntry 同步网关和实际读者落地地址并返回该地址', () async {
    final landing = '${proxiedRoot}reader/index';
    final synced = <String>[];
    UnifiedAuthService.instance.debugSyncCookiesToWebViewForUrlOverride = (
      url,
    ) async => synced.add(url);
    LibraryPage.debugPreparerOverride = () async => proxiedRoot;
    LibraryPage.debugLandingFetcher = (_) async => Response<List<int>>(
      requestOptions: RequestOptions(path: landing),
      statusCode: 200,
      data: utf8.encode('<html><title>嘉兴大学图书馆</title></html>'),
    );

    expect(await LibraryPage.prepareEntry(), landing);
    expect(synced, ['${WebVpnCompat.webVpnBase}/', landing]);
  });
}
