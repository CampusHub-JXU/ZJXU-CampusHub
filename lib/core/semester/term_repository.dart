import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/academic_auth_guard.dart';
import '../auth/zhengfang_auth.dart';
import '../logging/app_logger.dart';
import '../network/dio_client.dart';
import 'schedule_term_context.dart';

/// 当前学期知识的四态生命周期（Phase 4 RFC 语义）。
///
/// - [unloaded]：当前身份在本进程内尚未完成任何一次解析尝试；
/// - [confirmed]：持有教务系统核实（在线解析或 owner 绑定的持久缓存）
///   且在有效期内的当前学期；
/// - [degraded]：解析尝试未取得核实学期（未登录 / 网络 / 页面结构异常），
///   当前按日期推算使用；
/// - [invalid]：解析明确判定教务登录态失效（901 / 302 / 303 / 401 / 403
///   或登录页），且没有仍有效的已确认学期可保留；需重新认证后再次解析。
enum TermState { unloaded, confirmed, degraded, invalid }

/// [TermRepository.snapshot] 的四态视图。
class TermSnapshot {
  const TermSnapshot({required this.state, this.context});

  final TermState state;

  /// 仅在 [TermState.confirmed] 时非空；其余状态没有可证实的学期。
  final ScheduleTermContext? context;

  /// 是否明确命中教务登录态失效（[TermState.invalid]）。
  bool get authExpired => state == TermState.invalid;

  @override
  String toString() =>
      'TermSnapshot(${state.name}${context == null ? '' : ', $context'})';
}

/// 当前学期唯一权威仓库。
///
/// 吸收旧 `CurrentTermResolver` 的持久化、内存缓存、账号 / 身份修订隔离、
/// 在途合并与失败保留语义，并以四态快照对外表达「当前学期知识」的状态。
/// 业务与协调器一律消费本仓库，不再各自调用解析器或独立做日期兜底。
///
/// 学期来源：课表查询首页 `/kbcx/xskbcx_cxXskbcxIndex.html` 的 `#xnm` /
/// `#xqm` 下拉框中带 `selected` 的选项，即教务系统认定的当前学年学期。
///
/// 缓存绑定已验证教务账号，请求另绑定身份修订号
/// [ZhengfangAuth.sessionRevision]。显式传入的 `studentId` 必须与当前
/// 已登录账号一致才允许复用缓存或发起请求；登出 / 切账号后旧 owner 的
/// 内存与持久缓存一律不可见，await 边界之后身份变化的迟到响应既不落盘
/// 也不返回。持久 envelope 只做 owner 归属校验（进程内 revision 不跨
/// 进程持久化），不宣称跨 isolate 的即时一致。
class TermRepository {
  TermRepository._();

  static final TermRepository instance = TermRepository._();

  static const _storageKey = 'zjxu_current_term_context_v1';
  static const _cacheTtl = Duration(hours: 12);

  /// 学期代码只接受正方约定值：3（第一学期）、12（第二学期）。
  static const _knownTermCodes = {3, 12};

  /// 持久 envelope 的账号归属字段；缺失即旧格式记录，一律失效（fail closed）。
  static const _ownerKey = 'owner';

  _MemoryTermEntry? _memory;
  _InFlightTermRequest? _inflight;
  String? _persistedJson;
  bool _restored = false;

  /// 最近一次解析尝试落定的身份；身份（含 revision）不匹配即视为未加载。
  ({String owner, int revision})? _attempted;
  bool _authExpired = false;

  /// 丢弃 / 无效请求的统一结果：绝不携带任何可证实学期（防跨身份泄漏）。
  static const _noResult = TermSnapshot(state: TermState.unloaded);

  /// 四态快照：同步读取，不触发网络。
  ///
  /// 已确认学期只属于当前已验证账号且未过期；登出 / 切账号后立即回落
  /// [TermState.unloaded]，不会展示旧 owner 的学期。
  TermSnapshot get snapshot {
    final identity = _currentIdentity();
    if (identity == null) return const TermSnapshot(state: TermState.unloaded);
    final memory = _memoryCache(owner: identity.owner);
    if (memory != null) {
      return TermSnapshot(state: TermState.confirmed, context: memory);
    }
    final attempted = _attempted;
    if (attempted == null ||
        attempted.owner != identity.owner ||
        attempted.revision != identity.revision) {
      return const TermSnapshot(state: TermState.unloaded);
    }
    return _authExpired
        ? const TermSnapshot(state: TermState.invalid)
        : const TermSnapshot(state: TermState.degraded);
  }

  /// 已确认的当前学期（仅内存缓存，同步读取，不触发网络）。
  ScheduleTermContext? get confirmedTerm => snapshot.context;

