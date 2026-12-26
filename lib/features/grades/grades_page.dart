import 'dart:async';

import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/academic_request_identity.dart';
import '../../core/network/refresh_failure_message.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../core/auth/zhengfang_auth.dart';
import '../../shared/widgets/academic_sheet_builder.dart';
import '../../shared/widgets/app_empty_view.dart';
import '../../shared/widgets/app_error_view.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/app_filter_chips.dart';
import '../../shared/widgets/app_search_field.dart';
import '../../shared/widgets/auth_required_view.dart';
import '../../shared/widgets/login_shell.dart';
import '../../shared/widgets/network_error_toast.dart';
import '../../shared/widgets/refresh_status_line.dart';
import '../../shared/widgets/skeleton_box.dart';
import 'grades_model.dart';
import 'grades_service.dart';
import 'grades_summary.dart';
import 'grades_term_resolver.dart';
import 'yiban_auth_page.dart';
import 'yiban_grade_gateway.dart';
import 'yiban_grade_service.dart';
import 'yiban_grades_model.dart';
import 'progress/academic_progress_view.dart';
import 'widgets/grades_course_row.dart';
import 'widgets/grades_detail_sheet.dart';
import 'widgets/grades_distribution_bar.dart';
import '../../shared/widgets/glass_top_bar.dart';

typedef GradesFetcher = Future<List<GradeEntry>> Function(
  String studentId, {
  bool forceRefresh,
});

typedef GradesDetailFetcher = Future<GradeDetailResult> Function(
  String studentId,
  GradeEntry grade, {
  bool forceRefresh,
});

typedef YibanGradesFetcher = Future<YibanGradesSnapshot> Function(
  String studentId,
  List<YibanTermRef> terms, {
  bool forceRefresh,
});

/// 成绩页的两个分段：课程成绩 / 学业进度（原「学业情况」页）。
enum GradesPageView { grades, progress }

class GradesPage extends StatefulWidget {
  const GradesPage({
    super.key,
    this.fetchGrades,
    this.fetchGradeDetail,
    this.fetchYiban,
    this.fetchReport,
    this.initialView = GradesPageView.grades,
  });

  final GradesFetcher? fetchGrades;

  /// 单科分项成绩详情查询注入点。
  final GradesDetailFetcher? fetchGradeDetail;

  /// 易班班排名快照查询注入点。
  final YibanGradesFetcher? fetchYiban;

  /// 学业进度分段的测试注入点。
  final AcademicProgressFetcher? fetchReport;

  /// 打开时所在分段；`/academic-progress` 路由直接进入学业进度。
  final GradesPageView initialView;

  @override
  State<GradesPage> createState() => _GradesPageState();
}

