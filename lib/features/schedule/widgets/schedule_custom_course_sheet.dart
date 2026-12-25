import 'package:prism_ui/campus.dart';

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/academic/schedule_constants.dart';
import '../../../core/academic/schedule_model.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../../core/theme/app_typography.dart';
import '../../../shared/widgets/app_dropdown.dart';

/// 自定义课程周次频率。
enum CustomCourseWeekParity {
  every('每周'),
  odd('单周'),
  even('双周');

  const CustomCourseWeekParity(this.label);
  final String label;
}

/// 格式化自定义课程的周次表达，确保与 [CourseEntry.isInWeek] 解析一致。
String formatCustomCourseWeekRange({
  required int startWeek,
  required int endWeek,
  CustomCourseWeekParity parity = CustomCourseWeekParity.every,
}) {
  final start = startWeek.clamp(1, scheduleWeekCount);
  final end = endWeek.clamp(start, scheduleWeekCount);
  if (start == end) return '$start周';
  final suffix = switch (parity) {
    CustomCourseWeekParity.every => '',
    CustomCourseWeekParity.odd => '(单)',
    CustomCourseWeekParity.even => '(双)',
  };
  return '$start-$end周$suffix';
}

({int startWeek, int endWeek, CustomCourseWeekParity parity})
parseCustomCourseWeekRange(String weekRange) {
  final parity = weekRange.contains('(单)')
      ? CustomCourseWeekParity.odd
      : (weekRange.contains('(双)')
            ? CustomCourseWeekParity.even
            : CustomCourseWeekParity.every);
  final firstSegment = weekRange.replaceAll('周', '').split(',').first.trim();
  final cleaned = firstSegment.replaceAll(RegExp(r'\([单双]\)'), '').trim();
  final parts = cleaned.split('-');
  final rawStart = int.tryParse(parts.first.trim());
  final rawEnd = int.tryParse(parts.last.trim());
  final start = (rawStart ?? 1).clamp(1, scheduleWeekCount);
  final end = (rawEnd ?? scheduleWeekCount).clamp(start, scheduleWeekCount);
  return (startWeek: start, endWeek: end, parity: parity);
}

/// 添加或编辑自定义课程底部弹层（适配体能课、实践课等未排入教务课表的课程）。
class ScheduleCustomCourseSheet extends StatefulWidget {
  const ScheduleCustomCourseSheet({
    super.key,
    this.existing,
    this.initialWeekday = 1,
    required this.onSave,
    this.onDelete,
  });

  final CourseEntry? existing;
  final int initialWeekday;
  final Future<bool> Function(CourseEntry course) onSave;
  final Future<bool> Function(CourseEntry course)? onDelete;

  @override
  State<ScheduleCustomCourseSheet> createState() =>
      _ScheduleCustomCourseSheetState();
}

