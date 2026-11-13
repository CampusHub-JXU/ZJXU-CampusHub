# 截图索引（screenshots/）

## 采集条件（对全部 63 张生效）

| 项 | 值 |
|---|---|
| 设备 | Redmi `2510DRK44C`（product `annibale`），adb 序号 `8d0d9702` |
| 系统 | Android 17（SDK 37） |
| 分辨率 | 1156 × 2510 px @ density 480（3.0x）= **385.3 × 836.7 dp** |
| 字体缩放 | 1.0（系统默认，未改） |
| 应用 | `edu.zjxu.jxucampushub.dev`（debug 构建，`.dev` 后缀，与生产包并存） |
| 版本 | 0.11.9+55 |
| 账号 | 真实学生账号，统一认证 + 教务系统均已登录 |
| 采集时间 | 2026-11-09 22:04 – 22:47 |
| 系统 UI | 状态栏与手势条是**系统绘制**，不属于 App；截图中左侧浅灰胶囊是 Android 手势提示条，不是装饰元素 |

## 采集方式

三种，按可靠性排序：

1. **深链投递**（主流）：`adb shell am start -a android.intent.action.VIEW -d "jxucampushub://action/<id>" -p edu.zjxu.jxucampushub.dev`。
   投递给**运行中的实例**，不重启进程，因此不会触发冷启动 SnackBar。
2. **点击驱动**：`adb shell input tap x y`，用于深链不可达的页面（我的借阅、课程详情 sheet、学业进度分段）。
3. **滚动**：`adb shell input swipe`，用于首页长页与功能区三段。

统一使用 `tools/design_baseline/capture.ps1`（`adb exec-out screencap -p` → 落盘）。
`tools/design_baseline/batch.ps1` 按清单批量执行「等待 → 深链/点击 → 截图」。

> **未使用**任何会卸载或清空数据的命令（`flutter test`、`flutter drive`、`adb uninstall`、`pm clear`）。
> 全部截图来自安装升级（`adb install -r -t`）后的既有登录态与既有本地数据。

## 目录

- `light/` —— 浅色模式，35 张，主基线
- `dark/` —— 深色模式，23 张，对照用
- `current/` —— 实时态补充，5 张（含配置完成态与有数据态，见下）

---

## light/（35）

| 文件 | 页面 | 状态 |
|---|---|---|
| `00-launch-state.png` | 首页 `/` | 冷启动首帧（含 `lib/app/app.dart:119` 的系统代理提示 SnackBar，这是**冷启动特有**，非常态） |
| `01-my-tab.png` | 我的 `/my` | 正常，两账号均「已登录」 |
| `02-schedule.png` | 课表 `/schedule` | 正常，有课数据，第 11 周 |
| `02b-schedule-course-sheet.png` | 课表 · 课程详情 | 底部玻璃 sheet 展开 |
| `03-home-scroll-1.png` | 首页（滚动） | 功能区顶部对齐视口顶部，dock「功能」被 ScrollSpy 置为选中 |
| `04-home-scroll-2.png` | 首页（滚动） | 功能区中段（学习教务 + 校园生活） |
| `05-home-scroll-3.png` | 首页（滚动） | 功能区底部 |
| `06-home-notices.png` | 首页 · 校园公告 | 有数据 |
| `07-home-notices-2.png` | 首页 · 校园公告 | 有数据（第二条） |
| `10-grades.png` | 成绩 `/grades` | 「课程成绩」分段，有数据，14 门 |
| `11-exam.png` | 考试 `/exam` | **空态**（无考试安排） |
| `12-campus-card.png` | 校园卡 `/campus-card` | 正常，余额 10.90 |
| `13-campus-card-payment.png` | 校园卡 · 付款码 | 二维码已加载 |
| `14-library.png` | 图书馆 `/library` | **WebView 错误态**（`libapp.zjxu.edu.cn` 502），非页面正常态 |
| `15-library-borrows.png` | 我的借阅 | **未登录态**（一卡通未登录时的引导卡） |
| `16-second-classroom.png` | 第二课堂 `/second-classroom` | 有数据，1 个活动 |
| `17-notice-inbox-empty.png` | 通知中心 `/notification-center` | **空态**（「暂无校园公告 / 下拉刷新拉取」） |
| `18-service-hall.png` | 服务大厅 `/service-hall` | WebView 正常，含真实姓名与学号 |
| `19-dorm-electricity.png` | 宿舍电费 `/dorm-electricity` | **未配置态**（未绑定寝室） |
| `20-physical-test.png` | 体测 `/physical-test` | 有数据，8 项 |
| `21-changxing-jiada.png` | 畅行嘉大 `/changxing-jiada` | 表单默认态 |
| `22-sjjx-notice.png` | 实践通知 `/sjjx-notice` | **错误态** |
| `23-shuati.png` | 刷题 `/shuati` | WebView 正常（米色 serif 微站） |
| `24-academic-web.png` | 教务系统 `/academic-web` | WebView 正常，含真实姓名、学院、班级、证件照 |
| `25-one-stop.png` | 校务服务 `/one-stop-service` | WebView 正常 |
| `26-micro-life.png` | 微生活 `/micro-life` | WebView 正常，含手机号 |
| `30-settings.png` | 设置 `/settings` | 正常，末行被手势条压住 |
| `31-appearance.png` | 主题与色彩 | 正常 |
| `32-personalization.png` | 个性化 | 正常 |
| `40-function-directory-top.png` | 功能区（首页内 section） | 顶部（等价于 `03`，用于对齐编号） |
| `41-function-directory-mid.png` | 功能区 | 中段 |
| `42-function-directory-bottom.png` | 功能区 | 底部 |
| `50-notice-inbox.png` | 通知中心 | **有数据态**，9 条，`校园公告` chip 选中 |
| `51-notice-detail.png` | 通知详情 `/notice-detail` | 有数据，正文末行被手势条压住 |
| `60-academic-progress.png` | 学业进度（成绩页分段） | 有数据，需求树横向被裁切 |

