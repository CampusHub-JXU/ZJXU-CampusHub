import 'dart:async';
import 'dart:math' as math;

import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/academic/academic_exceptions.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/widgets/network_error_toast.dart';
import '../grades_model.dart';
import '../grades_score_palette.dart';
import '../grades_service.dart';

typedef GradeDetailFetcher = Future<GradeDetailResult> Function(
  GradeEntry grade, {
  bool forceRefresh,
});

/// 课程成绩详情与分项占比底部弹层（展示平时、期中、期末、总评及占比）。
class GradesDetailSheet extends StatefulWidget {
  const GradesDetailSheet({
    super.key,
    required this.grade,
    required this.fetchDetail,
    this.onAuthExpired,
  });

  final GradeEntry grade;
  final GradeDetailFetcher fetchDetail;
  final void Function(Object error)? onAuthExpired;

  @override
  State<GradesDetailSheet> createState() => _GradesDetailSheetState();
}

class _GradesDetailSheetState extends State<GradesDetailSheet> {
  bool _loading = true;
  bool _showMoreInfo = false;
  GradeDetailResult? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool forceRefresh = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.fetchDetail(
        widget.grade,
        forceRefresh: forceRefresh,
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (e is GradesAuthExpiredException && widget.onAuthExpired != null) {
        final route = ModalRoute.of(context);
        if (route == null || !route.isActive) return;
        if (route.isCurrent) {
          Navigator.of(context).pop();
        } else {
          route.navigator!.removeRoute(route);
        }
        widget.onAuthExpired!(e);
        return;
      }
      setState(() {
        _error = '获取分项成绩失败：${_describeError(e)}';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    final grade = widget.grade;
    final scoreColor = gradeScoreColor(cs, gradeBandForEntry(grade));

    final tags = [
      '${grade.credits == null ? '--' : _formatNum(grade.credits!)} 学分',
      if (grade.gpaPoints > 0) '绩点 ${_formatNum(grade.gpaPoints)}',
      if (grade.assessmentMethod.isNotEmpty) grade.assessmentMethod,
      if (grade.examType.isNotEmpty) grade.examType,
      if (grade.courseRequirement.isNotEmpty) grade.courseRequirement,
      if (grade.academicYear.isNotEmpty && grade.semester.isNotEmpty)
        '${grade.academicYear} ${grade.semester}',
    ];
    final primaryInfoRows = <(String, String)>[
      if (grade.courseCode.isNotEmpty) ('课程代码', grade.courseCode),
      if (grade.remark.isNotEmpty) ('备注', grade.remark),
      if (grade.yibanRank.isNotEmpty) ('班排名', grade.yibanRank),
      if (grade.yibanRank.isNotEmpty) ('排名来源', '易班「我的成绩」'),
    ];
    final secondaryInfoRows = <(String, String)>[
      if (grade.courseCategory.isNotEmpty &&
          grade.courseCategory != grade.courseRequirement)
        ('课程类别', grade.courseCategory),
      if (grade.teachingClassName.isNotEmpty) ('教学班', grade.teachingClassName),
      if (grade.courseMark.isNotEmpty) ('课程标记', grade.courseMark),
    ];
    final visibleInfoRows = [
      ...primaryInfoRows,
      if (_showMoreInfo) ...secondaryInfoRows,
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.roomy,
        AppSpacing.sm,
        AppSpacing.roomy,
        AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.max(320, MediaQuery.sizeOf(context).height * 0.78),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          grade.courseName,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                              ),
                        ),
                        if (grade.teacherName.isNotEmpty ||
                            grade.collegeName.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            [
                              if (grade.teacherName.isNotEmpty)
                                grade.teacherName,
                              if (grade.collegeName.isNotEmpty)
                                grade.collegeName,
                            ].join('  '),
                            style: text.meta,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        grade.grade.isEmpty ? '--' : grade.grade,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              color: scoreColor,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                      if (grade.percentageScore.isNotEmpty &&
                          grade.percentageScore != grade.grade)
                        Text('折合 ${grade.percentageScore}', style: text.meta),
                    ],
                  ),
                ],
              ),
              if (tags.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.md,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final tag in tags) Text(tag, style: text.meta),
                  ],
                ),
              ],
              if (visibleInfoRows.isNotEmpty ||
                  secondaryInfoRows.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                CampusCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.xs,
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < visibleInfoRows.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        _buildInfoRow(visibleInfoRows[i]),
                      ],
                      if (secondaryInfoRows.isNotEmpty) ...[
                        if (visibleInfoRows.isNotEmpty)
                          const Divider(height: 1),
                        InkWell(
                          key: const Key('grades_detail_more_info'),
                          borderRadius: BorderRadius.circular(
                            AppRadius.control,
                          ),
                          onTap: () =>
                              setState(() => _showMoreInfo = !_showMoreInfo),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppSpacing.sm,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _showMoreInfo ? '收起' : '更多',
                                    style: text.meta,
                                  ),
                                ),
                                Icon(
                                  _showMoreInfo
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  size: 20,
                                  color: cs.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              Text(
                '成绩构成与占比',
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppSpacing.sm),
              _buildBreakdownBody(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInfoRow((String, String) row) {
    final text = context.appText;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 112, child: Text(row.$1, style: text.meta)),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(row.$2, style: text.body)),
        ],
      ),
    );
  }

  Widget _buildBreakdownBody(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
        child: Row(
          children: [
            SizedBox(width: 18, height: 18, child: CampusSpinner()),
            SizedBox(width: AppSpacing.md),
            Text('正在查询分项成绩…'),
          ],
        ),
      );
    }
    if (_error != null) {
      return CampusCard(
        padding: const EdgeInsets.all(AppSpacing.md),
        accentBarColor: cs.error,
        child: Row(
          children: [
            Expanded(
              child: Text(
                _error!,
                style: text.secondary.copyWith(color: cs.error),
              ),
            ),
            CampusButton(
              variant: CampusButtonVariant.ghost,
              onPressed: () => _load(forceRefresh: true),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }

    final result = _result;
    final items = result?.items ?? const <GradeBreakdownItem>[];
    if (items.isEmpty) {
      return SizedBox(
        width: double.infinity,
        child: CampusCard(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Text(
            result?.unavailableReason ?? '暂无分项成绩数据',
            style: text.meta,
          ),
        ),
      );
    }

    final weighted = items
        .where((item) => (item.weightFraction ?? 0) > 0)
        .toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (weighted.isNotEmpty) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: SizedBox(
              height: 8,
              child: Row(
                children: [
                  for (var i = 0; i < weighted.length; i++)
                    Expanded(
                      flex: ((weighted[i].weightFraction ?? 0) * 1000)
                          .round()
                          .clamp(1, 1000),
                      child: Container(
                        margin: EdgeInsets.only(left: i == 0 ? 0 : 2),
                        color: cs.primary.withValues(
                          alpha: (1.0 - i * 0.25).clamp(0.25, 1.0),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        CampusCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          items[i].name,
                          style: items[i].isTotal
                              ? text.rowTitle.copyWith(color: cs.primary)
                              : text.rowTitle,
                        ),
                      ),
                      if (items[i].weight.isNotEmpty) ...[
                        Text(
                          items[i].weight,
                          style: text.meta.copyWith(
                            color: cs.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                      ],
                      ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 44),
                        child: Text(
                          items[i].score,
                          textAlign: TextAlign.right,
                          style: text.rowValue.copyWith(
                            color: items[i].isTotal ? cs.primary : cs.onSurface,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 业务异常用它自己的中文 message；其余（Dio / 路由失败等）走统一网络
  /// 异常文案映射，避免把 `DioException [...]` 原样抛给用户。
  static String _describeError(Object error) {
    if (error is AcademicRequestException) return error.message;
    return NetworkErrorToast.resolveMessage(NetworkErrorToast.classify(error));
  }

  static String _formatNum(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
}
