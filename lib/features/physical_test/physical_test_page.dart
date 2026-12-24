import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/auth/cas_auth_broker.dart';
import '../../core/auth/unified_auth.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/app_app_bar.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dropdown.dart';
import '../../shared/widgets/app_empty_view.dart';
import '../../shared/widgets/app_error_view.dart';
import '../../shared/widgets/app_status_tag.dart';
import '../../shared/widgets/auth_required_view.dart';
import '../../shared/widgets/login_shell.dart';
import '../../shared/widgets/refresh_status_line.dart';
import '../../shared/widgets/skeleton_box.dart';
import 'physical_test_calculator.dart';
import 'physical_test_input.dart';
import 'physical_test_model.dart';
import 'physical_test_service.dart';

part 'physical_test_calculator_view.dart';

typedef PhysicalTestSnapshotFetcher = Future<PhysicalTestSnapshot> Function();

/// 体测页展示模式：「我的成绩」与「成绩计算」。
enum PhysicalTestPageMode { scores, calculator }

/// 体测成绩原生页面（成绩查询 + 离线体测计算器二合一）。
///
/// 接入 [PhysicalTestService] 原生数据服务，只做表现层重排，不改登录 / 网络 /
/// 解析口径 / 缓存与各类守卫：
/// * 顶部提供「我的成绩」|「成绩计算」模式切换器，「成绩计算」完全离线可用；
/// * 未登录：在「我的成绩」模式展示统一认证原生登录引导 [AuthRequiredView]，
///   唤起登录弹窗 [showUnifiedAuthLoginModal]；
/// * 登录成功 / 账号切换：自动拉取对应账号体测成绩，登出立即清除历史成绩；
/// * 有数据：可切换历史学年，同步查看总分、等级和单列项目明细；
/// * 首次从「我的成绩」切换到「成绩计算」且计算器无输入时，自动提取选中记录中的测量值与性别；
/// * 严禁挂载任何 WebView、CAS H5 页面或凭据快速填充。
class PhysicalTestPage extends StatefulWidget {
  const PhysicalTestPage({
    super.key,
    this.snapshotFetcher,
    this.initialMode = PhysicalTestPageMode.scores,
  });

  static const titleText = '体测成绩';

  /// 测试注入；为空时走 [PhysicalTestService.fetchSnapshot]。
  final PhysicalTestSnapshotFetcher? snapshotFetcher;

  /// 初始模式；兼容 `/physical-test/calculator` 直达「成绩计算」。
  final PhysicalTestPageMode initialMode;

  @override
  State<PhysicalTestPage> createState() => _PhysicalTestPageState();
}

class _PhysicalTestPageState extends State<PhysicalTestPage> {
  static const _maxContentWidth = 640.0;

  late PhysicalTestPageMode _mode;

  bool _loading = true;
  bool _authRequired = false;
  String? _error;
  PhysicalTestSnapshot? _snapshot;
  Timer? _expiryTimer;
  String? _currentAccount;
  int _currentSessionRevision = 0;

  /// 当前在读数与明细区展示的记录下标。默认指向服务返回顺序里的最新学年，
  /// 快照（认证 / 记录）变化时重置，避免残留上一份数据的选中项。
  int _selectedIndex = 0;

  int _authEpoch = 0;
  int _loadId = 0;

  // ── 成绩计算器状态 ──────────────────────────────────────────────────────────
  PhysicalTestGrade? _grade;
  PhysicalTestGender? _gender;

  final _heightCtrl = TextEditingController();
  final _weightCtrl = TextEditingController();
  final _lungCtrl = TextEditingController();
  final _sprintCtrl = TextEditingController();
  final _reachCtrl = TextEditingController();
  final _jumpCtrl = TextEditingController();
  var _strengthCtrl = TextEditingController();
  var _enduranceCtrl = TextEditingController();

  double? _height;
  double? _weight;
  double? _lungCapacity;
  double? _sprint;
  double? _reach;
  double? _longJump;
  int? _strength;
  double? _endurance;

  bool _heightTouched = false;
  bool _weightTouched = false;
  bool _lungTouched = false;
  bool _sprintTouched = false;
  bool _reachTouched = false;
  bool _jumpTouched = false;
  bool _strengthTouched = false;
  bool _enduranceTouched = false;

