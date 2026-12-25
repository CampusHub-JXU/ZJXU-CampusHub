import 'package:prism_ui/campus.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../core/update/apk_download_route.dart';
import '../../core/update/apk_update_controller.dart';
import '../../core/update/update_model.dart';
import 'app_feedback.dart';

/// 点「更新」（或「重试」/「重新下载」）成功发起受管下载后是否自动关闭弹窗
/// 转入后台：生产为 true（默认后台异步下载，不把用户卡在前台模态里）；
/// 测试若需留在弹窗内观察状态投影可置 false。
@visibleForTesting
bool kUpdateDialogAutoCloseAfterStart = true;

/// 应用内更新弹窗。
///
/// 展示版本号、发布时间与更新说明，并在**受支持的 Android** 上提供受管
/// 下载 / 安装流程：点「更新」后由原生 DownloadManager 在应用外下载，原生
/// 在安装包校验通过且处于前台时自动调起系统安装确认；本弹窗只投影
/// [ApkUpdateController] 的原生权威状态，**不**下载、不合成进度。
///
/// 下载发起成功后弹窗自动关闭（见 [kUpdateDialogAutoCloseAfterStart]），
/// 前台轮询与停滞观察由 [ApkUpdateController] 统一持有：弹窗只负责初次
/// 能力探测与状态投影，关闭弹窗不影响后台下载与轮询。用户可随时通过首页
/// 更新入口或「我的 → 关于 → 检查更新」重新打开本弹窗查看详情 / 取消 / 安装。
///
/// 既有调用方 `showUpdateDialog(context, release)` 行为不变：非 Android /
/// 缺少原生通道 / 版本未提供可信安装包资产时，降级为原有的外部浏览器
/// 下载 / 版本页链接（[AppRelease.launchUrl]），绝不谎称正在应用内下载。
///
/// [controller] 缺省用 [ApkUpdateController.instance]；测试可注入独立实例。
Future<void> showUpdateDialog(
  BuildContext context,
  AppRelease release, {
  ApkUpdateController? controller,
}) {
  return showCampusBottomSheet<void>(
    context,
    useRootNavigator: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => _UpdateDialogContent(
      release: release,
      controller: controller ?? ApkUpdateController.instance,
    ),
  );
}

/// 无需联网获取 Release，即可恢复原生已有下载 / 安装控制。
Future<void> showManagedUpdateDialog(
  BuildContext context, {
  ApkUpdateController? controller,
}) {
  return showCampusBottomSheet<void>(
    context,
    useRootNavigator: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => _UpdateDialogContent(
      controller: controller ?? ApkUpdateController.instance,
    ),
  );
}

class _UpdateDialogContent extends StatefulWidget {
  const _UpdateDialogContent({this.release, required this.controller});

  final AppRelease? release;
  final ApkUpdateController controller;

  @override
  State<_UpdateDialogContent> createState() => _UpdateDialogContentState();
}

class _UpdateDialogContentState extends State<_UpdateDialogContent> {
  ApkUpdateController get _controller => widget.controller;

  /// 原生受管更新能力（非 Android / 缺少原生通道为 false）。
  bool _supported = false;

  /// 首次能力探测 + 原生状态查询是否已完成（未完成前只显示版本信息）。
  bool _bootstrapped = false;

  /// 有原生调用在途：期间禁用按钮，避免重复点击。
  bool _busy = false;

  bool _legacyLaunching = false;

  ApkUpdateState get _state => _controller.state.value;

  /// 版本是否提供了**可信的**规范安装包资产（可走应用内受管下载）。
  bool get _hasCanonicalAsset {
    final url = widget.release?.canonicalAssetUrl;
    return url != null && ApkUpdateUrlPolicy.isCanonicalAssetUrl(url);
  }

  /// 是否可在本弹窗内走应用内受管下载 / 安装。
  bool get _canManaged =>
      _supported && (_hasCanonicalAsset || _state.phase.isActive);

  /// 唯一的投影：非活动的失败 / 已取消记录若属于**另一个** Release tag，就不能
  /// 当作当前版本的下载结果展示（否则新版本弹窗会直接显示上一个版本遗留的失败）。
  /// 这只回答「这个弹窗展示的是哪个版本」；记录是否过期（例如版本已被安装）由
  /// 原生统一判定并清理，Dart 不再判断。
  bool get _staleOtherRelease {
    final release = widget.release;
    if (release == null) return false;
    final state = _state;
    if (state.phase != ApkUpdatePhase.failed &&
        state.phase != ApkUpdatePhase.canceled) {
      return false;
    }
    final tag = state.releaseTag;
    final url = release.canonicalAssetUrl;
    if (tag == null || url == null || !_hasCanonicalAsset) return false;
    return Uri.parse(url).pathSegments[4] != tag;
  }

