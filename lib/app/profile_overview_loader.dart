import 'package:flutter/foundation.dart';

import '../core/auth/unified_auth.dart';
import '../core/auth/zhengfang_auth.dart';
import '../core/semester/current_term_resolver.dart';
import '../features/campus_card/campus_card_service.dart';
import '../features/grades/grades_model.dart';
import '../features/grades/grades_service.dart';
import '../features/grades/grades_summary.dart';
import '../features/grades/progress/academic_progress_model.dart';
import '../features/grades/progress/academic_progress_service.dart';
import '../features/my/profile_overview.dart';

/// 从当前内存缓存构建「我的」页只读学习概览（零网络请求）。
ProfileOverview loadProfileOverviewFromCaches() {
  final grades = GradesService.instance.cachedGrades;
  final progress = AcademicProgressService.instance.cachedReport;
  final card = CampusCardService.instance;
  return _buildProfileOverview(
    grades: grades,
    gradesUpdatedAt: GradesService.instance.updatedAt,
    progress: progress,
    progressUpdatedAt: AcademicProgressService.instance.updatedAt,
    cardBalance: card.cachedBalance,
    balanceUpdatedAt: card.lastUpdated,
    termLabel: CurrentTermResolver.instance.knownCurrentTerm?.termLabel,
  );
}

/// 先做一次纯本地磁盘缓存恢复（零网络请求）再构建概览。
Future<ProfileOverview> restoreProfileOverview() async {
  await Future.wait([
    GradesService.instance.restoreCache(),
    AcademicProgressService.instance.restoreCache(),
    CampusCardService.instance.restoreBalance(),
  ]);
  return loadProfileOverviewFromCaches();
}

/// 概览缓存新鲜度阈值：与成绩 / 学业进度的 `refreshWindow`（15 分钟）对齐。
/// 超过阈值即允许进入页面时自动远程刷新一次。
const Duration profileOverviewCacheTtl = Duration(minutes: 15);

/// 是否应自动远程刷新概览：已登录域存在缺失数据，或现有数据已超过 TTL。
///
/// [academicLoggedIn] / [campusLoggedIn] / [now] 默认读取真实会话与当前时间；
/// 显式传入仅为单测提供确定性。未登录任何域时恒为 false（无从刷新）。
bool profileOverviewNeedsRefresh(
  ProfileOverview overview, {
  bool? academicLoggedIn,
  bool? campusLoggedIn,
  DateTime? now,
}) {
  final academic = academicLoggedIn ?? ZhengfangAuth.instance.isLoggedIn;
  final campus = campusLoggedIn ?? UnifiedAuthService.instance.isLoggedIn;
  if (!academic && !campus) return false;

  // 已登录域缺任意关键数据 = 必然需要拉取，不受 TTL 影响。
  final academicMissing =
      academic &&
      (overview.gpa == null ||
          overview.averageScore == null ||
          overview.earnedCredits == null);
  final campusMissing = campus && overview.cardBalance == null;
  if (academicMissing || campusMissing) return true;

  final latest = _latestUpdatedAt(overview);
  if (latest == null) return true;
  return (now ?? DateTime.now()).difference(latest) > profileOverviewCacheTtl;
}

DateTime? _latestUpdatedAt(ProfileOverview overview) {
  final candidates = [
    overview.gradesUpdatedAt,
    overview.progressUpdatedAt,
    overview.balanceUpdatedAt,
  ].whereType<DateTime>();
  if (candidates.isEmpty) return null;
  return candidates.reduce((a, b) => a.isAfter(b) ? a : b);
}