  /// 是否已执行过「首次切入自动预填」或用户已手动编辑，防止后续来回切换覆盖输入。
  bool _hasAutoPrefilledOnSwitch = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _currentAccount = UnifiedAuthService.instance.currentAccount;
    _currentSessionRevision = UnifiedAuthService.instance.sessionRevision;
    UnifiedAuthService.instance.addListener(_onAuthChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    _expiryTimer?.cancel();
    UnifiedAuthService.instance.removeListener(_onAuthChanged);
    _heightCtrl.dispose();
    _weightCtrl.dispose();
    _lungCtrl.dispose();
    _sprintCtrl.dispose();
    _reachCtrl.dispose();
    _jumpCtrl.dispose();
    _strengthCtrl.dispose();
    _enduranceCtrl.dispose();
    super.dispose();
  }

  void _onAuthChanged() {
    final auth = UnifiedAuthService.instance;
    final isLoggedIn = auth.isLoggedIn;
    final newAccount = auth.currentAccount;
    final newRevision = auth.sessionRevision;

    if (!isLoggedIn || newAccount == null || newAccount.isEmpty) {
      _authEpoch++;
      _currentAccount = null;
      _currentSessionRevision = newRevision;
      if (mounted) {
        setState(() {
          _snapshot = null;
          _authRequired = true;
          _loading = false;
          _error = null;
          _selectedIndex = 0;
        });
      }
      return;
    }

    if (newAccount != _currentAccount ||
        newRevision != _currentSessionRevision) {
      _authEpoch++;
      _currentAccount = newAccount;
      _currentSessionRevision = newRevision;
      if (mounted) {
        setState(() {
          _snapshot = null;
          _authRequired = false;
          _error = null;
          _selectedIndex = 0;
        });
        unawaited(_load());
      }
      return;
    }

    if (_authRequired && mounted) {
      unawaited(_load());
    }
  }

  Future<void> _presentLoginPrompt() async {
    final loggedIn = await showUnifiedAuthLoginModal(context, title: '登录统一认证');
    if (loggedIn && mounted) {
      await _load();
    }
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final loadId = ++_loadId;
    final currentEpoch = _authEpoch;
    bool isCurrent() =>
        mounted && loadId == _loadId && currentEpoch == _authEpoch;

    void showSnapshot(PhysicalTestSnapshot snapshot) {
      if (!isCurrent()) return;
      _expiryTimer?.cancel();
      final untilExpiry = PhysicalTestService.instance.remainingRetention(
        snapshot,
      );
      if (untilExpiry != null && widget.snapshotFetcher == null) {
        if (untilExpiry <= Duration.zero) return;
        _expiryTimer = Timer(untilExpiry, () {
          if (mounted && identical(_snapshot, snapshot)) {
            setState(() => _snapshot = null);
            if (!_loading) unawaited(_load());
          }
        });
      }
      setState(() {
        _selectedIndex = _restoreSelectedIndex(
          snapshot.records,
          _selectedAcademicYear(),
        );
        _snapshot = snapshot;
      });
    }

    setState(() {
      final previous = _snapshot;
      if (previous != null &&
          widget.snapshotFetcher == null &&
          !PhysicalTestService.instance.canDisplay(previous)) {
        _snapshot = null;
      }
      _loading = true;
      _error = null;
      _authRequired = false;
    });

    try {
      final snapshot = widget.snapshotFetcher != null
          ? await widget.snapshotFetcher!()
          : await PhysicalTestService.instance.fetchSnapshot(
              forceRefresh: forceRefresh,
              onCached: showSnapshot,
            );

      showSnapshot(snapshot);
    } on CasAuthExpiredException catch (error) {
      PhysicalTestService.logFailure('成绩加载', error);
      if (!isCurrent()) return;
      final hasCached = _snapshot != null && _snapshot!.records.isNotEmpty;
      setState(() {
        if (hasCached) {
          _authRequired = false;
          _error = '登录已过期，请重新登录后刷新最新成绩';
        } else {
          _snapshot = null;
          _authRequired = true;
          _error = null;
          _selectedIndex = 0;
        }
      });
    } catch (error) {
      PhysicalTestService.logFailure('成绩加载', error);
      if (!isCurrent()) return;
      setState(() {
        _error = PhysicalTestService.failureMessage(error);
      });
    } finally {
      if (isCurrent()) {
        setState(() => _loading = false);
      }
    }
  }

