import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'campus_network_controller.dart';

/// 单次对比探测记录（已脱敏，不含 Cookie / ST / verify / 学号 / 查询参数）。
@immutable
class CampusDiagnosticProbe {
  const CampusDiagnosticProbe({
    required this.target,
    required this.routeMode,
    required this.networkGeneration,
    required this.transportType,
    required this.dnsSummary,
    required this.fakeIpDetected,
    this.statusCode,
    this.redirectTarget,
    this.errorCode,
    this.latencyMs = 0,
    this.redirectChain = const [],
  });

  factory CampusDiagnosticProbe.fromMap(Map<Object?, Object?> map) {
    return CampusDiagnosticProbe(
      target: _sanitizeUrl(map['target']?.toString() ?? ''),
      routeMode: map['routeMode']?.toString() ?? 'unknown',
      networkGeneration: (map['networkGeneration'] as num?)?.toInt() ?? 0,
      transportType: map['transportType']?.toString() ?? 'none',
      dnsSummary: map['dnsSummary']?.toString() ?? 'none',
      fakeIpDetected: map['fakeIpDetected'] == true,
      statusCode: (map['statusCode'] as num?)?.toInt(),
      redirectTarget: map['redirectTarget'] == null
          ? null
          : _sanitizeUrl(map['redirectTarget'].toString()),
      errorCode: map['errorCode']?.toString(),
      latencyMs: (map['latencyMs'] as num?)?.toInt() ?? 0,
      redirectChain: _parseChain(map['chain']),
    );
  }

  final String target;
  final String routeMode;
  final int networkGeneration;
  final String transportType;
  final String dnsSummary;
  final bool fakeIpDetected;
  final int? statusCode;
  final String? redirectTarget;
  final String? errorCode;
  final int latencyMs;

  /// 重定向链（已脱敏：仅 scheme://host/path），最多 4 跳。
  final List<CampusDiagnosticHop> redirectChain;

  static List<CampusDiagnosticHop> _parseChain(Object? raw) {
    if (raw is! List) return const [];
    final hops = <CampusDiagnosticHop>[];
    for (final entry in raw) {
      if (entry is! Map<Object?, Object?>) continue;
      hops.add(
        CampusDiagnosticHop(
          target: _sanitizeUrl(entry['target']?.toString() ?? ''),
          statusCode: (entry['statusCode'] as num?)?.toInt(),
          errorCode: entry['errorCode']?.toString(),
        ),
      );
    }
    return List<CampusDiagnosticHop>.unmodifiable(hops);
  }

  static String _sanitizeUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return trimmed.split('?').first.split(';').first;
    }
    final cleanPath = uri.path.split(';').first;
    return '${uri.scheme}://${uri.host}$cleanPath';
  }
}

/// 重定向链中的一跳（已脱敏）。
@immutable
class CampusDiagnosticHop {
  const CampusDiagnosticHop({
    required this.target,
    this.statusCode,
    this.errorCode,
  });

  final String target;
  final int? statusCode;
  final String? errorCode;

  @override
  String toString() =>
      '$target status=${statusCode ?? '-'} error=${errorCode ?? '-'}';
}

/// 校园网络直连与代理排查报告（可直接展示并复制给维护者）。
@immutable
class CampusNetworkDiagnosticsReport {
  const CampusNetworkDiagnosticsReport({
    required this.generatedAt,
    required this.platformSupported,
    required this.snapshot,
    required this.probes,
    this.note,
  });

  final DateTime generatedAt;
  final bool platformSupported;
  final CampusNetworkSnapshot? snapshot;
  final List<CampusDiagnosticProbe> probes;
  final String? note;

