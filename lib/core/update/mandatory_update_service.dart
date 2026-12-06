import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import '../config/app_config.dart';
import '../logging/app_logger.dart';
import '../network/proxy_mode.dart';
import 'mandatory_update_policy.dart';

/// 从可信源拉取强制更新策略 `update-policy.json`（R2 → EdgeOne → GitHub Raw）。
///
/// 任何网络故障 / 5xx / JSON 畸形均向上抛出异常而不构造假阻断策略：
/// 控制端保持 fail-open，绝不会因更新源波动误封正常版本。
class MandatoryUpdateService {
  MandatoryUpdateService({
    Dio? dio,
    List<String>? policyUrls,
    Future<void> Function(Duration delay)? delayFn,
    Random? random,
  }) : _dio = dio ?? _createDefaultDio(),
       _policyUrls = policyUrls ?? defaultPolicyUrls(),
       _delayFn = delayFn ?? Future<void>.delayed,
       _random = random ?? Random();

  static const String repoRawPolicyUrl =
      'https://raw.githubusercontent.com/CampusHub-JXU/ZJXU-CampusHub/main/update-policy.json';

  static List<String> defaultPolicyUrls() => <String>[
    '${AppConfig.updateR2DownloadBaseUrl}/update-policy.json',
    '${AppConfig.updateGithubReleaseMirrorPrefix}$repoRawPolicyUrl',
    repoRawPolicyUrl,
  ];

  final Dio _dio;
  final List<String> _policyUrls;
  final Future<void> Function(Duration delay) _delayFn;
  final Random _random;

  static Dio _createDefaultDio() {
    final client = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
        headers: const <String, String>{
          'Accept': 'application/json',
          'User-Agent': 'JXU-CampusHub-App',
        },
      ),
    );
    applyProxyModeToDio(client, ignoreSystemProxy: false);
    return client;
  }

  /// 依次尝试可信候选源；支持限次数指数退避 + 抖动（仅对瞬时 429/503/超时
  /// 重试，单次冷启动可设 `maxAttemptsPerUrl: 1` 控制首屏阻塞上限）。
  Future<MandatoryUpdatePolicy> fetchPolicy({
    int maxAttemptsPerUrl = 1,
    Duration baseBackoff = const Duration(milliseconds: 500),
  }) async {
    Object? lastError;
    for (final url in _policyUrls) {
      final trimmed = url.trim();
      if (trimmed.isEmpty) continue;
      for (var attempt = 0; attempt < maxAttemptsPerUrl; attempt++) {
        if (attempt > 0) {
          final multiplier = 1 << (attempt - 1);
          final baseMs = min(baseBackoff.inMilliseconds * multiplier, 8000);
          final jitterMs = _random.nextInt(max(1, (baseMs * 0.25).round()));
          await _delayFn(Duration(milliseconds: baseMs + jitterMs));
        }
        try {
          final response = await _dio.get<Object?>(
            trimmed,
            options: Options(
              responseType: ResponseType.json,
              validateStatus: (status) => status != null,
            ),
          );
          final status = response.statusCode ?? 0;
          if (status == 200) {
            final payload = switch (response.data) {
              final Map<Object?, Object?> map => map,
              final String text => jsonDecode(text),
              _ => null,
            };
            final policy = MandatoryUpdatePolicy.tryFromJson(payload);
            if (policy != null) return policy;
            lastError = const FormatException('update-policy.json 格式非法');
            break;
          }
          lastError = 'HTTP $status';
          if (status != 429 && status < 500) break;
        } catch (error) {
          lastError = error;
        }
      }
    }
    AppLogger.instance.network(
      LogLevel.debug,
      '强制更新策略检查未获取有效配置（保持放行或沿用本地缓存）: $lastError',
    );
    throw StateError('无法获取有效的强制更新策略: $lastError');
  }
}
