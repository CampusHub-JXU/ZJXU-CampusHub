import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../logging/app_logger.dart';
import 'apk_update_controller.dart';
import 'mandatory_update_policy.dart';
import 'mandatory_update_service.dart';
import 'mandatory_update_store.dart';
import 'update_model.dart';
import 'update_service.dart';

enum MandatoryUpdateCheckStatus { unknown, allowed, blocked }

class InstalledBuildIdentity {
  const InstalledBuildIdentity({
    required this.versionCode,
    this.abi,
    this.isDevBuild = false,
  });

  final int versionCode;
  final String? abi;
  final bool isDevBuild;
}

/// 强制更新全局闸门控制器。
///
/// 核心不变量：
/// 1. 在启动阶段先于认证初始化、教务/校园网络请求与后台任务求值；
/// 2. 已确认需要强更的版本会落盘锁存，断网重启后仍维持拦截；
/// 3. 远端更新服务器故障 / 404 / 畸形 JSON 对**未曾拦截**的正常版本保持
///    fail-open，绝不因策略服务不可用误封用户；
/// 4. 若后续拉取到 `updatedAt >= cached.updatedAt` 且已降低阈值的撤回策略，
///    自动解除拦截恢复业务；
/// 5. 一旦进入拦截态，关闭弹窗、取消下载或取消安装均不可解除闸门。
class MandatoryUpdateController {
  MandatoryUpdateController._({
    MandatoryUpdateStore? store,
    MandatoryUpdateService? service,
    Future<InstalledBuildIdentity> Function()? buildIdentityProvider,
    Future<AppRelease> Function()? latestReleaseLoader,
  }) : _store = store ?? MandatoryUpdateStore(),
       _service = service ?? MandatoryUpdateService(),
       _buildIdentityProvider =
           buildIdentityProvider ?? _defaultBuildIdentityProvider,
       _latestReleaseLoader =
           latestReleaseLoader ?? UpdateService.instance.fetchLatestRelease;

  static final MandatoryUpdateController instance =
      MandatoryUpdateController._();

  @visibleForTesting
  factory MandatoryUpdateController.test({
    MandatoryUpdateStore? store,
    MandatoryUpdateService? service,
    Future<InstalledBuildIdentity> Function()? buildIdentityProvider,
    Future<AppRelease> Function()? latestReleaseLoader,
  }) => MandatoryUpdateController._(
    store: store,
    service: service,
    buildIdentityProvider: buildIdentityProvider,
    latestReleaseLoader: latestReleaseLoader,
  );

  static const Duration policyRefreshTtl = Duration(hours: 6);

  /// 首帧前评估的最长有界预算：远端策略最多尝试 3 个源（各 5s connect +
  /// 5s receive），若无界等待会把冷启动首帧阻塞到 ~30s。超时后沿用当前
  /// 锁存/缓存的阻断状态 fail-open，绝不因更新服务器故障卡住启动。
  static const Duration preFrameEvaluationBudget = Duration(seconds: 8);

  /// 测试可注入更短的评估预算（[preFrameEvaluationBudget] 为生产默认值）。
  @visibleForTesting
  Duration evaluationBudget = preFrameEvaluationBudget;

  MandatoryUpdateStore _store;
  MandatoryUpdateService _service;
  Future<InstalledBuildIdentity> Function() _buildIdentityProvider;
  Future<AppRelease> Function() _latestReleaseLoader;

  /// 测试环境（`test_setup.dart`）可跳过无 mock 时的真实网络请求，防止日志刷屏。
  @visibleForTesting
  bool debugSkipRemoteRefresh = false;

  /// 测试注入当前时钟。
  @visibleForTesting
  DateTime Function() nowProvider = () => DateTime.now().toUtc();

  final ValueNotifier<MandatoryUpdateCheckStatus> status =
      ValueNotifier<MandatoryUpdateCheckStatus>(
        MandatoryUpdateCheckStatus.unknown,
      );
  final ValueNotifier<bool> blocked = ValueNotifier<bool>(false);
  final ValueNotifier<MandatoryUpdatePolicy?> activePolicy =
      ValueNotifier<MandatoryUpdatePolicy?>(null);
  final ValueNotifier<AppRelease?> availableRelease =
      ValueNotifier<AppRelease?>(null);
  final ValueNotifier<bool> isRefreshingRelease = ValueNotifier<bool>(false);
  final ValueNotifier<String?> releaseLoadError = ValueNotifier<String?>(null);
  final ValueNotifier<InstalledBuildIdentity?> currentIdentity =
      ValueNotifier<InstalledBuildIdentity?>(null);

