# 桌面组件后台刷新验收（2026-10-16）

## 实现范围

`campusWidgetRefresh`：3 小时、联网约束、首次延迟 3 小时，恢复两域身份与本地缓存，刷新课表、考试和教务处通知，构建并推送 v2 快照。校园卡 / 电费在本任务只读缓存。电费 / 通知 / 第二课堂既有后台任务结束后只读缓存补推，补推失败不改变原业务返回值。

后台快照走无 Activity 的本地 FlutterPlugin `campus_widget_store`，提交同一原生 SharedPreferences 后显式广播不导出的刷新 receiver。推送失败不会记录成功。前台活跃时零恢复、零网络、零推送；在途登录按门复查取消；owner/epoch 改变则拒绝后续登录与快照推送。

## 本机验证

- `dart analyze lib packages/campus_widget_store test`：无问题。
- 全量 `flutter test`：3074 项通过、104 项跳过；一个文件因 Windows socket 资源不足（errno 10055）未启动。该文件 `test/shared/widgets/glass_dialog_route_test.dart` 单独重跑，4 项全部通过。
- 最终受影响回归 52 项全部通过，覆盖状态持久化、损坏读取、旧记录防覆盖、注册失败隔离、前台让位、离线缓存推送、部分失败、插件失败、业务失败仍补推、后台 receipt 绑定、账号/epoch 漂移、OCR 迟到取消及设置页记录显示。结构测试随全量通过。
- `flutter build apk --debug --target lib/main.dart` 成功。

## 模拟器路径

使用 `pwsh -File tools/emulator_zh.ps1`，adb 确认 `emulator-5554` 的 AVD 为 `jxu_test`（API 35，x86_64）。正常入口包 `adb -s emulator-5554 install -r -t build/app/outputs/flutter-apk/app-debug.apk` 保数据覆盖安装，不跑设备集成测试、不卸载。

1. 启动正常 App；WorkManager 原生 WorkSpec 的 `campusWidgetRefresh` 为 interval=10800000ms、initialDelay=10800000ms；JobScheduler 有联网约束。
2. 为提前测试，仅将此唯一任务 WorkSpec 的 `last_enqueue_time` 调到 4 小时前，再按其 SystemIdInfo 指向的 job id 执行 `cmd jobscheduler run -f -n androidx.work.systemjobscheduler <dev-package> <job-id>`。直接强制 JobScheduler 仍会被 WorkManager 自身的未到期判断跳过，所以需要调整这一项时间；没有等满 3 小时。其它任务、账号、Cookie、缓存和权限保持原样。
3. App 前台执行：持久记录 `lastOutcome=skippedForeground`，不更新 lastSuccessAt。设置页实测显示「前台已在刷新」。
4. 按 Home，确认门文件的前台心跳已移除，再执行同一任务：最终包 15:04:40 开始，15:04:44 记录 `桌面组件后台刷新: ok`，原生 Worker SUCCESS。JSON 的 lastAttemptAt / lastSuccessAt 均为该轮开始时间。
5. 原生 `campus_widget` 已有 v2 快照：7 天、9 节课程、theme 字段，时间在后台轮次更新；后台未发生 MissingPluginException。回到设置 → 桌面组件与后台，截图显示「上次后台刷新 · 1 分钟前 · 成功」，三种已放置组件数量保留。返回前台后身份保持已登录，业务缓存重读。

本地详细日志 / 截图在工作区 `output/background-full-test.log`、`output/background-final-affected.log`、`output/widget-background-settings-success.png`，不提交含用户业务数据的运行文件。

## 验收边界

以上证明正常已有会话下的后台刷新、插件落盘与设置页结果、前台让位。未在设备上人为使 CAS / 正方会话过期重登；相关登录与取消规则由 fake transport / OCR 回归覆盖。未等满 3 小时验证自然周期触发；真机/OEM 省电、WebVPN 过期恢复、长期竞争与进程死亡边界仍需后续验收。后台 CookieJar 竞争被收窄，未宣称消除。