  /// 输出纯文本脱敏排查报告（绝不含凭据、Cookie、ST/verify、学号或 query 串）。
  String formatReport() {
    final buf = StringBuffer()
      ..writeln('CampusHub 校园网络直连排查报告')
      ..writeln('time=${generatedAt.toUtc().toIso8601String()}')
      ..writeln('platformSupported=$platformSupported');
    final snap = snapshot;
    if (snap == null) {
      buf.writeln('snapshot=unavailable');
    } else {
      buf
        ..writeln('networkGeneration=${snap.generation}')
        ..writeln('hasPhysicalNetwork=${snap.hasPhysicalNetwork}')
        ..writeln('transportType=${snap.transportType}')
        ..writeln('validated=${snap.validated}')
        ..writeln('vpnActive=${snap.vpnActive}')
        ..writeln('defaultNetworkIsVpn=${snap.defaultNetworkIsVpn}')
        ..writeln('ipv4=${snap.hasIpv4} ipv6=${snap.hasIpv6}')
        ..writeln(
          'privateDnsActive=${snap.privateDnsActive} '
          'server=${snap.privateDnsServerName ?? 'none'}',
        )
        ..writeln('vpnBypassPolicyStatus=${snap.vpnBypassPolicyStatus}');
    }
    if (note != null && note!.trim().isNotEmpty) {
      buf.writeln('note=${note!.trim()}');
    }
    for (final probe in probes) {
      buf.writeln(
        'probe target=${probe.target} route=${probe.routeMode} '
        'gen=${probe.networkGeneration} transport=${probe.transportType} '
        'dns=${probe.dnsSummary} fakeIp=${probe.fakeIpDetected} '
        'status=${probe.statusCode ?? '-'} redirect=${probe.redirectTarget ?? '-'} '
        'error=${probe.errorCode ?? '-'} latencyMs=${probe.latencyMs}',
      );
      for (var i = 0; i < probe.redirectChain.length; i++) {
        buf.writeln('  hop${i + 1} ${probe.redirectChain[i]}');
      }
    }
    return buf.toString().trimRight();
  }
}

/// 校园直连诊断服务：调用 Android 原生 `runDiagnostics` 并输出脱敏对比报告。
class CampusNetworkDiagnostics {
  CampusNetworkDiagnostics._();

  static final CampusNetworkDiagnostics instance = CampusNetworkDiagnostics._();

  Future<CampusNetworkDiagnosticsReport> run({
    Future<Map<Object?, Object?>?> Function()? diagnosticsRunner,
    bool? isAndroidOverride,
  }) async {
    final isAndroid = isAndroidOverride ?? Platform.isAndroid;
    final now = DateTime.now();
    if (!isAndroid) {
      return CampusNetworkDiagnosticsReport(
        generatedAt: now,
        platformSupported: false,
        snapshot: CampusNetworkController.instance.snapshot.value,
        probes: const [],
        note: '当前平台不支持 Android 原生物理网络绑定，已降级使用标准 HTTP 客户端。',
      );
    }

    try {
      final raw =
          await (diagnosticsRunner ??
              CampusNetworkController.instance.runDiagnostics)();
      if (raw == null) {
        return CampusNetworkDiagnosticsReport(
          generatedAt: now,
          platformSupported: false,
          snapshot: CampusNetworkController.instance.snapshot.value,
          probes: const [],
          note: '未获取到原生直连通道诊断结果。',
        );
      }
      final snapRaw = raw['snapshot'];
      final snapshot = snapRaw is Map<Object?, Object?>
          ? CampusNetworkSnapshot.fromMap(snapRaw)
          : CampusNetworkController.instance.snapshot.value;
      final probes = <CampusDiagnosticProbe>[];
      final rawProbes = raw['probes'];
      if (rawProbes is List) {
        for (final entry in rawProbes) {
          if (entry is Map<Object?, Object?>) {
            probes.add(CampusDiagnosticProbe.fromMap(entry));
          }
        }
      }
      return CampusNetworkDiagnosticsReport(
        generatedAt: now,
        platformSupported: true,
        snapshot: snapshot,
        probes: List<CampusDiagnosticProbe>.unmodifiable(probes),
        note: snapshot?.isBypassBlocked == true
            ? '当前系统 VPN 策略（始终开启/锁定或禁止绕行）不允许应用旁路直连。'
            : null,
      );
    } on MissingPluginException {
      return CampusNetworkDiagnosticsReport(
        generatedAt: now,
        platformSupported: false,
        snapshot: CampusNetworkController.instance.snapshot.value,
        probes: const [],
        note: '当前运行环境未注册原生直连通道，已降级为标准直连。',
      );
    } catch (error) {
      return CampusNetworkDiagnosticsReport(
        generatedAt: now,
        platformSupported: true,
        snapshot: CampusNetworkController.instance.snapshot.value,
        probes: const [],
        note: '诊断过程出现异常: ${error.runtimeType}',
      );
    }
  }
}
