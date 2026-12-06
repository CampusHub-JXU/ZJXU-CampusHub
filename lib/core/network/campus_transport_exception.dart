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

  @override
  String toString() => 'CampusTransportException(${kind.name}): $message';
}