/// 有界、去重的远程刷新：只为当前已登录域拉取，单域失败不影响其他域，且
/// 任何异常都不冒泡（概览是辅助信息，绝不让它打断「我的」页）。
///
/// 完成后重新从内存缓存构建概览返回；失败域若仍无数据则保持 `null`，
/// 由 UI 如实显示 `--` / 空态，绝不补零或按其他字段推算。
Future<ProfileOverview> refreshProfileOverview() async {
  final academic = ZhengfangAuth.instance.isLoggedIn;
  final campus = UnifiedAuthService.instance.isLoggedIn;
  final studentId = ZhengfangAuth.instance.currentStudentId;

  await Future.wait([
    if (academic && studentId != null)
      _silent(() async {
        await GradesService.instance.fetchGrades(studentId, forceRefresh: true);
      }),
    if (academic)
      _silent(() async {
        await AcademicProgressService.instance.fetchReport(forceRefresh: true);
      }),
    if (campus)
      _silent(() async {
        await CampusCardService.instance.fetchBalance(forceRefresh: true);
      }),
  ]);
  return loadProfileOverviewFromCaches();
}

Future<void> _silent(Future<void> Function() action) async {
  try {
    await action();
  } catch (_) {
    // 单域失败（过期 / 未绑定 / 网络）静默吞掉，其他域继续。
  }
}

/// 纯函数构建：便于单测注入任意缓存快照，不触碰任何单例。
@visibleForTesting
ProfileOverview buildProfileOverviewFromParts({
  List<GradeEntry>? grades,
  DateTime? gradesUpdatedAt,
  AcademicProgressReport? progress,
  DateTime? progressUpdatedAt,
  double? cardBalance,
  DateTime? balanceUpdatedAt,
  String? termLabel,
}) => _buildProfileOverview(
  grades: grades,
  gradesUpdatedAt: gradesUpdatedAt,
  progress: progress,
  progressUpdatedAt: progressUpdatedAt,
  cardBalance: cardBalance,
  balanceUpdatedAt: balanceUpdatedAt,
  termLabel: termLabel,
);

ProfileOverview _buildProfileOverview({
  required List<GradeEntry>? grades,
  required DateTime? gradesUpdatedAt,
  required AcademicProgressReport? progress,
  required DateTime? progressUpdatedAt,
  required double? cardBalance,
  required DateTime? balanceUpdatedAt,
  required String? termLabel,
}) {
  GradesSummary? summary;
  if (grades != null && grades.isNotEmpty) {
    summary = computeGradesSummary(grades);
  }

  final credits = _sumLeafCredits(
    progress?.roots ?? const [],
    (node) => node.earnedCredits,
  );
  final required = _sumLeafCredits(
    progress?.roots ?? const [],
    (node) => node.requiredCredits,
  );
  final plan = progress?.summary;

  return ProfileOverview(
    termLabel: _emptyToNull(termLabel),
    gpa: summary != null && summary.credits > 0 ? summary.gpa : null,
    averageScore: summary?.averageScore,
    gradedCredits: summary != null && summary.credits > 0
        ? summary.credits
        : null,
    earnedCredits: credits,
    requiredCredits: required,
    coursesPassed: plan?.planPassed,
    coursesPlanned: plan?.planTotal,
    cardBalance: cardBalance,
    gradesUpdatedAt: summary == null ? null : gradesUpdatedAt,
    progressUpdatedAt: progress == null ? null : progressUpdatedAt,
    balanceUpdatedAt: cardBalance == null ? null : balanceUpdatedAt,
  );
}

double? _sumLeafCredits(
  List<RequirementNode> roots,
  double? Function(RequirementNode node) pick,
) {
  var sum = 0.0;
  var hasValue = false;
  void visit(RequirementNode node) {
    if (node.isLeaf || node.children.isEmpty) {
      final value = pick(node);
      if (value != null) {
        sum += value;
        hasValue = true;
      }
      return;
    }
    for (final child in node.children) {
      visit(child);
    }
  }

  for (final root in roots) {
    visit(root);
  }
  if (hasValue) return sum;

  // 部分专业培养方案只在顶层大类节点挂 requiredCredits/earnedCredits，末节点无学分值。
  var rootSum = 0.0;
  var rootHasValue = false;
  for (final root in roots) {
    final value = pick(root);
    if (value != null) {
      rootSum += value;
      rootHasValue = true;
    }
  }
  return rootHasValue ? rootSum : null;
}

String? _emptyToNull(String? value) {
  final trimmed = value?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}
