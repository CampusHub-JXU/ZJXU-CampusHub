import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import '../network/campus_query_operation.dart';
import 'app_logger.dart';

/// Native transport attempt only. Channel elapsed includes native preparation,
/// queueing, response body reads and platform reply delivery.
final class TraceContext {
  TraceContext({
    required this.requestId,
    required this.generation,
    required String method,
    required Uri uri,
  }) : method = _methods.contains(method.toUpperCase())
           ? method.toUpperCase()
           : 'OTHER',
       target = _safeTarget(uri);

  final String requestId;
  final int? generation;
  final String method;
  final String target;

  final CampusQueryOperation? _operation = CampusQueryOperation.current;
  final String? _parentId = currentId;
  String get traceId => _parentId ?? _operation?.traceId ?? requestId;

  static final _zoneKey = Object();
  static final _random = Random.secure();
  static String? get currentId => Zone.current[_zoneKey] as String?;

  static T run<T>(T Function() action) {
    if (currentId != null) return action();
    final id =
        CampusQueryOperation.current?.traceId ??
        '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-'
            '${_random.nextInt(1 << 32).toRadixString(36)}';
    return runZoned(action, zoneValues: {_zoneKey: id});
  }

  static void event(String stage, {String? status, int? generation}) {
    final id = currentId ?? CampusQueryOperation.current?.traceId;
    if (id == null) return;
    AppLogger.instance.recordMinimalEvent(
      'campus_trace',
      stage: stage,
      status: status,
      networkGeneration: generation,
      correlationId: id,
    );
  }

  static const _capacity = 300;
  static final _entries = Queue<Map<String, Object?>>();
  static const _methods = {
    'GET',
    'HEAD',
    'POST',
    'PUT',
    'PATCH',
    'DELETE',
    'OPTIONS',
  };
  static const _errors = {
    'cancelled',
    'generation_changed',
    'transport_busy',
    'replay_blocked',
    'invalid_args',
    'network_unavailable',
    'vpn_policy_blocked',
    'cleartext_blocked',
    'fake_ip_detected',
    'dns_failed',
    'tls_failed',
    'timeout',
    'connect_failed',
    'missing_plugin',
    'invalid_response',
    'channel_failed',
  };
  static const _hosts = {
    'zjxu',
    'ecard',
    'jkjy',
    'jwc',
    'jwzx',
    'lib',
    'libapp',
    'mobilehall',
    'newca',
    'sjjx',
    'twdekt',
    'wap',
    'webvpn',
    'xyk',
    'zhx',
  };
  static const _paths = {
    '/',
    '/cas/login',
    '/cas/logout',
    '/jwglxt/',
    '/jwglxt/zfssologin',
    '/system/resource/code/auth/clogin.jsp',
    '/api/wap/cas_login_back',
  };

  static const _academicPaths = {
    '/jwglxt/xtgl/index_initMenu.html',
    '/jwglxt/kbcx/xskbcx_cxXsKb.html',
    '/jwglxt/cjcx/cjcx_cxDgXscj.html',
    '/jwglxt/kwgl/kscx_cxXsksxxIndex.html',
  };

  static String _safeTarget(Uri uri) {
    final host = uri.host.toLowerCase();
    final label = host.split('.').first;
    final knownHost =
        host == 'zjxu.edu.cn' ||
        (_hosts.contains(label) && host == '$label.zjxu.edu.cn');
    final path = uri.path.isEmpty ? '/' : uri.path;
    final knownPath =
        _paths.contains(path) ||
        (host == 'jwzx.zjxu.edu.cn' && _academicPaths.contains(path));
    return '${knownHost ? host : '*.zjxu.edu.cn'}'
        '${knownPath ? path : '/<redacted>'}';
  }

  void record({
    required int channelMs,
    Map<Object?, Object?>? envelope,
    String? errorCode,
  }) {
    final observedGeneration =
        envelope?['networkGeneration'] ?? envelope?['generation'];
    final nativeMs = envelope?['t_native_net_ms'];
    final status = envelope?['statusCode'];
    if (_entries.length == _capacity) _entries.removeFirst();
    _entries.addLast({
      'traceId': traceId,
      'requestId': requestId,
      if (_operation case final operation?) 'replay': operation.attempt,
      'epochId': observedGeneration is int ? observedGeneration : generation,
      if (generation != null) 'expectedEpochId': generation,
      'epochSource': observedGeneration is int
          ? 'native'
          : generation == null
          ? 'unknown'
          : 'expected',
      'method': method,
      'target': target,
      if (status is int) 'statusCode': status,
      if (errorCode != null)
        'errorCode': _errors.contains(errorCode) ? errorCode : 'other',
      't_channel_ms': channelMs,
      if (nativeMs is int && nativeMs >= 0) 't_native_net_ms': nativeMs,
    });
  }

  static String formatRecent() => _entries.map(jsonEncode).join('\n');
}
