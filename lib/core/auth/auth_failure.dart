import 'dart:async';
import 'dart:io' show SocketException, TlsException;

import 'package:dio/dio.dart';

import '../network/campus_transport_exception.dart';

/// 认证/登录失败的共用分类。
///
/// 分类严格区分网络、VPN、服务端、限流、凭据、验证码、协议、误判与
/// 业务会话过期，防止把网络或协议误判当成密码错误或错误清会话。
enum AuthFailureKind {
  /// 验证码图片未成功加载，尚未提交验证码或凭据。
  captchaLoadFailed,

  /// 验证码错误/失效，明确可提示用户刷新验证码。
  captchaRejected,

  /// 明确的账号或密码错误（仅当服务端返回可靠文案时）。
  invalidCredentials,

  /// 服务端明确提示账号已锁定，不能按本次输错密码计数。
  accountLocked,

  /// DNS 解析失败、Fake-IP DNS 污染或底层 socket 连接失败。
  dnsOrConnectionFailed,

  /// 网络不可达（离线、无可用通道、TLS/证书异常）。
  networkUnavailable,

  /// 系统 VPN / 代理策略导致的路由失败（例如禁止绕行或 lockdown VPN）。
  vpnRouteFailed,

  /// 传输层永久策略错误（例如 Android 禁止该域名的明文 HTTP）。
  /// 同参数重试不会成功，也不得据此判定会话失效。
  transportPolicyBlocked,

  /// 请求超时（连接/发送/接收超时或显式 [TimeoutException]）。
  timeout,

  /// The local transport rejected the request before sending it.
  localBackpressure,

  /// 服务端 5xx 或校园服务内部异常。
  serverError,

  /// 服务端明确限流（HTTP 429 / 503 Retry-After）。
  serverRateLimited,

  /// 客户端自动恢复熔断开启（仅作用于自动恢复，不阻断人工登录）。
  autoRecoveryCircuitOpen,

  /// 协议/页面结构变化或正向身份校验失败。
  protocolParseError,

  /// 登录页分类冲突或误判保护触发。
  loginPageMisclassified,

  /// CAS 统一认证会话过期。
  casSessionExpired,

  /// 教务业务会话过期。
  academicSessionExpired,

  /// 过期操作：账号/epoch/challenge/网络代次已变化或被取消，结果必须丢弃。
  staleOperation,

  /// 登录 POST 看似成功，但随后的会话校验被打回登录页（出口 IP/NAT 变化等）。
  sessionNotRetained,

  /// 无法可靠归类的失败。
  unknown;

  /// 向后兼容别名（协议变化 / 服务端限流）。
  static const AuthFailureKind protocolChanged = protocolParseError;
  static const AuthFailureKind rateLimited = serverRateLimited;

  /// 是否属于网络 / 传输链路问题（网络切换后应重评，绝不计密码错误）。
  bool get isNetworkRelated => switch (this) {
    dnsOrConnectionFailed ||
    networkUnavailable ||
    vpnRouteFailed ||
    timeout => true,
    _ => false,
  };

  /// 是否属于明确的账号或密码错误（唯一可累计「3 次暂停自动登录」的类型）。
  bool get isIdentityError => this == invalidCredentials;

  /// 是否属于服务端或客户端明确阻断的限流 / 熔断类。
  bool get isRateLimitOrCircuit =>
      this == serverRateLimited || this == autoRecoveryCircuitOpen;

  /// 该失败本身是否可作为撤销本地身份的直接证据。
  /// 网络错误、5xx、协议误判、限流绝不得撤销用户身份。
  bool get canRevokeSession => switch (this) {
    invalidCredentials || casSessionExpired || academicSessionExpired => true,
    _ => false,
  };
}

abstract interface class AuthFailureException implements Exception {
  AuthFailureKind get failureKind;
}

/// 共享失败分类器。纯函数，无副作用、无网络、无日志（避免敏感串外泄）。
class AuthFailureClassifier {
  const AuthFailureClassifier._();

