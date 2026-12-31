import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../core/academic/academic_exceptions.dart';
import '../../core/auth/auth_session_persistence.dart';
import '../../core/auth/cas_auth_broker.dart';
import '../../core/auth/cas_routed_access.dart';
import '../../core/auth/credential_store.dart';
import '../../core/auth/login_page_detection.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/auth/zhengfang_auth.dart';
import '../../core/cache/private_cache_store.dart';
import '../../core/logging/app_logger.dart';
import '../../core/network/dio_client.dart';
import '../../core/network/route_failure.dart';
import 'physical_test_html_parser.dart';
import 'physical_test_model.dart';

enum _PhysicalTestFailureKind { identity, redirect, empty, noScores }

class _PhysicalTestFailure extends StateError {
  _PhysicalTestFailure(this.kind)
    : super(switch (kind) {
        _PhysicalTestFailureKind.identity => '体测身份信息缺失，请重新登录后重试',
        _PhysicalTestFailureKind.redirect => '体测服务跳转异常，请稍后重试',
        _PhysicalTestFailureKind.empty => '体测服务响应为空，请稍后重试',
        _PhysicalTestFailureKind.noScores => '暂未查询到可用的体测成绩',
      });

  final _PhysicalTestFailureKind kind;
}

/// 体测取数通道：学生服务平台直连/WebVPN，以及易班「健康嘉大」入口。
///
/// 两者最终查询同一个学生服务平台 `/spQuery`，但 CAS 登录回调不同：
/// * [studentPlatform]：`/weixin/login.jsp`（原体测模块通道）；
/// * [yibanHealth]：`/login.jsp`（易班服务大厅「健康嘉大」跳转使用的入口）。
enum PhysicalTestChannel { studentPlatform, yibanHealth }

extension on PhysicalTestChannel {
  CasService get service => switch (this) {
    PhysicalTestChannel.studentPlatform => CasService.physicalTest,
    PhysicalTestChannel.yibanHealth => CasService.physicalTestYiban,
  };

  PhysicalTestChannel get other => switch (this) {
    PhysicalTestChannel.studentPlatform => PhysicalTestChannel.yibanHealth,
    PhysicalTestChannel.yibanHealth => PhysicalTestChannel.studentPlatform,
  };

  String get logName => switch (this) {
    PhysicalTestChannel.studentPlatform => '学生服务平台',
    PhysicalTestChannel.yibanHealth => '易班健康嘉大',
  };
}

/// 体测成绩原生数据服务。
///
/// 站点是学校「学生服务平台」`http://jkjy.zjxu.edu.cn`（校内直连，校外经
/// WebVPN 代理）。查询协议 `/spQuery`：
/// * 当前成绩：`POST /spQuery`，body `method=healthscore&stuNo&schoolid`；
/// * 历年列表：`POST /spQuery?method=scoreTotal`，body `stuNo&schoolid`；
/// * 历年明细：`GET /spQuery?method=scoreDetails&schoolid&stuNo&year&term`。
///
/// 身份（hidden `stuNo` / `schoolid`）只从菜单页 `/weixin/main.jsp` 读取，
/// 不硬编码学号或学校号。CAS service 是 `/weixin/login.jsp`（[CasService]
/// 注册项）；菜单页与查询页都是资源 URL，经 [CasAuthBroker.getResource]
/// 逐跳兑换 ticket，绝不把资源 URL 当 service 传给 [CasSession.ensure]。
class PhysicalTestService {
  PhysicalTestService._();

  static final PhysicalTestService instance = PhysicalTestService._();

  /// 未接入时代的占位文案（页面空态仍引用；生产路径不再返回）。
  static const unavailableMessage = '体测成绩查询尚未接入';

  static const siteOrigin = 'http://jkjy.zjxu.edu.cn';
  static const _menuPath = '/weixin/main.jsp';
  static const _queryPath = '/spQuery';
  static const _yearListPath = '$_queryPath?method=$_methodYearList';
  static const _methodCurrent = 'healthscore';
  static const _methodYearList = 'scoreTotal';
  static const _methodDetail = 'scoreDetails';
  static const _siteHomeUrl = '$siteOrigin$_menuPath';
  static const _redirectStatuses = {301, 302, 303, 307, 308};
  static const _maxQueryRedirects = 5;

  static const cacheTtl = Duration(minutes: 15);
  static const retentionWindow = Duration(days: 7);
  static const cacheKey = 'zjxu_physical_test_private_v1';
  static final _store = SecureStoragePrivateCacheStore(cacheKey);
  @visibleForTesting
  PrivateCacheStore? debugCacheStore;
  static const _domain = CredentialSessionDomain.unified;

  PhysicalTestSnapshot? _cachedSnapshot;
  _SessionGuard? _cachedGuard;

  /// 测试注入；生产为空时走真实抓取路径。
  @visibleForTesting
  Future<PhysicalTestSnapshot> Function()? debugSnapshotFetcher;

  /// 测试注入时钟，用于覆盖缓存过期。
  @visibleForTesting
  DateTime Function() debugNow = DateTime.now;

  Dio? _debugDio;

