import 'dart:convert';
import 'dart:ffi' show Abi;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import '../logging/app_logger.dart';
import 'update_model.dart';

abstract interface class UpdateSource {
  Future<AppRelease> fetchLatestRelease();
}

class UpdateSourceUnavailableException implements Exception {
  const UpdateSourceUnavailableException(this.message);

  final String message;

  @override
  String toString() => message;
}

class DisabledUpdateSource implements UpdateSource {
  const DisabledUpdateSource();

  @override
  Future<AppRelease> fetchLatestRelease() {
    throw StateError('在线更新未启用。');
  }
}

class RemoteManifestUpdateSource implements UpdateSource {
  const RemoteManifestUpdateSource({
    required this.dio,
    required this.manifestUrl,
  });

  final Dio dio;
  final String manifestUrl;

  @override
  Future<AppRelease> fetchLatestRelease() async {
    final response = await dio.get<Map<String, dynamic>>(manifestUrl);
    final data = response.data;
    if (data == null) {
      throw const FormatException('更新清单响应为空。');
    }
    return AppRelease.fromJson(data);
  }
}

class GitHubReleaseUpdateSource implements UpdateSource {
  const GitHubReleaseUpdateSource({
    required this.dio,
    required this.latestReleaseApiUrl,
    this.latestReleaseFallbackApiUrls = const <String>[],
    required this.releaseMirrorPrefix,
    this.deviceAbiProvider = deviceAbiSuffix,
    @visibleForTesting this.r2BaseUrl = AppConfig.updateR2DownloadBaseUrl,
  });

  final Dio dio;
  final String latestReleaseApiUrl;
  final List<String> latestReleaseFallbackApiUrls;
  final String releaseMirrorPrefix;
  final String? Function() deviceAbiProvider;

  /// R2 分发域名根地址（无尾部斜杠与否均可，使用时归一化）。仅测试注入。
  final String r2BaseUrl;

  @override
  Future<AppRelease> fetchLatestRelease() async {
    Object? lastFailure;
    for (final apiUrl in _candidateApiUrls()) {
      try {
        final response = await dio.get<Map<String, dynamic>>(
          apiUrl,
          options: Options(validateStatus: (status) => status != null),
        );
        final statusCode = response.statusCode ?? 0;
        if (statusCode < 200 || statusCode >= 300) {
          lastFailure = 'HTTP $statusCode';
          continue;
        }
        return await _parseRelease(response.data);
      } on DioException catch (error) {
        lastFailure = error.message ?? error.type.name;
      }
    }
    final suffix = lastFailure == null ? '' : ': $lastFailure';
    throw UpdateSourceUnavailableException('GitHub Release 暂不可用$suffix');
  }

  List<String> _candidateApiUrls() {
    final seen = <String>{};
    return <String>[latestReleaseApiUrl, ...latestReleaseFallbackApiUrls]
        .map((url) => url.trim())
        .where((url) => url.isNotEmpty && seen.add(url))
        .toList(growable: false);
  }

  Future<AppRelease> _parseRelease(Map<String, dynamic>? data) async {
    if (data == null) {
      throw const FormatException('GitHub Release 响应为空。');
    }

    final tagName = (data['tag_name'] as String? ?? '').trim();
    final releaseUrl = _mirrorUrl((data['html_url'] as String? ?? '').trim());
    final assets = data['assets'] is List
        ? (data['assets'] as List).whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    final selectedApk = _bestApkAssetForDevice(assets);
    final apkAsset = selectedApk ?? _firstOrNull(assets);
    final fallbackAsset = _firstOrNull(assets);
    final downloadUrl = _mirrorUrl(
      ((apkAsset ?? fallbackAsset)?['browser_download_url'] as String? ?? '')
          .trim(),
    );
    if (tagName.isEmpty) {
      throw const FormatException('GitHub Release 缺少 tag_name。');
    }
    if (downloadUrl.isEmpty && releaseUrl.isEmpty) {
      throw const FormatException('GitHub Release 缺少下载地址。');
    }

    final selectedSha = AppRelease.normalizeSha256(selectedApk?['digest']);
    final deltaPatches = await _fetchDeltaPatches(
      assets,
      tagName: tagName,
      expectedTargetSha256: selectedSha,
    );

    return AppRelease(
      version: AppRelease.normalizeVersion(tagName),
      changelog: (data['body'] as String? ?? '').trim(),
      downloadUrl: downloadUrl,
      releaseUrl: releaseUrl,
      publishedAt:
          DateTime.tryParse((data['published_at'] as String? ?? '').trim()) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      // 应用内受管下载只信任**选中 APK 资产**的规范官方 URL（未镜像改写）；
      // 其余可选元数据缺失 / 非法时静默为 null，不影响整条清单。
      canonicalAssetUrl: _assetString(selectedApk, 'browser_download_url'),
      assetId: selectedApk?['id'] is int ? selectedApk!['id'] as int : null,
      assetFileName: _assetString(selectedApk, 'name'),
      assetSizeBytes: _assetPositiveInt(selectedApk, 'size'),
      assetSha256: selectedSha,
      r2MirrorAvailable: _hasR2MirrorMarker(assets),
      deltaPatches: deltaPatches,
    );
  }

