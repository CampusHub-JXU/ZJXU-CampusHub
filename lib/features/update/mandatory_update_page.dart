import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/update/apk_download_route.dart';
import '../../core/update/apk_update_controller.dart';
import '../../core/update/mandatory_update_controller.dart';
import '../../core/update/mandatory_update_policy.dart';
import '../../core/update/update_model.dart';
import '../../core/update/update_progress_text.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/external_url_launcher.dart';
import 'startup_recovery_page.dart';

/// 强制更新阻塞页。
///
/// 触发条件：当前客户端 `versionCode` 低于远端受信任策略的最低支持版本。
/// 设计约束：
/// - `PopScope(canPop: false)` 禁止通过返回键 / 手势退出；
/// - 优先通过 [ApkUpdateController] 走同 ABI 差分补丁，不可用时自动回退完整 APK；
/// - 取消下载、关闭安装确认均不解除 [MandatoryUpdateController] 拦截态；
/// - 仅在安装新版或维护者下调最低阈值后才能进入业务页面。
class MandatoryUpdatePage extends StatefulWidget {
  const MandatoryUpdatePage({
    super.key,
    this.mandatoryController,
    this.updateController,
  });

  final MandatoryUpdateController? mandatoryController;
  final ApkUpdateController? updateController;

  @override
  State<MandatoryUpdatePage> createState() => _MandatoryUpdatePageState();
}

class _MandatoryUpdatePageState extends State<MandatoryUpdatePage> {
  MandatoryUpdateController get _mandatory =>
      widget.mandatoryController ?? MandatoryUpdateController.instance;
  ApkUpdateController get _updater =>
      widget.updateController ?? ApkUpdateController.instance;

  bool _supported = false;
  bool _bootstrapped = false;
  bool _busy = false;
  bool _legacyLaunching = false;

