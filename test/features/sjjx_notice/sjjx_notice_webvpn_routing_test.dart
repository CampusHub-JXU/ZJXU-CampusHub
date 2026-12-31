import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/cas_auth_broker.dart';
import 'package:jxu_campus_hub/core/auth/cas_routed_access.dart';
import 'package:jxu_campus_hub/core/network/route_failure.dart';
import 'package:jxu_campus_hub/core/network/webvpn_compat.dart';
import 'package:jxu_campus_hub/features/sjjx_notice/sjjx_notice_service.dart';

const _directListUrl =
    'https://sjjx.zjxu.edu.cn/sjjx/morenews.aspx?NewsType=gonggao';
const _listHtml = '''
<html>
  <head><title>实践教学通知</title></head>
  <body>
    <div class="List_R02">
      <div class="List_R02_L">
        <a href="shownews.aspx?newsno=1" title="测试通知">[通知]测试通知</a>
      </div>
      <div class="List_R02_R">2026-12-01</div>
    </div>
  </body>
</html>
''';

Response<List<int>> _response(
  String url,
  String body, {
  int statusCode = 200,
  Map<String, List<String>> headers = const <String, List<String>>{},
}) {
  return Response<List<int>>(
    data: utf8.encode(body),
    requestOptions: RequestOptions(path: url),
    statusCode: statusCode,
    headers: Headers.fromMap(headers),
  );
}

void main() {
  final service = SjjxNoticeService.instance;

  setUp(() {
    CasAuthBroker.debugGetResourceOverride = null;
    CasRoutedAccess.debugGatewayEnsurer = null;
    service.debugReset();
  });

  tearDown(() {
    CasAuthBroker.debugGetResourceOverride = null;
    CasRoutedAccess.debugGatewayEnsurer = null;
    service.debugReset();
  });

  test('HTTP 200 但正文不是通知列表：如实失败，旧缓存不得冒充成功', () async {
    var body = _listHtml;
    CasAuthBroker.debugGetResourceOverride = (
      url, {
      dio,
      needsLogin,
      cancelToken,
      Duration? timeout,
      deadline,
    }) async => _response(_directListUrl, body);

    expect(await service.fetchAllNotices(), hasLength(1));

    // 第二次拿到 200 的网关/维护页（非列表）：不能回退到上一轮缓存。
    body = '<html><body>系统维护中</body></html>';
    await expectLater(service.fetchAllNotices(), throwsA(isA<StateError>()));
  });

  test('最终地址不属于 sjjx：即使正文像列表也不接受', () async {
    CasAuthBroker.debugGetResourceOverride =
        (
          url, {
          dio,
          needsLogin,
          cancelToken,
          Duration? timeout,
          deadline,
        }) async => _response(
          'https://evil.example.com/sjjx/morenews.aspx?NewsType=gonggao',
          _listHtml,
        );

    await expectLater(service.fetchAllNotices(), throwsA(isA<StateError>()));
  });

  test('CAS 登录页：抛认证失效，不读缓存', () async {
    var cached = true;
    CasAuthBroker.debugGetResourceOverride =
        (
          url, {
          dio,
          needsLogin,
          cancelToken,
          Duration? timeout,
          deadline,
        }) async => cached
        ? _response(_directListUrl, _listHtml)
        : _response(
            _directListUrl,
            '<html><body><form id="fm1">'
            '<input name="execution"/><input name="lt"/>'
            '</form></body></html>',
          );

    expect(await service.fetchAllNotices(), hasLength(1));

    cached = false;
    await expectLater(
      service.fetchAllNotices(),
      throwsA(isA<CasAuthExpiredException>()),
    );
  });

  test('307 跳转 CAS 登录也按认证失效处理', () async {
    CasAuthBroker.debugGetResourceOverride =
        (
          url, {
          dio,
          needsLogin,
          cancelToken,
          Duration? timeout,
          deadline,
        }) async => _response(
          _directListUrl,
          '',
          statusCode: 307,
          headers: <String, List<String>>{
            'location': <String>[
              'https://newca.zjxu.edu.cn/cas/login?service='
                  'http%3A%2F%2Fsjjx.zjxu.edu.cn%2Fsjjx%2F',
            ],
          },
        );

    await expectLater(
      service.fetchAllNotices(),
      throwsA(isA<CasAuthExpiredException>()),
    );
  });

  test('200 的 /wengine-vpn 拒绝页：补建网关后按代理地址重试一次', () async {
    final calls = <String>[];
    var recoveries = 0;
    CasRoutedAccess.debugGatewayEnsurer = (_, _) async => recoveries++;
    CasAuthBroker.debugGetResourceOverride =
        (
          url, {
          dio,
          needsLogin,
          cancelToken,
          Duration? timeout,
          deadline,
        }) async {
          calls.add(url);
          if (calls.length == 1) {
            return _response(
              'https://webvpn.zjxu.edu.cn/wengine-vpn/denied',
              '',
            );
          }
          return _response(url, _listHtml);
        };

    final notices = await service.fetchAllNotices();

    expect(notices, hasLength(1));
    expect(calls, hasLength(2));
    expect(calls.first, _directListUrl);
    expect(calls.last, WebVpnCompat.instance.buildProxyUrl(_directListUrl));
    expect(recoveries, 1);
  });

  test('网关拒绝页持续返回：按网关失败处理，旧缓存不得冒充认证成功', () async {
    var gateway = false;
    CasRoutedAccess.debugGatewayEnsurer = (_, _) async {};
    CasAuthBroker.debugGetResourceOverride =
        (
          url, {
          dio,
          needsLogin,
          cancelToken,
          Duration? timeout,
          deadline,
        }) async => gateway
        ? _response('https://webvpn.zjxu.edu.cn/wengine-vpn/denied', '')
        : _response(_directListUrl, _listHtml);

    expect(await service.fetchAllNotices(), hasLength(1));

    gateway = true;
    await expectLater(
      service.fetchAllNotices(),
      throwsA(
        isA<RouteFailure>().having(
          (error) => error.reason,
          'reason',
          RouteFailureReason.webVpnGatewayFailed,
        ),
      ),
    );
  });

  test('纯网络失败（无响应）才允许回退缓存', () async {
    var networkFailure = false;
    CasAuthBroker.debugGetResourceOverride =
        (
          url, {
          dio,
          needsLogin,
          cancelToken,
          Duration? timeout,
          deadline,
        }) async {
          if (networkFailure) {
            throw DioException(
              requestOptions: RequestOptions(path: url),
              type: DioExceptionType.connectionError,
            );
          }
          return _response(_directListUrl, _listHtml);
        };

    expect(await service.fetchAllNotices(), hasLength(1));

    networkFailure = true;
    expect(await service.fetchAllNotices(), hasLength(1));
  });
}
