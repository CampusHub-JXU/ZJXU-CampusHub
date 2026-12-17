import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/academic/academic_exceptions.dart';
import 'package:jxu_campus_hub/core/network/refresh_failure_message.dart';
import 'package:jxu_campus_hub/core/network/route_failure.dart';

class _ExpiredSession implements SessionExpiredFailure {}

class _RefreshFailure implements RefreshFailureMessageProvider {
  @override
  String get refreshFailureMessage => '第二课堂数据解析失败';
}

void main() {
  test('classifies typed session expiry with one user message', () {
    expect(
      RefreshFailureMessage.from(_ExpiredSession()),
      RefreshFailureMessage.loginExpired,
    );
  });

  test('keeps domain supplied refresh errors', () {
    expect(RefreshFailureMessage.from(_RefreshFailure()), '第二课堂数据解析失败');
    expect(
      RefreshFailureMessage.from(const AcademicRequestException('响应格式异常')),
      '响应格式异常',
    );
  });

  test('distinguishes network, route, rate limit, and server failures', () {
    expect(
      RefreshFailureMessage.from(
        DioException(
          type: DioExceptionType.connectionTimeout,
          requestOptions: RequestOptions(path: '/query'),
        ),
      ),
      '连接超时，请检查网络后重试',
    );
    expect(
      RefreshFailureMessage.from(
        RouteFailure(RouteFailureReason.webVpnGatewayFailed),
      ),
      '学校 WebVPN 暂时异常',
    );
    expect(
      RefreshFailureMessage.from(
        DioException(
          type: DioExceptionType.badResponse,
          response: Response(
            requestOptions: RequestOptions(path: '/query'),
            statusCode: 429,
          ),
          requestOptions: RequestOptions(path: '/query'),
        ),
      ),
      '请求过于频繁，请稍后重试',
    );
  });
}