  bool get isBlocked => blocked.value;

  Future<bool>? _inFlightEvaluation;

  static Future<InstalledBuildIdentity> _defaultBuildIdentityProvider() async {
    final pkg = await PackageInfo.fromPlatform();
    final pkgCode = int.tryParse(pkg.buildNumber.trim()) ?? 0;
    final nativeInfo = await defaultApkUpdateTransport.getInstalledApkInfo();
    final code = (nativeInfo?.versionCode ?? 0) > 0
        ? nativeInfo!.versionCode!
        : pkgCode;
    return InstalledBuildIdentity(
      versionCode: code,
      abi: nativeInfo?.abi,
      isDevBuild:
          pkg.packageName.endsWith('.dev') ||
          pkg.packageName.endsWith('.profile'),
    );
  }

  /// 仅基于本地可信缓存与锁存状态评估（不发网络请求；适用于同步门控或后台 isolate）。
  ///
  /// fail-open：身份识别或持久化读取任意失败都不得向上抛异常使启动/后台
  /// 链路崩溃，回退为当前已知的阻断状态（锁存拦截仍然有效）。
  Future<bool> evaluateCacheOnly({bool forceReloadPrefs = false}) async {
    try {
      final snapshot = await _store.load(forceReload: forceReloadPrefs);
      final identity = await _identityForSnapshot(snapshot);
      final evaluated = await _applySnapshot(snapshot, identity);
      return evaluated;
    } catch (error, stackTrace) {
      AppLogger.instance.log(
        LogLevel.warn,
        LogCategory.general,
        '强制更新本地缓存评估异常，沿用当前阻断状态 fail-open',
        error: error,
        stackTrace: stackTrace,
      );
      return isBlocked;
    }
  }

  /// 在启动 / 回前台 / 业务动作之前完成评估：
  /// 先检查本地可信缓存与阻断锁存；若仍需要（首次/TTL 过期/已阻断待确认
  /// 是否有维护者撤回策略），则执行一次短超时远端校验。
  ///
  /// 评估整体有界（[evaluationBudget]）：超时返回当前缓存/锁存的阻断状态
  /// 并记警告。注意 `.timeout()` 不会取消底层 future——在途评估完成后仍会
  /// 按真实结果翻转 `blocked`（迟到的撤回策略可及时放行，命中强更也即时
  /// 拦截），闸门监听 `blocked` 变化重新调度服务，因此无需重跑评估；底层
  /// 错误已在 [_evaluateWithRemote] 内被兜底捕获，不会成为未处理异步异常。
  /// `forceRefresh`（用户手动重新检查）保持同一预算，强更页可自行重试。
  Future<bool> ensureEvaluatedBeforeNetwork({bool forceRefresh = false}) {
    final inFlight = _inFlightEvaluation;
    if (inFlight != null) return _bounded(inFlight);

    final future = _evaluateWithRemote(forceRefresh: forceRefresh);
    _inFlightEvaluation = future;
    // _evaluateWithRemote 内部已全量兜底、不会抛出错误，分离出去的
    // whenComplete future 不会产生未处理异步异常。
    unawaited(
      future.whenComplete(() {
        if (identical(_inFlightEvaluation, future)) {
          _inFlightEvaluation = null;
        }
      }),
    );
    return _bounded(future);
  }

  Future<bool> _bounded(Future<bool> evaluation) {
    return evaluation.timeout(
      evaluationBudget,
      onTimeout: () {
        AppLogger.instance.log(
          LogLevel.warn,
          LogCategory.general,
          '强制更新评估超过 ${evaluationBudget.inMilliseconds}ms 预算，'
          '沿用当前阻断状态 fail-open（在途评估完成后仍会按真实结果翻转闸门）',
        );
        // The first frame has a deadline, but an unread local latch is not
        // permission to start campus services. Local evaluation releases this
        // provisional block once it has established the device state.
        if (status.value == MandatoryUpdateCheckStatus.unknown) {
          _setBlockedState(true);
        }
        return isBlocked;
      },
    );
  }

