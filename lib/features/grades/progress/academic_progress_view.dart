import 'dart:async';

import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/auth/zhengfang_auth.dart';
import '../../../core/network/refresh_failure_message.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/widgets/academic_sheet_builder.dart';
import '../../../shared/widgets/app_empty_view.dart';
import '../../../shared/widgets/app_error_view.dart';
import '../../../shared/widgets/app_feedback.dart';
import '../../../shared/widgets/app_status_tag.dart';
import '../../../shared/widgets/auth_required_view.dart';
import '../../../shared/widgets/login_shell.dart';
import '../../../shared/widgets/network_error_toast.dart';
import '../../../shared/widgets/plain_list.dart';
import '../../../shared/widgets/refresh_status_line.dart';
import '../../../shared/widgets/skeleton_box.dart';
import 'academic_progress_model.dart';
import 'academic_progress_service.dart';
import 'requirement_tree_canvas.dart';

typedef AcademicProgressFetcher = Future<AcademicProgressReport> Function({
  bool forceRefresh,
});

/// 学生学业情况查询的原生视图（替代正方 H5 `xsxyqk_cxXsxyqkIndex`）。
///
/// 只保留两项核心内容：教务口径的主修 GPA 读数 + 可拖动缩放培养方案树
/// （[RequirementTreeCanvas]）。不再提供平铺课程列表、状态筛选或视图切换。
///
/// 不自带 Scaffold：作为成绩页「学业进度」分段嵌入 `GradesPage`。AppBar 按钮由
/// 宿主经 [AcademicProgressViewState.buildAppBarActions] 取得；按钮相关状态
/// 变化时回调 [onChromeChanged]，让宿主重建 AppBar。
class AcademicProgressView extends StatefulWidget {
  const AcademicProgressView({
    super.key,
    this.fetchReport,
    this.onChromeChanged,
    this.active = true,
  });

  /// 是否为宿主当前可见的分段；不可见时不自动弹登录框，避免与成绩分段叠弹。
  final bool active;

  /// 测试注入点：默认走 [AcademicProgressService.fetchReport]。
  final AcademicProgressFetcher? fetchReport;

  final VoidCallback? onChromeChanged;

  @override
  State<AcademicProgressView> createState() => AcademicProgressViewState();
}

class AcademicProgressViewState extends State<AcademicProgressView> {
  bool _loggedIn = false;
  bool _loading = false;
  bool _refreshing = false;
  bool _refreshFailed = false;
  String? _refreshFailureMessage;
  DateTime? _updatedAt;
  String? _error;
  AcademicProgressReport? _report;
  bool _loginPromptShown = false;
  bool _loginPromptInFlight = false;
  bool _automaticLoginPaused = false;

  /// 页面数据归属的教务账号与身份修订号；变化即清空 / 作废在途结果。
  String? _identityOwner;
  int _identityRevision = 0;
  int _fetchGeneration = 0;

