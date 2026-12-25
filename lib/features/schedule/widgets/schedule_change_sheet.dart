import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/academic/schedule_change_rule.dart';
import '../../../core/academic/schedule_constants.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/widgets/app_feedback.dart';
import '../../../shared/widgets/preferred_campus_scope.dart';

/// 纯展示层判定「只换教室」：调课且原/新时段相同（或缺一方），
/// 新教室非空且与原教室不同。
bool isRoomOnlyChange(CourseChangeRule rule) {
  if (rule.type != CourseChangeType.reschedule) return false;
  final newRoom = (rule.classroom ?? '').trim();
  if (newRoom.isEmpty) return false;
  if (newRoom == (rule.originalClassroom ?? '').trim()) return false;
  final original = rule.originalLesson;
  final target = rule.targetLesson;
  if (original == null || target == null) return true;
  return _sameSlot(original, target);
}

bool _sameSlot(CourseLessonSlot a, CourseLessonSlot b) =>
    a.week == b.week &&
    a.weekday == b.weekday &&
    a.startLesson == b.startLesson &&
    a.endLesson == b.endLesson;

/// 右滑只确认本机提醒，不变更教务课表或删除原文。
class ScheduleChangeSheet extends StatefulWidget {
  const ScheduleChangeSheet({
    super.key,
    this.notices = const [],
    this.isUnread,
    this.onAcknowledge,
    this.onAcknowledgeAll,
    this.changeRules = const [],
    required this.displayWeek,
    required this.scrollController,
    this.currentWeek,
  });

  final List<CourseChangeNotice> notices;
  final bool Function(CourseChangeNotice)? isUnread;
  final Future<void> Function(CourseChangeNotice)? onAcknowledge;
  final Future<void> Function(Iterable<CourseChangeNotice>)? onAcknowledgeAll;
  final List<CourseChangeRule> changeRules;
  final int displayWeek;
  final ScrollController scrollController;

  /// 实际当前教学周；非空时头部显示「本周 · 第 N 周」，并在时段中省略本周周次。
  final int? currentWeek;

  @override
  State<ScheduleChangeSheet> createState() => _ScheduleChangeSheetState();
}

class _ScheduleChangeSheetState extends State<ScheduleChangeSheet> {
  bool _acknowledgingAll = false;

  List<CourseChangeNotice> get _effectiveNotices {
    if (widget.notices.isNotEmpty) return widget.notices;
    return widget.changeRules
        .map(
          (rule) => CourseChangeNotice(
            rule: rule,
            status: CourseChangeNoticeStatus.unapplied,
          ),
        )
        .toList();
  }

