/// 强制更新最低版本策略模型（schema v1）。
///
/// 清单形如：
/// ```json
/// {
///   "schemaVersion": 1,
///   "minSupportedVersionCode": 1,
///   "minSupportedVersionCodeByAbi": {
///     "armeabi-v7a": 3072,
///     "arm64-v8a": 4072
///   },
///   "updatedAt": "2026-12-06T00:00:00Z",
///   "message": "当前版本存在严重问题，请更新后继续使用。",
///   "releaseTag": "v1.2.2"
/// }
/// ```
class MandatoryUpdatePolicy {
  const MandatoryUpdatePolicy({
    required this.schemaVersion,
    required this.minSupportedVersionCode,
    required this.updatedAt,
    this.minSupportedVersionCodeByAbi = const <String, int>{},
    this.message,
    this.releaseTag,
  });

  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final int minSupportedVersionCode;
  final Map<String, int> minSupportedVersionCodeByAbi;
  final DateTime updatedAt;
  final String? message;
  final String? releaseTag;

  /// 解析当前设备 ABI 对应的最低允许 `versionCode`。
  ///
  /// Flutter `--split-per-abi` 会为 `armeabi-v7a` 加 `+1000`、为 `arm64-v8a`
  /// 加 `+2000`（见 `android/app/build.gradle.kts` / Flutter Gradle 插件规则），
  /// 若策略显式给出分 ABI 阈值则优先按 ABI 判定，否则回退到通用阈值。
  int thresholdForAbi(String? abi) {
    final normalizedAbi = abi?.trim();
    if (normalizedAbi != null && normalizedAbi.isNotEmpty) {
      final abiThreshold = minSupportedVersionCodeByAbi[normalizedAbi];
      if (abiThreshold != null && abiThreshold >= 1) {
        return abiThreshold;
      }
    }
    return minSupportedVersionCode;
  }

  bool isVersionBlocked({required int versionCode, String? abi}) {
    if (versionCode <= 0) return false;
    return versionCode < thresholdForAbi(abi);
  }

  /// 严格解析策略 JSON；结构缺失或字段不合法返回 null（fail-open，
  /// 避免服务端配置失误或脏缓存封禁正常版本）。
  static MandatoryUpdatePolicy? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final schemaVersion = raw['schemaVersion'];
    final minCode = raw['minSupportedVersionCode'];
    final updatedAtRaw = raw['updatedAt'];
    if (schemaVersion is! int || schemaVersion != currentSchemaVersion) {
      return null;
    }
    if (minCode is! int || minCode < 1) {
      return null;
    }
    if (updatedAtRaw is! String) return null;
    final updatedAt = DateTime.tryParse(updatedAtRaw.trim())?.toUtc();
    if (updatedAt == null) return null;

    final byAbi = <String, int>{};
    final rawByAbi = raw['minSupportedVersionCodeByAbi'];
    if (rawByAbi != null) {
      if (rawByAbi is! Map) return null;
      for (final entry in rawByAbi.entries) {
        final key = entry.key;
        final val = entry.value;
        if (key is! String) continue;
        final trimmedKey = key.trim();
        if (trimmedKey.isEmpty || val is! int || val < 1) continue;
        byAbi[trimmedKey] = val;
      }
    }

    String? cleanText(Object? value, int maxLength) {
      if (value is! String) return null;
      final trimmed = value.trim();
      if (trimmed.isEmpty) return null;
      return trimmed.length <= maxLength
          ? trimmed
          : trimmed.substring(0, maxLength);
    }

    return MandatoryUpdatePolicy(
      schemaVersion: schemaVersion,
      minSupportedVersionCode: minCode,
      minSupportedVersionCodeByAbi: Map<String, int>.unmodifiable(byAbi),
      updatedAt: updatedAt,
      message: cleanText(raw['message'], 300),
      releaseTag: cleanText(raw['releaseTag'], 64),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': schemaVersion,
    'minSupportedVersionCode': minSupportedVersionCode,
    if (minSupportedVersionCodeByAbi.isNotEmpty)
      'minSupportedVersionCodeByAbi': minSupportedVersionCodeByAbi,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    if (message != null) 'message': message,
    if (releaseTag != null) 'releaseTag': releaseTag,
  };
}
