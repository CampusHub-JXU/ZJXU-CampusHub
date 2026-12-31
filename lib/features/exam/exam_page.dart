import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart' show CampusCard;

import '../../core/auth/academic_request_identity.dart';
import '../../core/preferences/preferred_campus.dart';
import '../../shared/widgets/preferred_campus_scope.dart';
import '../../core/auth/zhengfang_auth.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/app_empty_view.dart';
import '../../shared/widgets/app_error_view.dart';
import '../../shared/widgets/auth_required_view.dart';
import '../../shared/widgets/login_shell.dart';
import '../../shared/widgets/network_error_toast.dart';
import '../../shared/widgets/refresh_status_line.dart';
import '../../shared/widgets/skeleton_box.dart';
import '../../core/academic/exam_model.dart';
import '../../core/network/refresh_failure_message.dart';
import 'exam_service.dart';
import '../../shared/widgets/glass_top_bar.dart';

typedef ExamFetcher = Future<List<ExamEntry>> Function({bool forceRefresh});

class ExamPage extends StatefulWidget {
  const ExamPage({super.key, this.fetchExams});

  /// 测试注入点：默认走 [ExamService.instance.fetchExams]。
  final ExamFetcher? fetchExams;

  @override
  State<ExamPage> createState() => _ExamPageState();
}

class _ExamPageState extends State<ExamPage> {
  bool get _loggedIn => _identity.owner != null;

  /// 后台刷新在途（有无数据都算），驱动 [RefreshStatusLine]。
  bool _refreshing = false;

  /// 最近一次刷新失败但保留了既有数据。
  bool _refreshFailed = false;
  String? _refreshFailureMessage;

  /// 上次成功获取的时间；状态行只展示这个时间，不以缓存冒充本次成功。
  DateTime? _updatedAt;
  String? _error;
  List<ExamEntry> _exams = [];
  bool _loginPromptShown = false;
  bool _loginPromptInFlight = false;

  /// 最近一次教务过期是否由「自动登录已暂停」触发；仅影响未登录引导文案。
  bool _automaticLoginPaused = false;

  /// 页面状态归属的教务账号（学号）；账号变化（含登出）即清空页面数据，
  /// 绝不让上一个账号的考试残留给下一个账号看到。
  late AcademicRequestIdentity _identity;

  /// 页面内抓取代际：身份变化或发起新抓取时递增，只接纳最新一代结果。
  int _fetchGeneration = 0;