  /// 测试注入：只替换易班「健康嘉大」备用通道的抓取，主通道仍走 Dio。
  @visibleForTesting
  Future<List<PhysicalTestRecord>> Function()? debugYibanFetcher;

  /// 测试注入：允许通过 [debugSetDio] 走真实易班备用通道 HTTP 流程。
  @visibleForTesting
  bool debugEnableYibanChannel = false;

  String? _channelAccount;
  PhysicalTestChannel? _preferredChannel;
  final Map<PhysicalTestChannel, Duration> _channelLatencies = {};
  DateTime? _lastChannelProbeAt;
  bool _channelProbeInFlight = false;
  static const _channelProbeInterval = Duration(minutes: 15);

  @visibleForTesting
  void debugSetDio(Dio? dio) => _debugDio = dio;

  @visibleForTesting
  PhysicalTestSnapshot? get debugCachedSnapshot => peekCachedSnapshot();

  /// [onCached] 在网络请求开始前收到已验证账号的上次成绩与原更新时间。
  ///
  /// 认证失败（无本地会话 / 明确失效 / bounce 重试后仍登录页）抛
  /// [CasAuthExpiredException]；网络未知原样抛出且不清理全局会话；异步
  /// 期间账号切换 / 登出的迟到结果不会返回。
  Future<PhysicalTestSnapshot> fetchSnapshot({
    bool forceRefresh = false,
    void Function(PhysicalTestSnapshot)? onCached,
  }) async {
    final guard = await _captureGuard();
    if (!forceRefresh || onCached != null) {
      final cached = await _withSession(
        guard,
        () async => peekCachedSnapshot() ?? await _readStored(guard.account),
      );
      _ensureGuard(guard);
      if (cached != null && canDisplay(cached)) {
        _cachedSnapshot = cached;
        _cachedGuard = guard;
        final age = debugNow().difference(cached.updatedAt!);
        if (!forceRefresh && age < cacheTtl) return cached;
        onCached?.call(cached);
      }
    }
    final fetcher = debugSnapshotFetcher;
    final List<PhysicalTestRecord> records;
    try {
      records = fetcher == null
          ? await _fetchRemote(guard)
          : (await fetcher()).records;
    } catch (_) {
      // 网络失败也要复核身份，避免跨 isolate 登出后页面继续展示旧快照。
      await _withSession(guard, () async {});
      rethrow;
    }
    final snapshot = PhysicalTestSnapshot(
      records: records,
      updatedAt: debugNow(),
    );
    await _withSession(guard, () async {
      final entry = PrivateCacheEnvelope(
        owner: guard.account,
        epoch: guard.epoch,
        updatedAt: snapshot.updatedAt!,
        payload: records.map((r) => r.toJson()).toList(growable: false),
      );
      try {
        await (debugCacheStore ?? _store).write(entry);
      } catch (_) {
        AppLogger.instance.network(LogLevel.warn, '体测快照保存失败');
      }
    });
    _ensureGuard(guard);
    _cachedSnapshot = snapshot;
    _cachedGuard = guard;
    return snapshot;
  }

  Duration? remainingRetention(PhysicalTestSnapshot snapshot) {
    final time = snapshot.updatedAt;
    if (time == null) return null;
    final age = debugNow().difference(time);
    return age.isNegative ? Duration.zero : retentionWindow - age;
  }

  bool canDisplay(PhysicalTestSnapshot snapshot) =>
      (remainingRetention(snapshot) ?? Duration.zero) > Duration.zero;

  Future<PhysicalTestSnapshot?> _readStored(String owner) async {
    final PrivateCacheEnvelope? entry;
    try {
      entry = await (debugCacheStore ?? _store).read();
    } catch (_) {
      AppLogger.instance.network(LogLevel.warn, '体测快照读取失败');
      return null;
    }
    if (entry == null || !entry.matchesSubject(owner)) return null;
    return PhysicalTestSnapshot.fromCache(entry.payload, entry.updatedAt);
  }

  Future<List<PhysicalTestRecord>> _fetchRemote(_SessionGuard guard) async {
    _resetChannelStateIfAccountChanged(guard.account);
    // 单测通过 debugSetDio 注入主通道 mock 且未注入备用通道时，保持单通道
    // 语义，避免失败用例意外访问真实易班备用通道。
    final fallbackEnabled =
        debugYibanFetcher != null || debugEnableYibanChannel;
    final channels = _debugDio != null && !fallbackEnabled
        ? const [PhysicalTestChannel.studentPlatform]
        : _orderedChannels();
    Object? firstError;
    StackTrace? firstStack;
    for (final channel in channels) {
      final stopwatch = Stopwatch()..start();
      try {
        final records = await _runChannelFetch(guard, channel);
        stopwatch.stop();
        _ensureGuard(guard);
        _recordChannelLatency(guard.account, channel, stopwatch.elapsed);
        unawaited(_probeOtherChannel(guard, channel, records));
        return records;
      } catch (error, stack) {
        stopwatch.stop();
        logFailure('${channel.logName}通道', error);
        firstError ??= error;
        firstStack ??= stack;
        if (!_isGuardCurrent(guard)) {
          Error.throwWithStackTrace(error, stack);
        }
      }
    }
    Error.throwWithStackTrace(firstError!, firstStack ?? StackTrace.current);
  }

