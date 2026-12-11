---
name: campushub-device-qa
description: 使用 ADB 驱动已连接的 Android 真机，对 JXU-CampusHub 执行半自动/全自动 D1-D8 验收，结合确定性烟测脚本与 UI 视觉核验并输出验收报告。
---

# JXU-CampusHub Android 真机验收（ADB Agentic QA）

## 目标与分工

1. **先跑硬编码烟测**：始终先运行 `python tools/device_smoke.py --variant <dev|release>`，验证冷启动、桌面组件注册、Wi-Fi 切换、WorkManager 后台引擎（D6）和 `logcat` 零崩溃/零 `MissingPluginException`。
2. **再做 Agentic UI 验收**：通过 ADB 截图与 UI 树遍历，完成脚本无法覆盖的业务与视觉检查（D1/D2/D4/D5/D7/D8）。

## ADB 操作规范（必须遵守）

- **优先读 UI 树再点击**：定位控件优先用 `adb shell uiautomator dump /sdcard/ui.xml && adb shell cat /sdcard/ui.xml` 解析 `bounds` 中心点，再执行 `adb shell input tap <x> <y>`；仅当 WebView 或自定义画布无法导出节点时退回截图视觉定位。
- **步步留痕**：每个验收项前后用 `adb exec-out screencap -p > build/verification/qa_<id>.png` 留存截图，并用 `adb logcat -d -t 200` 核对无 `Unhandled Exception`、`MissingPluginException`、`FATAL EXCEPTION`。
- **防误操作**：严禁在系统设置里卸载应用、清除系统数据、点击第三方支付/转账按钮、修改真实校园卡密码或寝室绑定房间。

## 安全与隐私红线（触发即暂停交还人类）

- **禁止处理凭据**：如果 App 停留在登录页、要求输入学号/密码/验证码，或需要切换 VPN 授权弹窗，**立即停止操作并通知用户手动完成该步**，等用户确认后再继续。
- **禁止泄露 PII**：输出报告与日志摘要时必须脱敏，绝不输出真实学号、姓名、Cookie、CAS Ticket、余额明细原文或原始截图到 git 跟踪目录（所有临时截图仅写 `build/verification/`，该目录已被 `.gitignore` 忽略）。

## 执行剧本（按顺序执行）

### Step 0：硬编码底盘检查（D6 + 基础存活）

- 执行：`python tools/device_smoke.py --variant <dev|release>`
- 若 `logcat_clean` 或 `cold_launch` 为 `FAIL`，立即中止并回报具体报错行。
- 报告 JSON 默认写入 `build/verification/device-smoke.json`（构建目录，不提交）。

### Step 1：核心业务与四态学期核验（D4）

- 回到 App 首页，确认已登录状态（未登录则暂停请用户登录）。
- 依次点击进入并截屏核验：
  1. **课表页**：课程表正常渲染，无无限转圈；进入设置或导出信息页检查当前学期来源是否为「教务系统识别」（而非异常回退）。
  2. **成绩页 / 考试页 / 学业进度**：有真实数据或明确空态，不白屏、不报错弹窗。
  3. **校园卡 / 寝室电费**：正常展示余额/度数，下拉刷新一次确认无报错。

### Step 2：WebView 入口验证（D5）

- 从首页打开任一内置 WebView 入口（如教务网页或办事大厅）。
- 等待 5 秒后截屏：确认页面已渲染内容（非白屏、非错误页、非卡在登录重定向循环），按返回键退回首页，确认无崩溃。

### Step 3：并发刷新与缓存保留（D7 + D8）

- 在首页与校园卡页连续下拉刷新 2 次，立刻切后台（`KEYCODE_HOME`）2 秒再切回前台（`monkey -p <pkg> ...`）。
- 进入通知中心下拉刷新 2 次，核对：同一条公告无重复条目、页面数值不闪回空态、无崩溃。

### Step 4：网络切换与代理复核（D1 + D2）

- 在课表页触发刷新后，立即执行 `adb shell svc wifi disable`，等待 4 秒后恢复 `adb shell svc wifi enable`，截屏核对页面保留旧缓存且不崩溃。
- 若用户要求测 D2（VPN/Fake-IP），提示用户开启手机 VPN 后再在 App 内点一次刷新，观察报错提示是否合理、关闭 VPN 后能否自动恢复。

## 输出格式

验收结束必须输出以下 Markdown 汇总表，状态只允许取 `PASS`、`FAIL`、`BLOCKED_NEED_HUMAN`、`NOT_RUN`（禁止编造未测项）：

| 编号 | 验收项 | 状态 | 关键证据（截图路径 / logcat 结论） |
| --- | --- | --- | --- |
| D1 | Wi-Fi / 蜂窝切换 | ... | ... |
| D2 | VPN / Fake-IP | ... | ... |
| D3 | 302 / 901 恢复 | NOT_RUN（按需实测） | ... |
| D4 | 真实业务 + 学期识别 | ... | ... |
| D5 | WebView 入口 | ... | ... |
| D6 | WorkManager 后台引擎 | ... | 来自 `device_smoke.py` |
| D7 | 校园卡/账单并发刷新 | ... | ... |
| D8 | 公告拉取与去重 | ... | ... |
