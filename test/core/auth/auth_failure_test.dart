import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/core/auth/auth_failure.dart';
import 'package:jxu_campus_hub/core/network/campus_transport_exception.dart';

DioException _dioError(DioExceptionType type) => DioException(
  requestOptions: RequestOptions(path: '/'),
  type: type,
);

void main() {
  test(
    'locked accounts, maintenance and expired flows are not bad credentials',
    () {
      for (final (message, expected) in [
        ('密码错误次数过多，账户已被锁定', AuthFailureKind.accountLocked),
        ('夜间维护中', AuthFailureKind.serverError),
        ('登录流程已过期', AuthFailureKind.staleOperation),
      ]) {
        expect(AuthFailureClassifier.fromLoginHtml(message), expected);
        expect(expected.isIdentityError, isFalse);
      }
    },
  );
  group('AuthFailureClassifier.fromTransport', () {
    test('maps timeout transports', () {
      expect(
        AuthFailureClassifier.fromTransport(
          _dioError(DioExceptionType.connectionTimeout),
        ),
        AuthFailureKind.timeout,
      );
      expect(
        AuthFailureClassifier.fromTransport(TimeoutException('slow')),
        AuthFailureKind.timeout,
      );
      expect(
        AuthFailureClassifier.fromTransport(
          _dioError(DioExceptionType.transformTimeout),
        ),
        AuthFailureKind.timeout,
      );
    });

    test('maps connection errors to networkUnavailable', () {
      expect(
        AuthFailureClassifier.fromTransport(
          _dioError(DioExceptionType.connectionError),
        ),
        AuthFailureKind.networkUnavailable,
      );
      expect(
        AuthFailureClassifier.fromTransport(
          _dioError(DioExceptionType.badCertificate),
        ),
        AuthFailureKind.networkUnavailable,
      );
    });

    test('maps cancellation to staleOperation', () {
      expect(
        AuthFailureClassifier.fromTransport(_dioError(DioExceptionType.cancel)),
        AuthFailureKind.staleOperation,
      );
    });

    test('unknown transports stay unknown instead of being guessed', () {
      expect(
        AuthFailureClassifier.fromTransport(
          _dioError(DioExceptionType.badResponse),
        ),
        AuthFailureKind.unknown,
      );
      expect(
        AuthFailureClassifier.fromTransport(StateError('boom')),
        AuthFailureKind.unknown,
      );
    });
  });

  test('503 with Retry-After is rate limited and a bare 503 is an outage', () {
    expect(
      AuthFailureClassifier.fromHttpResponse(503, retryAfter: '35'),
      AuthFailureKind.serverRateLimited,
    );
    expect(
      AuthFailureClassifier.fromHttpResponse(503),
      AuthFailureKind.serverError,
    );
  });

  group('AuthFailureClassifier.fromLoginHtml', () {
    test('recognizes captcha markers', () {
      expect(
        AuthFailureClassifier.fromLoginHtml('<div>验证码错误</div>'),
        AuthFailureKind.captchaRejected,
      );
      expect(
        AuthFailureClassifier.fromLoginHtml('<div>验证码已失效</div>'),
        AuthFailureKind.captchaRejected,
      );
      expect(
        AuthFailureClassifier.fromLoginHtml('<div>验证码输入错误</div>'),
        AuthFailureKind.captchaRejected,
      );
    });

    test('ordinary form labels and script values are not failure evidence', () {
      expect(
        AuthFailureClassifier.fromLoginHtml(
          '<label>验证码</label><input placeholder="请输入验证码">',
        ),
        AuthFailureKind.unknown,
      );
      expect(
        AuthFailureClassifier.fromLoginHtml(
          '<script>验证码错误</script><input value="用户名或密码错误">',
        ),
        AuthFailureKind.unknown,
      );
    });

    test('recognizes explicit credential markers', () {
      expect(
        AuthFailureClassifier.fromLoginHtml('<div>用户名或密码错误</div>'),
        AuthFailureKind.invalidCredentials,
      );
      expect(
        AuthFailureClassifier.fromLoginHtml('<div>账号或密码错误</div>'),
        AuthFailureKind.invalidCredentials,
      );
    });

    test('generic fallback text that merely mentions 密码 must stay unknown', () {
      expect(
        AuthFailureClassifier.fromLoginHtml('<div>登录失败，请检查账号、密码和验证码</div>'),
        AuthFailureKind.unknown,
      );
    });
  });

  group('AuthFailureClassifier.classify priority', () {
    test('stale wins over everything', () {
      expect(
        AuthFailureClassifier.classify(
          error: _dioError(DioExceptionType.connectionTimeout),
          html: '验证码错误',
          stale: true,
        ),
        AuthFailureKind.staleOperation,
      );
    });

    test('transport wins over protocol/html', () {
      expect(
        AuthFailureClassifier.classify(
          error: _dioError(DioExceptionType.receiveTimeout),
          html: '用户名或密码错误',
          protocolChanged: true,
        ),
        AuthFailureKind.timeout,
      );
    });

    test('protocolChanged applies when no transport/html marker', () {
      expect(
        AuthFailureClassifier.classify(protocolChanged: true),
        AuthFailureKind.protocolChanged,
      );
    });

    test('html markers classify when no transport error', () {
      expect(
        AuthFailureClassifier.classify(html: '<div>验证码不正确</div>'),
        AuthFailureKind.captchaRejected,
      );
    });

    test('falls back to unknown', () {
      expect(
        AuthFailureClassifier.classify(html: '<div>服务器开小差了</div>'),
        AuthFailureKind.unknown,
      );
    });
  });

  group('Independent error categories & invariants', () {
    test(
      'maps DNS, VPN, 5xx, 429 cleanly without identity error or revocation',
      () {
        expect(
          AuthFailureClassifier.fromTransport(
            const SocketException('Failed host lookup'),
          ),
          AuthFailureKind.dnsOrConnectionFailed,
        );
        expect(
          AuthFailureClassifier.fromTransport(
            DioException(
              requestOptions: RequestOptions(path: '/'),
              type: DioExceptionType.connectionError,
              error: const CampusTransportException(
                kind: CampusTransportErrorKind.vpnPolicyBlocked,
                message: 'lockdown vpn',
              ),
            ),
          ),
          AuthFailureKind.vpnRouteFailed,
        );
        expect(
          AuthFailureClassifier.fromTransport(
            DioException(
              requestOptions: RequestOptions(path: '/'),
              type: DioExceptionType.badResponse,
              response: Response(
                requestOptions: RequestOptions(path: '/'),
                statusCode: 502,
              ),
            ),
          ),
          AuthFailureKind.serverError,
        );
        expect(
          AuthFailureClassifier.fromTransport(
            DioException(
              requestOptions: RequestOptions(path: '/'),
              type: DioExceptionType.badResponse,
              response: Response(
                requestOptions: RequestOptions(path: '/'),
                statusCode: 429,
              ),
            ),
          ),
          AuthFailureKind.serverRateLimited,
        );

        for (final kind in const [
          AuthFailureKind.dnsOrConnectionFailed,
          AuthFailureKind.networkUnavailable,
          AuthFailureKind.vpnRouteFailed,
          AuthFailureKind.timeout,
          AuthFailureKind.serverError,
          AuthFailureKind.serverRateLimited,
          AuthFailureKind.protocolParseError,
          AuthFailureKind.loginPageMisclassified,
          AuthFailureKind.autoRecoveryCircuitOpen,
          AuthFailureKind.transportPolicyBlocked,
        ]) {
          expect(kind.isIdentityError, isFalse, reason: kind.name);
          expect(kind.canRevokeSession, isFalse, reason: kind.name);
        }
        expect(
          AuthFailureKind.transportPolicyBlocked.isNetworkRelated,
          isFalse,
          reason:
              'cleartext policy errors must not trigger network retry loops',
        );
        expect(AuthFailureKind.invalidCredentials.isIdentityError, isTrue);
        expect(AuthFailureKind.casSessionExpired.canRevokeSession, isTrue);
        expect(AuthFailureKind.academicSessionExpired.canRevokeSession, isTrue);
      },
    );
  });
}