  /// 弹窗用于展示的阶段：别的版本遗留的非活动记录按 idle 处理，可直接点「更新」。
  ApkUpdatePhase get _phase =>
      _staleOtherRelease ? ApkUpdatePhase.idle : _state.phase;

  bool get _releaseMatchesManaged {
    final release = widget.release;
    if (release == null || !_state.phase.isActive) return true;
    final tag = _state.releaseTag;
    final url = release.canonicalAssetUrl;
    if (tag != null && url != null && _hasCanonicalAsset) {
      return Uri.parse(url).pathSegments[4] == tag;
    }
    return false;
  }

  String get _managedVersion => _state.version ?? _state.releaseTag ?? '未知版本';

  @override
  void initState() {
    super.initState();
    _controller.state.addListener(_onStateChanged);
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    // 关闭弹窗 / 页面销毁只停止本弹窗的监听，**不**取消下载、也不停止控制器的
    // 前台轮询：原生 DownloadManager 继续，重开弹窗再查询即可。
    _controller.state.removeListener(_onStateChanged);
    super.dispose();
  }

  Future<void> _bootstrap() async {
    // 冷启动挂载：先做一次真实能力探测，再查询一次原生状态（控制器的轮询
    // 可能已经在进行，这次查询只是尽快对齐投影，不会破坏幂等）。
    final supported = await _controller.isSupported();
    if (!mounted) return;
    _supported = supported;
    if (supported) {
      await _controller.refreshActiveUpdate();
      if (!mounted) return;
    }
    setState(() => _bootstrapped = true);
  }

  void _onStateChanged() {
    if (!mounted) return;
    setState(() {});
  }

  // ── 原生调用 ──────────────────────────────────────────────────────────────