  Future<List<PhysicalTestRecord>> _runChannelFetch(
    _SessionGuard guard,
    PhysicalTestChannel channel,
  ) async {
    if (channel == PhysicalTestChannel.yibanHealth &&
        debugYibanFetcher != null) {
      return debugYibanFetcher!();
    }
    return _fetchRemoteViaChannel(guard, channel);
  }

  void _resetChannelStateIfAccountChanged(String account) {
    if (_channelAccount == account) return;
    _channelAccount = account;
    _preferredChannel = null;
    _channelLatencies.clear();
    _lastChannelProbeAt = null;
    _channelProbeInFlight = false;
  }

  List<PhysicalTestChannel> _orderedChannels() {
    final preferred = _preferredChannel;
    if (preferred != null) return [preferred, preferred.other];
    final measured = _channelLatencies.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    return [
      for (final entry in measured) entry.key,
      for (final channel in PhysicalTestChannel.values)
        if (!_channelLatencies.containsKey(channel)) channel,
    ];
  }

  void _recordChannelLatency(
    String account,
    PhysicalTestChannel channel,
    Duration elapsed,
  ) {
    _resetChannelStateIfAccountChanged(account);
    _channelLatencies[channel] = elapsed;
    final fastest = _channelLatencies.entries.reduce(
      (best, next) => next.value < best.value ? next : best,
    );
    _preferredChannel = fastest.key;
    AppLogger.instance.network(
      LogLevel.info,
      '体测通道耗时 ${channel.logName}=${elapsed.inMilliseconds}ms '
      '首选=${fastest.key.logName}',
    );
  }

  bool _isGuardCurrent(_SessionGuard guard) {
    final auth = UnifiedAuthService.instance;
    return guard ==
        (
          account: auth.verifiedAccount,
          revision: auth.sessionRevision,
          epoch: auth.durableEpoch,
        );
  }

  /// 后台测速并相互核对另一通道；不阻塞当前页面展示，失败仅记录日志。
  Future<void> _probeOtherChannel(
    _SessionGuard guard,
    PhysicalTestChannel succeeded,
    List<PhysicalTestRecord> primaryRecords,
  ) async {
    if (Platform.environment['FLUTTER_TEST'] == 'true' ||
        _debugDio != null ||
        debugYibanFetcher != null ||
        debugEnableYibanChannel ||
        debugSnapshotFetcher != null ||
        _channelProbeInFlight) {
      return;
    }
    final now = debugNow();
    final lastProbe = _lastChannelProbeAt;
    if (lastProbe != null &&
        now.difference(lastProbe) < _channelProbeInterval) {
      return;
    }
    _channelProbeInFlight = true;
    _lastChannelProbeAt = now;
    final other = succeeded.other;
    final stopwatch = Stopwatch()..start();
    try {
      final otherRecords = await _fetchRemoteViaChannel(guard, other);
      stopwatch.stop();
      if (!_isGuardCurrent(guard)) return;
      _recordChannelLatency(guard.account, other, stopwatch.elapsed);
      final consistent = _samePhysicalTestRecords(primaryRecords, otherRecords);
      AppLogger.instance.network(
        LogLevel.info,
        '体测双通道核实${consistent ? '一致' : '不一致'} '
        '主=${succeeded.logName} 对照=${other.logName}',
      );
    } catch (error) {
      AppLogger.instance.network(
        LogLevel.info,
        '体测备用通道 ${other.logName} 探测失败：${failureMessage(error)}',
      );
    } finally {
      _channelProbeInFlight = false;
    }
  }

  static bool _samePhysicalTestRecords(
    List<PhysicalTestRecord> a,
    List<PhysicalTestRecord> b,
  ) => _recordsSignature(a) == _recordsSignature(b);

  static String _recordsSignature(List<PhysicalTestRecord> records) {
    final rows = <Map<String, dynamic>>[];
    for (final record in records) {
      final items =
          record.items
              .map(
                (item) => {
                  'name': item.name.trim(),
                  'result': item.result.trim(),
                  'score': item.score.trim(),
                  'level': item.level.trim(),
                },
              )
              .toList()
            ..sort(
              (x, y) => '${x['name']}|${x['result']}'.compareTo(
                '${y['name']}|${y['result']}',
              ),
            );
      rows.add({
        'year': record.academicYear.trim(),
        'total': record.totalScore.trim(),
        'grade': record.grade.trim(),
        'items': items,
      });
    }
    rows.sort((x, y) => '${x['year']}'.compareTo('${y['year']}'));
    return jsonEncode(rows);
  }