  /// 当前选中记录的学年；无快照 / 越界返回 null。
  String? _selectedAcademicYear() {
    final records = _snapshot?.records;
    if (records == null ||
        _selectedIndex < 0 ||
        _selectedIndex >= records.length) {
      return null;
    }
    return records[_selectedIndex].academicYear;
  }

  PhysicalTestRecord? _selectedRecordOrNull() {
    final records = _snapshot?.records;
    if (records == null || records.isEmpty) return null;
    final index = _selectedIndex.clamp(0, records.length - 1);
    return records[index];
  }

  /// 刷新后沿用用户选中的学年（按学年字符串匹配、取第一条）；
  /// 新快照里已没有该学年（或此前无选择）则回到最新学年。
  int _restoreSelectedIndex(
    List<PhysicalTestRecord> records,
    String? previousYear,
  ) {
    if (previousYear != null) {
      final index = records.indexWhere((r) => r.academicYear == previousYear);
      if (index >= 0) return index;
    }
    return _latestRecordIndex(records);
  }

  void _switchMode(PhysicalTestPageMode nextMode) {
    if (_mode == nextMode) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _mode = nextMode;
      if (nextMode == PhysicalTestPageMode.calculator &&
          !_hasAutoPrefilledOnSwitch &&
          !_hasAnyCalculatorInput) {
        final record = _selectedRecordOrNull();
        if (record != null) {
          final prefill = _PhysicalTestPrefill.fromRecord(record);
          if (!prefill.isEmpty) {
            _applyPrefill(prefill);
            _hasAutoPrefilledOnSwitch = true;
          }
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppAppBar(
        title: _PhysicalTestTitleTabs(
          key: const Key('physical_test_mode_switch'),
          selected: _mode,
          onChanged: _switchMode,
        ),
        actions: [
          if (_mode == PhysicalTestPageMode.scores) ...[
            if (!_loading &&
                !_authRequired &&
                (_error == null || _snapshot != null))
              IconButton(
                icon: const Icon(Icons.refresh_rounded),
                tooltip: '刷新',
                onPressed: () => _load(forceRefresh: true),
              ),
          ] else
            TextButton(onPressed: _resetCalculator, child: const Text('重置')),
        ],
      ),
      body: _mode == PhysicalTestPageMode.scores
          ? _buildScoresBody()
          : _buildCalculatorBody(),
    );
  }

  Widget _buildScoresBody() {
    if (_loading && _snapshot == null && !_authRequired && _error == null) {
      return _buildSkeleton();
    }

    if (_authRequired) {
      return AuthRequiredView(
        title: '需要统一认证后继续',
        message: '登录失效，请重新登录后查看体测成绩',
        buttonLabel: '登录统一认证',
        icon: Icons.directions_run_outlined,
        onAction: _presentLoginPrompt,
      );
    }

    final error = _error;
    if (error != null && (_snapshot?.records.isEmpty ?? true)) {
      return AppErrorView(message: error, onRetry: _load);
    }

    final records = _snapshot?.records ?? const <PhysicalTestRecord>[];
    if (records.isEmpty) {
      return AppEmptyView(
        title: '暂无体测成绩',
        icon: Icons.directions_run_outlined,
        message: _snapshot?.message,
        actionLabel: '刷新',
        onAction: () => _load(forceRefresh: true),
      );
    }

    return _buildRecords(records);
  }

  Widget _buildRecords(List<PhysicalTestRecord> records) {
    final selectedIndex = _selectedIndex.clamp(0, records.length - 1);
    final selected = records[selectedIndex];
    final updatedAt = _snapshot?.updatedAt;
    final refreshFailed = _error != null;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: _maxContentWidth + 2 * AppSpacing.pageMargin,
        ),
        child: RefreshIndicator(
          onRefresh: () => _load(forceRefresh: true),
          child: ListView(
            key: const PageStorageKey('physical_test_scores_scroll'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.pageMargin,
              AppSpacing.md,
              AppSpacing.pageMargin,
              AppSpacing.xl,
            ),
            children: [
              if (refreshFailed) ...[
                RefreshStatusLine(
                  updatedAt: updatedAt,
                  failed: true,
                  failureMessage: _error,
                  prefix: '缓存',
                  onRefresh: () => _load(forceRefresh: true),
                  refreshTooltip: '重试',
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              _buildHeroCard(
                selected,
                records: records,
                selectedIndex: selectedIndex,
              ),
              if (updatedAt != null && !refreshFailed) ...[
                const SizedBox(height: AppSpacing.sm),
                RefreshStatusLine(updatedAt: updatedAt, refreshing: _loading),
              ],
              const SizedBox(height: AppSpacing.lg),
              _buildItems(selected),
            ],
          ),
        ),
      ),
    );
  }