  Future<void> _acknowledge(CourseChangeNotice notice) async {
    try {
      await widget.onAcknowledge?.call(notice);
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) AppFeedback.toast(context, '保存失败，请重试');
    }
  }

  Future<void> _acknowledgeAll(List<CourseChangeNotice> unreadNotices) async {
    if (_acknowledgingAll || unreadNotices.isEmpty) return;
    setState(() => _acknowledgingAll = true);
    try {
      if (widget.onAcknowledgeAll != null) {
        await widget.onAcknowledgeAll!(unreadNotices);
      } else if (widget.onAcknowledge != null) {
        for (final notice in unreadNotices) {
          await widget.onAcknowledge!(notice);
        }
      }
    } catch (_) {
      if (mounted) AppFeedback.toast(context, '保存失败，请重试');
    } finally {
      if (mounted) setState(() => _acknowledgingAll = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final notices = _effectiveNotices.toList()
      ..sort((a, b) => _compareRuleOrder(a.rule, b.rule));
    final currentWeek = widget.currentWeek;
    final headerTrailing = currentWeek != null
        ? '本周（第 $currentWeek 周）'
        : '共 ${notices.length} 条';
    final canAcknowledge =
        widget.onAcknowledgeAll != null || widget.onAcknowledge != null;
    final unreadNotices = canAcknowledge
        ? notices.where((n) => widget.isUnread?.call(n) ?? false).toList()
        : const <CourseChangeNotice>[];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.roomy,
            vertical: AppSpacing.md,
          ),
          child: unreadNotices.isNotEmpty
              ? Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '调课提醒',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 2),
                          Text(headerTrailing, style: context.appText.secondary),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    CampusButton(
                      onPressed: _acknowledgingAll
                          ? null
                          : () => _acknowledgeAll(unreadNotices),
                      variant: CampusButtonVariant.ghost,
                      child: const Text('全部已读'),
                    ),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Text(
                        '调课提醒',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    Text(headerTrailing, style: context.appText.secondary),
                  ],
                ),
        ),
        Expanded(
          child: ListView.separated(
            controller: widget.scrollController,
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.xl,
            ),
            physics: const ClampingScrollPhysics(),
            itemCount: notices.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, index) => _buildRow(context, notices[index]),
          ),
        ),
      ],
    );
  }

  int _compareRuleOrder(CourseChangeRule left, CourseChangeRule right) {
    final leftWeek = _ruleWeek(left);
    final rightWeek = _ruleWeek(right);
    final leftDistance = (leftWeek - widget.displayWeek).abs();
    final rightDistance = (rightWeek - widget.displayWeek).abs();
    if (leftDistance != rightDistance) {
      return leftDistance.compareTo(rightDistance);
    }
    if (leftWeek != rightWeek) {
      return leftWeek.compareTo(rightWeek);
    }

    final leftDay = _ruleWeekday(left);
    final rightDay = _ruleWeekday(right);
    if (leftDay != rightDay) {
      return leftDay.compareTo(rightDay);
    }

    return _ruleStartLesson(left).compareTo(_ruleStartLesson(right));
  }

  int _ruleWeek(CourseChangeRule rule) {
    return rule.targetLesson?.week ?? rule.originalLesson?.week ?? 99;
  }

  int _ruleWeekday(CourseChangeRule rule) {
    return rule.targetLesson?.weekday ?? rule.originalLesson?.weekday ?? 99;
  }

  int _ruleStartLesson(CourseChangeRule rule) {
    return rule.targetLesson?.startLesson ??
        rule.originalLesson?.startLesson ??
        99;
  }

  Widget _buildRow(BuildContext context, CourseChangeNotice notice) {
    final unread = widget.isUnread?.call(notice) ?? false;
    final card = _buildNoticeCard(context, notice, unread);
    if (!unread || widget.onAcknowledge == null) return card;
    return Semantics(
      label: '未读调课提醒',
      customSemanticsActions: {
        const CustomSemanticsAction(label: '标为已读'): () => _acknowledge(notice),
      },
      child: Dismissible(
        key: ObjectKey(notice.rule),
        direction: DismissDirection.startToEnd,
        background: Align(
          alignment: Alignment.centerLeft,
          child: Icon(
            Icons.done_rounded,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        confirmDismiss: (_) async {
          await _acknowledge(notice);
          return false;
        },
        child: card,
      ),
    );
  }

  Widget _buildNoticeCard(
    BuildContext context,
    CourseChangeNotice notice,
    bool unread,
  ) {
    final rule = notice.rule;
    final pending = notice.isUnapplied;
    final roomOnly = isRoomOnlyChange(rule);

    final typeLabel = roomOnly
        ? '换教室'
        : switch (rule.type) {
            CourseChangeType.reschedule => '调课',
            CourseChangeType.cancel => '停课',
            CourseChangeType.makeup => '补课',
          };
    final courseName = (rule.courseName ?? '').trim();
    final teacher = (rule.teacherName ?? '').trim();
    final weekText = _formatNoticeWeek(notice);
    final rawMessage = (notice.rawMessage ?? '').trim();

    return CampusCard(
      // 保持每条原文的展开状态。
      key: ObjectKey(notice),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.lg,
      ),

      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (unread) ...[
                const Badge(smallSize: 8, key: ValueKey('change-unread')),
                const SizedBox(width: AppSpacing.sm),
              ],
              Text(
                typeLabel,
                style: context.appText.meta.copyWith(
                  color: pending
                      ? Theme.of(context).colorScheme.tertiary
                      : Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  courseName.isEmpty ? '课程调整' : courseName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (teacher.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(teacher, style: context.appText.meta),
              ],
            ],
          ),
          const SizedBox(height: 10),
          ..._buildChangeBody(context, rule, weekText, roomOnly: roomOnly),
          if (pending) ...[
            const SizedBox(height: 6),
            Text(
              rule.termContext == null ? '学期未标注' : '课表未显示',
              style: context.appText.meta,
            ),
          ],
          if (rawMessage.isNotEmpty) _RawMessageToggle(message: rawMessage),
        ],
      ),
    );
  }

  List<Widget> _buildChangeBody(
    BuildContext context,
    CourseChangeRule rule,
    String weekText, {
    required bool roomOnly,
  }) {
    final cs = Theme.of(context).colorScheme;
    final base = Theme.of(context).textTheme.bodyMedium!
        .copyWith(height: 1.35, color: cs.onSurface);
    final struck = base.copyWith(
      color: cs.outline,
      decoration: TextDecoration.lineThrough,
      decorationColor: cs.outline,
    );
    final original = rule.originalLesson;
    final target = rule.targetLesson;
    final oldRoom = PreferredCampusScope.location(
      context,
      rule.originalClassroom ?? '',
    );
    final newRoom = PreferredCampusScope.location(
      context,
      rule.classroom ?? '',
    );

    if (roomOnly) {
      final slot = _formatSlot(target ?? original, weekText);
      return [
        Text.rich(
          TextSpan(
            style: base,
            children: [
              TextSpan(text: '$slot  '),
              if (oldRoom.isNotEmpty) ...[
                TextSpan(text: oldRoom, style: struck),
                const TextSpan(text: ' → '),
              ] else
                const TextSpan(text: '改到 '),
              TextSpan(
                text: newRoom,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ];
    }

    if (rule.type == CourseChangeType.cancel) {
      return [
        Text.rich(
          TextSpan(
            style: base,
            children: [
              TextSpan(
                text: _joinSlotRoom(_formatSlot(original, weekText), oldRoom),
                style: struck,
              ),
              const TextSpan(text: '  '),
              TextSpan(
                text: '停课',
                style: TextStyle(color: cs.error, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ];
    }

    final showOriginal =
        original != null || rule.type == CourseChangeType.reschedule;
    return [
      if (showOriginal)
        _ChangeLine(
          label: '原',
          labelStyle: context.appText.tag.copyWith(
            fontWeight: FontWeight.w400,
            color: cs.onSurfaceVariant,
          ),
          text: _joinSlotRoom(_formatSlot(original, weekText), oldRoom),
          textStyle: struck,
        ),
      if (showOriginal) const SizedBox(height: 4),
      _ChangeLine(
        label: rule.type == CourseChangeType.makeup ? '补' : '改',
        labelStyle: context.appText.tag.copyWith(color: cs.primary),
        text: _joinSlotRoom(
          _formatSlot(target, weekText),
          newRoom.isNotEmpty ? newRoom : oldRoom,
        ),
        textStyle: base.copyWith(fontWeight: FontWeight.w600),
      ),
    ];
  }

  static String _joinSlotRoom(String slot, String room) =>
      room.isEmpty ? slot : '$slot $room';

  /// 通知覆盖的周次文本（多周合并为「第1-16周」）。
  String _formatNoticeWeek(CourseChangeNotice notice) {
    final raw = notice.rawMessage ?? '';
    final match = RegExp(r'第\s*([0-9\s,~\-周]+?)\s*周').firstMatch(raw);
    if (match != null) {
      final captured = match.group(1)!.replaceAll('周', '').trim();
      if (captured.isNotEmpty) {
        return '第$captured周';
      }
    }
    final range = notice.effectiveCourse?.weekRange.trim() ?? '';
    if (range.isNotEmpty) {
      return range.startsWith('第') ? range : '第$range';
    }
    final week =
        notice.rule.targetLesson?.week ?? notice.rule.originalLesson?.week;
    if (week != null) return '第$week周';
    return '';
  }

  /// 「周X a–b 节」；非本周（或未知当前周）时前缀周次「第N周 周X a–b 节」。
  String _formatSlot(CourseLessonSlot? slot, String weekText) {
    if (slot == null) return '时间未定';
    final lessonRange = slot.startLesson == slot.endLesson
        ? '${slot.startLesson}'
        : '${slot.startLesson}–${slot.endLesson}';
    final weekday = slot.weekday >= 1 && slot.weekday <= 7
        ? scheduleWeekdayLabels[slot.weekday - 1]
        : '?';
    final text = '周$weekday $lessonRange 节';
    final week = weekText.isNotEmpty ? weekText : '第${slot.week}周';
    final currentWeek = widget.currentWeek;
    if (currentWeek != null && week == '第$currentWeek周') return text;
    return '$week $text';
  }
}

class _ChangeLine extends StatelessWidget {
  const _ChangeLine({
    required this.label,
    required this.labelStyle,
    required this.text,
    required this.textStyle,
  });

  final String label;
  final TextStyle labelStyle;
  final String text;
  final TextStyle textStyle;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        SizedBox(width: 22, child: Text(label, style: labelStyle)),
        Expanded(child: Text(text, style: textStyle)),
      ],
    );
  }
}

/// 「查看原文」折叠区，默认收起。
class _RawMessageToggle extends StatefulWidget {
  const _RawMessageToggle({required this.message});

  final String message;

  @override
  State<_RawMessageToggle> createState() => _RawMessageToggleState();
}

class _RawMessageToggleState extends State<_RawMessageToggle> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          borderRadius: BorderRadius.circular(AppRadius.control),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _expanded ? '收起原文' : '查看原文',
                  style: context.appText.meta.copyWith(
                    fontWeight: FontWeight.w500,
                    color: cs.primary,
                  ),
                ),
                Icon(
                  _expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 18,
                  color: cs.primary,
                ),
              ],
            ),
          ),
        ),
        if (_expanded)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: AppSpacing.xs),
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            child: Text(
              widget.message,
              style: context.appText.meta.copyWith(height: 1.4),
            ),
          ),
      ],
    );
  }
}
