import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 应用内分功能提醒记录（用于首页汇总通知中心与功能页小红点）。
class FeatureNotificationItem {
  const FeatureNotificationItem({
    required this.id,
    required this.featureId,
    required this.featureLabel,
    required this.title,
    required this.body,
    required this.createdAt,
    this.routeName,
    this.read = false,
  });

  final String id;
  final String featureId;
  final String featureLabel;
  final String title;
  final String body;
  final DateTime createdAt;
  final String? routeName;
  final bool read;

  FeatureNotificationItem copyWith({bool? read}) {
    return FeatureNotificationItem(
      id: id,
      featureId: featureId,
      featureLabel: featureLabel,
      title: title,
      body: body,
      createdAt: createdAt,
      routeName: routeName,
      read: read ?? this.read,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'featureId': featureId,
    'featureLabel': featureLabel,
    'title': title,
    'body': body,
    'createdAt': createdAt.toIso8601String(),
    if (routeName != null) 'routeName': routeName,
    'read': read,
  };

  static FeatureNotificationItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final featureId = raw['featureId'];
    final featureLabel = raw['featureLabel'];
    final title = raw['title'];
    final body = raw['body'];
    final createdAtRaw = raw['createdAt'];
    if (id is! String ||
        featureId is! String ||
        featureLabel is! String ||
        title is! String ||
        body is! String ||
        createdAtRaw is! String) {
      return null;
    }
    final createdAt = DateTime.tryParse(createdAtRaw);
    if (createdAt == null) return null;
    return FeatureNotificationItem(
      id: id,
      featureId: featureId,
      featureLabel: featureLabel,
      title: title,
      body: body,
      createdAt: createdAt,
      routeName: raw['routeName'] is String ? raw['routeName'] as String : null,
      read: raw['read'] == true,
    );
  }
}

/// 轻量应用内分功能提醒收件箱。
///
/// 职责：
/// - 收集各子功能（第二课堂、成绩、宿舍电费等）已触发的提醒，供首页通知中心汇总展示；
/// - 按 `featureId`（与 `FeatureEntryDefinition.id` 一致）向功能页磁贴提供小红点未读数；
/// - 用户点进对应功能页或在通知中心已读时清除对应未读。
class FeatureNotificationInbox {
  FeatureNotificationInbox._();

  static final FeatureNotificationInbox instance = FeatureNotificationInbox._();

  static const _storageKey = 'feature_notification_inbox_v1';
  static const _maxItems = 50;

  final ValueNotifier<List<FeatureNotificationItem>> items = ValueNotifier(
    const <FeatureNotificationItem>[],
  );

  bool _loaded = false;

  int get totalUnreadCount => items.value.where((item) => !item.read).length;

  int unreadCountFor(String featureId) => items.value
      .where((item) => !item.read && item.featureId == featureId)
      .length;

  Future<void> load({bool force = false}) async {
    if (_loaded && !force) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.isEmpty) {
        items.value = const [];
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        items.value = const [];
        return;
      }
      final parsed = <FeatureNotificationItem>[];
      for (final entry in decoded) {
        final item = FeatureNotificationItem.fromJson(entry);
        if (item != null) parsed.add(item);
      }
      items.value = List.unmodifiable(parsed.take(_maxItems));
    } catch (_) {
      items.value = const [];
    }
  }

  Future<void> record({
    required String featureId,
    required String featureLabel,
    required String title,
    required String body,
    String? routeName,
    String? dedupeKey,
    DateTime? now,
  }) async {
    await load();
    final timestamp = now ?? DateTime.now();
    final id =
        dedupeKey ??
        '$featureId:${timestamp.microsecondsSinceEpoch}:${title.hashCode}';
    final next = List<FeatureNotificationItem>.from(items.value)
      ..removeWhere((existing) => existing.id == id)
      ..insert(
        0,
        FeatureNotificationItem(
          id: id,
          featureId: featureId,
          featureLabel: featureLabel,
          title: title,
          body: body,
          routeName: routeName ?? featureId,
          createdAt: timestamp,
          read: false,
        ),
      );
    if (next.length > _maxItems) {
      next.removeRange(_maxItems, next.length);
    }
    await _commit(next);
  }

  Future<void> markRead(String id) async {
    await load();
    var changed = false;
    final next = [
      for (final item in items.value)
        if (item.id == id && !item.read)
          (() {
            changed = true;
            return item.copyWith(read: true);
          })()
        else
          item,
    ];
    if (!changed) return;
    await _commit(next);
  }

  Future<void> markFeatureRead(String featureId) async {
    await load();
    var changed = false;
    final next = [
      for (final item in items.value)
        if (item.featureId == featureId && !item.read)
          (() {
            changed = true;
            return item.copyWith(read: true);
          })()
        else
          item,
    ];
    if (!changed) return;
    await _commit(next);
  }

  Future<void> markAllRead() async {
    await load();
    var changed = false;
    final next = [
      for (final item in items.value)
        if (!item.read)
          (() {
            changed = true;
            return item.copyWith(read: true);
          })()
        else
          item,
    ];
    if (!changed) return;
    await _commit(next);
  }

  Future<void> _commit(List<FeatureNotificationItem> next) async {
    items.value = List.unmodifiable(next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _storageKey,
        jsonEncode([for (final item in next) item.toJson()]),
      );
    } catch (_) {}
  }

  @visibleForTesting
  Future<void> debugReset() async {
    _loaded = false;
    items.value = const [];
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_storageKey);
    } catch (_) {}
  }
}