  /// 仅凭传输层错误对象的类型分类；不是网络语义的错误返回 [AuthFailureKind.unknown]。
  static AuthFailureKind fromTransport(Object? error) {
    if (error is AuthFailureException) return error.failureKind;
    if (error is CampusTransportException) {
      return _fromCampusTransport(error.kind);
    }
    if (error is TimeoutException) return AuthFailureKind.timeout;
    if (error is SocketException) return AuthFailureKind.dnsOrConnectionFailed;
    if (error is TlsException) return AuthFailureKind.networkUnavailable;
    if (error is DioException) {
      if (error.type == DioExceptionType.cancel) {
        return AuthFailureKind.staleOperation;
      }
      if (error.error is CampusTransportException) {
        return _fromCampusTransport(
          (error.error as CampusTransportException).kind,
        );
      }
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.transformTimeout:
          return AuthFailureKind.timeout;
        case DioExceptionType.connectionError:
          final inner = error.error;
          if (inner is SocketException) {
            return AuthFailureKind.dnsOrConnectionFailed;
          }
          final msg = '${error.message ?? ''} ${inner ?? ''}'.toLowerCase();
          if (msg.contains('failed host lookup') ||
              msg.contains('dns') ||
              msg.contains('connection refused') ||
              msg.contains('connection reset')) {
            return AuthFailureKind.dnsOrConnectionFailed;
          }
          return AuthFailureKind.networkUnavailable;
        case DioExceptionType.badCertificate:
          return AuthFailureKind.networkUnavailable;
        case DioExceptionType.badResponse:
          return fromHttpResponse(
            error.response?.statusCode,
            retryAfter: error.response?.headers.value('retry-after'),
          );
        case DioExceptionType.cancel:
          return AuthFailureKind.staleOperation;
        case DioExceptionType.unknown:
          return fromTransport(error.error);
      }
    }
    return AuthFailureKind.unknown;
  }

  static AuthFailureKind fromHttpResponse(int? status, {String? retryAfter}) {
    if (status == 429 ||
        (status == 503 && retryAfter?.trim().isNotEmpty == true)) {
      return AuthFailureKind.serverRateLimited;
    }
    if (status != null && status >= 500 && status < 600) {
      return AuthFailureKind.serverError;
    }
    return AuthFailureKind.unknown;
  }

  static AuthFailureKind _fromCampusTransport(
    CampusTransportErrorKind kind,
  ) => switch (kind) {
    CampusTransportErrorKind.vpnPolicyBlocked => AuthFailureKind.vpnRouteFailed,
    CampusTransportErrorKind.dnsFailed ||
    CampusTransportErrorKind.fakeIpDetected ||
    CampusTransportErrorKind.connectFailed =>
      AuthFailureKind.dnsOrConnectionFailed,
    CampusTransportErrorKind.networkUnavailable ||
    CampusTransportErrorKind.tlsFailed => AuthFailureKind.networkUnavailable,
    CampusTransportErrorKind.timeout => AuthFailureKind.timeout,
    CampusTransportErrorKind.localBackpressure =>
      AuthFailureKind.localBackpressure,
    CampusTransportErrorKind.cleartextBlocked ||
    CampusTransportErrorKind.replayBlocked =>
      AuthFailureKind.transportPolicyBlocked,
    CampusTransportErrorKind.networkChanged ||
    CampusTransportErrorKind.cancelled => AuthFailureKind.staleOperation,
  };

  /// 从登录失败页面 HTML 中按可靠标记分类。
  ///
  /// 只在明确文案命中时给出具体分类；诸如「请检查账号、密码和验证码」这类
  /// 同时提到密码的兜底文案不会被归类为密码错误。
  static AuthFailureKind fromLoginHtml(String html) {
    if (html.isEmpty) return AuthFailureKind.unknown;
    // A login form often contains these words in labels and placeholders. Only
    // classify text visible to the user; markup, comments, and script prompts
    // are not evidence that the submitted challenge was rejected.
    final visibleText = html
        .replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ')
        .replaceAll(
          RegExp(r'<(script|style)\b[^>]*>[\s\S]*?</\1>', caseSensitive: false),
          ' ',
        )
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ');
    if (RegExp(r'(?:账号|账户|用户)(?:已被|已|被)锁定').hasMatch(visibleText)) {
      return AuthFailureKind.accountLocked;
    }
    if (visibleText.contains('系统维护中') || visibleText.contains('夜间维护中')) {
      return AuthFailureKind.serverError;
    }
    if (visibleText.contains('NoSuchFlowExecutionException') ||
        visibleText.contains('登录流程已过期')) {
      return AuthFailureKind.staleOperation;
    }
    if (_captchaMarkers.any(visibleText.contains)) {
      return AuthFailureKind.captchaRejected;
    }
    if (_invalidCredentialMarkers.any(visibleText.contains)) {
      return AuthFailureKind.invalidCredentials;
    }
    return AuthFailureKind.unknown;
  }

  static const List<String> _captchaMarkers = <String>[
    '验证码错误',
    '验证码已失效',
    '验证码不正确',
    '验证码失效',
    '验证码输入错误',
  ];

  static const List<String> _invalidCredentialMarkers = <String>[
    '用户名或密码错误',
    '账号或密码错误',
    '密码错误',
    '用户名不存在',
    '账号不存在',
    '用户不存在',
  ];

  /// 组合分类。优先级：stale → 传输错误 → 协议/误判 → 可靠 HTML 文案 → unknown。
  static AuthFailureKind classify({
    Object? error,
    String? html,
    bool stale = false,
    bool protocolChanged = false,
    bool loginMisclassified = false,
  }) {
    if (stale) return AuthFailureKind.staleOperation;
    final transport = fromTransport(error);
    if (transport != AuthFailureKind.unknown) return transport;
    if (loginMisclassified) return AuthFailureKind.loginPageMisclassified;
    if (protocolChanged) return AuthFailureKind.protocolParseError;
    if (html != null && html.isNotEmpty) {
      final htmlKind = fromLoginHtml(html);
      if (htmlKind != AuthFailureKind.unknown) return htmlKind;
    }
    return AuthFailureKind.unknown;
  }
}
