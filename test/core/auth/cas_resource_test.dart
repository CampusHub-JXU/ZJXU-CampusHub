import 'dart:async';
import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/auth_rate_limiter.dart';
import 'package:jxu_campus_hub/core/auth/cas_auth_broker.dart';

import '../../helpers/mock_http_client_adapter.dart';

const _cmsOwner = '1062118769';
const _cmsCallback =
    'http://jwc.zjxu.edu.cn/system/resource/code/auth/clogin.jsp?owner=$_cmsOwner';

void main() {
  setUp(() {
    AuthRateLimiter.instance
      ..debugReset()
      ..debugDisableFilePersistence = true;
  });
  tearDown(AuthRateLimiter.instance.debugReset);

  for (final loops in [false, true]) {
    test(
      'JWC refetches the resource once after CMS callback, loop=$loops',
      () async {
        const resource = 'https://jwc.zjxu.edu.cn/list.jsp';
        final callback = Uri.parse(_cmsCallback);
        final entry = callback.replace(scheme: 'https');
        var listHits = 0;
        final cas = Uri.https('newca.zjxu.edu.cn', '/cas/login', {
          'service': _cmsCallback,
        });
        final adapter = MockHttpClientAdapter()
          ..register('GET', '/list.jsp', (_) async {
            if (++listHits == 2) {
              return ResponseBody.fromString('<ul id="ul1"></ul>', 200);
            }
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': ['$entry'],
              },
            );
          })
          ..registerText(
            'GET',
            '/cas/login',
            '',
            statusCode: 302,
            headers: {
              'location': ['$_cmsCallback&ticket=ST-fixture'],
            },
          )
          ..register('GET', callback.path, (request) async {
            if (!loops) {
              return ResponseBody.fromString(
                '<title>Insert title here</title>',
                200,
              );
            }
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': [request.uri == entry ? '$cas' : '$entry'],
              },
            );
          });
        final response = await CasAuthBroker.getResource(
          resource,
          dio: Dio()..httpClientAdapter = adapter,
        );
        expect(response.realUri.toString(), resource);
        expect(utf8.decode(response.data!), contains('ul1'));
        expect(listHits, 2);
        expect(
          adapter.requestLog.where((entry) => entry == 'GET ${callback.path}'),
          hasLength(loops ? 2 : 1),
        );
      },
    );
  }

  for (final callback in [
    Uri.parse(_cmsCallback),
    Uri.https(
      'webvpn.zjxu.edu.cn',
      '/http-8443/fixture-origin/api/wap/cas_login_back',
    ),
  ]) {
    test('one ticket transport upgrade for ${callback.host}', () async {
      final first = callback.replace(
        queryParameters: {...callback.queryParameters, 'ticket': 'ST-fixture'},
      );
      final upgraded = first.scheme == 'http'
          ? first.replace(scheme: 'https')
          : first.replace(path: first.path.replaceFirst('/http-', '/https-'));
      for (final scenario in ['upgrade', 'cookie', 'replay']) {
        final adapter = MockHttpClientAdapter()
          ..register('GET', first.path, (request) async {
            if (request.uri == first) {
              return ResponseBody.fromString(
                '',
                302,
                headers: {
                  'location': ['$upgraded'],
                  if (scenario == 'cookie')
                    'set-cookie': ['fixture_session=ready; Path=/'],
                },
              );
            }
            expect(request.uri, upgraded);
            return scenario == 'replay'
                ? ResponseBody.fromString(
                    '',
                    302,
                    headers: {
                      'location': ['${upgraded.replace(path: '/other')}'],
                    },
                  )
                : ResponseBody.fromString('<p>callback fixture</p>', 200);
          });
        if (upgraded.path != first.path) {
          adapter.register('GET', upgraded.path, (_) async {
            return scenario == 'replay'
                ? ResponseBody.fromString(
                    '',
                    302,
                    headers: {
                      'location': ['${upgraded.replace(path: '/other')}'],
                    },
                  )
                : ResponseBody.fromString('<p>callback fixture</p>', 200);
          });
        }
        final result = CasAuthBroker.getResource(
          '$first',
          dio: Dio()..httpClientAdapter = adapter,
        );
        if (scenario == 'upgrade') {
          expect((await result).statusCode, 200);
        } else {
          await expectLater(
            result,
            throwsA(
              isA<StateError>().having(
                (error) => error.message,
                'message',
                '认证回调票据重复',
              ),
            ),
          );
        }
        expect(adapter.requestLog, [
          'GET ${first.path}',
          if (scenario != 'cookie') 'GET ${upgraded.path}',
        ]);
      }
    });
  }

  for (final repeatsTicket in [false, true]) {
    test('JWC same-path continuation repeats ticket: $repeatsTicket', () async {
      const resource = 'https://jwc.zjxu.edu.cn/list.jsp';
      final callback = Uri.parse(_cmsCallback);
      final cas = Uri.https('newca.zjxu.edu.cn', '/cas/login', {
        'service': _cmsCallback,
      });
      final adapter = MockHttpClientAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      dio.interceptors.add(CookieManager(CookieJar()));
      var ticketRequests = 0;
      var continuations = 0;
      adapter
        ..register('GET', '/list.jsp', (request) async {
          if (request.headers['cookie']?.toString().contains('cms=ready') ==
              true) {
            return ResponseBody.fromString('<ul id="ul1"></ul>', 200);
          }
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': [_cmsCallback],
            },
          );
        })
        ..registerText(
          'GET',
          '/cas/login',
          '',
          statusCode: 302,
          headers: {
            'location': ['$_cmsCallback&ticket=ST-fixture'],
          },
        )
        ..register('GET', callback.path, (request) async {
          final ticket = request.uri.queryParameters['ticket'];
          if (ticket != null) {
            ticketRequests++;
            final next = Uri.https('jwc.zjxu.edu.cn', callback.path, {
              'owner': _cmsOwner,
              if (repeatsTicket) 'ticket': ticket,
            });
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': ['$next'],
                'set-cookie': ['cms=ready; Path=/; HttpOnly'],
              },
            );
          }
          if (request.uri.scheme == 'http') {
            return ResponseBody.fromString(
              '',
              302,
              headers: {
                'location': ['$cas'],
              },
            );
          }
          continuations++;
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': [resource],
            },
          );
        });

      final result = CasAuthBroker.getResource(resource, dio: dio);
      if (repeatsTicket) {
        await expectLater(
          result,
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              '认证回调票据重复',
            ),
          ),
        );
      } else {
        expect((await result).data, utf8.encode('<ul id="ul1"></ul>'));
      }
      expect(ticketRequests, 1);
      expect(continuations, repeatsTicket ? 0 : 1);
    });
  }

  test('a rate-limited resource exchange blocks later CAS hops', () async {
    final adapter = MockHttpClientAdapter()
      ..registerText(
        'GET',
        '/list.jsp',
        '',
        statusCode: 302,
        headers: {
          'location': ['https://newca.zjxu.edu.cn/cas/login'],
        },
      )
      ..registerText(
        'GET',
        '/cas/login',
        '',
        statusCode: 429,
        headers: {
          'retry-after': ['30'],
        },
      );
    final dio = Dio()..httpClientAdapter = adapter;

    for (var i = 0; i < 2; i++) {
      await expectLater(
        CasAuthBroker.getResource('https://jwc.zjxu.edu.cn/list.jsp', dio: dio),
        throwsA(
          isA<AuthRateLimitException>().having(
            (error) => error.serverRateLimited,
            'serverRateLimited',
            true,
          ),
        ),
      );
    }
    expect(adapter.requestLog, [
      'GET /list.jsp',
      'GET /cas/login',
      'GET /list.jsp',
    ]);
  });

  test(
    'CMS callback receives ticket; original resource reuses target cookie',
    () async {
      final adapter = MockHttpClientAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      dio.interceptors.add(CookieManager(CookieJar()));
      const resource = 'https://jwc.zjxu.edu.cn/list.jsp';
      const callback = _cmsCallback;
      final cas = Uri.https('newca.zjxu.edu.cn', '/cas/login', {
        'service': callback,
      });
      adapter.register('GET', '/list.jsp', (request) async {
        if ((request.headers['cookie'] ?? '').toString().contains(
          'cms=ready',
        )) {
          return ResponseBody.fromString('<ul id="ul1"></ul>', 200);
        }
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [cas.toString()],
          },
        );
      });
      adapter.register('GET', '/cas/login', (request) async {
        expect(request.uri.queryParameters['service'], callback);
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['$callback&ticket=ST-test'],
          },
        );
      });
      adapter.register('GET', '/system/resource/code/auth/clogin.jsp', (
        request,
      ) async {
        expect(request.uri.queryParameters['ticket'], 'ST-test');
        return ResponseBody.fromString(
          '<script>location.href="$resource";</script>',
          200,
          headers: {
            'set-cookie': ['cms=ready; Path=/; HttpOnly'],
          },
        );
      });
      final result = await CasAuthBroker.getResource(resource, dio: dio);
      expect(utf8.decode(result.data!), contains('ul1'));
      final exchanges = adapter.requestLog
          .where((r) => r == 'GET /cas/login')
          .length;
      await CasAuthBroker.getResource(resource, dio: dio);
      expect(
        adapter.requestLog.where((r) => r == 'GET /cas/login').length,
        exchanges,
      );
    },
  );

  test(
    'a real login form requires auth without submitting credentials',
    () async {
      final adapter = MockHttpClientAdapter()
        ..registerText(
          'GET',
          '/list',
          '',
          statusCode: 302,
          headers: {
            'location': ['https://newca.zjxu.edu.cn/cas/login'],
          },
        )
        ..registerText('GET', '/cas/login', '<form id="fm1"></form>');
      final dio = Dio()..httpClientAdapter = adapter;
      await expectLater(
        CasAuthBroker.getResource('https://jwc.zjxu.edu.cn/list', dio: dio),
        throwsA(isA<CasAuthExpiredException>()),
      );
      expect(adapter.requestLog.every((r) => r.startsWith('GET ')), isTrue);
    },
  );

  test('redirect loop is bounded', () async {
    final adapter = MockHttpClientAdapter()
      ..registerText(
        'GET',
        '/loop',
        '',
        statusCode: 302,
        headers: {
          'location': ['/loop'],
        },
      );
    await expectLater(
      CasAuthBroker.getResource(
        'https://jwc.zjxu.edu.cn/loop',
        dio: Dio()..httpClientAdapter = adapter,
      ),
      throwsStateError,
    );
    expect(adapter.requestLog, ['GET /loop']);
  });

  test('HTTP server failure cannot become a valid page', () async {
    final adapter = MockHttpClientAdapter()
      ..registerText('GET', '/list', '<ul id="ul1"></ul>', statusCode: 500);
    await expectLater(
      CasAuthBroker.getResource(
        'https://jwc.zjxu.edu.cn/list',
        dio: Dio()..httpClientAdapter = adapter,
      ),
      throwsA(isA<DioException>()),
    );
  });

  test('WebVPN CAS proxy is exchanged through real CAS origin', () async {
    const proxy =
        '/http/77726476706e69737468656265737421fef2569f267e725a661dc7a99c406d362a/cas/login';
    final adapter = MockHttpClientAdapter()
      ..registerText(
        'GET',
        '/resource',
        '',
        statusCode: 302,
        headers: {
          'location': [
            'https://webvpn.zjxu.edu.cn$proxy?service=https%3A%2F%2Fwebvpn.zjxu.edu.cn%2Flogin%3Fcas_login%3Dtrue',
          ],
        },
      );
    adapter.register('GET', '/cas/login', (request) async {
      expect(request.uri.host, 'newca.zjxu.edu.cn');
      expect(
        request.uri.queryParameters['service'],
        CasService.webVpnGateway.serviceUrl,
      );
      return ResponseBody.fromString('<form id="fm1"></form>', 200);
    });
    await expectLater(
      CasAuthBroker.getResource(
        'https://sjjx.zjxu.edu.cn/resource',
        dio: Dio()..httpClientAdapter = adapter,
      ),
      throwsA(isA<CasAuthExpiredException>()),
    );
  });

  test('WebVPN /https/ CAS proxy is also unwrapped to real CAS origin', () async {
    const proxy =
        '/https/77726476706e69737468656265737421fef2569f267e725a661dc7a99c406d362a/cas/login';
    final adapter = MockHttpClientAdapter()
      ..registerText(
        'GET',
        '/resource',
        '',
        statusCode: 302,
        headers: {
          'location': [
            'https://webvpn.zjxu.edu.cn$proxy?service=https%3A%2F%2Fwebvpn.zjxu.edu.cn%2Flogin%3Fcas_login%3Dtrue',
          ],
        },
      );
    adapter.register('GET', '/cas/login', (request) async {
      expect(request.uri.host, 'newca.zjxu.edu.cn');
      return ResponseBody.fromString(
        '<form id="fm1" action="/cas/login"><input name="execution" value="e1"></form>',
        200,
      );
    });
    await expectLater(
      CasAuthBroker.getResource(
        'https://sjjx.zjxu.edu.cn/resource',
        dio: Dio()..httpClientAdapter = adapter,
      ),
      throwsA(isA<CasAuthExpiredException>()),
    );
  });

  test(
    'shared deadline cancels the in-flight hop instead of Future.timeout',
    () async {
      final pending = Completer<ResponseBody>();
      CancelToken? seenToken;
      final adapter = MockHttpClientAdapter()
        ..register('GET', '/list.jsp', (options) {
          seenToken = options.cancelToken;
          return pending.future;
        });
      final future = CasAuthBroker.getResource(
        'https://jwc.zjxu.edu.cn/list.jsp',
        dio: Dio()..httpClientAdapter = adapter,
        timeout: const Duration(milliseconds: 40),
      );
      await expectLater(
        future,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      expect(seenToken?.isCancelled, isTrue);
      pending.complete(ResponseBody.fromString('late', 200));
    },
  );

  test('caller cancel token stops later hops', () async {
    final cancelToken = CancelToken();
    late CancelToken hopToken;
    var hops = 0;
    final adapter = MockHttpClientAdapter()
      ..register('GET', '/list.jsp', (options) async {
        hops++;
        hopToken = options.cancelToken!;
        expect(hopToken.isCancelled, isFalse);
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [_cmsCallback],
          },
        );
      })
      ..register('GET', '/system/resource/code/auth/clogin.jsp', (
        options,
      ) async {
        hops++;
        final requestToken = options.cancelToken!;
        expect(requestToken, same(hopToken));
        expect(requestToken.isCancelled, isFalse);
        cancelToken.cancel('stop after callback');
        final cancellation = await requestToken.whenCancel;
        expect(cancellation.error, 'stop after callback');
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://newca.zjxu.edu.cn/cas/login?service=${Uri.encodeQueryComponent(_cmsCallback)}',
            ],
          },
        );
      });
    await expectLater(
      CasAuthBroker.getResource(
        'https://jwc.zjxu.edu.cn/list.jsp',
        dio: Dio()..httpClientAdapter = adapter,
        cancelToken: cancelToken,
      ),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    expect(hops, 2);
    expect(adapter.requestLog.where((r) => r == 'GET /cas/login'), isEmpty);
  });

  test('injected deadline is shared across hops for a preselected URL', () async {
    final deadline = DateTime.now().add(const Duration(milliseconds: 80));
    final adapter = MockHttpClientAdapter()
      ..register('GET', '/list.jsp', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [_cmsCallback],
          },
        );
      })
      ..register('GET', '/system/resource/code/auth/clogin.jsp', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://newca.zjxu.edu.cn/cas/login?service=${Uri.encodeQueryComponent(_cmsCallback)}',
            ],
          },
        );
      })
      ..register('GET', '/cas/login', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
        return ResponseBody.fromString('<form id="fm1"></form>', 200);
      });
    await expectLater(
      CasAuthBroker.getResource(
        'https://jwc.zjxu.edu.cn/list.jsp',
        dio: Dio()..httpClientAdapter = adapter,
        deadline: deadline,
      ),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
  });

  test('follows HTTPS jwc page → CAS → HTTP jwc ticket callback and reloads list', () async {
    var httpCallbackHit = false;
    var listHits = 0;
    final adapter = MockHttpClientAdapter();

    adapter.register('GET', '/list.jsp', (request) async {
      listHits++;
      if (listHits == 1) {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['/system/resource/code/auth/clogin.jsp?owner=1'],
          },
        );
      }
      return ResponseBody.fromString('<ul id="ul1"><li>ok</li></ul>', 200);
    });

    adapter.register('GET', '/system/resource/code/auth/clogin.jsp', (
      request,
    ) async {
      if (request.uri.scheme == 'http' &&
          request.uri.queryParameters['ticket'] == 'ST-1') {
        httpCallbackHit = true;
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': [
              'https://jwc.zjxu.edu.cn/list.jsp?urltype=tree.TreeTempUrl&wbtreeid=1046',
            ],
          },
        );
      }
      final service =
          'http://jwc.zjxu.edu.cn/system/resource/code/auth/clogin.jsp?owner=1';
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': [
            'https://newca.zjxu.edu.cn/cas/login?service=${Uri.encodeComponent(service)}',
          ],
        },
      );
    });

    adapter.register('GET', '/cas/login', (_) async {
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': [
            'http://jwc.zjxu.edu.cn/system/resource/code/auth/clogin.jsp?owner=1&ticket=ST-1',
          ],
        },
      );
    });

    final response = await CasAuthBroker.getResource(
      'https://jwc.zjxu.edu.cn/list.jsp?urltype=tree.TreeTempUrl&wbtreeid=1046',
      dio: Dio()..httpClientAdapter = adapter,
    );

    expect(response.statusCode, 200);
    expect(utf8.decode(response.data ?? const []), contains('<ul id="ul1">'));
    expect(httpCallbackHit, isTrue);
    expect(listHits, 2);
  });
}