class _ScheduleCustomCourseSheetState extends State<ScheduleCustomCourseSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _classroomController;
  late final TextEditingController _teacherController;
  late int _weekday;
  late int _startLesson;
  late int _endLesson;
  late int _startWeek;
  late int _endWeek;
  late CustomCourseWeekParity _parity;
  String? _nameError;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.courseName ?? '');
    _classroomController = TextEditingController(
      text: existing?.classroom ?? '',
    );
    _teacherController = TextEditingController(
      text: existing?.teacherName ?? '',
    );
    _weekday = (existing?.weekday ?? widget.initialWeekday).clamp(1, 7);
    _startLesson = (existing?.startLesson ?? 1).clamp(1, scheduleSlotCount);
    _endLesson = (existing?.endLesson ?? math.min(2, scheduleSlotCount)).clamp(
      _startLesson,
      scheduleSlotCount,
    );
    if (existing != null && existing.weekRange.isNotEmpty) {
      final parsed = parseCustomCourseWeekRange(existing.weekRange);
      _startWeek = parsed.startWeek;
      _endWeek = parsed.endWeek;
      _parity = parsed.parity;
    } else {
      _startWeek = 1;
      _endWeek = 16;
      _parity = CustomCourseWeekParity.every;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _classroomController.dispose();
    _teacherController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = '请输入课程名称');
      return;
    }
    setState(() {
      _nameError = null;
      _busy = true;
    });
    final existing = widget.existing;
    final course = CourseEntry(
      courseName: name,
      teacherName: _teacherController.text.trim(),
      weekday: _weekday,
      startLesson: _startLesson,
      endLesson: _endLesson,
      weekRange: formatCustomCourseWeekRange(
        startWeek: _startWeek,
        endWeek: _endWeek,
        parity: _parity,
      ),
      classroom: _classroomController.text.trim(),
      campus: existing?.campus ?? '',
      typeSymbol: '自',
      customId: (existing != null && existing.customId.isNotEmpty)
          ? existing.customId
          : 'custom_${DateTime.now().microsecondsSinceEpoch}',
    );
    final ok = await widget.onSave(course);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop('saved');
      return;
    }
    setState(() => _busy = false);
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    final onDelete = widget.onDelete;
    if (_busy || existing == null || onDelete == null) return;
    setState(() => _busy = true);
    final ok = await onDelete(existing);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop('deleted');
      return;
    }
    setState(() => _busy = false);
  }

  Widget _buildLabeledField(
    BuildContext context, {
    required String label,
    required Widget child,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(
            left: AppSpacing.xs,
            bottom: AppSpacing.compact,
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        child,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final existing = widget.existing;
    final isEdit = existing != null;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.roomy,
        AppSpacing.sm,
        AppSpacing.roomy,
        AppSpacing.roomy +
            math.max(
              MediaQuery.viewInsetsOf(context).bottom,
              MediaQuery.paddingOf(context).bottom,
            ),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.84,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isEdit ? '编辑自定义课程' : '添加自定义课程',
              style: textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 6),
            Text('用于体能课、实验/实践课或个人日程补充，仅保存在本机课表中', style: context.appText.meta),
            const SizedBox(height: AppSpacing.md),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildLabeledField(
                      context,
                      label: '课程名称',
                      child: CampusTextField(
                        key: const ValueKey('custom-course-name-field'),
                        controller: _nameController,
                        textInputAction: TextInputAction.next,
                        hint: '如：体育实践 / 体能测试',
                        prefixIcon: const Icon(Icons.book_outlined, size: 18),
                        onChanged: (_) {
                          if (_nameError != null) {
                            setState(() => _nameError = null);
                          }
                        },
                      ),
                    ),
                    if (_nameError != null)
                      Padding(
                        padding: const EdgeInsets.only(
                          left: AppSpacing.xs,
                          top: AppSpacing.xs,
                        ),
                        child: Text(
                          _nameError!,
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: AppSpacing.md),
                    AppDropdown<int>(
                      label: '星期',
                      value: _weekday,
                      items: [
                        for (var i = 0; i < scheduleWeekdayLabels.length; i++)
                          AppDropdownItem(
                            value: i + 1,
                            label: '周${scheduleWeekdayLabels[i]}',
                          ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        setState(() => _weekday = value);
                      },
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        Expanded(
                          child: AppDropdown<int>(
                            label: '开始节',
                            value: _startLesson,
                            items: [
                              for (var i = 1; i <= scheduleSlotCount; i++)
                                AppDropdownItem(value: i, label: '第$i节'),
                            ],
                            onChanged: (value) {
                              if (value == null) return;
                              setState(() {
                                _startLesson = value;
                                if (_endLesson < value) _endLesson = value;
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: AppDropdown<int>(
                            label: '结束节',
                            value: _endLesson,
                            items: [
                              for (
                                var i = _startLesson;
                                i <= scheduleSlotCount;
                                i++
                              )
                                AppDropdownItem(value: i, label: '第$i节'),
                            ],
                            onChanged: (value) {
                              if (value == null) return;
                              setState(() => _endLesson = value);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        Expanded(
                          child: AppDropdown<int>(
                            label: '开始周',
                            value: _startWeek,
                            items: [
                              for (var i = 1; i <= scheduleWeekCount; i++)
                                AppDropdownItem(value: i, label: '第$i周'),
                            ],
                            onChanged: (value) {
                              if (value == null) return;
                              setState(() {
                                _startWeek = value;
                                if (_endWeek < value) _endWeek = value;
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: AppDropdown<int>(
                            label: '结束周',
                            value: _endWeek,
                            items: [
                              for (
                                var i = _startWeek;
                                i <= scheduleWeekCount;
                                i++
                              )
                                AppDropdownItem(value: i, label: '第$i周'),
                            ],
                            onChanged: (value) {
                              if (value == null) return;
                              setState(() => _endWeek = value);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _buildLabeledField(
                      context,
                      label: '周次频率',
                      child: SizedBox(
                        width: double.infinity,
                        child:
                            CampusGlassSegmentedControl<CustomCourseWeekParity>(
                              items: {
                                for (final p in CustomCourseWeekParity.values)
                                  p: p.label,
                              },
                              value: _parity,
                              onChanged: (selection) {
                                setState(() => _parity = selection);
                              },
                            ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _buildLabeledField(
                      context,
                      label: '上课地点（可选）',
                      child: CampusTextField(
                        key: const ValueKey('custom-course-room-field'),
                        controller: _classroomController,
                        textInputAction: TextInputAction.next,
                        hint: '如：梁林操场 / 1号楼201',
                        prefixIcon: const Icon(
                          Icons.location_on_outlined,
                          size: 18,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _buildLabeledField(
                      context,
                      label: '任课教师（可选）',
                      child: CampusTextField(
                        key: const ValueKey('custom-course-teacher-field'),
                        controller: _teacherController,
                        hint: '教师姓名',
                        prefixIcon: const Icon(
                          Icons.person_outline_rounded,
                          size: 18,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            if (!isEdit || widget.onDelete == null)
              SizedBox(
                width: double.infinity,
                child: CampusButton(
                  key: const ValueKey('custom-course-save-button'),
                  onPressed: _busy ? null : _save,
                  child: Text(_busy ? '保存中…' : '保存课程'),
                ),
              )
            else
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: CampusButton(
                      key: const ValueKey('custom-course-delete-button'),
                      onPressed: _busy ? null : _delete,
                      variant: CampusButtonVariant.secondary,
                      destructive: true,
                      child: const Text('删除课程'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    flex: 3,
                    child: CampusButton(
                      key: const ValueKey('custom-course-save-button'),
                      onPressed: _busy ? null : _save,
                      child: Text(_busy ? '保存中…' : '保存修改'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