  @override
  void initState() {
    super.initState();
    _mandatory.blocked.addListener(_onChanged);
    _mandatory.activePolicy.addListener(_onChanged);
    _mandatory.availableRelease.addListener(_onChanged);
    _mandatory.isRefreshingRelease.addListener(_onChanged);
    _mandatory.releaseLoadError.addListener(_onChanged);
    _updater.state.addListener(_onChanged);
    unawaited(_mandatory.loadLatestRelease());
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    _mandatory.blocked.removeListener(_onChanged);
    _mandatory.activePolicy.removeListener(_onChanged);
    _mandatory.availableRelease.removeListener(_onChanged);
    _mandatory.isRefreshingRelease.removeListener(_onChanged);
    _mandatory.releaseLoadError.removeListener(_onChanged);
    _updater.state.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _bootstrap() async {
    final supported = await _updater.isSupported();
    if (supported) {
      await _updater.refreshActiveUpdate();
    }
    if (mounted) {
      setState(() {
        _supported = supported;
        _bootstrapped = true;
      });
    }
  }

  Future<void> _runBusy(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startOrRetryDownload(AppRelease release) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await _runBusy(() async {
      final route = await ApkDownloadRoutePreference.load();
      await _updater.startDownload(release, route: route);
      final state = _updater.state.value;
      if (state.phase == ApkUpdatePhase.unavailable &&
          state.reason == ApkUpdateFailureReason.untrustedAsset &&
          messenger != null) {
        AppFeedback.toastOn(messenger, '安装包地址不可信，请改用浏览器下载');
      }
    });
  }

  Future<void> _openBrowserFallback(AppRelease? release) async {
    if (_legacyLaunching || release == null) return;
    _legacyLaunching = true;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final uri = Uri.tryParse(release.launchUrl);
      if (!isExternalHttpUri(uri)) {
        if (messenger != null) AppFeedback.toastOn(messenger, '更新链接无效');
        return;
      }
      final ok = await launchExternalUriFromWebView(
        uri!,
        logPrefix: '强制更新浏览器下载',
      );
      if (!ok && messenger != null) {
        AppFeedback.toastOn(messenger, '无法打开浏览器下载');
      }
    } finally {
      _legacyLaunching = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final policy = _mandatory.activePolicy.value;
    final identity = _mandatory.currentIdentity.value;
    final release = _mandatory.availableRelease.value;
    final updateState = _updater.state.value;
    final loadingRelease = _mandatory.isRefreshingRelease.value;
    final releaseError = _mandatory.releaseLoadError.value;

    final hasCanonical =
        release?.canonicalAssetUrl != null &&
        ApkUpdateUrlPolicy.isCanonicalAssetUrl(release!.canonicalAssetUrl!);
    final canManaged =
        _bootstrapped &&
        _supported &&
        (hasCanonical || updateState.phase.isActive);

    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.system_update_rounded,
                      size: 56,
                      color: colors.primary,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '需要更新才能继续使用',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      policy?.message ??
                          '当前版本已低于最低支持版本，继续运行可能影响学校服务器稳定性，请更新到最新版后再使用。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 20),
                    _InfoCard(
                      policy: policy,
                      currentVersionCode: identity?.versionCode,
                      currentAbi: identity?.abi,
                      release: release,
                      updateState: updateState,
                    ),
                    if (loadingRelease && release == null) ...[
                      const SizedBox(height: 16),
                      const Center(child: CircularProgressIndicator()),
                    ],
                    if (releaseError != null && release == null) ...[
                      const SizedBox(height: 12),
                      Text(
                        '获取更新清单失败：$releaseError',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    if (canManaged)
                      ..._buildManagedActions(release, updateState)
                    else if (release != null)
                      FilledButton.icon(
                        onPressed: _busy
                            ? null
                            : () => unawaited(_openBrowserFallback(release)),
                        icon: const Icon(Icons.open_in_new_rounded),
                        label: const Text('前往浏览器下载更新'),
                      ),
                    if (release == null) const OfficialUpdateDownloadButton(),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _runBusy(_mandatory.retryFromMandatoryPage),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('重新检查更新策略'),
                    ),
                    if (canManaged && release != null) ...[
                      const SizedBox(height: 4),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => unawaited(_openBrowserFallback(release)),
                        child: const Text('改用浏览器下载完整安装包'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildManagedActions(AppRelease? release, ApkUpdateState state) {
    final phase = state.phase;
    final isUsingDelta = state.source == ApkDownloadSource.delta;

    if (phase == ApkUpdatePhase.readyToInstall ||
        phase == ApkUpdatePhase.installerOpened) {
      return [
        FilledButton.icon(
          onPressed: _busy
              ? null
              : () => _runBusy(
                  () => _updater.requestInstall(
                    expectedReleaseTag: state.releaseTag,
                  ),
                ),
          icon: const Icon(Icons.install_mobile_rounded),
          label: Text(
            phase == ApkUpdatePhase.installerOpened ? '重新打开安装确认' : '立即安装更新',
          ),
        ),
      ];
    }

    if (phase == ApkUpdatePhase.permissionRequired) {
      return [
        FilledButton.icon(
          onPressed: _busy
              ? null
              : () => _runBusy(_updater.openInstallPermissionSettings),
          icon: const Icon(Icons.security_rounded),
          label: const Text('授权允许安装应用'),
        ),
      ];
    }

    if (phase == ApkUpdatePhase.enqueued ||
        phase == ApkUpdatePhase.downloading ||
        phase == ApkUpdatePhase.paused ||
        phase == ApkUpdatePhase.verifying ||
        phase == ApkUpdatePhase.patching ||
        phase == ApkUpdatePhase.reconcileRequired ||
        phase == ApkUpdatePhase.cleanupPending) {
      final statusLine = describeManagedUpdateProgress(state) ?? '正在准备更新…';
      final totalBytes = state.totalBytes;
      final sizeLine = totalBytes != null && totalBytes > 0
          ? '下载体积 ${formatUpdateBytes(totalBytes)}'
                '${isUsingDelta ? '（增量包）' : ''}'
          : null;
      return [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card),
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isUsingDelta ? '$statusLine（增量包）' : statusLine,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              if (sizeLine != null)
                Text(
                  sizeLine,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              if (state.bytesDownloaded != null &&
                  state.totalBytes != null &&
                  state.totalBytes! > 0) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: (state.bytesDownloaded! / state.totalBytes!).clamp(
                    0.0,
                    1.0,
                  ),
                ),
              ] else if (phase == ApkUpdatePhase.patching ||
                  phase == ApkUpdatePhase.verifying ||
                  phase == ApkUpdatePhase.enqueued) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (phase != ApkUpdatePhase.verifying &&
            phase != ApkUpdatePhase.patching)
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => _runBusy(_updater.cancelActiveUpdate),
            child: const Text('取消本次下载'),
          ),
      ];
    }

    if (release == null) {
      return const [];
    }

    final retryLabel =
        phase == ApkUpdatePhase.failed || phase == ApkUpdatePhase.canceled
        ? '重试下载更新'
        : '立即下载更新 (v${release.version})';

    final assetSize = release.assetSizeBytes;
    return [
      if (assetSize != null)
        Text(
          '完整包 ${formatUpdateBytes(assetSize)}',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      FilledButton.icon(
        onPressed: _busy
            ? null
            : () => unawaited(_startOrRetryDownload(release)),
        icon: const Icon(Icons.download_rounded),
        label: Text(retryLabel),
      ),
    ];
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.policy,
    required this.currentVersionCode,
    required this.currentAbi,
    required this.release,
    required this.updateState,
  });

  final MandatoryUpdatePolicy? policy;
  final int? currentVersionCode;
  final String? currentAbi;
  final AppRelease? release;
  final ApkUpdateState updateState;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final threshold = policy?.thresholdForAbi(currentAbi);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: colors.outlineVariant),
        color: colors.surfaceContainerLow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (currentVersionCode != null && currentVersionCode! > 0)
            Text(
              '当前内部版本号：$currentVersionCode'
              '${currentAbi != null ? ' ($currentAbi)' : ''}',
              style: theme.textTheme.bodySmall,
            ),
          if (threshold != null)
            Text('最低要求版本号：$threshold', style: theme.textTheme.bodySmall),
          if (release != null) ...[
            const SizedBox(height: 8),
            Text(
              '最新可用版本：v${release!.version}',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            if (release!.changelog.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                release!.changelog,
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ],
          if (updateState.phase == ApkUpdatePhase.failed) ...[
            const SizedBox(height: 8),
            Text(
              '上次更新未完成，请重试或改用浏览器下载。',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          ],
        ],
      ),
    );
  }
}
