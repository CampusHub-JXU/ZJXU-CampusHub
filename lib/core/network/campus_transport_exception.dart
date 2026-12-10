/// Typed transport-layer errors produced by campus HTTP transport
/// (including Android Native Direct Transport).
enum CampusTransportErrorKind {
  vpnPolicyBlocked,
  dnsFailed,
  fakeIpDetected,
  networkUnavailable,
  connectFailed,
  tlsFailed,
  timeout,
  networkChanged,
  cancelled,
  localBackpressure,
  replayBlocked,

  /// Android 网络安全策略（Cleartext / 明文白名单）拒绝了该请求。
  /// 属于**永久性配置错误**：同参数重试不会成功，且不得据此判定登录失效。
  cleartextBlocked,
}

class CampusTransportException implements Exception {
  const CampusTransportException({
    required this.kind,
    required this.message,
    this.networkGeneration,
    this.routeMode,
    this.detail,
  });

  final CampusTransportErrorKind kind;
  final String message;
  final int? networkGeneration;
  final String? routeMode;
  final String? detail;

  /// 永久性传输策略错误：同参数重试不会成功，不得据此判定会话失效，
  /// 也不得自动重试或重复签发 CAS 票据。
  bool get isPermanentPolicy =>
      kind == CampusTransportErrorKind.cleartextBlocked;

  @override
  String toString() => 'CampusTransportException(${kind.name}): $message';
}