  Future<bool> _evaluateWithRemote({required bool forceRefresh}) async {
    // fail-open 兜底：身份识别（platform channel / PackageInfo）、持久化读取
    // 或任意意外异常都不得向上抛出（否则冷启动 runApp 永不执行、白屏），
    // 回退为当前已知的阻断状态——已锁存的拦截依然有效，未知状态按放行处理。
    final InstalledBuildIdentity identity;
    final MandatoryUpdateCacheSnapshot snapshot;
    final bool cachedBlocked;
    var fallbackBlocked = isBlocked;
    try {
      snapshot = await _store.load();
      fallbackBlocked = fallbackBlocked || snapshot.blockedVersionCode != null;
      identity = await _identityForSnapshot(snapshot);
      cachedBlocked = await _applySnapshot(snapshot, identity);
      if (identity.isDevBuild) {
        return false;
      }
    } catch (error, stackTrace) {
      AppLogger.instance.log(
        LogLevel.warn,
        LogCategory.general,
        '强制更新评估前置阶段异常，沿用当前阻断状态 fail-open',
        error: error,
        stackTrace: stackTrace,
      );
      _setBlockedState(fallbackBlocked);
      return fallbackBlocked;
    }

    final now = nowProvider();
    final fetchedAt = snapshot.fetchedAt;
    final cacheExpired =
        fetchedAt == null || now.difference(fetchedAt) >= policyRefreshTtl;
    final shouldFetch =
        !debugSkipRemoteRefresh &&
        (forceRefresh || cachedBlocked || cacheExpired);

    if (shouldFetch) {
      try {
        final remotePolicy = await _service.fetchPolicy(
          maxAttemptsPerUrl: forceRefresh ? 2 : 1,
        );
        final cachedPolicy = activePolicy.value;
        // 防止 CDN 旧节点把刚发布的较高阈值覆盖回滚为旧策略：
        // 仅当远端 updatedAt >= 缓存 updatedAt 时采纳更新；若已更新版本且策略相同
        // 也允许直接采纳。
        final acceptRemote =
            cachedPolicy == null ||
            !remotePolicy.updatedAt.isBefore(cachedPolicy.updatedAt);
        if (acceptRemote) {
          final nowBlocked = remotePolicy.isVersionBlocked(
            versionCode: identity.versionCode,
            abi: identity.abi,
          );
          if (nowBlocked) {
            activePolicy.value = remotePolicy;
            _setBlockedState(true);
          }
          await _store.savePolicy(
            remotePolicy,
            fetchedAt: now,
            blockedForCurrentVersion: nowBlocked,
            currentVersionCode: identity.versionCode,
          );
          activePolicy.value = remotePolicy;
          _setBlockedState(nowBlocked);
          if (nowBlocked) {
            AppLogger.instance.log(
              LogLevel.warn,
              LogCategory.general,
              '命中强制更新策略：versionCode=${identity.versionCode} < ${remotePolicy.thresholdForAbi(identity.abi)}',
            );
            unawaited(loadLatestRelease());
          }
          return nowBlocked;
        }
      } catch (_) {
        // 策略请求失败：
        // - 若本机已被缓存策略 / 锁存阻断，继续维持阻断（断网不可绕过）；
        // - 若本机原本未阻断，保持 fail-open（服务器异常不封禁正常版本）。
      }
    }

    if (cachedBlocked) {
      unawaited(loadLatestRelease());
    }
    return isBlocked;
  }

  Future<InstalledBuildIdentity> _identityForSnapshot(
    MandatoryUpdateCacheSnapshot snapshot,
  ) async {
    if (snapshot.blockedVersionCode != null) _setBlockedState(true);
    if (snapshot.policy == null &&
        snapshot.blockedVersionCode == null &&
        activePolicy.value == null &&
        !isBlocked) {
      _setBlockedState(false);
    }
    final identity = await _buildIdentityProvider();
    if (identity.versionCode <= 0) throw StateError('Unknown versionCode');
    currentIdentity.value = identity;
    return identity;
  }