  Future<List<PhysicalTestRecord>> _fetchRemoteViaChannel(
    _SessionGuard guard,
    PhysicalTestChannel channel,
  ) async {
    // 先确认统一认证会话（未登录立即失败，不初始化网络层）。
    final route = await _prepareSession(channel);
    if (_debugDio == null) {
      await DioClient.instance.ensureInitialized();
    }
    _ensureGuard(guard);

    final identity = await _fetchIdentity(guard, route, channel);

    (Object, StackTrace)? firstFailure;
    void rememberFailure(Object error, StackTrace stack) {
      firstFailure ??= (error, stack);
    }

    final currentRecord = await _loadAvailable(
      guard,
      '当前成绩',
      () => _fetchCurrentRecord(guard, route, identity, channel),
      onFailure: rememberFailure,
    );
    final yearEntries = await _loadAvailable(
      guard,
      '历年列表',
      () => _fetchYearEntries(guard, route, identity, channel),
      onFailure: rememberFailure,
    );

    final records = await _assembleRecords(
      guard: guard,
      route: route,
      identity: identity,
      channel: channel,
      currentRecord: currentRecord,
      yearEntries: yearEntries ?? const [],
      onFailure: rememberFailure,
    );

    _ensureGuard(guard);
    if (records.isEmpty) {
      if (firstFailure case (final error, final stack)) {
        Error.throwWithStackTrace(error, stack);
      }
      throw _PhysicalTestFailure(_PhysicalTestFailureKind.noScores);
    }
    AppLogger.instance.network(
      LogLevel.info,
      '体测成绩加载成功（${channel.logName}），共 ${records.length} 条学年记录',
    );
    return records;
  }

  Future<T?> _loadAvailable<T>(
    _SessionGuard guard,
    String stage,
    Future<T?> Function() load, {
    required void Function(Object, StackTrace) onFailure,
  }) async {
    _ensureGuard(guard);
    try {
      return await load();
    } catch (error, stack) {
      _ensureGuard(guard);
      if (error is! DioException &&
          error is! StateError &&
          error is! TimeoutException) {
        rethrow;
      }
      logFailure(stage, error);
      onFailure(error, stack);
      return null;
    }
  }

  static String failureMessage(Object error) => switch (error) {
    SessionExpiredFailure() => '登录失效，请重新登录',
    _PhysicalTestFailure(:final message) => message,
    RouteFailure(:final reason) => reason.message,
    TimeoutException() => '连接体测服务超时，请检查网络后重试',
    DioException(:final type, :final response) => switch (type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => '连接体测服务超时，请检查网络后重试',
      DioExceptionType.badResponse when response?.statusCode == 403 =>
        '体测服务拒绝访问，请稍后重试',
      DioExceptionType.badResponse => '体测服务暂时不可用，请稍后重试',
      _ => '无法连接体测服务，请检查网络后重试',
    },
    StateError() => '体测成绩页面无法读取，请稍后重试',
    _ => '体测成绩加载失败，请稍后重试',
  };

  static void logFailure(String stage, Object error) {
    final reason = switch (error) {
      _PhysicalTestFailure(:final kind) => kind.name,
      CasAuthExpiredException() => 'sessionExpired',
      DioException(:final type, :final response) =>
        '${type.name} status=${response?.statusCode ?? '-'}',
      RouteFailure(:final reason) => reason.name,
      TimeoutException() => 'timeout',
      StateError() => 'invalidPage',
      _ => 'unexpected',
    };
    AppLogger.instance.network(LogLevel.warn, '体测$stage失败 [$reason]');
  }

  /// 会话与选路：经共享 [CasRoutedAccess]（CAS service 校验 → 按目标 origin
  /// 直连/WebVPN 判定 → WebVPN 时用真实 CAS 回调链补网关会话），不读写全局
  /// `ZhengfangAuth.mode`。
  Future<CasRoute> _prepareSession(PhysicalTestChannel channel) =>
      CasRoutedAccess.prepare(
        service: channel.service,
        targetUrl: _siteHomeUrl,
      );

  /// 有界认证重试：第一次命中登录页/登录跳转时恢复会话（重验当前通道的
  /// CAS service，含 WebVPN 网关，绝不 `markLoggedOut`）并重试一次；仍然
  /// bounce 则抛 [CasAuthExpiredException]。
  Future<Response<List<int>>> _withBoundedAuthRetry({
    required _SessionGuard guard,
    required CasRoute route,
    required PhysicalTestChannel channel,
    required Future<Response<List<int>>> Function() send,
  }) {
    return CasRoutedAccess.withRecoverOnce(
      route: route,
      service: channel.service,
      attempt: () => _checkedResponse(guard, send),
      beforeRecover: () {
        _ensureGuard(guard);
        logFailure('会话校验', const CasAuthExpiredException());
      },
      afterRecover: () => _ensureGuard(guard),
    );
  }

  Future<Response<List<int>>> _checkedResponse(
    _SessionGuard guard,
    Future<Response<List<int>>> Function() send,
  ) async {
    _ensureGuard(guard);
    try {
      final response = await send();
      _ensureGuard(guard);
      _checkAuthResponse(response, _redirectLocation(response));
      return response;
    } on DioException catch (error) {
      _ensureGuard(guard);
      final response = error.response;
      if (response != null) {
        _checkAuthResponse(response, _redirectLocation(response));
      }
      rethrow;
    }
  }

