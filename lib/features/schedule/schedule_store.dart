import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/academic/schedule_cache_snapshot.dart';
import '../../core/academic/schedule_date_override.dart';
import '../../core/academic/schedule_model.dart';
import '../../core/academic/schedule_projection.dart';
import '../../core/semester/schedule_term_context.dart';
import 'schedule_identity.dart';

String scheduleScopeKey(String owner, ScheduleTermContext term) =>
    '$owner|${term.academicYear}|${term.term}';

/// Persistence boundary for the schedule facade. Only foreground edits write
/// the local records. Both app and background refresh can write the remote cache.
class ScheduleStore {
  static const _remoteKey = 'zjxu_schedule_cache_snapshots_v1';
  static const _localPrefix = 'zjxu_schedule_date_overrides_v1:';
  static const _customCoursesPrefix = 'zjxu_schedule_custom_courses_v1:';

  final _remote = <String, ScheduleCacheSnapshot>{};
  final _legacy = <String, List<ScheduleDateOverride>>{};
  final _local = <String, Map<String, ScheduleDateOverride>>{};
  final _customCourses = <String, Map<String, CourseEntry>>{};
  Future<void> _tail = Future<void>.value();
  bool _restored = false;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> ensureRestored() => _restored ? Future.value() : restore();

  Future<void> restore() => _serialize(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    _remote.clear();
    _legacy.clear();
    _local.clear();
    _customCourses.clear();

    for (final entry in _decodeObject(prefs.get(_remoteKey)).entries) {
      final record = entry.value;
      if (record is! Map<String, dynamic>) continue;
      final owner = record['studentId'];
      final termJson = record['termContext'];
      if (owner is! String ||
          owner.isEmpty ||
          termJson is! Map<String, dynamic>) {
        continue;
      }
      final year = termJson['academicYear'];
      final termCode = termJson['term'];
      if (year is! int || termCode is! int) continue;
      final term = ScheduleTermContext(academicYear: year, term: termCode);
      if (entry.key != scheduleScopeKey(owner, term)) {
        continue;
      }
      final rows = record['dateOverrides'];
      final overrides = rows is List
          ? _readOverrides(rows)
          : const <ScheduleDateOverride>[];
      if (overrides.isNotEmpty) _legacy[entry.key] = overrides;
      try {
        _remote[entry.key] = ScheduleCacheSnapshot.fromJson({
          ...record,
          'dateOverrides': const [],
        });
      } catch (_) {
        // A malformed remote entry cannot discard local edits or other terms.
        if (overrides.isNotEmpty) {
          _remote[entry.key] = ScheduleCacheSnapshot.empty(
            studentId: owner,
            termContext: term,
          );
        }
      }
    }
    for (final key in prefs.getKeys().where(
      (k) => k.startsWith(_localPrefix),
    )) {
      _local[key.substring(_localPrefix.length)] = _readLocalOverrides(
        prefs.get(key),
      );
    }
    for (final key in prefs.getKeys().where(
      (k) => k.startsWith(_customCoursesPrefix),
    )) {
      _customCourses[key.substring(_customCoursesPrefix.length)] =
          _readCustomCourses(prefs.get(key));
    }
    _restored = true;
  });

  ScheduleCacheSnapshot? readRemote(String owner, ScheduleTermContext term) =>
      _remote[scheduleScopeKey(owner, term)];

  ScheduleCacheSnapshot project(ScheduleCacheSnapshot remote) {
    final scope = scheduleScopeKey(remote.studentId, remote.termContext);
    return projectScheduleSnapshot(
      remote,
      _overridesFor(scope),
      customCourses: _customCoursesFor(scope),
    );
  }

  ScheduleCacheSnapshot? read(String owner, ScheduleTermContext term) {
    final remote = readRemote(owner, term);
    if (remote != null) return project(remote);
    final empty = ScheduleCacheSnapshot.empty(
      studentId: owner,
      termContext: term,
    );
    final projected = project(empty);
    return projected.hasData ? projected : null;
  }

  Iterable<ScheduleDateOverride> _overridesFor(String scope) =>
      _local[scope]?.values ?? _legacy[scope] ?? const [];

  Iterable<CourseEntry> _customCoursesFor(String scope) =>
      _customCourses[scope]?.values ?? const [];

  /// Refreshes the remote cache without writing the local records. The v1 JSON
  /// may still carry legacy edits that have not been migrated by an edit yet.
  Future<bool> writeRemote(
    ScheduleCacheSnapshot snapshot, {
    required String owner,
    required int revision,
    required Future<void> Function()? beforeWrite,
  }) => _serialize(() async {
    if (snapshot.studentId != owner ||
        !isScheduleIdentityCurrent(owner, revision)) {
      return false;
    }
    final prefs = await SharedPreferences.getInstance();
    final scope = scheduleScopeKey(owner, snapshot.termContext);
    final sanitizedCourses = snapshot.courses
        .where((course) => !course.isCustom)
        .toList();
    final remote = snapshot.copyWith(
      courses: sanitizedCourses,
      dateOverrides: const [],
    );
    final nextRemote = {..._remote, scope: remote};
    final encoded = jsonEncode({
      for (final entry in nextRemote.entries)
        entry.key: {
          ...entry.value.toJson(),
          if (_legacy[entry.key] case final legacy?)
            'dateOverrides': [for (final override in legacy) override.toJson()],
        },
    });
    await beforeWrite?.call();
    if (!isScheduleIdentityCurrent(owner, revision)) return false;
    if (!await prefs.setString(_remoteKey, encoded)) {
      throw StateError('Unable to save remote schedule');
    }
    _remote[scope] = remote;
    return isScheduleIdentityCurrent(owner, revision);
  });

  /// Saves the latest edit for this occurrence or reverts the matching ID.
  /// A local record (including an empty map) supersedes the migration source
  /// for the whole scope, so a reverted legacy edit never reappears.
  Future<ScheduleCacheSnapshot?> editOverrides({
    required String owner,
    required int revision,
    required ScheduleTermContext term,
    required bool Function(Map<String, ScheduleDateOverride>) edit,
    required Future<void> Function()? beforeWrite,
  }) => _serialize(() async {
    if (!isScheduleIdentityCurrent(owner, revision)) return null;
    final previous = read(owner, term);
    if (previous == null) return null;
    final scope = scheduleScopeKey(owner, term);
    final next = {
      for (final override in _overridesFor(scope))
        override.sourceSignature: override,
    };
    if (!edit(next)) return previous;
    final encoded = jsonEncode(
      next.map((key, value) => MapEntry(key, value.toJson())),
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await beforeWrite?.call();
      if (!isScheduleIdentityCurrent(owner, revision)) return null;
      if (!await prefs.setString('$_localPrefix$scope', encoded)) return null;
    } catch (_) {
      return null;
    }
    _local[scope] = next;
    return isScheduleIdentityCurrent(owner, revision)
        ? project(previous)
        : null;
  });

  /// Saves or removes locally added custom courses for the current account & term.
  Future<ScheduleCacheSnapshot?> editCustomCourses({
    required String owner,
    required int revision,
    required ScheduleTermContext term,
    required bool Function(Map<String, CourseEntry>) edit,
    required Future<void> Function()? beforeWrite,
  }) => _serialize(() async {
    if (!isScheduleIdentityCurrent(owner, revision)) return null;
    final scope = scheduleScopeKey(owner, term);
    final base =
        readRemote(owner, term) ??
        ScheduleCacheSnapshot.empty(studentId: owner, termContext: term);
    final next = <String, CourseEntry>{
      for (final course in _customCoursesFor(scope)) course.customId: course,
    };
    if (!edit(next)) return project(base);
    final encoded = jsonEncode(
      next.map((key, value) => MapEntry(key, value.toJson())),
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await beforeWrite?.call();
      if (!isScheduleIdentityCurrent(owner, revision)) return null;
      if (!await prefs.setString('$_customCoursesPrefix$scope', encoded)) {
        return null;
      }
    } catch (_) {
      return null;
    }
    _customCourses[scope] = next;
    return isScheduleIdentityCurrent(owner, revision) ? project(base) : null;
  });

  static Map<String, dynamic> _decodeObject(Object? raw) {
    try {
      final json = raw is String ? jsonDecode(raw) : null;
      return json is Map<String, dynamic> ? json : const {};
    } on FormatException {
      return const {};
    }
  }

  static List<ScheduleDateOverride> _readOverrides(Iterable<Object?> rows) => [
    for (final row in rows) ?_readOverride(row),
  ];

  static Map<String, ScheduleDateOverride> _readLocalOverrides(Object? raw) => {
    for (final override in _readOverrides(_decodeObject(raw).values))
      override.sourceSignature: override,
  };

  static ScheduleDateOverride? _readOverride(Object? row) {
    if (row is! Map<String, dynamic>) return null;
    try {
      // 旧版本会把拖回原位的课程写成恒等调整。
      final override = ScheduleDateOverride.fromJson(row);
      return override.isNoOp ? null : override;
    } catch (_) {
      return null;
    }
  }

  static Map<String, CourseEntry> _readCustomCourses(Object? raw) {
    final result = <String, CourseEntry>{};
    for (final row in _decodeObject(raw).values) {
      if (row is! Map<String, dynamic>) continue;
      try {
        final course = CourseEntry.fromJson(row);
        if (course.isCustom) {
          result[course.customId] = course;
        }
      } catch (_) {}
    }
    return result;
  }

  void debugSetSnapshot(ScheduleCacheSnapshot snapshot) {
    final scope = scheduleScopeKey(snapshot.studentId, snapshot.termContext);
    _remote[scope] = snapshot.copyWith(dateOverrides: const []);
    if (snapshot.dateOverrides.isNotEmpty) {
      _legacy[scope] = snapshot.dateOverrides;
    }
    _restored = true;
  }

  /// 测试专用清空：故意不走 [_serialize] 排队。`testWidgets` 每个用例一个
  /// FakeAsync 区，前一个用例里启动的持久化续体注册在已回收的死区上永远
  /// 不会 flush，若这里再排在 `_tail` 链后，下一个用例的 setUp 会无限挂起。
  /// 清空语义本身与在途链互斥（全量重置），直接斩断旧链即可。
  Future<void> debugClear() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys()) {
      if (key == _remoteKey ||
          key.startsWith(_localPrefix) ||
          key.startsWith(_customCoursesPrefix)) {
        await prefs.remove(key);
      }
    }
    _remote.clear();
    _legacy.clear();
    _local.clear();
    _customCourses.clear();
    _restored = true;
    _tail = Future<void>.value();
  }
}