  /// 当前用于展示 / 查询的学期：已确认值优先，否则按日期推算。
  ///
  /// 显式 [now] 仅用于确定性测试 / 显式时钟路径，生产调用不传。
  ScheduleTermContext currentTerm([DateTime? now]) =>
      snapshot.context ?? ScheduleTermContext.current(now);

  /// 解析当前学年学期并落定四态。
  ///
  /// 流程：内存缓存 -> 未过期的持久缓存 -> 在线解析；同身份并发调用共享
  /// 同一次远端解析。刷新失败不会清掉仍然有效的已确认学期。
  Future<TermSnapshot> resolve({
    String? studentId,
    bool forceRefresh = false,
    bool allowNetwork = true,
  }) async {
    final identity = _currentIdentity();
    if (identity == null) return _noResult;

    final requested = studentId?.trim();
    if (requested != null &&
        requested.isNotEmpty &&
        requested != identity.owner) {
      return _noResult;
    }

    final owner = identity.owner;
    final revision = identity.revision;

    if (!forceRefresh) {
      final memory = _memoryCache(owner: owner);
      if (memory != null) {
        return TermSnapshot(state: TermState.confirmed, context: memory);
      }

      final persisted = await _persistedCache(owner: owner, revision: revision);
      if (persisted != null) {
        return TermSnapshot(state: TermState.confirmed, context: persisted);
      }
      // 读取持久缓存期间的 await 边界：身份变化后不再复用 / 发请求。
      if (!_isIdentityCurrent(owner: owner, revision: revision)) {
        return _noResult;
      }
      if (!allowNetwork) {
        return _settle(owner: owner, revision: revision, authExpired: false);
      }

      final existing = _inflight;
      if (existing != null &&
          existing.owner == owner &&
          existing.revision == revision) {
        return existing.future;
      }
    }

    if (!allowNetwork) {
      return _settle(owner: owner, revision: revision, authExpired: false);
    }
    final request = _InFlightTermRequest(
      owner: owner,
      revision: revision,
      future: _fetchCurrentTerm(owner: owner, revision: revision),
    );
    _inflight = request;
    unawaited(
      request.future.whenComplete(() {
        if (identical(_inflight, request)) _inflight = null;
      }),
    );
    return request.future;
  }

  /// 落定一次解析结果：身份仍是同一 owner + revision 才记录状态。
  ///
  /// 失败时若仍存在有效的已确认学期，保持 [TermState.confirmed] 并返回旧值
  /// （刷新失败绝不丢失可用的旧学期）。
  TermSnapshot _settle({
    required String owner,
    required int revision,
    required bool authExpired,
    ScheduleTermContext? context,
  }) {
    if (!_isIdentityCurrent(owner: owner, revision: revision)) {
      return _noResult;
    }
    _attempted = (owner: owner, revision: revision);
    _authExpired = authExpired && context == null;
    if (context != null) {
      return TermSnapshot(state: TermState.confirmed, context: context);
    }
    final memory = _memoryCache(owner: owner);
    if (memory != null) {
      return TermSnapshot(state: TermState.confirmed, context: memory);
    }
    return _authExpired
        ? const TermSnapshot(state: TermState.invalid)
        : const TermSnapshot(state: TermState.degraded);
  }

  ({String owner, int revision})? _currentIdentity() {
    final auth = ZhengfangAuth.instance;
    final owner = auth.verifiedStudentId;
    if (owner == null) return null;
    return (owner: owner, revision: auth.sessionRevision);
  }

  bool _isIdentityCurrent({required String owner, required int revision}) {
    final current = _currentIdentity();
    return current != null &&
        current.owner == owner &&
        current.revision == revision;
  }

  ScheduleTermContext? _memoryCache({required String owner}) {
    final entry = _memory;
    if (entry == null) return null;
    if (entry.owner != owner) return null;
    if (DateTime.now().difference(entry.resolvedAt) >= _cacheTtl) return null;
    return entry.context;
  }

  Future<ScheduleTermContext?> _persistedCache({
    required String owner,
    required int revision,
  }) async {
    try {
      await _ensureRestored();
      if (!_isIdentityCurrent(owner: owner, revision: revision)) return null;
      final persisted = _fromPersisted(owner: owner);
      if (persisted == null) return null;
      if (DateTime.now().difference(persisted.resolvedAt) >= _cacheTtl) {
        return null;
      }
      _memory = _MemoryTermEntry(
        context: persisted.context,
        resolvedAt: persisted.resolvedAt.toLocal(),
        owner: owner,
      );
      return persisted.context;
    } catch (_) {
      // 缓存读取失败按未命中处理，不阻断在线解析。
      AppLogger.instance.debug('教务学期缓存读取失败，按未识别处理');
      return null;
    }
  }