  AppStatusTone _gradeTone(String grade) {
    if (grade.contains('优') || grade.contains('良')) {
      return AppStatusTone.positive;
    }
    if (grade.contains('不及格') || grade.contains('差')) {
      return AppStatusTone.attention;
    }
    return AppStatusTone.neutral;
  }

  String? _scoreGapHint(double score) {
    if (score >= 90) return '已达优秀标准';
    if (score >= 80) {
      return '距优秀(90)差 ${(90 - score).toStringAsFixed(1)} 分';
    }
    if (score >= 60) {
      return '距良好(80)差 ${(80 - score).toStringAsFixed(1)} 分';
    }
    return '距及格(60)差 ${(60 - score).toStringAsFixed(1)} 分';
  }

  ({
    PhysicalTestItem? height,
    PhysicalTestItem? weight,
    List<({int index, PhysicalTestItem item})> fitness,
  })
  _partitionItems(PhysicalTestRecord record) {
    PhysicalTestItem? height;
    PhysicalTestItem? weight;
    final fitness = <({int index, PhysicalTestItem item})>[];
    for (final (index, item) in record.items.indexed) {
      final n = item.name.trim();
      if (height == null && n == '身高') {
        height = item;
      } else if (weight == null && n == '体重') {
        weight = item;
      } else {
        fitness.add((index: index, item: item));
      }
    }
    return (height: height, weight: weight, fitness: fitness);
  }

  double? _extractNumber(String raw) {
    final match = RegExp(r'\d+(?:\.\d+)?').firstMatch(raw);
    if (match == null) return null;
    return double.tryParse(match.group(0)!);
  }

  Widget _buildHeroCard(
    PhysicalTestRecord record, {
    required List<PhysicalTestRecord> records,
    required int selectedIndex,
  }) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    final year = record.academicYear.isEmpty ? '学年未知' : record.academicYear;
    final totalMissing = record.totalScore.isEmpty;
    final numericTotal = double.tryParse(record.totalScore.trim());
    final showGrade =
        record.grade.isNotEmpty && record.grade != record.totalScore;
    final partitioned = _partitionItems(record);
    final hasPhysique =
        partitioned.height != null || partitioned.weight != null;

    double? bmi;
    if (partitioned.height != null && partitioned.weight != null) {
      final hCm = _extractNumber(partitioned.height!.result);
      final wKg = _extractNumber(partitioned.weight!.result);
      if (hCm != null && hCm > 50 && wKg != null && wKg > 20) {
        final hM = hCm / 100.0;
        bmi = wKg / (hM * hM);
      }
    }

    final barColor = numericTotal != null && numericTotal < 60
        ? cs.error
        : cs.primary;
    final gapHint = numericTotal != null ? _scoreGapHint(numericTotal) : null;