  @override
  void initState() {
    super.initState();
    final auth = ZhengfangAuth.instance;
    _loggedIn = auth.isLoggedIn;
    _identityOwner = auth.verifiedStudentId;
    _identityRevision = auth.sessionRevision;
    auth.addListener(_handleAuthChanged);
    _report = AcademicProgressService.instance.cachedReport;
    _updatedAt = _report == null
        ? null
        : AcademicProgressService.instance.updatedAt;
    if (_loggedIn) {
      if (_report == null && widget.fetchReport == null) {
        unawaited(_restoreThenFetch());
      } else {
        _fetch();
      }
    } else if (_report == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_presentLoginPrompt());
      });
    }
  }

  @override
  void dispose() {
    ZhengfangAuth.instance.removeListener(_handleAuthChanged);
    super.dispose();
  }

  bool _acceptFetchResult(int generation, String owner) {
    if (!mounted || generation != _fetchGeneration) return false;
    final auth = ZhengfangAuth.instance;
    return _loggedIn &&
        _identityOwner == owner &&
        _identityRevision == auth.sessionRevision &&
        auth.isLoggedIn &&
        auth.verifiedStudentId == owner;
  }

  void _handleAuthChanged() {
    if (!mounted) return;
    final auth = ZhengfangAuth.instance;
    final nextOwner = auth.verifiedStudentId;
    final nextRevision = auth.sessionRevision;
    if (auth.isLoggedIn == _loggedIn &&
        nextOwner == _identityOwner &&
        nextRevision == _identityRevision) {
      return;
    }
    if (!auth.isLoggedIn || nextOwner == null) {
      // 登出 / 会话失效：不得继续持有上一个账号的学业数据。
      setState(() {
        _loggedIn = false;
        _identityOwner = null;
        _identityRevision = nextRevision;
        _fetchGeneration++;
        _report = null;
        _updatedAt = null;
        _loading = false;
        _refreshing = false;
        _refreshFailed = false;
        _refreshFailureMessage = null;
        _error = null;
        _automaticLoginPaused = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_presentLoginPrompt(force: true));
      });
      return;
    }
    final ownerChanged = nextOwner != _identityOwner;
    final revisionChanged = nextRevision != _identityRevision;
    if (!ownerChanged && (!revisionChanged || _loading || _refreshing)) {
      // 同一账号下 sessionRevision 未实质变化，或抓取仍在进行中（例如
      // guard 内部静默续期触发的通知）：同步修订号即可，不得打断在途请求
      // 或追加冗余的 forceRefresh: true。
      setState(() {
        _loggedIn = true;
        _identityRevision = nextRevision;
        _error = null;
        _automaticLoginPaused = false;
      });
      return;
    }
    setState(() {
      _loggedIn = true;
      _identityOwner = nextOwner;
      _identityRevision = nextRevision;
      _fetchGeneration++;
      _error = null;
      _automaticLoginPaused = false;
      if (ownerChanged) {
        _report = null;
        _updatedAt = null;
      }
    });
    unawaited(_fetch(forceRefresh: !ownerChanged && revisionChanged));
  }

  /// 冷启动后内存缓存为空：先从磁盘恢复（owner / epoch 由服务校验），
  /// 有缓存即先展示，再按 TTL 决定是否联网——学业明细是逐个末节点串行
  /// POST，没有这一步每次重启后首次进页都要整页骨架等全部请求跑完。
  Future<void> _restoreThenFetch() async {
    final owner = _identityOwner;
    final revision = _identityRevision;
    final service = AcademicProgressService.instance;
    await service.restoreCache();
    // 恢复期间身份变化已由 [_handleAuthChanged] 接管刷新，这里不再插手。
    if (!mounted ||
        !_loggedIn ||
        _identityOwner != owner ||
        _identityRevision != revision) {
      return;
    }
    final cached = service.cachedReport;
    if (_report == null && cached != null) {
      setState(() {
        _report = cached;
        _updatedAt = service.updatedAt;
      });
    }
    await _fetch();
  }

  Future<void> _fetch({bool forceRefresh = false}) async {
    final auth = ZhengfangAuth.instance;
    final owner = auth.verifiedStudentId;
    if (!auth.isLoggedIn || owner == null || owner != _identityOwner) return;
    final generation = ++_fetchGeneration;
    final hasExistingData = _report != null;

    setState(() {
      _loading = _report == null;
      _refreshing = true;
      _refreshFailed = false;
      _refreshFailureMessage = null;
      _error = null;
    });
    try {
      final report =
          await (widget.fetchReport?.call(forceRefresh: forceRefresh) ??
              AcademicProgressService.instance.fetchReport(
                forceRefresh: forceRefresh,
              ));
      if (!_acceptFetchResult(generation, owner)) return;
      setState(() {
        _report = report;
        _updatedAt = widget.fetchReport == null
            ? (AcademicProgressService.instance.updatedAt ?? DateTime.now())
            : DateTime.now();
      });
    } on AcademicProgressAuthExpiredException catch (e) {
      if (!mounted || generation != _fetchGeneration) return;
      setState(() {
        _loggedIn = false;
        _identityOwner = null;
        _identityRevision = ZhengfangAuth.instance.sessionRevision;
        _report = null;
        _updatedAt = null;
        _loading = false;
        _error = RefreshFailureMessage.loginExpired;
        _automaticLoginPaused = e.automaticLoginPaused;
      });
      NetworkErrorToast.show(context, e);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_presentLoginPrompt(force: true));
      });
    } catch (e) {
      if (!mounted) return;
      if (!_acceptFetchResult(generation, owner)) return;
      if (hasExistingData) {
        setState(() {
          _refreshFailed = true;
          _refreshFailureMessage = RefreshFailureMessage.from(e);
        });
      } else {
        setState(
          () => _error = RefreshFailureMessage.from(
            e,
            fallback: '获取学业情况失败，请稍后重试',
          ),
        );
      }
      NetworkErrorToast.show(context, e);
    } finally {
      if (mounted && generation == _fetchGeneration) {
        setState(() {
          _loading = false;
          _refreshing = false;
        });
      }
    }
  }

  Future<void> _presentLoginPrompt({bool force = false}) async {
    if (!mounted || _loginPromptInFlight || _loggedIn || !widget.active) {
      return;
    }
    if (!force && _loginPromptShown) return;
    _loginPromptShown = true;
    _loginPromptInFlight = true;
    final loggedIn = await showAcademicSystemLoginModal(context);
    _loginPromptInFlight = false;
    if (!mounted || !loggedIn) return;
    _handleAuthChanged();
  }

  // ── Build ─────────────────────────────────────────────────────────────

  /// 上一次通知宿主时的 AppBar 相关状态（登录 / 有数据）。
  (bool, bool)? _notifiedChrome;

  /// 宿主 AppBar 上的按钮：仅刷新；未登录且无数据时为空。
  Future<void> _refreshView() async {
    if (_refreshing) return;
    if (_loggedIn) {
      await _fetch(forceRefresh: true);
    } else {
      await _presentLoginPrompt(force: true);
    }
  }

  List<Widget> buildAppBarActions() {
    final hasData = _report != null;
    if (!_loggedIn && !hasData) return const [];
    return [
      CampusGlassIconButton(
        icon: Icons.refresh,
        label: '刷新',
        onPressed: _refreshView,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final hasData = _report != null;
    final chrome = (_loggedIn, hasData);
    if (chrome != _notifiedChrome) {
      _notifiedChrome = chrome;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onChromeChanged?.call();
      });
    }
    if (!_loggedIn && !hasData) return _buildLoginBody();
    if (hasData) return _buildBody();
    return RefreshIndicator(
      onRefresh: _refreshView,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [SliverFillRemaining(child: _buildBody())],
      ),
    );
  }

  Widget _buildLoginBody() => buildAcademicProgressLoginView(
    automaticLoginPaused: _automaticLoginPaused,
    onAction: () => _presentLoginPrompt(force: true),
  );

  Widget _buildBody() {
    final report = _report;
    if (report == null) {
      if (_error != null) {
        return AppErrorView(
          message: _error,
          onRetry: () => _fetch(forceRefresh: true),
        );
      }
      return _loading || _refreshing
          ? _buildSkeleton()
          : const AppEmptyView(
              title: '暂无学业数据',
              icon: Icons.fact_check_outlined,
            );
    }

    // 主修 GPA 读数与培养方案 Graph 同屏：读数占内容高度，Graph 吃掉剩余
    // 全部视口（Expanded + ClipRect）。横屏 / 大字号等矮视口改用单行紧凑读数，
    // 保证画布仍有可交互的高度。
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final compact =
            constraints.maxHeight < _compactHeaderMaxHeight || textScale > 1.3;
        return Stack(
          fit: StackFit.expand,
          children: [
            const IgnorePointer(child: GraphAuroraBackground()),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 下拉手势只覆盖概览，不抢占下方画布的拖动和双指缩放。
                RefreshIndicator(
                  onRefresh: _refreshView,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: AcademicProgressOverview(
                      summary: report.summary,
                      compact: compact,
                      statusLine: _refreshing || _refreshFailed
                          ? RefreshStatusLine(
                              updatedAt: _updatedAt,
                              refreshing: _refreshing,
                              failed: _refreshFailed,
                              failureMessage: _refreshFailureMessage,
                              loadingLabel: '正在获取学业情况…',
                            )
                          : null,
                    ),
                  ),
                ),
                Expanded(
                  child: ClipRect(
                    child: RequirementTreeCanvas(
                      roots: report.roots,
                      showBackground: false,
                      onLeafTap: _showCourses,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  /// 视口低于该高度（横屏手机等）时用单行紧凑读数。
  static const double _compactHeaderMaxHeight = 560;

  void _showCourses(RequirementNode node) {
    if (node.courses.isEmpty) {
      AppFeedback.toast(
        context,
        node.id == RequirementNode.innovationId ? '尚无数据信息' : '该类别暂无课程',
      );
      return;
    }
    AppFeedback.sheet<void>(
      context,
      scrollControlled: true,
      constraints: BoxConstraints(
        maxWidth: AppLayout.contentMaxWidth,
        maxHeight: MediaQuery.sizeOf(context).height * .72,
      ),
      builder: academicSheetBuilder(
        (context) => ListView.separated(
          shrinkWrap: true,
          padding: EdgeInsets.fromLTRB(
            AppSpacing.pageMargin,
            0,
            AppSpacing.pageMargin,
            AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
          ),
          itemCount: node.courses.length + 1,
          separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
          itemBuilder: (context, index) => index == 0
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PlainSectionHeader(node.name),
                    Text(
                      _requirementSummary(node),
                      style: context.appText.meta,
                    ),
                  ],
                )
              : _courseCard(context, node.courses[index - 1]),
        ),
      ),
    );
  }

  Widget _courseCard(BuildContext context, AcademicProgressCourse course) =>
      CampusCard(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Row(
          children: [
            Flexible(
              child: Text(
                course.courseName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: course.status == CourseStudyStatus.notTaken
                    ? context.appText.rowTitle.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      )
                    : context.appText.rowTitle,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            AppStatusTag(course.status.label, tone: _statusTone(course.status)),
          ],
        ),
      );

  static String _requirementSummary(RequirementNode node) {
    final parts = <String>[];
    final req = node.requiredCredits;
    final earned = node.earnedCredits;
    if (req != null || earned != null) {
      final missing = node.missingCredits;
      parts.add(
        '要求 ${formatProgressCredits(req)} 学分 · 已获 ${formatProgressCredits(earned)} 学分'
        '${missing != null && missing > 0 ? ' · 还差 ${formatProgressCredits(missing)} 学分' : ''}',
      );
    }
    if (node.requiredCount != null) {
      parts.add('要求 ${node.requiredCount} 门 · 达到 ${node.metCount ?? '--'} 门');
    }
    parts.add('共 ${node.courseTotal} 门 · 通过 ${node.passedTotal} 门');
    return parts.join('；');
  }

  Widget _buildSkeleton() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AcademicProgressOverview(
          summary: null,
          statusLine: RefreshStatusLine(
            refreshing: true,
            loadingLabel: '正在获取学业情况…',
          ),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.pageMargin,
              AppSpacing.md,
              AppSpacing.pageMargin,
              AppSpacing.xl,
            ),
            child: Center(
              child: AspectRatio(
                aspectRatio: 1,
                child: Stack(
                  children: [
                    for (final point in [
                      Alignment(-.65, -.86),
                      Alignment(.6, -.76),
                      Alignment(-.94, .1),
                      Alignment(.96, .18),
                      Alignment(-.52, .92),
                      Alignment(.55, .87),
                      Alignment.center,
                    ])
                      Align(
                        alignment: point,
                        child: FractionallySizedBox(
                          widthFactor: point == Alignment.center ? .26 : .20,
                          child: AspectRatio(
                            aspectRatio: 1,
                            child: SkeletonBox(
                              height: double.infinity,
                              radius: 200,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

AppStatusTone _statusTone(CourseStudyStatus status) => switch (status) {
  CourseStudyStatus.failed => AppStatusTone.danger,
  CourseStudyStatus.studying => AppStatusTone.attention,
  CourseStudyStatus.notTaken ||
  CourseStudyStatus.unknown => AppStatusTone.neutral,
  _ => AppStatusTone.positive,
};

/// 顶部卡片展示教务培养方案口径的主修 GPA、刷新状态与统计截至时间。
///
/// [summary] 为 null（骨架）时数字显示 `--`，不猜算也不填 0。
class AcademicProgressOverview extends StatelessWidget {
  const AcademicProgressOverview({
    super.key,
    required this.summary,
    this.statusLine,
    this.compact = false,
  });

  final AcademicProgressSummary? summary;

  /// 读数下方的刷新状态行（[RefreshStatusLine]）。
  final Widget? statusLine;

  /// 矮视口（横屏 / 大字号）下的单行紧凑读数，把高度让给培养方案画布。
  final bool compact;

  /// 成绩页「课程成绩」与「学业进度」两分段共用的 GPA 主读数样式。
  static TextStyle gpaTextStyle(BuildContext context, {Color? color}) {
    return context.appText.numValue.copyWith(
      fontSize: 32,
      height: 1.05,
      letterSpacing: -0.8,
      color: color,
    );
  }

  /// 说明本读数与「课程成绩」分段的计算口径差异，避免把两个不同来源的值
  /// 当成同一个 GPA。常态不铺说明文字，收进读数行尾的 ⓘ 按需查看。
  static const String sourceNote =
      '这是教务培养方案统计的主修 GPA；「课程成绩」里的绩点按所选学期（选「全部」则跨学期）在本地计算，两者可能不同。';

  static void _showSourceNote(BuildContext context, {String statTime = ''}) {
    AppFeedback.sheet<void>(
      context,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.pageMargin,
          0,
          AppSpacing.pageMargin,
          AppSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const PlainSectionHeader('GPA 口径'),
            Text(sourceNote, style: context.appText.secondary),
            if (statTime.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text('统计截至 $statTime', style: context.appText.meta),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    final s = summary;
    final gpa = s?.gpa;
    final gpaColor = gpa == null ? cs.onSurfaceVariant : cs.primary;
    final statTime = s != null && s.statTime.isNotEmpty ? s.statTime : '';
    final info = s == null
        ? null
        : IconButton(
            tooltip: 'GPA 口径说明',
            icon: const Icon(Icons.info_outline, size: 18),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            visualDensity: VisualDensity.compact,
            style: IconButton.styleFrom(
              foregroundColor: cs.onSurfaceVariant,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () => _showSourceNote(context, statTime: statTime),
          );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.pageMargin,
        compact ? AppSpacing.xs : AppSpacing.sm,
        AppSpacing.pageMargin,
        0,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: CampusGlassCard(
          radius: CampusRadius.pill,
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xs,
            AppSpacing.sm,
            AppSpacing.xs,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        gpa ?? '--',
                        maxLines: 1,
                        style: text.numValue.copyWith(
                          fontSize: 20,
                          height: 1.15,
                          letterSpacing: -0.4,
                          color: gpaColor,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    flex: 2,
                    child: Text(
                      '主修平均学分绩点',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.meta,
                    ),
                  ),
                  if (info != null) ...[
                    const SizedBox(width: AppSpacing.xs),
                    info,
                  ],
                ],
              ),
              if (statusLine != null) ...[
                const SizedBox(height: 2),
                statusLine!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 未登录引导视图。
@visibleForTesting
Widget buildAcademicProgressLoginView({
  required bool automaticLoginPaused,
  required VoidCallback onAction,
}) => AcademicLoginRequiredView(
  automaticLoginPaused: automaticLoginPaused,
  title: '登录后查看学业情况',
  message: '学业情况依赖教务系统会话，登录后即可查看培养方案学分进度与修读状态。',
  onAction: onAction,
  icon: Icons.fact_check_outlined,
);
