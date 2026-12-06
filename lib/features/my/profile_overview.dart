/// 「我的」页的只读学习概览数据模型。
///
/// 数据**全部来自既有缓存**（成绩 / 学业进度 / 一卡通余额），由 `app/`
/// 组合层（`lib/app/profile_overview_loader.dart`）注入纯本地恢复函数，
/// 本模型不依赖其他 feature，也不发起任何校园网请求。
///
/// 每个字段都可缺失，缺失即 `null`，由 UI 显示 `--` 或隐藏该列——绝不补零、
/// 不按其他字段推算。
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
}