  Future<List<DeltaPatchEntry>> _fetchDeltaPatches(
    List<Map<String, dynamic>> assets, {
    required String tagName,
    String? expectedTargetSha256,
  }) async {
    Map<String, dynamic>? manifestAsset;
    for (final asset in assets) {
      if (asset['name'] == 'delta-manifest.json') {
        manifestAsset = asset;
        break;
      }
    }
    if (manifestAsset == null) return const <DeltaPatchEntry>[];
    final rawUrl = _assetString(manifestAsset, 'browser_download_url');
    if (rawUrl == null ||
        !rawUrl.startsWith(
          'https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download/$tagName/',
        )) {
      return const <DeltaPatchEntry>[];
    }

    final assetNames = <String>{
      for (final asset in assets)
        if (asset['name'] is String) asset['name'] as String,
    };

    final expectedManifestSha256 = _manifestAssetSha256(manifestAsset);
    final candidates = _deltaManifestCandidates(
      rawUrl: rawUrl,
      tagName: tagName,
      hasR2Mirror: _hasR2MirrorMarker(assets),
    );

    String? failureCategory;
    var payloadAccepted = false;
    for (final url in candidates) {
      try {
        final response = await dio.get<Object?>(
          url,
          options: Options(
            responseType: ResponseType.bytes,
            validateStatus: (status) => status != null,
            connectTimeout: const Duration(seconds: 6),
            receiveTimeout: const Duration(seconds: 6),
          ),
        );
        if (response.statusCode != 200) {
          failureCategory = 'http';
          continue;
        }
        final data = response.data;
        final bytes = data is Uint8List
            ? data
            : data is List<int>
            ? Uint8List.fromList(data)
            : null;
        if (bytes == null) {
          failureCategory = 'shape';
          continue;
        }
        if (expectedManifestSha256 != null) {
          final actual = sha256.convert(bytes).toString();
          if (actual != expectedManifestSha256) {
            AppLogger.instance.warn('差分清单摘要不匹配 ($tagName)：跳过该候选源');
            failureCategory = 'digest';
            continue;
          }
        }
        Object? decoded;
        try {
          decoded = jsonDecode(utf8.decode(bytes));
        } catch (_) {
          failureCategory = 'shape';
          continue;
        }
        if (decoded is! Map<String, dynamic>) {
          failureCategory = 'shape';
          continue;
        }
        final payload = decoded;
        if (payload['schema'] != 1 || payload['targetTag'] != tagName) {
          failureCategory = 'schema';
          continue;
        }
        payloadAccepted = true;
        final rawPatches = payload['patches'];
        if (rawPatches is! List) return const <DeltaPatchEntry>[];
        final entries = <DeltaPatchEntry>[];
        for (final item in rawPatches.whereType<Map<String, dynamic>>()) {
          final entry = DeltaPatchEntry.tryFromManifestJson(
            item,
            targetTag: tagName,
            trustedRepoBaseUrl: 'https://github.com/CampusHub-JXU/ZJXU-CampusHub/releases/download',
          );
          if (entry == null) continue;
          if (!assetNames.contains(entry.fileName)) continue;
          if (expectedTargetSha256 != null &&
              entry.targetSha256 != expectedTargetSha256) {
            continue;
          }
          entries.add(entry);
        }
        if (entries.isEmpty) {
          AppLogger.instance.debug('差分清单无可用补丁 ($tagName)：零匹配条目');
        }
        return List<DeltaPatchEntry>.unmodifiable(entries);
      } catch (_) {
        // 差分清单失败绝不阻断普通版本更新检查
        failureCategory ??= 'network';
      }
    }
    if (!payloadAccepted) {
      AppLogger.instance.warn(
        '差分清单不可用 ($tagName)：${failureCategory ?? 'network'}',
      );
    }
    return const <DeltaPatchEntry>[];
  }

