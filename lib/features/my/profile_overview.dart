import 'package:flutter/foundation.dart';

import '../../core/semester/current_term_resolver.dart';
import '../campus_card/campus_card_service.dart';
import '../grades/grades_model.dart';
import '../grades/grades_service.dart';
import '../grades/grades_summary.dart';
import '../grades/progress/academic_progress_model.dart';
import '../grades/progress/academic_progress_service.dart';

/// 「我的」页的只读学习概览。
///
/// 数据**全部来自既有缓存**（成绩 / 学业进度 / 一卡通余额），本类不发起任何
/// 校园网请求：调用方要么用 [ProfileOverview.fromCaches] 读当前内存缓存，
/// 要么用 [ProfileOverview.restore] 先做一次纯本地磁盘恢复（有活跃会话才
/// 读得到，读不到就是 null）再读。
///
/// 每个字段都可缺失，缺失即 `null`，由 UI 显示 `--` 或隐藏该列——绝不补零、
/// 不按其他字段推算。缓存 TTL（成绩 / 学业进度 15 分钟、余额 5 分钟）由持有
/// 该缓存的服务自己判定，本类只呈现服务愿意给出的值。
class ProfileOverview {
  const ProfileOverview({
    this.termLabel,
    this.gpa,
    this.averageScore,
    this.gradedCredits,
    this.earnedCredits,
    this.requiredCredits,
    this.coursesPassed,
    this.coursesPlanned,
    this.cardBalance,
    this.gradesUpdatedAt,
    this.progressUpdatedAt,
    this.balanceUpdatedAt,
  });

  /// 教务认定的当前学期（如「2025-2026 第一学期」）；未知为 null。
  final String? termLabel;

  /// 成绩缓存算出的学分加权 GPA；无可计绩点课程时为 null。
  final double? gpa;

  /// 数值成绩的算术平均；无数值成绩时为 null。
  final double? averageScore;

  /// 参与 GPA 计算的学分和（即已计绩点课程的学分）。
  final double? gradedCredits;

  /// 培养方案末节点已获学分合计；末节点没给学分数时为 null。
  final double? earnedCredits;

  /// 培养方案末节点要求学分合计；末节点没给要求学分数时为 null。
  final double? requiredCredits;

  /// 培养方案「通过 n 门」；服务端未给出时为 null。
  final int? coursesPassed;

  /// 培养方案「计划总课程 n 门」；服务端未给出时为 null。
  final int? coursesPlanned;

  /// 一卡通余额；未同步时为 null。
  final double? cardBalance;

  final DateTime? gradesUpdatedAt;
  final DateTime? progressUpdatedAt;
  final DateTime? balanceUpdatedAt;

  /// 完全没有可展示的业务数据（学期不算）：UI 据此显示空态而不是一排 `--`。
  bool get isEmpty =>
      gpa == null &&
      averageScore == null &&
      earnedCredits == null &&
      cardBalance == null;

  /// 读当前内存缓存构建。不 restore、不联网，登出状态一律得到空概览。
  factory ProfileOverview.fromCaches() {
    final grades = GradesService.instance.cachedGrades;
    final progress = AcademicProgressService.instance.cachedReport;
    final card = CampusCardService.instance;
    return ProfileOverview._build(
      grades: grades,
      gradesUpdatedAt: GradesService.instance.updatedAt,
      progress: progress,
      progressUpdatedAt: AcademicProgressService.instance.updatedAt,
      cardBalance: card.cachedBalance,
      balanceUpdatedAt: card.lastUpdated,
      termLabel: CurrentTermResolver.instance.knownCurrentTerm?.termLabel,
    );
  }

  /// 先做一次纯本地缓存恢复（磁盘读取，**不发网络请求**）再构建概览。
  ///
  /// 三个 restore 各自失败（未登录、无缓存、缓存过期）都只是让对应字段为
  /// null，互不影响。
  static Future<ProfileOverview> restore() async {
    await Future.wait([
      GradesService.instance.restoreCache(),
      AcademicProgressService.instance.restoreCache(),
      CampusCardService.instance.restoreBalance(),
    ]);
    return ProfileOverview.fromCaches();
  }

  /// 纯函数构建：便于单测注入任意缓存快照，不触碰任何单例。
  @visibleForTesting
  factory ProfileOverview.fromParts({
    List<GradeEntry>? grades,
    DateTime? gradesUpdatedAt,
    AcademicProgressReport? progress,
    DateTime? progressUpdatedAt,
    double? cardBalance,
    DateTime? balanceUpdatedAt,
    String? termLabel,
  }) => ProfileOverview._build(
    grades: grades,
    gradesUpdatedAt: gradesUpdatedAt,
    progress: progress,
    progressUpdatedAt: progressUpdatedAt,
    cardBalance: cardBalance,
    balanceUpdatedAt: balanceUpdatedAt,
    termLabel: termLabel,
  );

  factory ProfileOverview._build({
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

  /// 培养方案末节点的学分合计。
  ///
  /// 只累加 `isLeaf` 节点：中间层是类别容器，把它们算进来会重复计数。
  /// 任一末节点没给数值时跳过该节点；所有末节点都没有该数值时返回 null，
  /// 而不是把「没给」当成 0。
  static double? _sumLeafCredits(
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

  static String? _emptyToNull(String? value) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }
}