  Future<PhysicalTestIdentity> _fetchIdentity(
    _SessionGuard guard,
    CasRoute route,
    PhysicalTestChannel channel,
  ) async {
    var recovered = false;
    return CasRoutedAccess.withRecoverOnce(
      route: route,
      service: channel.service,
      attempt: () async {
        final response = await _checkedResponse(
          guard,
          () => _sendResource(route, _menuPath),
        );
        final html = _decodeHtml(response);
        try {
          return parsePhysicalTestIdentity(html);
        } on StateError {
          final isMenu = isPhysicalTestMenuPage(html);
          AppLogger.instance.network(
            LogLevel.warn,
            '体测身份读取失败 [menu=$isMenu route=${route.mode.name} recovered=$recovered]',
          );
          // 直连也可能拿到未建立业务会话的游客菜单。仅对已识别的菜单
          // 经当前路由兑换体测 CAS 回调一次，不把未知页面当成会话失效。
          if (!recovered && isMenu) {
            throw const CasAuthExpiredException();
          }
          throw _PhysicalTestFailure(_PhysicalTestFailureKind.identity);
        }
      },
      beforeRecover: () {
        _ensureGuard(guard);
        recovered = true;
      },
      afterRecover: () => _ensureGuard(guard),
    );
  }

  /// 当前成绩；学校侧季节性「暂未开放查询」时返回 null（中性空 current），
  /// 由调用方继续抓取历年成绩，绝不让当前页空态阻断历史查询。
  Future<PhysicalTestRecord?> _fetchCurrentRecord(
    _SessionGuard guard,
    CasRoute route,
    PhysicalTestIdentity identity,
    PhysicalTestChannel channel,
  ) async {
    final response = await _postQuery(
      guard: guard,
      route: route,
      channel: channel,
      pathAndQuery: _queryPath,
      body: {
        'method': _methodCurrent,
        'stuNo': identity.stuNo,
        'schoolid': identity.schoolid,
      },
    );
    final record = tryParsePhysicalTestScorePage(_decodeHtml(response));
    _ensureGuard(guard);
    return record;
  }

  Future<List<PhysicalTestYearEntry>> _fetchYearEntries(
    _SessionGuard guard,
    CasRoute route,
    PhysicalTestIdentity identity,
    PhysicalTestChannel channel,
  ) async {
    final response = await _postQuery(
      guard: guard,
      route: route,
      channel: channel,
      pathAndQuery: _yearListPath,
      body: {'stuNo': identity.stuNo, 'schoolid': identity.schoolid},
    );
    final entries = parsePhysicalTestYearList(_decodeHtml(response));
    _ensureGuard(guard);
    return entries;
  }

  /// 当前成绩 + 历年明细；当前学期已由 `healthscore` 覆盖，不再重复抓取。
  /// `healthscore` 未开放（current 为 null）时仍继续抓取历年成绩。
  Future<List<PhysicalTestRecord>> _assembleRecords({
    required _SessionGuard guard,
    required CasRoute route,
    required PhysicalTestIdentity identity,
    required PhysicalTestChannel channel,
    required PhysicalTestRecord? currentRecord,
    required List<PhysicalTestYearEntry> yearEntries,
    required void Function(Object, StackTrace) onFailure,
  }) async {
    final records = <PhysicalTestRecord>[];
    final seenYears = <String>{};
    if (currentRecord != null) {
      records.add(currentRecord);
      if (currentRecord.academicYear.isNotEmpty) {
        seenYears.add(currentRecord.academicYear);
      }
    }

    for (final entry in yearEntries) {
      _ensureGuard(guard);
      if (entry.academicYear.isEmpty || !seenYears.add(entry.academicYear)) {
        continue;
      }

      final validated = validatePhysicalTestDetailLink(
        href: entry.detailHref,
        stuNo: identity.stuNo,
        schoolid: identity.schoolid,
      );
      PhysicalTestRecord? parsed;
      if (validated != null) {
        // 行内学年优先于链接参数。只用已校验的链接重建明细请求。
        final detail = _trustedDetailYearTerm(entry.academicYear) ?? validated;
        final detailPath = Uri(
          path: _queryPath,
          queryParameters: {
            'method': _methodDetail,
            'schoolid': identity.schoolid,
            'stuNo': identity.stuNo,
            'year': detail.year,
            'term': detail.term,
          },
        ).toString();
        parsed = await _loadAvailable(guard, '历年明细', () async {
          final response = await _getResource(
            guard,
            route,
            detailPath,
            channel,
          );
          return parsePhysicalTestScorePage(_decodeHtml(response));
        }, onFailure: onFailure);
      }
      if (parsed == null && entry.totalScore.isEmpty && entry.grade.isEmpty) {
        continue;
      }
      final total = parsed?.totalScore ?? '';
      final grade = parsed?.grade ?? '';
      records.add(
        PhysicalTestRecord(
          academicYear: entry.academicYear,
          totalScore: total.isEmpty ? entry.totalScore : total,
          grade: grade.isEmpty ? entry.grade : grade,
          items: parsed?.items ?? const [],
        ),
      );
    }

    return List.unmodifiable(records);
  }

