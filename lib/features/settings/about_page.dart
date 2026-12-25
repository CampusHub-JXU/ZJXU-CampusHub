import 'package:prism_ui/campus.dart';

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/logging/app_logger.dart';
import '../../core/network/campus_network_diagnostics.dart';
import '../../core/notification/app_notification_service.dart';
import '../../core/notification/background_task_service.dart';
import '../../core/perf/frame_timing_collector.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../core/update/apk_download_route.dart';
import '../../core/update/apk_update_controller.dart';
import '../../core/update/update_checker.dart';
import '../../core/update/update_progress_text.dart';
import '../../shared/widgets/update_dialog.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/app_brand_icon.dart';
import '../../shared/widgets/app_dropdown.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/external_url_launcher.dart';
import '../../shared/widgets/plain_list.dart';

/// 作者与项目信息（唯一来源）。
const String kAppAuthor = 'FHfanshu';
const String kAppAuthorEmail = 'fhfanshu@outlook.com';
const String kAppAuthorProfileUrl = 'https://github.com/FHfanshu';
const String kAppProjectUrl = 'https://github.com/CampusHub-JXU/ZJXU-CampusHub';
const String kAppWebsiteUrl = 'https://campushub-jxu.github.io/campushub-web/';

/// 关于页头像资源：应用图标（由 `tools/brand/app_icon_master.png` 缩放）与
/// 作者 GitHub 头像（随包分发，不在运行时联网拉取）。
const String kAppIconAsset = 'assets/brand/app_icon.png';
const String kAppAuthorAvatarAsset = 'assets/brand/author_avatar.jpg';

/// 项目贡献者信息。
class AppContributor {
  const AppContributor({
    required this.login,
    required this.profileUrl,
    this.avatarUrl,
    this.localAvatarAsset,
  });

  final String login;
  final String profileUrl;
  final String? avatarUrl;
  final String? localAvatarAsset;
}

const List<AppContributor> kDefaultContributors = [
  AppContributor(
    login: kAppAuthor,
    profileUrl: kAppAuthorProfileUrl,
    localAvatarAsset: kAppAuthorAvatarAsset,
  ),
  AppContributor(
    login: 'ctliao123',
    profileUrl: 'https://github.com/ctliao123',
    avatarUrl: 'https://avatars.githubusercontent.com/u/361122708?v=4',
  ),
  AppContributor(
    login: 'liangzhixin67-tech',
    profileUrl: 'https://github.com/liangzhixin67-tech',
    avatarUrl: 'https://avatars.githubusercontent.com/u/354536370?v=4',
  ),
  AppContributor(
    login: 'naix-1337',
    profileUrl: 'https://github.com/naix-1337',
    avatarUrl: 'https://avatars.githubusercontent.com/u/264750094?v=4',
  ),
];

const Set<String> _ignoredContributorLogins = {'claude'};
const String kContributorsApiUrl =
    'https://api.github.com/repos/CampusHub-JXU/ZJXU-CampusHub/contributors';