  /// 下载线路由「我的 → 关于 → 更新下载线路」决定（默认自动），弹窗只在点击时读取，
  /// 自己不提供选线入口。
  ///
  /// 成功发起下载后**自动关闭弹窗转入后台**：下载由原生执行，前台轮询与停滞
  /// 观察由 [ApkUpdateController] 统一持有，不再要求用户停留在本弹窗。资产
  /// 不可信（unavailable）不算发起成功，弹窗保持打开展示降级入口。
  Future<void> _startDownload() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context);
    var started = false;
    await _run(() async {
      final release = widget.release;
      if (release == null) return;
      final route = await ApkDownloadRoutePreference.load();
      await _controller.startDownload(release, route: route);
      final phase = _controller.state.value.phase;
      started = phase != ApkUpdatePhase.unavailable;
    });
    if (!started || !kUpdateDialogAutoCloseAfterStart || !navigator.mounted) {
      return;
    }
    navigator.pop();
    if (messenger != null) {
      AppFeedback.toastOn(messenger, '已转入后台下载，完成后将提示安装');
    }
  }

  Future<void> _cancelDownload() => _run(() async {
    await _controller.cancelActiveUpdate();
  });

  Future<void> _requestInstall() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var launched = false;
    var called = false;
    await _run(() async {
      if (!_releaseMatchesManaged) return;
      called = true;
      launched = await _controller.requestInstall(
        expectedReleaseTag: _state.releaseTag,
      );
    });
    if (!called || launched || !mounted) return;
    // 原生未发起安装器、且状态仍停在「可安装」时（例如 FileProvider 路径不匹配
    // 这类原生侧静默失败），必须如实提示——绝不能让「安装更新」看起来点了没反应。
    // 若原生已把状态改成「需要允许安装应用」，状态区已有引导，不叠加提示。
    if (_state.phase == ApkUpdatePhase.readyToInstall && messenger != null) {
      AppFeedback.toastOn(
        messenger,
        _failureText(ApkUpdateFailureReason.installerUnavailable),
      );
    }
  }

  Future<void> _openInstallPermissionSettings() => _run(() async {
    await _controller.openInstallPermissionSettings();
  });

  /// 统一的原生调用包装：在途期间禁用按钮，异常不向 UI 抛出（控制器已
  /// 把失败投影为状态）。
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 降级路径：外部浏览器打开下载 / 版本页（与原行为一致，关闭弹窗后跳转）。
  Future<void> _openLegacyLink(BuildContext context) async {
    if (_legacyLaunching) return;
    _legacyLaunching = true;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context);
    try {
      final uri = Uri.tryParse(widget.release?.launchUrl ?? '');
      if (uri == null) {
        if (messenger != null) AppFeedback.toastOn(messenger, '更新链接无效');
        return;
      }
      navigator.pop();
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched && messenger != null) {
        AppFeedback.toastOn(messenger, '无法打开更新链接');
      }
    } finally {
      _legacyLaunching = false;
    }
  }

  // ── 构建 ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final showRelease = release != null && _releaseMatchesManaged;
    final title = showRelease
        ? '发现新版本 v${release.version}'
        : '已有更新 v$_managedVersion';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DefaultTextStyle.merge(style: CampusTokens.section, child: Text(title)),
        const SizedBox(height: 12),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showRelease)
              Text(
                '发布时间：${_formatDate(release.publishedAt.toLocal())}',
                style: context.appText.secondary,
              ),
            if (_bootstrapped) ...[
              const SizedBox(height: AppSpacing.md),
              _buildManagedSection(context),
            ],
            if (showRelease) ...[
              const SizedBox(height: AppSpacing.md),
              Text('更新内容', style: context.appText.label),
              const SizedBox(height: AppSpacing.sm),
              _buildChangelog(context, release.changelog),
            ],
            if (!_releaseMatchesManaged) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                '现有更新与 v${release!.version} 不同；可取消现有更新，或重新下载该版本。',
                style: context.appText.secondary,
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: _buildActions(context),
        ),
      ],
    );
  }

  /// 受管区：状态文案 + 预留稳定高度的真实进度条 + 少量说明。仅在支持
  /// 应用内更新时出现；否则给出一句诚实的降级说明。
  Widget _buildManagedSection(BuildContext context) {
    final text = context.appText;
    if (!_supported) {
      return Text('当前平台不支持应用内更新，可通过下方按钮前往下载页。', style: text.meta);
    }
    if (widget.release == null && !_state.phase.isActive) {
      return Text('当前没有可继续的更新，请关闭后重新检查更新。', style: text.meta);
    }
    if (!_hasCanonicalAsset && !_state.phase.isActive) {
      return Text('该版本未提供可校验的安装包，无法应用内下载；可通过下方按钮前往下载页。', style: text.meta);
    }

    final phase = _phase;
    final status = _statusText(phase);
    final hint = _hintText(phase);
    final progress = _progressInfo(phase);
    final routeNotice = _routeNotice(phase);
    final isError =
        phase == ApkUpdatePhase.failed || phase == ApkUpdatePhase.unavailable;
    final showBar = switch (phase) {
      ApkUpdatePhase.enqueued ||
      ApkUpdatePhase.downloading ||
      ApkUpdatePhase.verifying ||
      ApkUpdatePhase.patching ||
      ApkUpdatePhase.paused ||
      ApkUpdatePhase.readyToInstall ||
      ApkUpdatePhase.permissionRequired ||
      ApkUpdatePhase.installerOpened ||
      ApkUpdatePhase.reconcileRequired ||
      ApkUpdatePhase.cleanupPending => true,
      _ => false,
    };
    // 只有真正在等待结果的阶段才允许不确定进度动画；暂停 / 失败 / 取消不再动。
    final animate = switch (phase) {
      ApkUpdatePhase.enqueued ||
      ApkUpdatePhase.downloading ||
      ApkUpdatePhase.verifying ||
      ApkUpdatePhase.patching ||
      ApkUpdatePhase.reconcileRequired ||
      ApkUpdatePhase.cleanupPending => true,
      _ => false,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (status != null)
          Text(
            status,
            style: isError
                ? text.secondary.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  )
                : text.secondary,
          ),
        if (status != null && showBar) const SizedBox(height: AppSpacing.sm),
        if (showBar)
          SizedBox(
            height: 4,
            width: double.infinity,
            child: _buildProgressBar(context, progress.value, animate: animate),
          ),
        if (progress.label != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(progress.label!, style: text.meta),
        ],
        if (hint != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(hint, style: text.meta),
        ],
        if (routeNotice != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(routeNotice, style: text.meta),
        ],
      ],
    );
  }

  // ── 线路说明（只读；线路在「我的 → 关于 → 更新下载线路」调整）──

  String _sourceLabel(ApkDownloadSource? source) => switch (source) {
    ApkDownloadSource.r2 => 'Cloudflare R2',
    ApkDownloadSource.edgeone => 'EdgeOne',
    ApkDownloadSource.github => 'GitHub',
    ApkDownloadSource.test => '本地测试源',
    ApkDownloadSource.delta => '差分更新',
    null => '当前线路',
  };

  String _switchReasonText(ApkFallbackReason? reason) => switch (reason) {
    ApkFallbackReason.connectTimeout => '连接超时',
    ApkFallbackReason.stalled => '长时间无数据',
    ApkFallbackReason.slow => '下载速度过低',
    ApkFallbackReason.paused => '下载被暂停',
    ApkFallbackReason.failed => '下载失败',
    null => '不稳定',
  };

  /// 换源期间的「下一条线路」：状态里没有候选列表，按固定优先级取第一个
  /// 既不是当前线路、也没试过的；推不出来就返回 null（文案退回泛称）。
  ApkDownloadSource? _nextSourceAfter(ApkUpdateState state) {
    for (final candidate in const <ApkDownloadSource>[
      ApkDownloadSource.r2,
      ApkDownloadSource.edgeone,
      ApkDownloadSource.github,
    ]) {
      if (candidate != state.source &&
          !state.triedSources.contains(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  /// 当前线路 / 最近一次换源说明（只描述原生状态里真实发生过的事，不预告）。
  String? _routeNotice(ApkUpdatePhase phase) {
    final state = _state;
    if (state.switching) {
      final from = state.fellBackFrom ?? state.source;
      return '${_sourceLabel(from)} ${_switchReasonText(state.switchReason)}。';
    }
    if (phase == ApkUpdatePhase.failed && state.exhausted) {
      return '所有线路均未成功下载，可稍后重试或改用浏览器下载。';
    }
    if (phase == ApkUpdatePhase.failed &&
        state.mode == ApkDownloadMode.manual) {
      return '可在「我的 → 关于 → 更新下载线路」更换线路后重试。';
    }
    if (!phase.isActive) return null;
    final from = state.fellBackFrom;
    if (from == ApkDownloadSource.delta && state.switchReason == null) {
      return '当前版本暂无可用差分补丁，已改用 ${_sourceLabel(state.source)} 完整下载。';
    }
    if (from != null && state.switchReason != null) {
      return '${_sourceLabel(from)} ${_switchReasonText(state.switchReason)}，'
          '已切换到 ${_sourceLabel(state.source)}。';
    }
    if (from != null) {
      return '该版本暂无 ${_sourceLabel(from)} 线路，'
          '已改用 ${_sourceLabel(state.source)}。';
    }
    if (state.source != null) {
      return '下载线路：${_sourceLabel(state.source)}';
    }
    return null;
  }

  /// 更新说明：去掉 Markdown 标记与提交类型前缀，限高可滚动，避免弹窗被
  /// 长日志撑满、把按钮挤出屏幕。
  Widget _buildChangelog(BuildContext context, String raw) {
    final text = context.appText;
    final lines = _changelogLines(raw);
    if (lines.isEmpty) {
      return Text('暂无更新说明', style: text.secondary);
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 220),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in lines)
              Padding(
                padding: EdgeInsets.only(
                  top: line.heading ? AppSpacing.sm : AppSpacing.xxs,
                  bottom: AppSpacing.xxs,
                ),
                child: line.heading
                    ? Text(line.text, style: text.label)
                    : Text(line.text, style: text.secondary),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildProgressBar(
    BuildContext context,
    double? value, {
    required bool animate,
  }) {
    final cs = Theme.of(context).colorScheme;
    // 尊重系统「移除动画」；非等待阶段（暂停等）也不做无限循环，改用静态轨道。
    if (value == null && (!animate || AppMotion.reduced(context))) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
      );
    }
    return CampusProgressBar(value: value, height: 4);
  }

  // ── 状态文案 ──────────────────────────────────────────────────────────────

  String? _statusText(ApkUpdatePhase phase) => switch (phase) {
    ApkUpdatePhase.idle => null,
    ApkUpdatePhase.enqueued => '正在加入下载队列…',
    ApkUpdatePhase.downloading => '正在下载安装包…',
    ApkUpdatePhase.paused => '下载已暂停',
    ApkUpdatePhase.verifying => '正在校验安装包…',
    ApkUpdatePhase.patching => '正在合成增量安装包…',
    ApkUpdatePhase.readyToInstall => '下载完成，可安装更新',
    ApkUpdatePhase.permissionRequired => '需要允许安装应用',
    ApkUpdatePhase.installerOpened => '已打开系统安装确认',
    ApkUpdatePhase.failed => _failureText(_state.reason),
    ApkUpdatePhase.canceled => '已取消下载',
    ApkUpdatePhase.unavailable => _failureText(_state.reason),
    ApkUpdatePhase.reconcileRequired => '正在确认上一次下载的状态…',
    ApkUpdatePhase.cleanupPending =>
      _state.switching ? _switchingText() : '正在清理上一次下载…',
  };

  String _switchingText() {
    final next = _nextSourceAfter(_state);
    return next == null ? '正在切换下载线路…' : '正在切换到 ${_sourceLabel(next)}…';
  }

  String? _hintText(ApkUpdatePhase phase) => switch (phase) {
    ApkUpdatePhase.paused => '可取消后重新下载。',
    ApkUpdatePhase.readyToInstall => '系统可能已自动弹出安装确认；若未出现，可点下方按钮手动安装。',
    ApkUpdatePhase.permissionRequired => '请在系统设置中允许本应用安装应用，返回后会自动刷新。',
    ApkUpdatePhase.installerOpened => '请在系统界面完成安装，本应用不会自动安装。',
    ApkUpdatePhase.unavailable || ApkUpdatePhase.failed => null,
    _ => null,
  };

  String _failureText(ApkUpdateFailureReason? reason) => switch (reason) {
    ApkUpdateFailureReason.network => '网络连接失败，请检查网络后重试',
    ApkUpdateFailureReason.storageInsufficient => '设备存储空间不足，请清理后重试',
    ApkUpdateFailureReason.verificationFailed => '安装包校验未通过，已停止安装',
    ApkUpdateFailureReason.signatureMismatch => '安装包签名不符，已停止安装',
    ApkUpdateFailureReason.packageMismatch => '安装包与当前应用不匹配',
    ApkUpdateFailureReason.versionNotNewer => '该版本不新于当前版本',
    ApkUpdateFailureReason.abiUnsupported => '该安装包不支持当前设备',
    ApkUpdateFailureReason.permissionDenied => '未获得安装权限',
    ApkUpdateFailureReason.installerUnavailable => '无法打开系统安装程序',
    ApkUpdateFailureReason.untrustedAsset => '更新来源不可信，无法应用内下载',
    ApkUpdateFailureReason.unsupported => '当前平台不支持应用内更新',
    ApkUpdateFailureReason.unknown || null => '更新失败，请稍后重试',
    ApkUpdateFailureReason.nativeError => '更新失败，请稍后重试',
  };

  ({double? value, String? label}) _progressInfo(ApkUpdatePhase phase) {
    final bytes = _state.bytesDownloaded;
    final total = _state.totalBytes;
    switch (phase) {
      case ApkUpdatePhase.readyToInstall:
      case ApkUpdatePhase.permissionRequired:
      case ApkUpdatePhase.installerOpened:
        return (value: 1, label: null);
      case ApkUpdatePhase.downloading:
      case ApkUpdatePhase.paused:
        if (bytes != null && total != null && total > 0) {
          final value = (bytes / total).clamp(0.0, 1.0);
          return (
            value: value,
            label: '${_formatBytes(bytes)} / ${_formatBytes(total)}',
          );
        }
        if (bytes != null) {
          return (value: null, label: '已下载 ${_formatBytes(bytes)}');
        }
        return (value: null, label: null);
      default:
        return (value: null, label: null);
    }
  }

  // ── 动作 ──────────────────────────────────────────────────────────────────

  List<Widget> _buildActions(BuildContext context) {
    // 能力探测未完成 / 不支持 / 资产不可信时都先给降级入口，避免弹窗在探测
    // 期间没有任何可操作按钮。
    if (!_canManaged) {
      return [
        _dismissButton(context),
        if (widget.release != null) _legacyButton(context, filled: true),
      ];
    }

    if (!_releaseMatchesManaged) {
      return [
        _cancelButton(context),
        _dismissButton(context),
        if (_hasCanonicalAsset)
          _primaryButton(
            context,
            '重新下载 v${widget.release!.version}',
            _startDownload,
          ),
      ];
    }
    if (widget.release == null && !_state.phase.isActive) {
      return [_dismissButton(context)];
    }

    switch (_phase) {
      case ApkUpdatePhase.idle:
        return [
          _dismissButton(context),
          _primaryButton(context, '更新', _startDownload),
        ];
      case ApkUpdatePhase.enqueued:
      case ApkUpdatePhase.downloading:
      case ApkUpdatePhase.verifying:
      case ApkUpdatePhase.patching:
      case ApkUpdatePhase.paused:
      case ApkUpdatePhase.reconcileRequired:
      case ApkUpdatePhase.cleanupPending:
        return [_cancelButton(context), _dismissButton(context)];
      case ApkUpdatePhase.readyToInstall:
        return [
          _dismissButton(context),
          _primaryButton(context, '安装更新', _requestInstall),
        ];
      case ApkUpdatePhase.permissionRequired:
        return [
          _dismissButton(context),
          _primaryButton(context, '允许安装应用', _openInstallPermissionSettings),
        ];
      case ApkUpdatePhase.installerOpened:
        return [_dismissButton(context)];
      case ApkUpdatePhase.canceled:
      case ApkUpdatePhase.failed:
        return [
          _legacyButton(context, filled: false),
          _dismissButton(context),
          _primaryButton(context, '重试', _startDownload),
        ];
      case ApkUpdatePhase.unavailable:
        return [_dismissButton(context), _legacyButton(context, filled: true)];
    }
  }

  /// 关闭按钮：只关闭弹窗，**不**取消下载。
  Widget _dismissButton(BuildContext context) {
    final downloading = _canManaged && _phase != ApkUpdatePhase.idle;
    return CampusButton(
      onPressed: _busy ? null : () => Navigator.of(context).pop(),
      variant: CampusButtonVariant.ghost,
      child: Text(downloading ? '关闭' : '稍后再说'),
    );
  }

  Widget _primaryButton(
    BuildContext context,
    String label,
    Future<void> Function() action,
  ) {
    return CampusButton(
      onPressed: _busy ? null : () => unawaited(action()),
      child: Text(label),
    );
  }

  /// 取消当前受管下载（只影响原生受管的那一条，并清理其文件）。
  Widget _cancelButton(BuildContext context) {
    return CampusButton(
      onPressed: _busy ? null : () => unawaited(_cancelDownload()),
      variant: CampusButtonVariant.ghost,
      child: const Text('取消下载'),
    );
  }

  /// 降级为外部浏览器下载 / 版本页（仅在无法应用内受管或明确失败时出现）。
  Widget _legacyButton(BuildContext context, {required bool filled}) {
    final label = widget.release?.hasDownloadUrl == true ? '下载 APK' : '查看版本';
    if (filled) {
      return CampusButton(
        onPressed: _busy ? null : () => unawaited(_openLegacyLink(context)),
        child: Text(label),
      );
    }
    return CampusButton(
      onPressed: _busy ? null : () => unawaited(_openLegacyLink(context)),
      variant: CampusButtonVariant.ghost,
      child: const Text('改用浏览器下载'),
    );
  }
}

String _formatDate(DateTime value) {
  final year = value.year.toString().padLeft(4, '0');
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  final hour = value.hour.toString().padLeft(2, '0');
  final minute = value.minute.toString().padLeft(2, '0');
  return '$year-$month-$day $hour:$minute';
}

String _formatBytes(int bytes) {
  const kb = 1024;
  const mb = 1024 * 1024;
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
  if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(0)} KB';
  return '$bytes B';
}

class _ChangelogLine {
  const _ChangelogLine(this.text, {this.heading = false});

  final String text;
  final bool heading;
}

final RegExp _commitPrefix = RegExp(r'^[a-zA-Z]+(\([^)]*\))?!?:\s*');

/// Release 正文 → 可读行：标题去 `#`，`- ` 变为 `· `，去掉 `type(scope):` 提交前缀
/// 与文首「更新日志」标题；空行折叠。纯展示，不改变发布内容本身。
List<_ChangelogLine> _changelogLines(String raw) {
  final result = <_ChangelogLine>[];
  for (final original in raw.split(RegExp(r'\r?\n'))) {
    var line = original.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#')) {
      final title = line.replaceFirst(RegExp(r'^#+\s*'), '').trim();
      if (title.isEmpty || (result.isEmpty && title == '更新日志')) continue;
      result.add(_ChangelogLine(title, heading: true));
      continue;
    }
    if (line.startsWith('- ') || line.startsWith('* ')) {
      line = line
          .substring(2)
          .trim()
          .replaceFirst(_commitPrefix, '')
          .replaceAll('**', '')
          .replaceAll('`', '');
      if (line.isEmpty) continue;
      result.add(_ChangelogLine('· $line'));
      continue;
    }
    result.add(_ChangelogLine(line.replaceAll('**', '').replaceAll('`', '')));
  }
  return result;
}
