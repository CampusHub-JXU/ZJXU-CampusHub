import 'dart:async';

import 'package:dio/dio.dart';

import '../academic/academic_exceptions.dart';
import '../auth/academic_auth_guard.dart';
import 'network_epoch.dart';
import 'route_failure.dart';

/// Maps refresh failures to concise, safe text for inline status surfaces.
class RefreshFailureMessage {
  const RefreshFailureMessage._();

  static const loginExpired = '登录失效，请重新登录';
  static const generic = '刷新失败，请稍后重试';

  static String from(Object error, {String fallback = generic}) {
    if (error is AcademicAuthRecoveryPendingException) {
      return error.toString();
    }

    if (error is SessionExpiredFailure || error is AcademicSessionExpired) {
      return loginExpired;
    }

    if (error is RefreshFailureMessageProvider) {
      return error.refreshFailureMessage;
    }

    if (NetworkEpochChanged.from(error) != null) {
      return '网络刚刚切换，请在连接稳定后重试';
    }

    if (error is RouteFailure) return error.reason.message;

    if (error is DioException) {
      final status = error.response?.statusCode;
      if (status == 429) return '请求过于频繁，请稍后重试';
      if (status != null && status >= 500) {
        return '学校服务器暂时不可用（$status），请稍后重试';
      }
      return switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout ||
        DioExceptionType.transformTimeout => '连接超时，请检查网络后重试',
        DioExceptionType.connectionError => '网络连接失败，请检查网络后重试',
        DioExceptionType.badResponse when status != null =>
          '请求失败（HTTP $status），请稍后重试',
        DioExceptionType.cancel => '请求已取消',
        _ => fallback,
      };
    }

    if (error is TimeoutException) return '连接超时，请检查网络后重试';
    if (error is FormatException) return '服务器返回的数据格式异常，请稍后重试';
    if (error is AcademicRequestException) return error.message;
    return fallback;
  }
}
