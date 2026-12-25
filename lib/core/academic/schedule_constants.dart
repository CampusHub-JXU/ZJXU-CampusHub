const scheduleWeekdayLabels = ['一', '二', '三', '四', '五', '六', '日'];
const scheduleWeekCount = 20;
const scheduleSlotCount = 13;

/// 节次列宽度（设计系统 v2 · `O1`）。
///
/// `385dp` 视口扣掉 `32dp` 页面留白后剩 `353dp`；节次列从 `48dp` 收窄到
/// `30dp`，7 个日列各得 `46.1dp`，扣掉卡片与内边距后仍有 `~36dp` 文字
/// 宽度——`11sp` 刚好排下 3 个汉字，这正是 `O1` 微字阶成立的前提。
/// 再宽（48dp）就只能排 2 个汉字，课名与教室号必然截断。
const scheduleGridSlotColumnWidth = 30.0;

/// 单节课的行高（纵向时间轴刻度）。
///
/// 48dp 会把两行字的课程名、教室、教师挤成一团甚至截断；68dp 又会在
/// 卡片里留下大片空白。64dp 配合单元格「内容自顶向下铺满、教室按剩余
/// 高度自动换行」的排版：13 节共 832dp（比 68dp 刻度短 52dp），2 节
/// 课程 128dp 可完整放下课名 + 4~5 行教室 + 教师，1 小时考试 88dp 可
/// 放下「考试」徽标 + 完整课名 + 时间 + 考场；仍超出屏幕时由底部
/// 「下方还有考试 / 课程，向下滑动查看」提示胶囊兜底。
const scheduleGridSlotHeight = 64.0;

/// 纵向时间轴缩放（每节课行高）可调范围：4dp 一档，默认标准 64dp。
///
/// 右上角「时间轴缩放」入口读写并持久化该值；紧凑档可在一屏塞下更多节次，
/// 宽松档让文字空间更充裕。考试块位置按同一比例等比缩放，始终贴合时间轴。
const double scheduleAxisHeightMin = 52.0;
const double scheduleAxisHeightMax = 88.0;
const double scheduleAxisHeightStep = 4.0;
const double scheduleAxisHeightDefault = scheduleGridSlotHeight;

double clampScheduleAxisHeight(double? value) {
  final raw = value != null && value.isFinite
      ? value
      : scheduleAxisHeightDefault;
  final clamped = raw.clamp(scheduleAxisHeightMin, scheduleAxisHeightMax);
  final snapped =
      (clamped / scheduleAxisHeightStep).round() * scheduleAxisHeightStep;
  return snapped.clamp(scheduleAxisHeightMin, scheduleAxisHeightMax).toDouble();
}

String scheduleAxisHeightDensityLabel(double height) {
  if (height <= 56) return '紧凑';
  if (height >= 76) return '宽松';
  return '标准';
}

const scheduleUnknownText = '待定';
const scheduleUnknownTimeText = '??';
const scheduleInactiveWeekTag = '非本周';
const scheduleTermLabelPrefix = '第';
const scheduleWeekLabelSuffix = '周';
const scheduleCurrentWeekLabel = '本周';
const scheduleNonCurrentWeekLabel = '非本周';
const scheduleNotStartedLabel = '未开学';
const scheduleSlotTimes = [
  ['08:00', '08:40'],
  ['08:45', '09:25'],
  ['09:45', '10:25'],
  ['10:30', '11:10'],
  ['11:15', '11:55'],
  ['13:30', '14:10'],
  ['14:15', '14:55'],
  ['15:15', '15:55'],
  ['16:00', '16:40'],
  ['16:45', '17:25'],
  ['18:30', '19:10'],
  ['19:15', '19:55'],
  ['20:00', '20:40'],
];

const scheduleCourseTypeLabels = {
  '★': '实践',
  '◆': '理论',
  '□': '线上',
  '●': '上机',
  '◇': '实验',
};

String scheduleCourseTypeLabel(String typeSymbol) {
  return scheduleCourseTypeLabels[typeSymbol] ?? '未知类型';
}