  ({ScheduleTermContext context, DateTime resolvedAt})? _fromPersisted({
    required String owner,
  }) {
    // 由 [_ensureRestored] 预先解码到 [_persistedJson]。
    final raw = _persistedJson;
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      // 无 owner 的旧格式记录与换号后的记录一律失效，不得跨账号复用。
      if (decoded[_ownerKey] != owner) return null;
      final context = ScheduleTermContext.fromJson(decoded);
      if (!_isValidContext(context)) return null;
      final resolvedAtMillis = decoded['resolvedAt'] as int?;
      if (resolvedAtMillis == null) return null;
      return (
        context: context,
        resolvedAt: DateTime.fromMillisecondsSinceEpoch(resolvedAtMillis),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _ensureRestored() async {
    if (_restored) return;
    final prefs = await SharedPreferences.getInstance();
    _persistedJson = prefs.getString(_storageKey);
    _restored = true;
  }

  Future<TermSnapshot> _fetchCurrentTerm({
    required String owner,
    required int revision,
  }) async {
    try {
      await DioClient.instance.ensureInitialized();
    } catch (error) {
      AppLogger.instance.log(
        LogLevel.warn,
        LogCategory.general,
        '教务学期解析初始化失败，回退日期推算',
        error: error,
      );
      return _settle(owner: owner, revision: revision, authExpired: false);
    }
    if (!_isIdentityCurrent(owner: owner, revision: revision)) {
      return _noResult;
    }

    try {
      final auth = ZhengfangAuth.instance;
      final resp = await AcademicAuthGuard.queryDirectFirst(
        (mode) => auth
            .academicDioForMode(mode)
            .get<String>(
              auth.buildPortalUrl(
                '/kbcx/xskbcx_cxXskbcxIndex.html',
                mode: mode,
              ),
              queryParameters: {
                'gnmkdm': 'N2151',
                'layout': 'default',
                'su': owner,
              },
              options: Options(
                responseType: ResponseType.plain,
                followRedirects: false,
                validateStatus: (status) => status != null && status < 1000,
                headers: {
                  'Referer': auth.buildPortalUrl(
                    '/xtgl/index_initMenu.html',
                    queryParameters: {'jsdm': 'xs'},
                  ),
                  'X-Requested-With': 'XMLHttpRequest',
                },
              ),
            ),
        const AcademicAuthExpiredException(),
      );

      // await 边界：身份已变化时丢弃迟到响应，不落盘也不返回。
      if (!_isIdentityCurrent(owner: owner, revision: revision)) {
        return _noResult;
      }
      // 本域 GET 不走 guardRequest（不触发自动登录 / OCR），只识别过期状态。
      if (AcademicAuthGuard.isAuthExpiredResponse(resp)) {
        AppLogger.instance.debug(
          '教务学期解析跳过（登录态失效，HTTP ${resp.statusCode ?? 0}）',
        );
        return _settle(owner: owner, revision: revision, authExpired: true);
      }
      if (AcademicAuthGuard.responseRouteFailure(resp) != null) {
        return _settle(owner: owner, revision: revision, authExpired: false);
      }
      final statusCode = resp.statusCode ?? 0;
      if (statusCode != 200) {
        AppLogger.instance.warn('教务学期解析失败（HTTP $statusCode），回退日期推算');
        return _settle(owner: owner, revision: revision, authExpired: false);
      }

      final context = parseCurrentTermFromIndexHtml(resp.data ?? '');
      if (context == null) {
        AppLogger.instance.warn('教务学期解析失败（页面结构变化），回退日期推算');
        return _settle(owner: owner, revision: revision, authExpired: false);
      }

      await _store(context: context, owner: owner, revision: revision);
      if (!_isIdentityCurrent(owner: owner, revision: revision)) {
        return _noResult;
      }
      AppLogger.instance.info('教务系统当前学期识别成功: ${context.key}');
      return _settle(
        owner: owner,
        revision: revision,
        authExpired: false,
        context: context,
      );
    } on DioException catch (error) {
      if (!_isIdentityCurrent(owner: owner, revision: revision)) {
        return _noResult;
      }
      final response = error.response;
      if (response != null &&
          AcademicAuthGuard.isAuthExpiredResponse(response)) {
        AppLogger.instance.debug('教务学期解析跳过（登录态失效）');
        return _settle(owner: owner, revision: revision, authExpired: true);
      }
      AppLogger.instance.log(
        LogLevel.warn,
        LogCategory.general,
        '教务学期解析网络异常，回退日期推算',
        error: error,
      );
      return _settle(owner: owner, revision: revision, authExpired: false);
    } catch (error) {
      if (!_isIdentityCurrent(owner: owner, revision: revision)) {
        return _noResult;
      }
      AppLogger.instance.log(
        LogLevel.warn,
        LogCategory.general,
        '教务学期解析异常，回退日期推算',
        error: error,
      );
      return _settle(owner: owner, revision: revision, authExpired: false);
    }
  }

  Future<void> _store({
    required ScheduleTermContext context,
    required String owner,
    required int revision,
  }) async {
    final now = DateTime.now();
    if (!_isIdentityCurrent(owner: owner, revision: revision)) return;

    _memory = _MemoryTermEntry(context: context, resolvedAt: now, owner: owner);

    try {
      final prefs = await SharedPreferences.getInstance();
      // await 后复核身份：登出 / 切账号后的迟到结果不得覆盖持久缓存。
      if (!_isIdentityCurrent(owner: owner, revision: revision)) return;
      final encoded = jsonEncode({
        ...context.toJson(),
        'resolvedAt': now.millisecondsSinceEpoch,
        _ownerKey: owner,
      });
      _persistedJson = encoded;
      _restored = true;
      await prefs.setString(_storageKey, encoded);
    } catch (error) {
      // 持久化失败仅内存生效，不影响本次返回值。
      AppLogger.instance.log(
        LogLevel.warn,
        LogCategory.general,
        '教务学期缓存写入失败（仅内存生效）',
        error: error,
      );
    }
  }

  bool _isValidContext(ScheduleTermContext context) {
    final year = context.academicYear;
    if (year < 2000 || year > 2100) return false;
    return _knownTermCodes.contains(context.term);
  }

  /// 从课表首页 HTML 中提取当前学年学期（纯函数，便于单元测试）。
  ///
  /// 优先解析 `#xnm` / `#xqm` 下拉框中带 `selected` 的选项；
  /// 部分部署用 jQuery 赋值（`jQuery("#xnm").val("2026")`），作为次选。
  @visibleForTesting
  static ScheduleTermContext? parseCurrentTermFromIndexHtml(String html) {
    if (html.isEmpty) return null;

    final academicYear =
        _extractSelectedValue(html, 'xnm') ?? _extractJsVal(html, 'xnm');
    final term =
        _extractSelectedValue(html, 'xqm') ?? _extractJsVal(html, 'xqm');
    if (academicYear == null || term == null) return null;

    final year = int.tryParse(academicYear);
    final termCode = int.tryParse(term);
    if (year == null || termCode == null) return null;

    final context = ScheduleTermContext(academicYear: year, term: termCode);
    if (year < 2000 || year > 2100) return null;
    if (!_knownTermCodes.contains(termCode)) return null;
    return context;
  }

  /// 提取 `<select id="xxx">` 内带 `selected` 属性的 `<option>` 值。
  static String? _extractSelectedValue(String html, String selectId) {
    final blockPattern = RegExp(
      '<select[^>]*id\\s*=\\s*["\']?$selectId["\']?(?=[\\s>])[\\s\\S]*?</select>',
      caseSensitive: false,
    );
    final block = blockPattern.firstMatch(html)?.group(0);
    if (block == null) return null;

    final optionPattern = RegExp(r'<option\b[^>]*>', caseSensitive: false);
    final valuePattern = RegExp(
      r'\bvalue\s*=\s*[\x22\x27]?([^\x22\x27 >]+)',
      caseSensitive: false,
    );
    for (final match in optionPattern.allMatches(block)) {
      final tag = match.group(0)!;
      if (!RegExp(r'\bselected\b', caseSensitive: false).hasMatch(tag)) {
        continue;
      }
      final value = valuePattern.firstMatch(tag)?.group(1)?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  /// 兜底：提取 `$("#xxx").val("123")` / `jQuery("#xxx").val("123")` 赋值。
  static String? _extractJsVal(String html, String selectId) {
    final pattern = RegExp(
      '[\'"]?#$selectId[\'"]?\\s*\\)\\s*\\.val\\(\\s*[\'"](\\d+)[\'"]',
      caseSensitive: false,
    );
    return pattern.firstMatch(html)?.group(1);
  }

  /// 清空内存 / 持久缓存、在途请求标记与四态记录（测试钩子）。
  ///
  /// 重置后允许重新从磁盘读取（便于测试预置持久 envelope）。
  @visibleForTesting
  Future<void> debugReset() async {
    _memory = null;
    _inflight = null;
    _persistedJson = null;
    _restored = false;
    _attempted = null;
    _authExpired = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_storageKey);
  }
}

class _MemoryTermEntry {
  const _MemoryTermEntry({
    required this.context,
    required this.resolvedAt,
    required this.owner,
  });

  final ScheduleTermContext context;
  final DateTime resolvedAt;
  final String owner;
}

class _InFlightTermRequest {
  const _InFlightTermRequest({
    required this.owner,
    required this.revision,
    required this.future,
  });

  final String owner;
  final int revision;
  final Future<TermSnapshot> future;
}