  /// 差分清单候选地址，按优先级排序并去重：
  /// 1. R2 镜像（仅当发布资产含 R2 标记时，对应全量包已确认镜像到 R2）；
  /// 2. EdgeOne 等镜像前缀改写后的规范地址；
  /// 3. GitHub 规范地址本身。
  List<String> _deltaManifestCandidates({
    required String rawUrl,
    required String tagName,
    required bool hasR2Mirror,
  }) {
    final seen = <String>{};
    final urls = <String>[];
    void add(String url) {
      final trimmed = url.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) urls.add(trimmed);
    }

    if (hasR2Mirror) {
      final base = r2BaseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
      final uri = Uri.tryParse(base);
      if (uri != null &&
          uri.scheme == 'https' &&
          RegExp(r'^v[0-9]+\.[0-9]+\.[0-9]+$').hasMatch(tagName)) {
        add('$base/$tagName/delta-manifest.json');
      }
    }
    add(_mirrorUrl(rawUrl));
    add(rawUrl);
    return urls;
  }

  /// GitHub 资产 `digest` 字段形如 `sha256:<64hex>`；缺失或非 sha256 时返回
  /// null（视为无摘要可校验，不阻断）。
  static String? _manifestAssetSha256(Map<String, dynamic> asset) {
    final digest = asset['digest'];
    if (digest is! String) return null;
    final match = RegExp(r'^sha256:([0-9a-fA-F]{64})$').firstMatch(digest);
    return match?.group(1)?.toLowerCase();
  }

  /// 发布流水线只有在 R2 对象上传并校验成功后才附加标记资产；仅检查资产名，
  /// 不额外请求其内容。
  bool _hasR2MirrorMarker(List<Map<String, dynamic>> assets) {
    for (final asset in assets) {
      if (asset['name'] == AppConfig.updateR2MirrorMarkerAssetName) return true;
    }
    return false;
  }

  String? _assetString(Map<String, dynamic>? asset, String key) {
    final value = asset?[key];
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  int? _assetPositiveInt(Map<String, dynamic>? asset, String key) {
    final value = asset?[key];
    if (value is! int || value <= 0) return null;
    return value;
  }

  bool _isApkAsset(Map<String, dynamic> asset) {
    final name = (asset['name'] as String? ?? '').toLowerCase();
    return name.endsWith('.apk');
  }

  /// Pick the best APK asset for this device's ABI.
  /// Priority: matching arch-specific APK > first APK.
  Map<String, dynamic>? _bestApkAssetForDevice(
    List<Map<String, dynamic>> assets,
  ) {
    final apks = assets.where(_isApkAsset).toList();
    if (apks.isEmpty) return null;

    final deviceAbi = deviceAbiProvider();

    // 1. Try arch-specific match first.
    if (deviceAbi != null) {
      for (final asset in apks) {
        final name = (asset['name'] as String? ?? '').toLowerCase();
        if (name.contains(deviceAbi)) return asset;
      }
    }

    // 2. Fall back to first APK.
    return apks.first;
  }

  /// Returns the ABI suffix used in our APK filenames, or null if unknown.
  String _mirrorUrl(String rawUrl) {
    if (rawUrl.isEmpty) return '';
    if (releaseMirrorPrefix.isEmpty || rawUrl.startsWith(releaseMirrorPrefix)) {
      return rawUrl;
    }
    return '$releaseMirrorPrefix$rawUrl';
  }

  Map<String, dynamic>? _firstOrNull(Iterable<Map<String, dynamic>> values) {
    final iterator = values.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}

/// 当前设备 ABI 对应的 APK 文件名后缀（`arm64-v8a` / `armeabi-v7a`），
/// 未知 ABI（含非 Android / 桌面测试环境）返回 null。
///
/// 供 GitHub Release 资产选择与应用内受管下载复用，保持同一套 ABI 逻辑。
String? deviceAbiSuffix() {
  final abi = Abi.current();
  if (abi == Abi.androidArm64) return 'arm64-v8a';
  if (abi == Abi.androidArm) return 'armeabi-v7a';
  return null;
}