## dark/（23）

与 light 同一批页面在 `cmd uimode night yes` 下的形态。编号与 light 对应，缺 `03–07`（首页滚动）、`15`（借阅）、`02b`、`31`、`32`、`40–42` 的分段细分、`51`（通知详情，另见 `current/notice-detail-dark*.png`）。

| 文件 | 页面 | 状态 |
|---|---|---|
| `00-home.png` | 首页 | 深色，流体壁纸整体压暗 |
| `01-my.png` | 我的 | 深色 |
| `02-schedule.png` | 课表 | 深色 |
| `10-grades.png` | 成绩 | 深色 |
| `11-exam.png` | 考试 | 深色，空态 |
| `12-campus-card.png` | 校园卡 | 深色 |
| `13-campus-card-payment.png` | 付款码 | 深色 |
| `14-library.png` | 图书馆 | **深色下 WebView 全白 + 黑 AppBar**（主题未跟随） |
| `16-second-classroom.png` | 第二课堂 | 深色 |
| `17-notice-inbox-empty.png` | 通知中心 | 深色，空态 |
| `18-service-hall.png` | 服务大厅 | **深色下整屏纯白空白** |
| `19-dorm-electricity.png` | 宿舍电费 | 深色，未配置态 |
| `20-physical-test.png` | 体测 | 深色 |
| `21-changxing-jiada.png` | 畅行嘉大 | 深色 |
| `22-sjjx-notice.png` | 实践通知 | **加载态**（与 light 的 `22` 错误态不是同一状态，不可当主题对照） |
| `23-shuati.png` | 刷题 | 深色（微站唯一做了换肤，月亮 → 太阳） |
| `24-academic-web.png` | 教务系统 | **深色下 WebView 未跟随** |
| `25-one-stop.png` | 校务服务 | **深色下整屏深灰 + 一个白色三角形**（渲染失败） |
| `26-micro-life.png` | 微生活 | **深色下 WebView 全白** |
| `30-settings.png` | 设置 | 深色 |
| `40-function-directory.png` | 功能区 | 深色 |
| `50-notice-inbox.png` | 通知中心 | 深色，有数据 |
| `60-academic-progress.png` | 学业进度 | 深色，**仅此一张且零数据**（骨架 + spinner），不能用于对照 |

## current/（5，实时态补充）

这 5 张是在同一会话内、应用长时间运行后补拍的，**不含冷启动 SnackBar**，用于替代 light/dark 中缺失的状态。

| 文件 | 页面 | 状态 |
|---|---|---|
| `dorm-electricity-configured-light.png` | 宿舍电费 | **已配置完成态**（浅色）：101.73 度 / 100% / 三个磁贴 |
| `dorm-electricity-configured-dark.png` | 宿舍电费 | 同上，深色 |
| `notification-live.png` | 通知中心 | 有数据态（下拉刷新后拉取成功） |
| `notice-detail-dark.png` | 通知详情 | 深色，正文可读性最佳的一面 |
| `notice-detail-dark-2.png` | 通知详情 | 深色，第二篇 |

---

## 已知缺口（不影响本轮交付，但 To-Be 前应补）

- 首页「校园公告」的**空态**：代码里该区块在无数据时整段不渲染，因此没有可截的视觉——这本身就是 D6 债务，已写入 `design-debt-report.md`。
- 统一认证登录弹层 / 重新登录态 / 退出确认弹窗：未捕获（退出会破坏既有登录态，本轮禁止）。
- 应用更新弹窗、寝室选择 sheet、搜索无结果、功能区搜索过滤态、活动详情展开态：未捕获。
- 图书馆「借阅记录」**有数据**态：一卡通在截图时未登录，只能到达未登录引导卡。