  /// 校验历年链接并返回重建参数。
  ///
  /// 白名单：源站同 origin 的 `/spQuery`，或同一 jkjy 站点的 WebVPN 代理
  /// 路径 `/http/<jkjy host hash>/spQuery`（真机抓包中代理页面输出的是这种
  /// 相对链接）；method 必须是 `scoreDetails`，学号 / 学校号必须与菜单身份
  /// 一致，year / term 必须非空且格式合法。
  ///
  /// 返回值仅用于重建 URL，绝不跟随原始 href；调用方应优先使用历年行的
  /// 可信学年字段（见 [_trustedDetailYearTerm]）重建。
  @visibleForTesting
  static ({String year, String term})? validatePhysicalTestDetailLink({
    required String href,
    required String stuNo,
    required String schoolid,
  }) {
    final raw = href.trim();
    if (raw.isEmpty) return null;
    try {
      for (final resolved in _detailLinkCandidates(raw)) {
        final detail = _validatedDetailLink(
          resolved,
          stuNo: stuNo,
          schoolid: schoolid,
        );
        if (detail != null) return detail;
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  /// 直连页面的相对链接以源站为基准；代理页面的相对链接以 WebVPN 网关为基准。
  static Iterable<Uri> _detailLinkCandidates(String raw) sync* {
    yield Uri.parse(siteOrigin).resolve(raw);
    yield Uri.parse(buildResourceUrl(_queryPath, ZhengfangMode.webVpn))
        .resolve(raw);
  }

  static ({String year, String term})? _validatedDetailLink(
    Uri resolved, {
    required String stuNo,
    required String schoolid,
  }) {
    if (!_isAllowedDetailOrigin(resolved)) return null;
    final parameters = _rawQueryParameters(resolved);
    if (parameters['method'] != _methodDetail) return null;
    if (parameters['stuNo'] != stuNo) return null;
    if (parameters['schoolid'] != schoolid) return null;
    final year = parameters['year']?.trim() ?? '';
    final term = parameters['term']?.trim() ?? '';
    if (!_detailYearPattern.hasMatch(year)) return null;
    if (!_detailTermPattern.hasMatch(term)) return null;
    return (year: year, term: term);
  }

  /// 只接受源站 `/spQuery`，或本 App 为 jkjy 重建的 WebVPN 代理路径；
  /// 其他主机 / 路径（含 userinfo 伪装的跨域形态）一律拒绝。
  static bool _isAllowedDetailOrigin(Uri uri) {
    if (uri.userInfo.isNotEmpty) return false;
    final site = Uri.parse(siteOrigin);
    if (uri.scheme == site.scheme &&
        uri.host == site.host &&
        uri.port == site.port &&
        uri.path == _queryPath) {
      return true;
    }
    final proxy = Uri.parse(buildResourceUrl(_queryPath, ZhengfangMode.webVpn));
    return uri.scheme == proxy.scheme &&
        uri.host == proxy.host &&
        uri.port == proxy.port &&
        uri.path == proxy.path;
  }

  static final _detailYearPattern = RegExp(r'^\d{4}-\d{4}$');
  static final _detailTermPattern = RegExp(r'^\d+$');
  static final _academicYearDetailPattern = RegExp(r'^(\d{4}-\d{4})-(\d+)$');

  /// 历年行「学年」字段形如 `2025-2026-1`；解析出的 year/term 可信度高于
  /// href 参数。格式不含学期（如 `2025-2026`）时返回 null，由调用方回退。
  static ({String year, String term})? _trustedDetailYearTerm(
    String academicYear,
  ) {
    final match = _academicYearDetailPattern.firstMatch(academicYear.trim());
    if (match == null) return null;
    return (year: match.group(1)!, term: match.group(2)!);
  }

  /// 手写 query 解析：`Uri.decodeComponent` 不把 `+` 当空格，base64 学号
  /// （可能含 `+`）按原文比较。
  static Map<String, String> _rawQueryParameters(Uri uri) {
    final result = <String, String>{};
    for (final part in uri.query.split('&')) {
      if (part.isEmpty) continue;
      final separator = part.indexOf('=');
      final rawKey = separator < 0 ? part : part.substring(0, separator);
      final rawValue = separator < 0 ? '' : part.substring(separator + 1);
      final key = Uri.decodeComponent(rawKey);
      if (result.containsKey(key)) continue;
      result[key] = Uri.decodeComponent(rawValue);
    }
    return result;
  }

  Future<Response<List<int>>> _getResource(
    _SessionGuard guard,
    CasRoute route,
    String pathAndQuery,
    PhysicalTestChannel channel,
  ) {
    return _withBoundedAuthRetry(
      guard: guard,
      route: route,
      channel: channel,
      send: () => _sendResource(route, pathAndQuery),
    );
  }

  Future<Response<List<int>>> _sendResource(
    CasRoute route,
    String pathAndQuery,
  ) => CasAuthBroker.getResource(
    buildResourceUrl(pathAndQuery, route.mode),
    dio: _debugDio,
    stopAtRedirect: (next) =>
        isWebVpnPortalUrl(next.toString()) ||
        (_isSiteLogin(next) && !next.queryParameters.containsKey('ticket')),
  );

  Future<Response<List<int>>> _postQuery({
    required _SessionGuard guard,
    required CasRoute route,
    required PhysicalTestChannel channel,
    required String pathAndQuery,
    required Map<String, String> body,
  }) {
    final url = Uri.parse(buildResourceUrl(pathAndQuery, route.mode));
    final dio = _debugDio ?? DioClient.instance.unifiedAuthDio;
    return _withBoundedAuthRetry(
      guard: guard,
      route: route,
      channel: channel,
      send: () async {
        var current = url;
        var method = 'POST';
        final visited = <(String, Uri)>{};
        for (var hop = 0; hop <= _maxQueryRedirects; hop++) {
          _ensureGuard(guard);
          if (!visited.add((method, current))) break;
          final response = await dio.requestUri<List<int>>(
            current,
            data: method == 'POST' ? body : null,
            options: Options(
              method: method,
              contentType: method == 'POST'
                  ? Headers.formUrlEncodedContentType
                  : null,
              responseType: ResponseType.bytes,
              followRedirects: false,
              validateStatus: (status) =>
                  status != null && status >= 200 && status < 400,
            ),
          );
          _ensureGuard(guard);
          final status = response.statusCode;
          final next = _redirectLocation(response);
          _checkAuthResponse(response, next);
          if (next == null && (status == null || status < 300)) return response;
          if (next == null) break;
          final routed = _routeQueryRedirect(next, route);
          if (routed == null) break;
          if (_isLoginTarget(routed)) throw const CasAuthExpiredException();
          if (status != 307 && status != 308) method = 'GET';
          current = routed;
        }
        throw _PhysicalTestFailure(_PhysicalTestFailureKind.redirect);
      },
    );
  }

  static Uri? _routeQueryRedirect(Uri next, CasRoute route) {
    if (next.userInfo.isNotEmpty) return null;
    final site = Uri.parse(siteOrigin);
    if (_sameOrigin(next, site)) return Uri.parse(route.url(next.toString()));
    if (!route.isWebVpn) return null;
    final proxyRoot = Uri.parse(buildResourceUrl('/', route.mode));
    if (!_sameOrigin(next, proxyRoot)) return null;
    if (next.path.startsWith(proxyRoot.path)) return next;
    // 上游可能在代理响应中返回源站的根相对路径。
    if (next.path == _queryPath || next.path.startsWith('/weixin/')) {
      return Uri.parse(
        route.url(
          next
              .replace(scheme: site.scheme, host: site.host, port: site.port)
              .toString(),
        ),
      );
    }
    return null;
  }

  static bool _sameOrigin(Uri a, Uri b) =>
      a.scheme == b.scheme && a.host == b.host && a.port == b.port;

  /// 直连用业务 origin；WebVPN 模式经已登记的 host 映射改写到网关代理前缀。
  @visibleForTesting
  static String buildResourceUrl(String pathAndQuery, ZhengfangMode mode) {
    return CasRoute(mode).url('$siteOrigin$pathAndQuery');
  }

  String _decodeHtml(Response<List<int>> response) {
    if (_isWebVpnGatewayPage(response)) {
      throw const CasAuthExpiredException();
    }
    final html = _responseHtml(response);
    if (html.trim().isEmpty) {
      throw _PhysicalTestFailure(_PhysicalTestFailureKind.empty);
    }
    return html;
  }

  static String _responseHtml(Response<dynamic> response) {
    final data = response.data;
    return switch (data) {
      List<int>() => utf8.decode(data, allowMalformed: true),
      String() => data,
      _ => '',
    };
  }

  static Uri? _redirectLocation(Response<dynamic> response) {
    final status = response.statusCode ?? 0;
    final String? location;
    if (_redirectStatuses.contains(status)) {
      final locations = response.headers['location'];
      location = locations?.length == 1 ? locations!.single : null;
    } else if (status >= 200 && status < 300) {
      location = physicalTestPageRedirect(_responseHtml(response));
    } else {
      return null;
    }
    final raw = location?.trim() ?? '';
    final uri = raw.isEmpty ? null : Uri.tryParse(raw);
    return uri == null
        ? null
        : response.realUri.resolveUri(uri).removeFragment();
  }

  static bool _isSiteLogin(Uri uri) {
    final path = uri.path.split(';').first;
    for (final service in const [
      CasService.physicalTest,
      CasService.physicalTestYiban,
    ]) {
      final site = Uri.parse(service.serviceUrl);
      final proxy = Uri.parse(
        CasRoute(ZhengfangMode.webVpn).url(site.toString()),
      );
      if ((_sameOrigin(uri, site) && path == site.path) ||
          (_sameOrigin(uri, proxy) && path == proxy.path)) {
        return true;
      }
    }
    return false;
  }

  static bool _isLoginTarget(Uri uri) =>
      _isSiteLogin(uri) ||
      isWebVpnPortalUrl(uri.toString()) ||
      classifyLoginUrl(
            uri.removeFragment().replace(query: '').toString(),
            kinds: casAndGatewayLoginKinds,
          ) !=
          null;

  static void _checkAuthResponse(Response<dynamic> response, Uri? next) {
    final html = _responseHtml(response);
    if (response.statusCode == 401 ||
        _isWebVpnGatewayPage(response) ||
        _isLoginTarget(response.realUri) ||
        (next != null && _isLoginTarget(next)) ||
        classifyLoginHtml(html, kinds: casAndGatewayLoginKinds) != null ||
        isPhysicalTestSessionExpiredPage(html)) {
      throw const CasAuthExpiredException();
    }
    // 200 只能说明传输成功：最终地址必须仍是体测站点或其登记的 WebVPN
    // 代理前缀，否则是网关 / 未知跳转，不能把内容当成绩解析。
    if (!_isBusinessResponseUrl(response.realUri)) {
      throw RouteFailure(RouteFailureReason.unknownRedirect);
    }
  }

  /// WebVPN 网关自身的页面（登录页、门户、`/wengine-vpn/*` 拒绝 / cookie
  /// 检查页）。这些页面可能以 200 返回，绝不能当作体测业务内容。
  static bool _isWebVpnGatewayPage(Response<dynamic> response) {
    final uri = response.realUri;
    if (uri.host.toLowerCase() == 'webvpn.zjxu.edu.cn') {
      final path = uri.path.toLowerCase();
      if (path.startsWith('/wengine-vpn') ||
          path == '/login' ||
          path == '/m/portal' ||
          path == '/') {
        return true;
      }
    }
    final html = _responseHtml(response);
    final redirect = physicalTestPageRedirect(html);
    if (redirect == null) return false;
    final target = response.realUri.resolve(redirect);
    return (target.host == 'webvpn.zjxu.edu.cn' ||
            target.host == Uri.parse(siteOrigin).host) &&
        target.path.toLowerCase().startsWith('/wengine-vpn/');
  }

  /// 最终响应地址是否仍是体测站点：直连源站，或本 App 为 `jkjy` 登记的
  /// WebVPN 代理前缀（`/http/<hash>/...`）。
  static bool _isBusinessResponseUrl(Uri uri) {
    if (_sameOrigin(uri, Uri.parse(siteOrigin))) return true;
    final proxyRoot = Uri.parse(buildResourceUrl('/', ZhengfangMode.webVpn));
    return _sameOrigin(uri, proxyRoot) && uri.path.startsWith(proxyRoot.path);
  }

  Future<_SessionGuard> _captureGuard() async {
    final auth = UnifiedAuthService.instance;
    final revision = auth.sessionRevision;
    final session = await AuthSessionPersistence.instance.read(_domain);
    final account = session.account;
    if (auth.sessionRevision != revision) throw StateError('统一认证会话已变化，请重试');
    if (!session.active ||
        account == null ||
        (auth.isLoggedIn && auth.currentAccount != account)) {
      _cachedSnapshot = null;
      throw const CasAuthExpiredException();
    }
    if (!auth.isLoggedIn || auth.durableEpoch != session.epoch) {
      await auth.restoreSession(syncWebViewCookies: false);
      if (auth.sessionRevision != revision + 1) {
        throw const CasAuthExpiredException();
      }
    }
    final guard = (
      account: account,
      revision: auth.sessionRevision,
      epoch: session.epoch,
    );
    _ensureGuard(guard);
    return guard;
  }

  void _ensureGuard(_SessionGuard guard) {
    final auth = UnifiedAuthService.instance;
    if (guard !=
        (
          account: auth.verifiedAccount,
          revision: auth.sessionRevision,
          epoch: auth.durableEpoch,
        )) {
      throw StateError('统一认证会话已变化，请重试');
    }
  }

  Future<T> _withSession<T>(
    _SessionGuard guard,
    Future<T> Function() action,
  ) async {
    late T result;
    final current = await AuthSessionPersistence.instance.withCurrentSession(
      _domain,
      account: guard.account,
      expectedEpoch: guard.epoch,
      action: () async {
        _ensureGuard(guard);
        result = await action();
        return true;
      },
    );
    _ensureGuard(guard);
    if (current != true) {
      if (_cachedGuard == guard) _cachedSnapshot = null;
      throw const CasAuthExpiredException();
    }
    return result;
  }

  /// 只读：当前统一认证会话下已缓存的体测快照（不论是否超过 [cacheTtl]），
  /// 不联网。账号 / 会话变化会清缓存，且这里再校验一次身份纪元。
  PhysicalTestSnapshot? peekCachedSnapshot() {
    final cached = _cachedSnapshot;
    final cachedGuard = _cachedGuard;
    if (cached == null || cachedGuard == null || !canDisplay(cached)) {
      return null;
    }
    final auth = UnifiedAuthService.instance;
    if (cachedGuard.account != auth.verifiedAccount ||
        cachedGuard.revision != auth.sessionRevision ||
        cachedGuard.epoch != auth.durableEpoch) {
      return null;
    }
    return cached;
  }

  @visibleForTesting
  void debugReset() {
    debugSnapshotFetcher = null;
    debugYibanFetcher = null;
    debugEnableYibanChannel = false;
    debugCacheStore = null;
    debugNow = DateTime.now;
    _debugDio = null;
    _cachedSnapshot = null;
    _cachedGuard = null;
    _channelAccount = null;
    _preferredChannel = null;
    _channelLatencies.clear();
    _lastChannelProbeAt = null;
    _channelProbeInFlight = false;
  }
}

/// 一次抓取操作开始时固定的身份与纪元。
typedef _SessionGuard = ({String account, int revision, int epoch});
