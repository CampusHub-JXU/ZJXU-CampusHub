/// 学校系统夜间维护时段提示工具。
///
/// 学校教务/CAS/一卡通/网关等系统在维护时段可能休眠。
/// 维护时段内请求失败属正常现象，错误文案统一通过 [appendMaintenanceHint]
/// 追加中性提示；白天文案完全不变。时段常量集中在本文件，调整只改这里。
library;

/// 北京时间，当天 23:00 起，次日 06:00 结束（不含）。
const int maintenanceStartHour = 23;
const int maintenanceStartMinute = 0;

const int maintenanceEndHour = 6;
const int maintenanceEndMinute = 0;

/// 追加到错误文案后的维护提示后缀。
const String maintenanceWindowLabel = '23:00–06:00';
const String maintenanceHint = '（学校系统夜间维护 $maintenanceWindowLabel，可明早再试）';

/// 仅用于测试固定当前时间，避免受运行环境时区或夜间维护时段影响。
DateTime Function()? debugMaintenanceNowOverride;

/// 将 [utcOrLocal] 换算为东八区（北京时间）墙钟时间。
DateTime toChinaTime(DateTime utcOrLocal) =>
    utcOrLocal.toUtc().add(const Duration(hours: 8));

/// 返回当前东八区（北京时间）墙钟时间；测试中可通过 [debugMaintenanceNowOverride] 覆写。
DateTime currentChinaTime() =>
    debugMaintenanceNowOverride?.call() ?? toChinaTime(DateTime.now());

/// 判断 [now]（北京时间）是否处于维护时段。
bool isInMaintenanceWindow(DateTime now) {
  final minutes = now.hour * 60 + now.minute;
  const start = maintenanceStartHour * 60 + maintenanceStartMinute;
  const end = maintenanceEndHour * 60 + maintenanceEndMinute;
  // 跨零点窗口：[start, 24:00) ∪ [0:00, end)
  return minutes >= start || minutes < end;
}

/// 若当前处于维护时段，在 [message] 末尾追加 [maintenanceHint]；
/// 否则原样返回。已含提示的文案不重复追加。
///
/// [now] 可注入便于测试，缺省取当前北京时间（[currentChinaTime]）。
String appendMaintenanceHint(String message, {DateTime? now}) {
  final time = now ?? currentChinaTime();
  if (!isInMaintenanceWindow(time)) return message;
  if (message.contains(maintenanceHint)) return message;
  return '$message$maintenanceHint';
}
