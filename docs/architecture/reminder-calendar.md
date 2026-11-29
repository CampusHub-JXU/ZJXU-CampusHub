# 本地通知与日历解耦

对应 Issue #20。Draft 设计与迁移检查清单，尚未完成全部实现。

## 决策
系统日历保留为可选导出；课前提醒采用系统调度的本地通知原型。以已确认课表投影生成稳定 occurrence ID 和提醒时间，原生 AlarmManager + 显式 BroadcastReceiver 仅从本地数据发通知，不启动 Flutter engine、不实时登录学校、不发网络请求。

## 实现方向
- 复用现有 CalendarEventProjector 的业务时间规则与默认提前量设置，生成未来有限窗口内的提醒，按稳定 ID 进行增删改。单独的课前提醒通知渠道。
- 检查 POST_NOTIFICATIONS 与 canScheduleExactAlarms；精确闹钟权限拒绝时选择明确的非精确降级，告知用户可能延迟。仅对用户要求准点的提醒使用精确闹钟；网络同步仍由 WorkManager 调度。
- 开机、应用升级、时区/时间变化后重建提醒；课表变化、关闭提醒、退出/切换账号时按明确策略撤销旧提醒。普通进程回收不依赖驻留进程；强行停止及 OEM 限制不保证必达。
- 日历导出与 App 提醒单独开关；默认仅一个提醒来源，明确避免重复通知。迁移不得误删用户的非 CampusHub 日历事件，既有账本与清理保护在迁移期间保留。
- 原型完成前不移除现有日历提醒。

## Android 官方资料
- https://developer.android.com/develop/background-work/services/alarms
- https://developer.android.com/training/monitoring-device-state/doze-standby
- https://developer.android.com/identity/providers/calendar-provider

## 验证
Android 真机普通进程回收、Doze、重启、调课、权限拒绝、关闭提醒及双提醒；强停与 OEM 省电策略单独记录。