  Future<bool> _applySnapshot(
    MandatoryUpdateCacheSnapshot snapshot,
    InstalledBuildIdentity identity,
  ) async {
    if (identity.isDevBuild) {
      if (snapshot.blockedVersionCode != null) {
        await _store.clearBlockedLatch();
      }
      _setBlockedState(false);
      return false;
    }

    final stored = snapshot.policy;
    final current = activePolicy.value;
    final policy =
        current != null &&
            (stored == null || current.updatedAt.isAfter(stored.updatedAt))
        ? current
        : stored;
    activePolicy.value = policy;

    final policyBlocks =
        policy != null &&
        policy.isVersionBlocked(
          versionCode: identity.versionCode,
          abi: identity.abi,
        );

    final latchedCode = snapshot.blockedVersionCode;
    final latchStillApplies =
        latchedCode != null &&
        identity.versionCode > 0 &&
        identity.versionCode <= latchedCode;

    if (latchedCode != null &&
        identity.versionCode > latchedCode &&
        !policyBlocks) {
      // 用户已升级到更高 versionCode 且不再受策略阻断：清理旧阻断锁存。
      await _store.clearBlockedLatch();
    }

    final shouldBlock = policyBlocks || latchStillApplies;
    _setBlockedState(shouldBlock);
    return shouldBlock;
  }

  void _setBlockedState(bool value) {
    status.value = value
        ? MandatoryUpdateCheckStatus.blocked
        : MandatoryUpdateCheckStatus.allowed;
    if (blocked.value != value) {
      blocked.value = value;
    }
  }

  /// 供强更页拉取目标安装包的 Release 元数据（带防并发）。
  Future<void> loadLatestRelease({bool force = false}) async {
    if (isRefreshingRelease.value && !force) return;
    if (availableRelease.value != null && !force) return;

    isRefreshingRelease.value = true;
    releaseLoadError.value = null;
    try {
      final release = await _latestReleaseLoader();
      availableRelease.value = release;
    } catch (error) {
      releaseLoadError.value = error.toString();
    } finally {
      isRefreshingRelease.value = false;
    }
  }

  /// 用户点击强制更新页「重试检查」：重新检查远端策略并刷新安装包元数据。
  Future<void> retryFromMandatoryPage() async {
    final stillBlocked = await ensureEvaluatedBeforeNetwork(forceRefresh: true);
    if (stillBlocked) {
      await loadLatestRelease(force: true);
    }
  }

  /// 后台 isolate（WorkManager）执行业务请求前的硬性闸门：
  /// 1. 先从磁盘重载持久化策略，已被标记强更或缓存策略命中时立即跳过后台任务；
  /// 2. 若缓存已过期（超过 [policyRefreshTtl]）且未禁用远端刷新，则执行有界远端
  ///    拉取并在命中时立即阻断（离线 / 超时对未阻断版本仍保持 fail-open）。
  Future<bool> shouldBlockBackgroundWork() async {
    if (await evaluateCacheOnly(forceReloadPrefs: true)) {
      return true;
    }
    if (debugSkipRemoteRefresh) {
      return false;
    }
    try {
      final snapshot = await _store.load();
      final fetchedAt = snapshot.fetchedAt;
      if (fetchedAt != null &&
          nowProvider().difference(fetchedAt) < policyRefreshTtl) {
        return isBlocked;
      }
      return await ensureEvaluatedBeforeNetwork(forceRefresh: false)
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      return isBlocked;
    }
  }

  @visibleForTesting
  void debugConfigure({
    MandatoryUpdateStore? store,
    MandatoryUpdateService? service,
    Future<InstalledBuildIdentity> Function()? buildIdentityProvider,
    Future<AppRelease> Function()? latestReleaseLoader,
    bool? skipRemoteRefresh,
  }) {
    if (store != null) _store = store;
    if (service != null) _service = service;
    if (buildIdentityProvider != null) {
      _buildIdentityProvider = buildIdentityProvider;
    }
    if (latestReleaseLoader != null) {
      _latestReleaseLoader = latestReleaseLoader;
    }
    if (skipRemoteRefresh != null) {
      debugSkipRemoteRefresh = skipRemoteRefresh;
    }
  }

  @visibleForTesting
  void debugReset() {
    _inFlightEvaluation = null;
    debugSkipRemoteRefresh = false;
    evaluationBudget = preFrameEvaluationBudget;
    nowProvider = () => DateTime.now().toUtc();
    _store = MandatoryUpdateStore();
    _service = MandatoryUpdateService();
    _buildIdentityProvider = _defaultBuildIdentityProvider;
    _latestReleaseLoader = UpdateService.instance.fetchLatestRelease;
    status.value = MandatoryUpdateCheckStatus.unknown;
    blocked.value = false;
    activePolicy.value = null;
    availableRelease.value = null;
    isRefreshingRelease.value = false;
    releaseLoadError.value = null;
    currentIdentity.value = null;
  }
}