  @override
  void initState() {
    super.initState();
    final auth = ZhengfangAuth.instance;
    _identity = currentAcademicIdentity;
    auth.addListener(_handleAuthChanged);
    if (_loggedIn) {
      _fetchExams();
    } else {
      final cached = ExamService.instance.cachedExams;
      if (cached != null && cached.isNotEmpty) {
        _exams = cached;
        _updatedAt = ExamService.instance.updatedAt;
        _refreshFailed = true;
        _refreshFailureMessage = RefreshFailureMessage.loginExpired;
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(_presentLoginPrompt());
        });
      }
    }
  }

  @override
  void dispose() {
    ZhengfangAuth.instance.removeListener(_handleAuthChanged);
    super.dispose();
  }

  /// 只接纳「最新一代 + 身份仍与抓取发起时一致」的抓取结果。
  bool _acceptFetchResult(int generation, AcademicRequestIdentity identity) =>
      acceptsAcademicPageResult(
        mounted: mounted,
        requestGeneration: generation,
        currentGeneration: _fetchGeneration,
        requestIdentity: identity,
        pageIdentity: _identity,
      );

  void _handleAuthChanged() {
    if (!mounted) return;
    final next = currentAcademicIdentity;
    if (next == _identity) return;
    if (next.owner == null) {
      final retained = ZhengfangAuth.instance.retainedStudentId;
      if (retained != null &&
          retained == _identity.owner &&
          _exams.isNotEmpty) {
        setState(() {
          _identity = next;
          _refreshing = false;
          _refreshFailed = true;
          _refreshFailureMessage = RefreshFailureMessage.loginExpired;
        });
        return;
      }
      _applySignedOut(next);
      return;
    }
    if (next.owner != _identity.owner) {
      _applyOwnerChanged(next);
      return;
    }
    _applySameOwnerRelogin(next);
  }

  /// 登出 / 会话失效：页面不得继续持有上一个账号的考试。
  ///
  /// 此处不推进 [_fetchGeneration]：随后到达的过期异常仍属于刚结束的这次
  /// 未登录引导（用于还原「自动登录已暂停」文案），而它的数据结果会因
  /// 身份不匹配被 [_acceptFetchResult] 拒绝。
  void _applySignedOut(AcademicRequestIdentity identity) {
    setState(() {
      _identity = identity;
      _exams = [];
      _updatedAt = null;
      _refreshing = false;
      _refreshFailed = false;
      _refreshFailureMessage = null;
      _error = null;
      // 暂停标记由随后的过期异常分支重新写入；普通登出保持非暂停文案。
      _automaticLoginPaused = false;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_presentLoginPrompt(force: true));
    });
  }

  /// 账号切换（A→B 或登出后重新登录为他人）：清空旧账号数据并拉取新数据。
  void _applyOwnerChanged(AcademicRequestIdentity identity) {
    setState(() {
      _identity = identity;
      _fetchGeneration++;
      _exams = [];
      _updatedAt = null;
      _refreshing = false;
      _refreshFailed = false;
      _refreshFailureMessage = null;
      _error = null;
      _automaticLoginPaused = false;
    });
    unawaited(_fetchExams());
  }

  /// 同账号重登：账号未变，已展示数据仍属于该账号，保留以避免闪空；
  /// 但身份修订已推进，重登前的在途结果一律作废，并主动刷新。
  void _applySameOwnerRelogin(AcademicRequestIdentity identity) {
    setState(() {
      _identity = identity;
      _fetchGeneration++;
      _error = null;
      _automaticLoginPaused = false;
    });
    unawaited(_fetchExams(forceRefresh: true));
  }

  Future<void> _fetchExams({bool forceRefresh = false}) async {
    final identity = currentAcademicIdentity;
    if (identity.owner == null || identity != _identity) {
      // 身份未就绪或已被切换：不发起抓取，等身份同步完成后再刷新。
      return;
    }
    final generation = ++_fetchGeneration;

    setState(() {
      _refreshing = true;
      _refreshFailed = false;
      _refreshFailureMessage = null;
      _error = null;
    });
    try {
      final service = ExamService.instance;
      if (_updatedAt == null) {
        if (service.cachedExams == null && widget.fetchExams == null) {
          await service.restoreCache();
          if (!_acceptFetchResult(generation, identity)) return;
        }
        final cached = service.cachedExams;
        if (cached != null) {
          setState(() {
            _exams = cached;
            _updatedAt = service.updatedAt;
          });
        }
      }
      final exams =
          await (widget.fetchExams?.call(forceRefresh: forceRefresh) ??
              service.fetchExams(forceRefresh: forceRefresh));
      if (!_acceptFetchResult(generation, identity)) return;
      setState(() {
        _exams = exams;
        _updatedAt = widget.fetchExams == null
            ? service.updatedAt
            : DateTime.now();
      });
    } on ExamAuthExpiredException catch (e) {
      // 过期结果只对「发起时的身份」有效：换号/重登后的迟到过期不得影响
      // 新会话的引导文案。
      if (!mounted) return;
      if (!acceptsAcademicPageAuthFailure(
        mounted: mounted,
        requestGeneration: generation,
        currentGeneration: _fetchGeneration,
        requestIdentity: identity,
        pageIdentity: _identity,
      )) {
        return;
      }
      // 会话过期即身份不可信：清空旧账号数据并回到未登录引导。
      setState(() {
        _identity = (owner: null, revision: currentAcademicIdentity.revision);
        _exams = [];
        _updatedAt = null;
        _error = RefreshFailureMessage.loginExpired;
        _automaticLoginPaused = e.automaticLoginPaused;
      });
      NetworkErrorToast.show(context, ExamAuthExpiredException());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_presentLoginPrompt(force: true));
      });
    } catch (e) {
      if (!mounted) return;
      if (!_acceptFetchResult(generation, identity)) return;
      if (_updatedAt != null) {
        // 同账号既有数据仍然有效：保留展示，状态行标「刷新失败」+ toast。
        setState(() {
          _refreshFailed = true;
          _refreshFailureMessage = RefreshFailureMessage.from(e);
        });
        NetworkErrorToast.show(context, e);
      } else {
        setState(
          () => _error = RefreshFailureMessage.from(
            e,
            fallback: '获取考试信息失败，请稍后重试',
          ),
        );
        NetworkErrorToast.show(context, e);
      }
    } finally {
      if (mounted && generation == _fetchGeneration) {
        setState(() => _refreshing = false);
      }
    }
  }

  void _onLoginSuccess() {
    final identity = currentAcademicIdentity;
    final owner = identity.owner;
    if (owner == null) {
      // 登录模态声称成功但身份不完整：按通用身份同步处理，不伪造已登录。
      _handleAuthChanged();
      return;
    }
    final ownerChanged = owner != _identity.owner;
    // 身份通知回调可能已为同一身份发起刷新，避免重复请求。
    final alreadyRefreshing = !ownerChanged && _refreshing;
    setState(() {
      _identity = identity;
      _error = null;
      // 手动登录成功即重新武装自动登录，清除暂停文案。
      _automaticLoginPaused = false;
      if (ownerChanged) {
        _fetchGeneration++;
        _exams = [];
        _updatedAt = null;
      }
    });
    if (!alreadyRefreshing) {
      unawaited(_fetchExams(forceRefresh: true));
    }
  }

  Future<void> _presentLoginPrompt({bool force = false}) async {
    if (!mounted || _loginPromptInFlight || _loggedIn) return;
    if (!force && _loginPromptShown) return;

    _loginPromptShown = true;
    _loginPromptInFlight = true;
    final loggedIn = await showAcademicSystemLoginModal(context);
    _loginPromptInFlight = false;
    if (!mounted || !loggedIn) return;
    _onLoginSuccess();
  }

  // ── Build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: GlassTopBar(
        title: const Text('考试安排'),
        actions: [
          if (_loggedIn || _exams.isNotEmpty)
            IconButton(
              tooltip: '刷新考试安排',
              icon: const Icon(Icons.refresh),
              onPressed: _loggedIn
                  ? () => _fetchExams(forceRefresh: true)
                  : () => _presentLoginPrompt(force: true),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: (_loggedIn || _exams.isNotEmpty)
            ? _buildExamBody()
            : _buildLoginBody(),
      ),
    );
  }

  Widget _buildLoginBody() => buildExamLoginView(
    automaticLoginPaused: _automaticLoginPaused,
    onAction: () => _presentLoginPrompt(force: true),
  );

  Widget _buildExamBody() {
    if (_error != null && _exams.isEmpty) {
      return AppErrorView(message: _error, onRetry: _fetchExams);
    }
    if (_exams.isEmpty && _refreshing && _updatedAt == null) {
      return _buildSkeleton();
    }
    final upcoming = <ExamEntry>[];
    final past = <ExamEntry>[];
    final undated = <ExamEntry>[];
    for (final exam in _exams) {
      (!exam.hasDate
              ? undated
              : exam.isPast
              ? past
              : upcoming)
          .add(exam);
    }
    int compareTime(ExamEntry a, ExamEntry b) {
      final byDate = a.examDate!.compareTo(b.examDate!);
      return byDate != 0 ? byDate : a.startTime.compareTo(b.startTime);
    }

    upcoming.sort(compareTime);
    past.sort((a, b) => compareTime(b, a));
    final groups = [
      if (upcoming.isNotEmpty) ('即将到来', upcoming, false),
      if (undated.isNotEmpty) ('时间待定', undated, false),
      if (past.isNotEmpty) ('已结束', past, true),
    ];

    return RefreshIndicator(
      onRefresh: () => _fetchExams(forceRefresh: true),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: _listPadding,
            sliver: SliverList.list(
              children: [
                _buildRefreshStatus(),
                for (final (index, (title, exams, dimmed))
                    in groups.indexed) ...[
                  SizedBox(height: index == 0 ? AppSpacing.sm : AppSpacing.lg),
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: Text(title, style: context.appText.group),
                  ),
                  for (final (i, exam) in exams.indexed) ...[
                    if (i > 0) const SizedBox(height: AppSpacing.sm),
                    _examCard(exam, upcoming: !dimmed, dimmed: dimmed),
                  ],
                ],
              ],
            ),
          ),
          if (groups.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: AppEmptyView(title: '暂无考试信息', icon: Icons.quiz_outlined),
            ),
        ],
      ),
    );
  }

  Widget _buildRefreshStatus() => RefreshStatusLine(
    updatedAt: _updatedAt,
    refreshing: _refreshing,
    failed: _refreshFailed,
    failureMessage: _refreshFailureMessage,
    loadingLabel: '正在获取考试…',
  );

  static const _listPadding = EdgeInsets.fromLTRB(
    AppSpacing.pageMargin,
    AppSpacing.xs,
    AppSpacing.pageMargin,
    AppSpacing.xl,
  );

  Widget _examCard(
    ExamEntry exam, {
    required bool upcoming,
    required bool dimmed,
  }) {
    final text = context.appText;
    final cs = Theme.of(context).colorScheme;
    final date = exam.examDate;
    final location = _location(exam);
    final dateTimeText = date == null
        ? '时间待定'
        : [
            '${date.month}/${date.day} 周${'一二三四五六日'[date.weekday - 1]}',
            if (exam.timeRange.isNotEmpty) exam.timeRange,
          ].join('  ');
    final placeText = [
      location.isEmpty ? '地点待定' : location,
      if (exam.seatNumber.isNotEmpty) '座号 ${exam.seatNumber}',
    ].join('  ');
    final today = exam.daysUntil == 0;

    return CampusCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.compact,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  exam.courseName,
                  style: dimmed
                      ? text.rowTitle.copyWith(color: cs.onSurfaceVariant)
                      : text.rowTitle,
                ),
              ),
              if (exam.isRetake || upcoming) ...[
                const SizedBox(width: AppSpacing.sm),
                Text(
                  [
                    if (exam.isRetake) '重修',
                    if (upcoming) exam.countdownLabel,
                  ].join('  '),
                  style: text.meta.copyWith(
                    color: today ? cs.primary : cs.onSurfaceVariant,
                    fontWeight: today ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ],
          ),
          Text(
            dateTimeText,
            style: text.secondary.copyWith(
              color: dimmed ? cs.onSurfaceVariant : cs.onSurface,
              fontFeatures: text.numValue.fontFeatures,
            ),
          ),
          Text(
            placeText,
            style: text.secondary.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  String _location(ExamEntry exam) {
    final preferred = PreferredCampusScope.of(context);
    final cleanRoom = exam.location.replaceAll(RegExp(r'（[^）]*）'), '').trim();
    final room = stripPreferredCampusPrefix(cleanRoom, preferred);
    final campus = exam.campus.trim();
    if (room.isNotEmpty && preferred.matches(campus)) {
      return room;
    }
    return '$room $campus'.trim();
  }

  /// 无缓存首次加载：状态行 + 3 条结构化骨架卡片，替代整页 spinner。
  Widget _buildSkeleton() {
    return ListView(
      padding: _listPadding,
      children: [
        const RefreshStatusLine(refreshing: true, loadingLabel: '正在获取考试…'),
        const SizedBox(height: AppSpacing.lg),
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(height: AppSpacing.sm),
          const SkeletonCard(lines: 2, showTrailing: true),
        ],
      ],
    );
  }
}

/// 未登录引导视图；[automaticLoginPaused] 为 true 时切换为「需要手动登录」文案。
///
/// 独立函数便于在测试中直接验证两种文案（页面未登录态会自动拉起登录弹窗，
/// 不便整体 pump）。
@visibleForTesting
Widget buildExamLoginView({
  required bool automaticLoginPaused,
  required VoidCallback onAction,
}) => AcademicLoginRequiredView(
  automaticLoginPaused: automaticLoginPaused,
  title: '登录后查看考试安排',
  message: '使用教务账号登录',
  onAction: onAction,
  icon: Icons.quiz_outlined,
);