class _GradesPageState extends State<GradesPage>
    with SingleTickerProviderStateMixin {
  bool get _loggedIn => _identity.owner != null;
  bool _loading = false;
  String? _error;
  List<GradeEntry> _grades = [];
  YibanGradesSnapshot? _yiban;
  bool _yibanLoading = false;
  String? _yibanError;
  bool _yibanAuthRequired = false;
  bool _yibanAuthOpening = false;
  int _yibanGeneration = 0;
  bool _loginPromptShown = false;
  bool _loginPromptInFlight = false;

  /// 当前页面状态归属的教务账号；账号变化（含登出）即清空页面敏感状态，
  /// 绝不让上一个账号的成绩残留给下一个账号看到。
  late AcademicRequestIdentity _identity;

  /// 页面内请求代数：身份变化或发起新请求时递增，只接纳最新一代结果。
  int _fetchGeneration = 0;

  /// 最近一次教务过期是否由「自动登录已暂停」触发；仅影响未登录引导文案。
  bool _automaticLoginPaused = false;

  String? _selectedTermKey;

  final _searchController = TextEditingController();
  String _query = '';

  /// AppBar 搜索图标展开的搜索框；关闭即清空关键字。
  bool _searchOpen = false;

  /// 课程列表排序（纯前端本地状态，不落盘）。
  GradesSortMode _sortMode = GradesSortMode.score;

  /// 当前展示数据的上次成功更新时间（状态行用）。
  DateTime? _updatedAt;

  /// 有数据时最近一次刷新是否失败（保留旧数据，仅状态行提示）。
  bool _refreshFailed = false;
  String? _refreshFailureMessage;

  late final AnimationController _staggerController;

  late GradesPageView _view = widget.initialView;

  /// 成绩分段首次可见后才拉取 / 弹登录；从学业进度进入时不提前请求成绩。
  bool _gradesActivated = false;

  /// 学业进度分段首次可见后才构建（其明细是逐节点串行请求，代价高）。
  bool _progressBuilt = false;

  final _progressKey = GlobalKey<AcademicProgressViewState>();

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    final auth = ZhengfangAuth.instance;
    _identity = currentAcademicIdentity;
    auth.addListener(_handleAuthChanged);

    _staggerController = AnimationController(
      duration: const Duration(milliseconds: 420),
      vsync: this,
    );

    if (_view == GradesPageView.grades) {
      _activateGrades();
    } else {
      _progressBuilt = true;
    }
  }

  void _activateGrades() {
    _gradesActivated = true;
    if (_loggedIn) {
      _fetchGrades();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_presentLoginPrompt());
      });
    }
  }

  void _onViewChanged(GradesPageView view) {
    if (view == _view) return;
    setState(() {
      _view = view;
      if (view == GradesPageView.progress) {
        _progressBuilt = true;
        // 搜索只作用于课程成绩，切走即收起。
        _searchOpen = false;
        _query = '';
        _searchController.clear();
      }
    });
    if (view == GradesPageView.grades && !_gradesActivated) {
      _activateGrades();
    }
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    ZhengfangAuth.instance.removeListener(_handleAuthChanged);
    _staggerController.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    final nextQuery = _searchController.text.trim();
    if (nextQuery == _query) return;
    setState(() => _query = nextQuery);
  }

  /// 清空与具体账号绑定的页面状态：成绩、学期选择、搜索词与入场动画。
  ///
  /// 仅在身份归属发生变化时调用；同账号刷新失败仍保留既有数据。
  void _clearIdentityBoundState() {
    _grades = const [];
    _yiban = null;
    _yibanLoading = false;
    _yibanError = null;
    _yibanAuthRequired = false;
    _yibanAuthOpening = false;
    _yibanGeneration++;
    _selectedTermKey = null;
    _query = '';
    _error = null;
    _loading = false;
    _searchOpen = false;
    _updatedAt = null;
    _refreshFailed = false;
    _refreshFailureMessage = null;
    _staggerController.reset();
    if (_searchController.text.isNotEmpty) {
      // _query 已归零，listener 不会重复 setState。
      _searchController.clear();
    }
  }

  /// 只接纳「最新一代 + 身份仍与请求发起时一致」的请求结果。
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
      _applySignedOut(next);
      return;
    }
    if (next.owner != _identity.owner) {
      _applyOwnerChanged(next);
      return;
    }
    _applySameOwnerRelogin(next);
  }

  /// 登出 / 会话失效：页面不得继续持有上一个账号的成绩。
  void _applySignedOut(AcademicRequestIdentity identity) {
    setState(() {
      _identity = identity;
      _clearIdentityBoundState();
      // 暂停标记由随后的过期异常分支重新写入；普通登出保持非暂停文案。
      _automaticLoginPaused = false;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_presentLoginPrompt(force: true));
    });
  }

  /// 账号切换（A→B 或登出后重新登录为他人）：清空旧账号状态并拉取新账号数据。
  void _applyOwnerChanged(AcademicRequestIdentity identity) {
    setState(() {
      _identity = identity;
      _fetchGeneration++;
      _clearIdentityBoundState();
      _automaticLoginPaused = false;
    });
    unawaited(_fetchGrades());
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
    unawaited(_fetchGrades(forceRefresh: true));
  }

  Future<void> _fetchGrades({bool forceRefresh = false}) async {
    if (!_gradesActivated) return;
    final identity = currentAcademicIdentity;
    final owner = identity.owner;
    if (owner == null || identity != _identity) {
      // 身份未就绪或已被切换：不发起请求，等身份同步完成后再刷新。
      return;
    }
    final generation = ++_fetchGeneration;
    setState(() {
      _loading = true;
      _error = null;
      _refreshFailed = false;
      _refreshFailureMessage = null;
    });
    try {
      final service = GradesService.instance;
      if (_updatedAt == null && widget.fetchGrades == null) {
        if (service.cachedGrades == null) {
          await service.restoreCache();
          if (!_acceptFetchResult(generation, identity)) return;
        }
        final cached = service.cachedGrades;
        if (cached != null) {
          setState(() {
            _grades = cached;
            _updatedAt = service.updatedAt;
            _ensureSelectedTerm();
            _staggerController.value = 1;
          });
        }
      }
      final hadRows = _grades.isNotEmpty;
      final fetchGrades = widget.fetchGrades ?? service.fetchGrades;
      final grades = await fetchGrades(owner, forceRefresh: forceRefresh);
      if (!_acceptFetchResult(generation, identity)) return;
      setState(() {
        _grades = grades;
        _updatedAt = widget.fetchGrades == null
            ? service.updatedAt
            : DateTime.now();
      });
      unawaited(_syncYibanRanks(grades, forceRefresh: forceRefresh));
      _ensureSelectedTerm();
      // 只有从空到有数据时播入场动画；刷新替换数据不重播，避免闪烁。
      if (!hadRows && grades.isNotEmpty && mounted) {
        if (CampusMotion.reduced(context)) {
          _staggerController.value = 1;
        } else {
          _staggerController.forward(from: 0);
        }
      }
    } on GradesAuthExpiredException catch (e) {
      // 过期结果只对「发起时的身份」有效；换号/重登后的迟到过期不得影响新会话。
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
      setState(() {
        _clearIdentityBoundState();
        _identity = (owner: null, revision: currentAcademicIdentity.revision);
        _automaticLoginPaused = e.automaticLoginPaused;
      });
      NetworkErrorToast.show(context, const GradesAuthExpiredException());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_presentLoginPrompt(force: true));
      });
    } catch (e) {
      if (!mounted) return;
      if (!_acceptFetchResult(generation, identity)) return;
      if (_updatedAt != null) {
        setState(() {
          _refreshFailed = true;
          _refreshFailureMessage = RefreshFailureMessage.from(e);
        });
        if (_yiban == null && _grades.isNotEmpty) {
          unawaited(_syncYibanRanks(_grades));
        }
        NetworkErrorToast.show(context, e);
      } else {
        setState(
          () =>
              _error = RefreshFailureMessage.from(e, fallback: '获取成绩失败，请稍后重试'),
        );
        NetworkErrorToast.show(context, e);
      }
    } finally {
      if (mounted && generation == _fetchGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _syncYibanRanks(
    List<GradeEntry> grades, {
    bool forceRefresh = false,
  }) async {
    final identity = _identity;
    final owner = identity.owner;
    if (owner == null || identity != _identity) return;
    // 单测只注入教务成绩且未注入易班快照时，不触发真实 WebView 取数。
    if (widget.fetchYiban == null && widget.fetchGrades != null) return;
    final terms = YibanTermRef.fromGrades(grades);
    if (terms.isEmpty) return;

    final generation = ++_yibanGeneration;
    final fetcher = widget.fetchYiban;
    final service = YibanGradeService.instance;
    if (mounted) {
      setState(() {
        _yibanError = null;
        _yibanAuthRequired = false;
        if (_yiban == null || forceRefresh) _yibanLoading = true;
      });
    }
    try {
      if (fetcher == null) {
        await service.restoreCache();
        if (!mounted ||
            generation != _yibanGeneration ||
            identity != _identity) {
          return;
        }
        final cached = service.cached;
        if (cached != null) {
          setState(() => _yiban = cached);
          if (!forceRefresh &&
              cached.coversAll(terms) &&
              service.isCacheFresh) {
            setState(() => _yibanLoading = false);
            return;
          }
        }
      }
      final snapshot = fetcher != null
          ? await fetcher(owner, terms, forceRefresh: forceRefresh)
          : await service.fetchRanks(
              studentId: owner,
              terms: terms,
              forceRefresh: forceRefresh,
            );
      if (!mounted || generation != _yibanGeneration || identity != _identity) {
        return;
      }
      setState(() {
        _yiban = snapshot;
        _yibanLoading = false;
        _yibanError = null;
        _yibanAuthRequired = false;
      });
    } catch (e) {
      if (!mounted || generation != _yibanGeneration || identity != _identity) {
        return;
      }
      setState(() {
        _yibanLoading = false;
        _yibanAuthRequired = _yiban == null && e is YibanGradeAuthException;
        if (_yiban == null) {
          _yibanError = e is YibanGradeException
              ? e.message
              : '易班排名暂未同步，下拉刷新重试';
        }
      });
    }
  }

  Future<void> _openYibanAuthorization() async {
    if (_yibanAuthOpening || _identity.owner == null) return;
    setState(() => _yibanAuthOpening = true);
    try {
      final url = await YibanGradeGateway.instance.prepareAuthorizationUrl();
      if (!mounted) return;
      setState(() => _yibanAuthOpening = false);
      await Navigator.of(
        context,
      ).push<bool>(MaterialPageRoute(builder: (_) => YibanAuthPage(url: url)));
      if (!mounted || _identity.owner == null || _grades.isEmpty) return;
      await _syncYibanRanks(_grades, forceRefresh: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _yibanAuthOpening = false;
        _yibanAuthRequired = false;
        _yibanError = e is YibanGradeException ? e.message : '易班授权页打开失败，请稍后重试';
      });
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
    final alreadyRefreshing = !ownerChanged && _loading;
    setState(() {
      _identity = identity;
      _error = null;
      // 手动登录成功即重新武装自动登录，清除暂停文案。
      _automaticLoginPaused = false;
      if (ownerChanged) {
        _fetchGeneration++;
        _clearIdentityBoundState();
      }
    });
    if (!alreadyRefreshing) {
      unawaited(_fetchGrades(forceRefresh: true));
    }
  }

  Future<void> _openGradeDetail(GradeEntry grade) async {
    final owner = _identity.owner;
    if (owner == null) return;
    final fetchDetail =
        widget.fetchGradeDetail ?? GradesService.instance.fetchGradeDetail;
    await AppFeedback.sheet<void>(
      context,
      scrollControlled: true,
      builder: academicSheetBuilder(
        (_) => GradesDetailSheet(
          grade: grade,
          fetchDetail: (target, {bool forceRefresh = false}) =>
              fetchDetail(owner, target, forceRefresh: forceRefresh),
          onAuthExpired: (error) {
            if (!mounted || _identity.owner != owner) return;
            final paused = error is GradesAuthExpiredException
                ? error.automaticLoginPaused
                : false;
            setState(() {
              _clearIdentityBoundState();
              _identity = (
                owner: null,
                revision: currentAcademicIdentity.revision,
              );
              _automaticLoginPaused = paused;
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              unawaited(_presentLoginPrompt(force: true));
            });
          },
        ),
      ),
    );
  }

  Future<void> _presentLoginPrompt({bool force = false}) async {
    if (!mounted || _loginPromptInFlight || _loggedIn) return;
    // 学业进度分段自己负责登录引导，两边不叠弹。
    if (_view != GradesPageView.grades) return;
    if (!force && _loginPromptShown) return;

    _loginPromptShown = true;
    _loginPromptInFlight = true;
    final loggedIn = await showAcademicSystemLoginModal(context);
    _loginPromptInFlight = false;
    if (!mounted || !loggedIn) return;
    _onLoginSuccess();
  }

  // ── 学期切换 ───────────────────────────────────────────────────────────────

  List<({String academicYear, String semester})> get _availableTerms =>
      GradesTermResolver.availableTerms(_grades);

  void _ensureSelectedTerm() {
    _selectedTermKey = GradesTermResolver.pickDefault(
      _grades,
      previousKey: _selectedTermKey,
    );
  }

  void _onTermChanged(String? key) {
    if (key == null || key == _selectedTermKey) return;
    _searchController.clear();
    setState(() {
      _selectedTermKey = key;
      _query = '';
    });
  }

  bool get _allTermsSelected =>
      _selectedTermKey == GradesTermResolver.allTermKey;

  List<GradeEntry> get _mergedGrades =>
      _yiban?.applyToGrades(_grades) ?? _grades;

  List<GradeEntry> get _gradesForSelectedTerm =>
      GradesTermResolver.filterByTermKey(_mergedGrades, _selectedTermKey);

  String? get _selectedTermYibanClassSummary {
    if (_allTermsSelected) return null;
    final ref = YibanTermRef.fromGradeTermKey(_selectedTermKey);
    final summary = _yiban?.forTerm(ref)?.classRankSummary ?? '';
    return summary.isEmpty ? null : summary;
  }

  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _query = '';
        // _query 已归零，listener 不会重复 setState。
        _searchController.clear();
      }
    });
  }

  // ── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final onGrades = _view == GradesPageView.grades;
    final searching = onGrades && _searchOpen && _loggedIn;
    return Scaffold(
      appBar: GlassTopBar(
        // 与通知页一致：搜索展开时标题位换成紧凑搜索胶囊，图标切为关闭。
        centerTitle: searching ? false : null,
        titleSpacing: 8,
        title: searching
            ? AppSearchField(
                controller: _searchController,
                hintText: '搜索课程、考核方式',
                compact: true,
                autofocus: true,
                onChanged: (_) {},
                onClear: () => _searchController.clear(),
              )
            : const Text('成绩'),
        actions: onGrades
            ? _gradesActions()
            : (_progressKey.currentState?.buildAppBarActions() ?? const []),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.pageMargin,
              AppSpacing.sm,
              AppSpacing.pageMargin,
              0,
            ),
            child: CampusGlassSegmentedControl<GradesPageView>(
              key: const Key('grades_view_switch'),
              items: const {
                GradesPageView.grades: '课程成绩',
                GradesPageView.progress: '学业进度',
              },
              value: _view,
              onChanged: _onViewChanged,
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _view.index,
              children: [
                _loggedIn ? _buildGradesBody() : _buildLoginBody(),
                if (_progressBuilt)
                  AcademicProgressView(
                    key: _progressKey,
                    fetchReport: widget.fetchReport,
                    active: !onGrades,
                    onChromeChanged: () {
                      if (mounted) setState(() {});
                    },
                  )
                else
                  const SizedBox.shrink(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget>? _gradesActions() {
    if (!_loggedIn) return null;
    final search = CampusGlassIconButton(
      icon: _searchOpen ? Icons.close_rounded : Icons.search_rounded,
      label: _searchOpen ? '关闭搜索' : '搜索',
      onPressed: _toggleSearch,
    );
    final refresh = CampusGlassIconButton(
      icon: Icons.refresh,
      label: '刷新',
      onPressed: () => _fetchGrades(forceRefresh: true),
    );
    // 按钮组只接受玻璃按钮，单键禁用时单独隔离点击与语义动作。
    if (_grades.isNotEmpty && !_loading) {
      return [
        CampusGlassButtonGroup(children: [search, refresh]),
      ];
    }
    return [
      _grades.isEmpty ? _disabledAction(search) : search,
      _loading ? _disabledAction(refresh) : refresh,
    ];
  }

  Widget _disabledAction(CampusGlassIconButton button) => Semantics(
    enabled: false,
    button: true,
    label: button.label,
    excludeSemantics: true,
    child: IgnorePointer(child: Opacity(opacity: 0.38, child: button)),
  );

  Widget _buildLoginBody() => buildGradesLoginView(
    automaticLoginPaused: _automaticLoginPaused,
    onAction: () => _presentLoginPrompt(force: true),
  );

  Widget _buildGradesBody() {
    if (_error != null) return _buildErrorState();
    if (_grades.isEmpty) {
      return _loading && _updatedAt == null
          ? _buildSkeleton()
          : _buildEmptyState();
    }

    final termGrades = _gradesForSelectedTerm;
    final summary = computeGradesSummary(termGrades);
    final q = _query.toLowerCase();
    final filteredGrades = sortGrades(
      _query.isEmpty
          ? termGrades
          : termGrades.where((g) {
              return g.courseName.toLowerCase().contains(q) ||
                  g.assessmentMethod.toLowerCase().contains(q) ||
                  g.examType.toLowerCase().contains(q);
            }).toList(),
      _sortMode,
    );
    final cs = Theme.of(context).colorScheme;

    return RefreshIndicator(
      onRefresh: () => _fetchGrades(forceRefresh: true),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(child: _buildTermChips()),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                0,
              ),
              child: CampusCard(
                style: CampusCardStyle.tinted,
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildOverview(summary),
                    const SizedBox(height: 12),
                    GradesDistributionBar(bandCounts: summary.bandCounts),
                    if (_buildYibanStatusLine(cs) case final yibanLine?) ...[
                      const SizedBox(height: 8),
                      yibanLine,
                    ],
                    if (_loading || _updatedAt != null) ...[
                      const SizedBox(height: 8),
                      _buildRefreshStatus(),
                    ],
                  ],
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '课程',
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  CampusButton(
                    variant: CampusButtonVariant.ghost,
                    key: const Key('grades_sort_toggle'),
                    onPressed: () => setState(() => _sortMode = _sortMode.next),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.sort_rounded, size: 17),
                        const SizedBox(width: 5),
                        Text(_sortMode.label),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (filteredGrades.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: AppSpacing.xl + AppSpacing.lg,
                ),
                child: Center(
                  child: Text(
                    '没有匹配"$_query"的成绩',
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              sliver: SliverList.separated(
                itemCount: filteredGrades.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final grade = filteredGrades[index];
                  // drive 不在父动画上登记监听；每行每次重建 new 一个
                  // CurvedAnimation 会往 _staggerController 累积状态监听且
                  // 从不释放（切学期 / 搜索输入都会重建）。
                  final fadeAnim = _staggerController.drive(
                    CurveTween(
                      curve: Interval(
                        (index * 0.04).clamp(0.0, 0.6),
                        ((index * 0.04) + 0.4).clamp(0.0, 1.0),
                        curve: AppMotion.standard,
                      ),
                    ),
                  );
                  return FadeTransition(
                    opacity: fadeAnim,
                    child: SlideTransition(
                      position: Tween(
                        begin: const Offset(0, 0.06),
                        end: Offset.zero,
                      ).animate(fadeAnim),
                      child: GradesCourseRow(
                        grade: grade,
                        termLabel: _allTermsSelected
                            ? GradesTermResolver.shortLabelOf(
                                grade.academicYear,
                                grade.semester,
                              )
                            : null,
                        onTap: () => _openGradeDetail(grade),
                      ),
                    ),
                  );
                },
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  /// 横向可滑的学期 chip：最新在前，「全部」固定末尾。
  Widget _buildTermChips() {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: AppFilterChips<String?>(
        options: [
          for (final t in _availableTerms)
            AppFilterOption(
              '${t.academicYear}|${t.semester}',
              GradesTermResolver.shortLabelOf(t.academicYear, t.semester),
            ),
          const AppFilterOption(GradesTermResolver.allTermKey, '全部'),
        ],
        selected: _selectedTermKey,
        onSelected: (key) {
          if (key != null) _onTermChanged(key);
        },
      ),
    );
  }

  Widget? _buildYibanStatusLine(ColorScheme cs) {
    final classSummary = _selectedTermYibanClassSummary;
    if (classSummary != null) {
      return Text('当前总分班级排名：$classSummary', style: context.appText.meta);
    }
    if (_yibanLoading && _yiban == null) {
      return Text('正在同步易班排名…', style: context.appText.meta);
    }
    if (_yibanAuthOpening && _yibanAuthRequired && _yiban == null) {
      return Text('正在打开易班授权页…', style: context.appText.meta);
    }
    if (_yibanAuthRequired && _yiban == null) {
      return InkWell(
        key: const Key('yiban_auth_action'),
        borderRadius: BorderRadius.circular(AppRadius.control),
        onTap: _openYibanAuthorization,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
          child: Row(
            children: [
              Expanded(child: Text('需完成一次易班授权', style: context.appText.meta)),
              Text(
                '去授权',
                style: context.appText.meta.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: AppSpacing.xxs),
              Icon(Icons.chevron_right_rounded, size: 18, color: cs.primary),
            ],
          ),
        ),
      );
    }
    if (_yibanError != null && _yiban == null) {
      return Text(
        _yibanError!,
        style: context.appText.meta.copyWith(color: cs.onSurfaceVariant),
      );
    }
    return null;
  }

  /// 概览卡显示绩点、学分、均分与课程数。
  /// [summary] 为 null 时（无缓存首次加载）数字显示 `--`。
  Widget _buildOverview(GradesSummary? summary) {
    final cs = Theme.of(context).colorScheme;
    final hasGpa = summary != null && (summary.credits ?? 0) > 0;
    final avg = summary?.averageScore;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          flex: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _allTermsSelected ? '总绩点' : '学期绩点',
                style: context.appText.meta,
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  hasGpa ? summary.gpa.toStringAsFixed(2) : '--',
                  style: AcademicProgressOverview.gpaTextStyle(
                    context,
                    color: hasGpa ? cs.primary : cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          flex: 3,
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
            child: Row(
              children: [
                _OverviewStat(
                  label: '学分',
                  value: summary?.credits?.toStringAsFixed(1) ?? '--',
                ),
                _OverviewStat(
                  label: '均分',
                  value: avg == null ? '--' : avg.toStringAsFixed(1),
                ),
                _OverviewStat(
                  label: '课程',
                  value: summary == null ? '--' : '${summary.courseCount}',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ── States ───────────────────────────────────────────────────────────────────

  /// 无缓存首次加载：概览 `--` + 分布骨架 + 3 条骨架行，替代整页 spinner。
  Widget _buildSkeleton() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.xl,
      ),
      children: [
        const SkeletonBox(height: 36),
        const SizedBox(height: 14),
        CampusCard(
          style: CampusCardStyle.tinted,
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildOverview(null),
              const SizedBox(height: 12),
              const SkeletonBox(height: 8, radius: AppRadius.control),
              const SizedBox(height: 8),
              const RefreshStatusLine(
                refreshing: true,
                loadingLabel: '正在获取成绩…',
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          const SkeletonCard(lines: 2, showTrailing: true),
        ],
      ],
    );
  }

  Widget _buildErrorState() {
    return AppErrorView(
      message: _error,
      onRetry: () => _fetchGrades(forceRefresh: true),
    );
  }

  Widget _buildEmptyState() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: _buildRefreshStatus(),
        ),
        const Expanded(
          child: AppEmptyView(
            title: '暂无成绩数据',
            message: '暂未录入成绩',
            icon: Icons.school_outlined,
          ),
        ),
      ],
    );
  }

  Widget _buildRefreshStatus() => RefreshStatusLine(
    updatedAt: _updatedAt,
    refreshing: _loading,
    failed: _refreshFailed,
    failureMessage: _refreshFailureMessage,
    loadingLabel: '正在获取成绩…',
  );
}

/// 概览右侧的小统计列：`meta` 标签 + `titleMedium` 等宽值。
class _OverviewStat extends StatelessWidget {
  const _OverviewStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.appText.meta,
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 未登录引导视图；[automaticLoginPaused] 为 true 时切换为「需要手动登录」文案。
@visibleForTesting
Widget buildGradesLoginView({
  required bool automaticLoginPaused,
  required VoidCallback onAction,
}) => AcademicLoginRequiredView(
  automaticLoginPaused: automaticLoginPaused,
  title: '登录后查看成绩',
  message: '成绩查询依赖教务系统会话，登录后即可同步最新成绩。',
  onAction: onAction,
  icon: Icons.school_outlined,
);
