import 'package:flutter/foundation.dart';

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
    if (node.isLeaf) {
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
  return hasValue ? sum : null;
}

String? _emptyToNull(String? value) {
  final trimmed = value?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}