/// 「关于与诊断」页：版本、贡献者、更新检查、官网下载与诊断日志；
/// 连续点按顶栏「关于」标题 5 次可展开隐藏的调试日志控制项。
class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  static const int _debugUnlockTaps = 5;
  static const Duration _tapResetWindow = Duration(seconds: 2);

  int _titleTapCount = 0;
  DateTime? _lastTitleTapAt;
  bool _debugToolsUnlocked = false;
  List<AppContributor> _contributors = kDefaultContributors;
  Dio? _contributorsDio;

  @override
  void initState() {
    super.initState();
    // 测试环境不发起真实 GitHub 联网请求，避免测试框架判定残留定时器。
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(_loadContributors());
    }
  }

  @override
  void dispose() {
    _contributorsDio?.close(force: true);
    _contributorsDio = null;
    super.dispose();
  }

  Future<void> _loadContributors() async {
    try {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      _contributorsDio = dio;
      final response = await dio.get<List<dynamic>>(kContributorsApiUrl);
      final items = response.data;
      if (items == null || items.isEmpty) return;
      final loaded = <AppContributor>[];
      for (final raw in items) {
        if (raw is! Map) continue;
        final login = raw['login'] as String?;
        final type = raw['type'] as String?;
        final profileUrl = raw['html_url'] as String?;
        final avatarUrl = raw['avatar_url'] as String?;
        if (login == null ||
            profileUrl == null ||
            type == 'Bot' ||
            _ignoredContributorLogins.contains(login.toLowerCase())) {
          continue;
        }
        loaded.add(
          AppContributor(
            login: login,
            profileUrl: profileUrl,
            avatarUrl: avatarUrl,
            localAvatarAsset: login == kAppAuthor
                ? kAppAuthorAvatarAsset
                : null,
          ),
        );
      }
      if (loaded.isNotEmpty && mounted) {
        setState(() => _contributors = loaded);
      }
    } catch (_) {
      // 网络不可用时保留内置贡献者列表。
    }
  }

  void _onTitleTap() {
    if (_debugToolsUnlocked) return;
    final now = DateTime.now();
    if (_lastTitleTapAt == null ||
        now.difference(_lastTitleTapAt!) > _tapResetWindow) {
      _titleTapCount = 1;
    } else {
      _titleTapCount++;
    }
    _lastTitleTapAt = now;
    if (_titleTapCount >= _debugUnlockTaps) {
      setState(() => _debugToolsUnlocked = true);
      AppFeedback.toast(context, '已显示调试选项');
    }
  }

  String _formatLogLevel(LogLevel level) {
    return switch (level) {
      LogLevel.debug => 'Debug',
      LogLevel.info => 'Info',
      LogLevel.warn => 'Warn',
      LogLevel.error => 'Error',
    };
  }

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = uri.scheme == 'mailto'
        ? await launchExternalUriFromWebView(uri, logPrefix: '关于页')
        : await openInExternalBrowser(url, logPrefix: '关于页');
    if (!ok) {
      AppLogger.instance.webview(LogLevel.warn, '关于页链接打开失败: $url');
    }
  }

  Future<String> _buildDiagnosticReport() async {
    var appVersion = 'unknown';
    try {
      final info = await PackageInfo.fromPlatform();
      appVersion = '${info.appName} v${info.version}+${info.buildNumber}';
    } catch (_) {
      // 版本信息不可用时仍导出其余内容。
    }
    return AppLogger.instance.buildDiagnosticReport(appVersion: appVersion);
  }

  /// 导出 Markdown 文件并打开系统分享；分享不可用时回退为复制全文。
  ///
  /// 文件只写到应用临时目录，不经过网络，也不自动上传。
  Future<void> _exportDiagnosticReport(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    String? report;
    try {
      report = await _buildDiagnosticReport();
      final directory = await getTemporaryDirectory();
      final fileName = _diagnosticFileName(DateTime.now());
      final file = File('${directory.path}/$fileName');
      // 报告最多几百条日志，单次同步写入；导出是用户主动操作，不在热路径。
      file.writeAsStringSync(report, flush: true);
      final result = await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'text/markdown')],
          fileNameOverrides: [fileName],
          subject: 'JXU 诊断日志',
          text: 'JXU 完整诊断日志（Markdown）',
        ),
      );
      if (result.status == ShareResultStatus.unavailable) {
        await _copyDiagnosticFallback(messenger, report);
      }
    } catch (error, stackTrace) {
      AppLogger.instance.log(
        LogLevel.warn,
        LogCategory.general,
        '导出诊断日志失败',
        error: error,
        stackTrace: stackTrace,
      );
      if (report != null) {
        await _copyDiagnosticFallback(messenger, report);
      } else {
        AppFeedback.toastOn(messenger, '导出失败，请重试');
      }
    }
  }

  String _diagnosticFileName(DateTime now) {
    String two(int value) => value.toString().padLeft(2, '0');
    return 'JXU-diagnostics-${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}'
        '${now.millisecond.toString().padLeft(3, '0')}.md';
  }

  Future<void> _copyDiagnosticFallback(
    ScaffoldMessengerState messenger,
    String report,
  ) async {
    try {
      await Clipboard.setData(ClipboardData(text: report));
      AppFeedback.toastOn(messenger, '系统分享不可用，已复制到剪贴板');
    } catch (_) {
      AppFeedback.toastOn(messenger, '导出失败，请重试');
    }
  }

  Future<void> _showCampusNetworkDiagnostics(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    var reportFuture = CampusNetworkDiagnostics.instance.run();
    await showCampusBottomSheet<void>(
      context,
      scrollable: false,
      constraints: const BoxConstraints(maxWidth: AppLayout.contentMaxWidth),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final cs = Theme.of(sheetContext).colorScheme;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.roomy,
                  AppSpacing.sm,
                  AppSpacing.roomy,
                  AppSpacing.roomy,
                ),
                child: FutureBuilder<CampusNetworkDiagnosticsReport>(
                  future: reportFuture,
                  builder: (sheetContext, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: AppSpacing.xxl),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CampusSpinner(),
                            SizedBox(height: 14),
                            Text('正在对比物理直连与系统默认路由...'),
                          ],
                        ),
                      );
                    }
                    final report = snapshot.data;
                    if (report == null) {
                      return const Padding(
                        padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
                        child: Text('未获取到诊断数据，请重试'),
                      );
                    }
                    final snap = report.snapshot;
                    return SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '校园直连诊断',
                            style: Theme.of(sheetContext).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            snap == null
                                ? '原生网络快照不可用'
                                : '网络世代 #${snap.generation} · '
                                      '物理通道=${snap.transportType} · '
                                      'VPN=${snap.vpnActive ? "开启" : "关闭"} · '
                                      '策略=${snap.vpnBypassPolicyStatus}',
                            style: Theme.of(sheetContext).textTheme.bodyMedium,
                          ),
                          if (snap != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              'IPv4=${snap.hasIpv4} / IPv6=${snap.hasIpv6} · '
                              'Private DNS=${snap.privateDnsActive ? (snap.privateDnsServerName ?? "开启") : "关闭"}',
                              style: Theme.of(sheetContext).textTheme.bodySmall
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                          if (report.note != null &&
                              report.note!.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              report.note!,
                              style: Theme.of(sheetContext).textTheme.bodySmall
                                  ?.copyWith(color: cs.error),
                            ),
                          ],
                          const SizedBox(height: 12),
                          for (final probe in report.probes)
                            Container(
                              width: double.infinity,
                              margin: const EdgeInsets.only(
                                bottom: AppSpacing.sm,
                              ),
                              padding: const EdgeInsets.all(AppSpacing.sm),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest.withValues(
                                  alpha: 0.45,
                                ),
                                borderRadius: BorderRadius.circular(
                                  AppRadius.control,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${probe.routeMode} → ${probe.target}',
                                    style: Theme.of(sheetContext)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'HTTP=${probe.statusCode ?? '-'} · '
                                    'DNS=${probe.dnsSummary} · '
                                    'FakeIP=${probe.fakeIpDetected} · '
                                    '${probe.latencyMs}ms'
                                    '${probe.errorCode != null ? ' · 错误=${probe.errorCode}' : ''}'
                                    '${probe.redirectTarget != null ? '\n跳转=${probe.redirectTarget}' : ''}',
                                    style: Theme.of(sheetContext)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: cs.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: CampusButton(
                                  onPressed: () {
                                    setSheetState(() {
                                      reportFuture = CampusNetworkDiagnostics
                                          .instance
                                          .run();
                                    });
                                  },
                                  variant: CampusButtonVariant.secondary,
                                  child: const Text('重新探测'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: CampusButton(
                                  onPressed: () async {
                                    try {
                                      await Clipboard.setData(
                                        ClipboardData(
                                          text: report.formatReport(),
                                        ),
                                      );
                                      AppFeedback.toastOn(
                                        messenger,
                                        '脱敏网络诊断报告已复制',
                                      );
                                    } catch (_) {
                                      AppFeedback.toastOn(messenger, '复制失败');
                                    }
                                  },
                                  child: const Text('复制报告'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _checkForUpdate(BuildContext context) async {
    // 先查询持久化的原生请求，冷启动离线也能取消下载或继续安装。
    final controller = ApkUpdateController.instance;
    if (await controller.isSupported()) {
      await controller.refreshActiveUpdate();
      if (!context.mounted) return;
      if (controller.state.value.phase.isActive) {
        final release = UpdateChecker.instance.availableRelease.value;
        if (release != null) {
          await showUpdateDialog(context, release);
        } else {
          await showManagedUpdateDialog(context);
        }
        return;
      }
    }
    if (!context.mounted) return;

    final result = await UpdateChecker.instance.check();
    if (!context.mounted) return;

    switch (result.status) {
      case UpdateCheckStatus.disabled:
        AppFeedback.toast(context, '当前为内部开发版本，请通过统一发布渠道获取新版本');
        break;
      case UpdateCheckStatus.updateAvailable:
        final release = result.release;
        if (release != null) {
          await showUpdateDialog(context, release);
        }
        break;
      case UpdateCheckStatus.upToDate:
        AppFeedback.toast(context, '当前已是最新版本');
        break;
      case UpdateCheckStatus.error:
        AppFeedback.toast(context, '检查更新失败，请稍后重试');
        break;
      case UpdateCheckStatus.checking:
        break;
    }
  }

  Widget _buildUpdateRow() {
    final checker = UpdateChecker.instance;
    final state = ApkUpdateController.instance.state;
    return ListenableBuilder(
      listenable: Listenable.merge([
        checker.availableRelease,
        checker.isChecking,
        state,
      ]),
      builder: (context, _) {
        final release = checker.availableRelease.value;
        final checking = checker.isChecking.value;
        return PlainListRow(
          title: '检查更新',
          subtitle: describeManagedUpdateProgress(state.value),
          value: release == null ? null : '新版本 v${release.version}',
          emphasizeValue: release != null,
          trailing: checking
              ? const SizedBox.square(dimension: 20, child: CampusSpinner())
              : null,
          showChevron: false,
          onTap: checking ? null : () => _checkForUpdate(context),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.roomy,
      ),
      child: Row(
        children: [
          const AppBrandIcon(size: 76),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '嘉兴大学',
                  style: textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                FutureBuilder<PackageInfo>(
                  future: PackageInfo.fromPlatform(),
                  builder: (context, snapshot) {
                    final info = snapshot.data;
                    return Text(
                      info == null
                          ? ' '
                          : 'v${info.version}+${info.buildNumber}',
                      key: const Key('about_version'),
                      style: textTheme.titleMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContributors(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.md,
      children: [
        for (final contributor in _contributors)
          Semantics(
            button: true,
            label: '贡献者 ${contributor.login}',
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.card),
              onTap: () => _open(contributor.profileUrl),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xs),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _ContributorAvatar(
                      contributor: contributor,
                      fallbackColor: cs.surfaceContainerHighest,
                      textColor: cs.onSurfaceVariant,
                    ),
                    const SizedBox(height: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 80),
                      child: Text(
                        contributor.login,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.appText.meta,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _scheduleDebugMaintenance() async {
    try {
      await BackgroundTaskService.instance.scheduleDebugMaintenance();
      if (mounted) AppFeedback.toast(context, '已提交，请在 8 秒内切到桌面');
    } catch (error, stackTrace) {
      AppLogger.instance.log(
        LogLevel.warn,
        LogCategory.bootstrap,
        '手动调度后台维护失败',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) AppFeedback.toast(context, '后台维护提交失败，请查看诊断日志');
    }
  }

  Widget _buildDebugSection(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<bool>(
      valueListenable: AppLogger.instance.loggingEnabled,
      builder: (context, loggingEnabled, child) {
        return ValueListenableBuilder<LogConfig>(
          valueListenable: AppLogger.instance.config,
          builder: (context, logConfig, _) {
            return PlainListGroup(
              children: [
                PlainSwitchRow(
                  title: '调试日志',
                  value: loggingEnabled,
                  onChanged: (value) {
                    AppLogger.instance.setEnabled(value);
                  },
                ),
                PlainListRow(
                  title: '最低日志级别',
                  trailing: AppDropdown<LogLevel>(
                    key: const Key('about_debug_min_level_dropdown'),
                    value: logConfig.minimumLevel,
                    onChanged: (value) {
                      if (value == null) return;
                      AppLogger.instance.updateConfig(
                        logConfig.copyWith(minimumLevel: value),
                      );
                    },
                    items: LogLevel.values
                        .map(
                          (level) => AppDropdownItem(
                            value: level,
                            label: _formatLogLevel(level),
                          ),
                        )
                        .toList(),
                  ),
                ),
                PlainSwitchRow(
                  title: 'WebView 生命周期日志',
                  value: logConfig.webviewLifecycleEnabled,
                  onChanged: (value) {
                    AppLogger.instance.updateConfig(
                      logConfig.copyWith(webviewLifecycleEnabled: value),
                    );
                  },
                ),
                PlainSwitchRow(
                  title: 'WebView 控制台日志',
                  value: logConfig.webviewConsoleEnabled,
                  onChanged: (value) {
                    AppLogger.instance.updateConfig(
                      logConfig.copyWith(webviewConsoleEnabled: value),
                    );
                  },
                ),
                PlainSwitchRow(
                  title: '网络详细日志',
                  value: logConfig.networkVerboseEnabled,
                  onChanged: (value) {
                    AppLogger.instance.updateConfig(
                      logConfig.copyWith(networkVerboseEnabled: value),
                    );
                  },
                ),
                if (kDebugMode &&
                    defaultTargetPlatform == TargetPlatform.android)
                  PlainListRow(
                    title: '运行一次后台维护',
                    trailing: Icon(
                      Icons.play_arrow_outlined,
                      size: 20,
                      color: cs.onSurfaceVariant,
                    ),
                    onTap: _scheduleDebugMaintenance,
                  ),
                PlainListRow(
                  title: '通知测试',
                  trailing: Icon(
                    Icons.send_outlined,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                  onTap: () {
                    final now = DateTime.now();
                    final hh = now.hour.toString().padLeft(2, '0');
                    final mm = now.minute.toString().padLeft(2, '0');
                    AppNotificationService.instance.showNotification(
                      id: 999,
                      title: '测试通知',
                      body: '这是一条来自调试模式的测试通知，$hh:$mm',
                      payload: 'test',
                    );
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: GlassTopBar(
        title: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _onTitleTap,
          child: const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Text('关于'),
          ),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppLayout.contentMaxWidth,
          ),
          child: ListView(
            padding: AppLayout.contentPadding,
            children: [
              _buildHeader(context),
              Text('个人开发的第三方校园工具，与嘉兴大学官方无关。', style: context.appText.secondary),
              const SizedBox(height: kPlainListGroupGap),
              const PlainSectionHeader('贡献者'),
              _buildContributors(context),
              const SizedBox(height: kPlainListGroupGap),
              PlainListGroup(
                children: [
                  PlainListRow(
                    title: '联系邮箱',
                    value: kAppAuthorEmail,
                    onTap: () => _open('mailto:$kAppAuthorEmail'),
                  ),
                  PlainListRow(
                    title: '官网与下载',
                    onTap: () => _open(kAppWebsiteUrl),
                  ),
                  PlainListRow(
                    title: '发布页',
                    onTap: () => _open(kAppProjectUrl),
                  ),
                ],
              ),
              const SizedBox(height: kPlainListGroupGap),
              PlainListGroup(
                children: [
                  _buildUpdateRow(),
                  if (Theme.of(context).platform == TargetPlatform.android)
                    const _UpdateRouteRow(),
                ],
              ),
              const SizedBox(height: kPlainListGroupGap),
              const PlainSectionHeader('诊断'),
              PlainListGroup(
                children: [
                  PlainListRow(
                    title: '导出诊断报告',
                    showChevron: false,
                    onTap: () => _exportDiagnosticReport(context),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: AppLogger.instance.diagnosticCapture,
                    builder: (context, capture, child) {
                      final active = AppLogger.instance.diagnosticCaptureActive;
                      return PlainSwitchRow(
                        title: '记录完整诊断日志',
                        value: active,
                        enabled: !kDebugMode,
                        onChanged: (value) => unawaited(
                          AppLogger.instance.setDiagnosticCapture(value),
                        ),
                      );
                    },
                  ),
                  PlainListRow(
                    title: '校园直连诊断',
                    onTap: () => _showCampusNetworkDiagnostics(context),
                  ),
                  // 性能诊断是内部工具：未以 --dart-define 启用时整行不出现。
                  if (kPerfDiagnosticsEnabled)
                    PlainListRow(
                      title: '性能诊断',
                      titleBadge: '内部',
                      onTap: () => context.pushNamed('performance-diagnostics'),
                    ),
                ],
              ),
              if (_debugToolsUnlocked) ...[
                const SizedBox(height: kPlainListGroupGap),
                const PlainSectionHeader('调试'),
                _buildDebugSection(context),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 「更新下载线路」：自动（默认，先 R2、卡住 / 失败 / 低速时回退 EdgeOne）/
/// Cloudflare R2 / EdgeOne。只读写 [ApkDownloadRoutePreference] 的单个枚举名，
/// 更新弹窗在点「更新」时读取，自身不再展示选线。
class _UpdateRouteRow extends StatefulWidget {
  const _UpdateRouteRow();

  @override
  State<_UpdateRouteRow> createState() => _UpdateRouteRowState();
}

class _UpdateRouteRowState extends State<_UpdateRouteRow> {
  ApkDownloadRoute _route = ApkDownloadRoute.auto;

  static String _label(ApkDownloadRoute route) => switch (route) {
    ApkDownloadRoute.auto => '自动',
    ApkDownloadRoute.r2 => 'Cloudflare R2',
    ApkDownloadRoute.edgeone => 'EdgeOne',
  };

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final route = await ApkDownloadRoutePreference.load();
    if (!mounted || route == _route) return;
    setState(() => _route = route);
  }

  @override
  Widget build(BuildContext context) {
    return PlainListRow(
      title: '更新下载线路',
      trailing: AppDropdown<ApkDownloadRoute>(
        key: const Key('update_route_dropdown'),
        inline: true,
        hint: _label(_route),
        value: _route,
        items: <AppDropdownItem<ApkDownloadRoute>>[
          for (final route in ApkDownloadRoute.values)
            AppDropdownItem<ApkDownloadRoute>(
              value: route,
              label: _label(route),
            ),
        ],
        onChanged: (value) {
          if (value == null || value == _route) return;
          setState(() => _route = value);
          unawaited(ApkDownloadRoutePreference.save(value));
        },
      ),
    );
  }
}

class _ContributorAvatar extends StatelessWidget {
  const _ContributorAvatar({
    required this.contributor,
    required this.fallbackColor,
    required this.textColor,
  });

  final AppContributor contributor;
  final Color fallbackColor;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    final fallback = CircleAvatar(
      radius: 26,
      backgroundColor: fallbackColor,
      child: Text(
        contributor.login.isNotEmpty ? contributor.login[0].toUpperCase() : '?',
        style: context.appText.rowTitleStrong.copyWith(color: textColor),
      ),
    );
    if (contributor.localAvatarAsset case final String asset) {
      return CircleAvatar(radius: 26, backgroundImage: AssetImage(asset));
    }
    final url = contributor.avatarUrl;
    if (url == null || url.isEmpty) return fallback;
    return ClipOval(
      child: SizedBox.square(
        dimension: 52,
        child: Image.network(
          url,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => fallback,
        ),
      ),
    );
  }
}
