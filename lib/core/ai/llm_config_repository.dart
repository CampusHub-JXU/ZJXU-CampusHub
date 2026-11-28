import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../logging/app_logger.dart';
import 'llm_profile.dart';

class LlmConfigRepository {
  LlmConfigRepository({
    this._preferences,
    this._secureStorage = const FlutterSecureStorage(),
  });

  static const _configKey = 'jxu_llm_config';
  static const _apiKeyPrefix = 'jxu_llm_api_key_';

  final SharedPreferences? _preferences;
  final FlutterSecureStorage _secureStorage;

  Future<({List<LlmProfile> profiles, String? activeProfileId})?>
  loadConfiguration() async {
    final preferences = _preferences ?? await SharedPreferences.getInstance();
    final raw = preferences.getString(_configKey);
    if (raw == null) return null;

    try {
      final config = jsonDecode(raw);
      if (config is! Map<String, dynamic>) {
        throw const FormatException('AI 配置根节点不是对象');
      }
      final rawProfiles = config['profiles'];
      if (rawProfiles is! List<dynamic>) {
        throw const FormatException('AI 配置缺少 profiles 列表');
      }
      final profiles = rawProfiles
          .map(
            (item) =>
                LlmProfile.fromJson(Map<String, dynamic>.from(item as Map)),
          )
          .toList();
      final activeId = config['activeProfileId'];
      return (
        profiles: profiles,
        activeProfileId: activeId is String ? activeId : null,
      );
    } catch (error, stackTrace) {
      AppLogger.instance.log(
        LogLevel.warn,
        LogCategory.general,
        'AI 配置解析失败，将回退默认配置',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  Future<void> saveConfiguration({
    required List<LlmProfile> profiles,
    required String? activeProfileId,
  }) async {
    final preferences = _preferences ?? await SharedPreferences.getInstance();
    final encoded = jsonEncode({
      'profiles': profiles.map((profile) => profile.toJson()).toList(),
      'activeProfileId': activeProfileId,
    });
    try {
      if (!await preferences.setString(_configKey, encoded)) {
        throw StateError('无法保存 AI 服务配置');
      }
    } catch (_) {
      await preferences.reload();
      rethrow;
    }
  }

  Future<String?> readApiKey(String profileId) =>
      _secureStorage.read(key: '$_apiKeyPrefix$profileId');

  Future<void> writeApiKey(String profileId, String? apiKey) {
    final key = '$_apiKeyPrefix$profileId';
    if (apiKey == null || apiKey.isEmpty) {
      return _secureStorage.delete(key: key);
    }
    return _secureStorage.write(key: key, value: apiKey);
  }
}