    return AppCard(
      key: const Key('physical_test_primary_readout'),
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              records.length > 1
                  ? _buildYearSelector(records, selectedIndex)
                  : Text(
                      year,
                      style: text.secondary.copyWith(
                        color: cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                        fontFeatures: text.numStat.fontFeatures,
                      ),
                    ),
              if (showGrade)
                AppStatusTag(record.grade, tone: _gradeTone(record.grade)),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text('总分', style: text.meta),
          const SizedBox(height: 2),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      totalMissing ? '--' : record.totalScore,
                      style:
                          (totalMissing
                                  ? text.numStat.copyWith(color: cs.outline)
                                  : text.numStat)
                              .copyWith(fontSize: 38, height: 1.05),
                    ),
                    if (!totalMissing) ...[
                      const SizedBox(width: 4),
                      Text(
                        '分',
                        style: text.secondary.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (gapHint != null)
                Text(
                  gapHint,
                  style: text.meta.copyWith(
                    color: numericTotal != null && numericTotal < 60
                        ? cs.error
                        : cs.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          if (numericTotal != null) ...[
            const SizedBox(height: AppSpacing.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.control),
              child: LinearProgressIndicator(
                value: (numericTotal / 100).clamp(0.0, 1.0),
                minHeight: 7,
                backgroundColor: cs.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation(barColor),
              ),
            ),
          ],
          if (hasPhysique) ...[
            const SizedBox(height: AppSpacing.md),
            Divider(
              height: 1,
              color: cs.outlineVariant.withValues(alpha: 0.35),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.md,
              runSpacing: 4,
              children: [
                if (partitioned.height != null)
                  _PhysiqueStat(
                    label: '身高',
                    value: partitioned.height!.result.isEmpty
                        ? '--'
                        : partitioned.height!.result,
                  ),
                if (partitioned.weight != null)
                  _PhysiqueStat(
                    label: '体重',
                    value: partitioned.weight!.result.isEmpty
                        ? '--'
                        : partitioned.weight!.result,
                  ),
                if (bmi != null)
                  _PhysiqueStat(label: 'BMI', value: bmi.toStringAsFixed(1)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildYearSelector(
    List<PhysicalTestRecord> records,
    int selectedIndex,
  ) {
    return Align(
      alignment: Alignment.centerLeft,
      child: AppDropdown<int>(
        key: const Key('physical_test_year_dropdown'),
        inline: true,
        value: selectedIndex,
        items: [
          for (final (index, record) in records.indexed)
            AppDropdownItem(
              value: index,
              label: record.academicYear.isEmpty ? '学年未知' : record.academicYear,
            ),
        ],
        onChanged: (index) {
          if (index != null) setState(() => _selectedIndex = index);
        },
      ),
    );
  }

  Widget _buildItems(PhysicalTestRecord record) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    if (record.items.isEmpty) {
      return Text(
        '暂无项目数据',
        style: text.body.copyWith(color: cs.onSurfaceVariant),
      );
    }

    final partitioned = _partitionItems(record);
    final entries = partitioned.fitness.isNotEmpty
        ? partitioned.fitness
        : [
            for (final (index, item) in record.items.indexed)
              (index: index, item: item),
          ];
    final sectionTitle = partitioned.fitness.length < record.items.length
        ? '体能项目 · ${entries.length}'
        : '项目明细 · ${entries.length}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                sectionTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.label,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            InkWell(
              borderRadius: AppRadius.chipBorder,
              onTap: () => _switchMode(PhysicalTestPageMode.calculator),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '模拟提分',
                      style: text.secondary.copyWith(
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: cs.primary,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = AppSpacing.sm;
            final singleColumn =
                MediaQuery.textScalerOf(context).scale(14) > 20;
            final cardWidth = singleColumn
                ? constraints.maxWidth
                : (constraints.maxWidth - gap) / 2;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final entry in entries)
                  SizedBox(
                    width: cardWidth,
                    child: _buildItemCard(entry.item, entry.index),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildItemCard(PhysicalTestItem item, int index) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    final name = item.name.isEmpty ? '未命名项目' : item.name;
    final resultMissing = item.result.isEmpty;
    final score = item.score.trim();
    final result = item.result.trim();
    final numericScore = double.tryParse(score);
    final showScore =
        score.isNotEmpty &&
        score != result &&
        (numericScore == null || numericScore != double.tryParse(result));
    final isFail = numericScore != null && numericScore < 60;
    final isExcellent = numericScore != null && numericScore >= 90;
    final accentColor = isFail
        ? cs.error
        : isExcellent
        ? cs.primary
        : cs.onSurfaceVariant;

    return AppCard(
      key: ValueKey('physical_test_item_row_$index'),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.secondary.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (showScore) ...[
                const SizedBox(width: 4),
                Text(
                  '得分 $score',
                  style: text.meta.copyWith(
                    color: accentColor,
                    fontWeight: isFail || isExcellent
                        ? FontWeight.w700
                        : FontWeight.w600,
                    fontFeatures: text.numValue.fontFeatures,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            resultMissing ? '--' : item.result,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style:
                (resultMissing
                        ? text.numValue.copyWith(color: cs.outline)
                        : text.numValue)
                    .copyWith(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          if (numericScore != null) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.control),
              child: LinearProgressIndicator(
                value: (numericScore / 100).clamp(0.0, 1.0),
                minHeight: 4,
                backgroundColor: cs.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation(
                  isFail ? cs.error : cs.primary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSkeleton() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: _maxContentWidth + 2 * AppSpacing.pageMargin,
        ),
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.pageMargin),
          children: const [
            RefreshStatusLine(refreshing: true, loadingLabel: '正在获取体测成绩…'),
            SizedBox(height: AppSpacing.lg),
            SkeletonBox(width: 96, height: 14),
            SizedBox(height: AppSpacing.md),
            SkeletonBox(width: 40, height: 14),
            SizedBox(height: AppSpacing.xs),
            SkeletonBox(width: 140, height: 52, radius: AppRadius.control),
            SizedBox(height: AppSpacing.xl),
            SkeletonBox(width: 120, height: 16),
            SizedBox(height: AppSpacing.sm),
            SkeletonBox(height: 148, radius: AppRadius.card),
          ],
        ),
      ),
    );
  }
}

/// 已知学年格式：`YYYY-YYYY`，可带学期后缀 `-N`。只解析这一种格式，格式不认识
/// 时回退到服务返回的稳定顺序，绝不猜测用户学业状态。
final _academicYearPattern = RegExp(r'(\d{4})-(\d{4})(?:-(\d+))?');

/// 学年可比较键；格式不认识返回 null（调用方回退源顺序）。
int? _academicYearKey(String raw) {
  final match = _academicYearPattern.firstMatch(raw.trim());
  if (match == null) return null;
  final start = int.tryParse(match.group(1)!);
  if (start == null) return null;
  final term = int.tryParse(match.group(3) ?? '1') ?? 1;
  return start * 10 + term.clamp(0, 9);
}

/// 最新学年下标：仅在能解析出已知学年格式的记录里取最大者；全部无法解析时按
/// 服务返回顺序取第一条（服务把当前 / 最新记录放在最前）。
int _latestRecordIndex(List<PhysicalTestRecord> records) {
  var best = 0;
  int? bestKey;
  for (var i = 0; i < records.length; i++) {
    final key = _academicYearKey(records[i].academicYear);
    if (key == null) continue;
    if (bestKey == null || key > bestKey) {
      bestKey = key;
      best = i;
    }
  }
  return bestKey == null ? 0 : best;
}

class _PhysicalTestTitleTabs extends StatelessWidget {
  const _PhysicalTestTitleTabs({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final PhysicalTestPageMode selected;
  final ValueChanged<PhysicalTestPageMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildTab(
            context,
            label: '我的成绩',
            active: selected == PhysicalTestPageMode.scores,
            onTap: () => onChanged(PhysicalTestPageMode.scores),
          ),
          const SizedBox(width: 16),
          _buildTab(
            context,
            label: '成绩计算',
            active: selected == PhysicalTestPageMode.calculator,
            onTap: () => onChanged(PhysicalTestPageMode.calculator),
          ),
        ],
      ),
    );
  }

  Widget _buildTab(
    BuildContext context, {
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return InkWell(
      borderRadius: AppRadius.chipBorder,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 16,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? cs.onSurface : cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 3),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              width: active ? 20 : 0,
              height: 2.5,
              decoration: BoxDecoration(
                color: cs.primary,
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PhysiqueStat extends StatelessWidget {
  const _PhysiqueStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label ', style: text.meta),
        Text(
          value,
          style: text.secondary.copyWith(
            color: cs.onSurface,
            fontWeight: FontWeight.w600,
            fontFeatures: text.numValue.fontFeatures,
          ),
        ),
      ],
    );
  }
}
