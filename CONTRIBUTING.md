# 贡献指南（Contributing）

感谢关注 **JXU-CampusHub**！本项目是嘉兴大学（ZJXU）学生的非官方校园服务聚合客户端，基于 **GPL-3.0** 协议开源。

为了减少协作摩擦、保护个人隐私并保证主干稳定，请在提交 Issue 或 Pull Request 前阅读以下约定。

---

## 1. 贡献边界与沟通渠道

### 欢迎的贡献
- Bug 修复、崩溃与异常恢复改进
- 教务 / CAS / WebVPN / 校园卡 / 电费等学校接口变更适配
- UI 细节打磨、无障碍与暗色/AMOLED 模式适配
- 单元测试、Widget 测试与诊断覆盖率提升
- 文档纠错与开发体验优化

### 默认不接收的改动
- 引入中心化商业后端、第三方账号托管或自动数据上报/埋点（用户主动公开提交的反馈除外，见 `docs/feedback-worker.md`）
- 未经事先在 Issue 讨论并达成共识的大型架构/状态管理重写
- 包含真实学生凭证、抓包原始响应或签名密钥的提交

### 开发者交流群
- **QQ 开发协作群：`1129574211`**（用于 PR 对接、教务/WebVPN 接口抓包分析与内测验证；入群请备注 GitHub ID 或拟参与模块）
- Bug 与功能建议可在 App「我的 → 意见反馈」免 GitHub 登录提交，反馈直接转为公开 Issue。回复与处理进度在 GitHub 查看，补充截图或评论需登录 GitHub；开发者也可直接提交 GitHub Issue。
- 所有反馈均公开。QQ/邮箱可选且公开；日志默认关闭，必须预览确认后才附带。
- 群内同样严禁发送真实学号、密码、Cookie 及未脱敏抓包原文件。

---

## 2. 开发环境与本地运行

### 工具链基线
请尽量与 CI（`.github/workflows/ci.yml`）保持一致：
- **Flutter**：`3.50.0`
- **Dart**：`3.14.0`
- **Java**：`17`（Temurin）
- **Android SDK / Android Studio**

### 依赖与本地运行
```bash
git clone --recurse-submodules https://github.com/CampusHub-JXU/ZJXU-CampusHub.git
cd ZJXU-CampusHub
flutter pub get
flutter run
```

> `packages/prism_ui` 是子模块。已有仓库切换分支后运行 `git submodule update --init --recursive`，提交主仓指针前先推送子仓提交。
>
> `packages/campus_widget_store` 与 `packages/campus_captcha_ocr` 为仓库内的本地 `path` 依赖，`flutter pub get` 会自动解析。

### 无校内网络 / 非嘉大账号时如何测试
- 本仓库单元测试与 Widget 测试不依赖真实校网或真实账号，全部使用本地 Mock / Fake Transport / 内存 SQLite（`sqflite_common_ffi`）。
- 仅端到端真机实测（教务、CAS、WebVPN 等）需要校内账号与对应网络环境。

---

## 3. 架构与代码约定

### 目录分层
- `lib/app/`：应用入口、主题（`theme.dart`）、路由（`routes.dart`）
- `lib/core/`：认证、网络、选路、日志、应用内更新、平台通道/JNI 桥接
- `lib/features/`：按业务划分的功能模块（feature-first）
- `lib/shared/`：跨模块共享组件与反馈工具（`AppFeedback`、`AppDropdown` 等）

### 状态管理与风格约束
- **保持现有的 `StatefulWidget + setState` 与 feature-first 结构**，**请勿擅自引入 `Provider` / `Bloc` / `Riverpod` 等额外状态管理框架**。
- 新页面与弹窗请优先复用 `lib/app/theme.dart` 中的设计 Token 及 `lib/shared/` 现有组件。
- 路由统一在 `lib/app/routes.dart` 注册。
- 代码风格遵循 `flutter_lints`（`analysis_options.yaml`）及 `dart format` 默认规则。

---

## 4. 隐私与安全红线（必读）

1. **严禁提交任何敏感信息**：包括但不限于真实学号、密码、Cookie、Token、CAS/正方/WebVPN 抓包原始 HTML/JSON、签名密钥（`release.jks`、`keystore.properties`、`*.p12`）。
2. **日志与报错脱敏**：新增或修改教务/认证/网络日志时，不得打印明文凭证、Cookie 或完整身份响应体。
3. **测试 Fixture 脱敏**：测试中使用的 HTML/JSON 样例必须为脱敏/虚构数据，禁止出现真实学生姓名、学号或身份证号。
4. **应用内更新与原生通道校验**：涉及 APK 下载或 `android/` 原生更新通道时，必须保留原有的域名/路径/文件名白名单校验逻辑，不得放开为任意 URL。

---

## 5. 协作流程与提交规范

- **标准协作流程（Fork + Issue 认领 + Draft PR）**：
  1. **开/认领 Issue**：开始修改前先在主仓确认或认领对应 Issue，避免多人同时改同一模块造成撞车。
  2. **Fork 后建分支并尽早提 Draft PR**：从自己 Fork 仓库的 `main` 拉取特性分支，在开始开发或完成初步框架时即可向主仓提交 **Draft PR（草稿 PR）**，让其他贡献者直观看到你的进度与改动范围；无需主仓 Write 权限。
  3. **就绪后转正式评审**：完成自测后再点击 `Ready for review`，等待维护者评审与合并。
- 单次 PR 聚焦单一问题，避免把无关格式化或跨模块顺手重构混入同一 PR。
- 推荐使用 Conventional Commits 风格前缀：
  - `feat:` 新功能
  - `fix:` Bug 修复
  - `ui:` 界面/交互/样式调整
  - `test:` 测试补充或修复
  - `docs:` 文档改动
  - `chore:` 构建/依赖/CI 维护

---

## 6. 提交前必检清单

### 把用户反馈变成回归测试

修复缺陷时，先写一个在旧实现上会失败的用例，再改代码。PR 里写清复现步骤、旧行为、预期结果和运行过的测试。优先扩展已有用例。用脱敏数据，避免在日志或截图中保留真实设备地址和账号。仅凭观感判断的细节附同一设备、主题和字号下的前后截图。

| 反馈 | CI 检查 | 复现位置 |
| --- | --- | --- |
| 未读数或字号变化导致分段退回旧样式 | 玻璃分段使用固定标签或枚举，未读数放在列表或操作入口。宽度由父布局和组件决定，禁止手写宽度、按字数估宽或切回筛选条。窄屏双倍字号下验证标签、点击和滑动 | `tool/check_ui_copy.dart`、`test/features/notification_center/notification_center_page_test.dart`、`packages/prism_ui/test/campus/interactions_test.dart` |
| 业务页残留手写原生 MD3 控件与日期选择器 | 业务页和共享组件禁止直接使用 `FilledButton` / `ElevatedButton` / `OutlinedButton` / `CircularProgressIndicator` / `ExpansionTile` / `Slider` / `showDatePicker` / `showTimePicker` / `showDateRangePicker`，统一用 `CampusButton` / `CampusSpinner` / `CampusSlider` / `showAppDatePicker` / `showAppTimePicker` | `tool/check_ui_copy.dart`、`test/structure/ui_copy_guard_test.dart` |
| 非交互纯色药丸徽章与重复复合文案（如 `56 dp · 紧凑`） | 禁止用带 `borderRadius` + 浅底色的 `Container`/`DecoratedBox` 包裹非交互 `Text` 或拼接 `·` 复合读数；改用无底纯文本读数并去掉滑杆两侧/标题重复文案 | `tool/check_ui_copy.dart`、`test/structure/ui_copy_guard_test.dart`、`test/features/schedule/schedule_page_test.dart` |
| 更新入口迁移丢失下载进度 | 「我的 → 关于」显示新版红点，检查更新优先恢复原生下载，Android 下载线路与检查更新同组。设置搜索保留直达入口 | `test/features/settings/update_flow_test.dart`、`test/features/settings/settings_page_test.dart` |
| 调试样板页混入非调试包 | Dev 验证入口和路由。Profile、Release 编译 Android ARM64 并检查 AOT 库与快照，正常外观页必须保留 | `tool/check_gallery_aot.py` |
| 首页主区过小偏上、校徽过小 | 在 390 × 844 视口测量日期栏与主区间距、短标题字号和校徽实际宽度，另测窄屏大字号 | `test/features/home/home_primary_status_hero_test.dart` |
| 玻璃顶栏与页面之间出现接缝 | 顶栏不能裁断两端按钮阴影。真机另查浅色、深色和滚动时的阴影 | `test/shared/widgets/glass_top_bar_test.dart` |
| 共享水表残留消费 | 归属未知或不符时不展示结算、清除和开水按钮。提交、重试及清除另测账号、项目与设备一致性 | `test/features/qzxy_bath/` |
| 页面堆满说明、列表直接显示 MAC | 常驻说明移到文档站，必要状态和恢复操作保留。列表用尾号，完整地址只在主动展开的详情中显示 | `test/structure/ui_copy_guard_test.dart` |
| 同类控件颜色、圆角和间距不一致 | 业务页和共享组件使用主题、`AppRadius`、`AppSpacing`。检查新增的数字字面量和玻璃参数覆盖 | `test/structure/ui_delta_test.dart` |
| 通知铃不跟随玻璃档位、菜单收起残留 | 切换档位检查按钮、菜单和导航栏，验证菜单退出和玻璃采样 | `test/features/home/home_primary_status_hero_test.dart` 和 `packages/prism_ui/test/` |
| 今日全部课程开关无效、下拉误刷新 | 用已结束的课验证筛选，验证下拉阈值、缓存保留和课表二级菜单 | `test/features/home/` 和 `test/features/schedule/schedule_page_test.dart` |
| 数据页只有刷新按钮，短列表拉不动 | 使用 `RefreshIndicator` 和 `AlwaysScrollableScrollPhysics`，手势与按钮共用加载方法。测试短拉不触发、越过阈值只请求一次，不触发付款或开水 | `test/structure/pull_refresh_test.dart`、`test/features/qzxy_bath/` |
| 调课记录难发现、水表项目码误绑 | 顶栏铃铛直达调课列表，打开不消点，右滑逐条确认，全部确认后顶栏消点。禁止状态胶囊和 Material Chip。项目码不得连接或下单，实际水表必须确认后再保存 | `test/features/schedule/schedule_page_test.dart`、`test/features/qzxy_bath/` |
| 空态提示下拉、重复点击发出两次请求 | 空态提供刷新按钮，连续点击只发一次请求 | `test/features/notification_center/` |
| 剩余电量出现浅主色底 | 检查读数所在组件的实际底色 | `test/features/dorm_electricity/dorm_electricity_page_test.dart` |

### 本地复现 CI

UI 分片对整个应用运行风格和文案检查，并按下列场景运行组件测试。升级引导的 What's Changed 必须与版本和构建号一致。以下命令在 Bash 中运行。

```bash
git submodule update --init --recursive
flutter pub get
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze
dart tool/check_ui_copy.dart
dart tool/whats_changed.dart
python3 tool/check_gallery_aot.py profile
python3 tool/check_gallery_aot.py release
base=$(mktemp -d)
dart tool/check_ui_delta.dart "$base" .
flutter test --no-pub --concurrency=1
flutter test --no-pub --concurrency=1 packages/prism_ui/test/campus/{tokens,menu,glass_level,interactions}_test.dart packages/prism_ui/test/widgets/liquid_glass_host_test.dart
```

如环境中已安装 Python 3，建议一并运行测试诊断脚本：

```bash
python tools/test_diagnostics.py --self-test
python tools/test_diagnostics.py --output build/test_diagnostics --fail-on error
```

若改动涉及 `android/` 原生 Kotlin/Java 代码（尤其是更新通道 `platform/update/`）或 JNI 绑定（`lib/core/platform/android_platform_bindings.dart`），请在 PR 中说明本地构建/原生测试情况：

```bash
python tools/update_native_tests/run.py
```

---

### Android Dev 课前实时通知预览

开启 Dev 通知权限后，执行以下命令可立即查看五分钟后上课的实时通知。预览复用课前提醒样式，自动过期，不改提醒开关、课程或闹钟。

```bash
adb shell am broadcast -n edu.zjxu.jxucampushub.dev/edu.zjxu.jxucampushub.platform.reminder.PreviewCourseReminderReceiver
```

## 7. PR 说明要求（真机与接口适配）

由于 GitHub Actions 无法访问嘉兴大学内网及 WebVPN，凡涉及以下模块的 PR，**必须在 PR 描述中补充真机/模拟器实测说明**：
- 教务登录 / CAS / WebVPN / 自动登录 / 验证码识别
- 课表、成绩、考试、空闲教室、校园卡、电费、第二课堂解析
- 应用内更新、桌面小组件、系统日历同步

请至少写明：
1. 对应的 Mock 单元测试通过情况
2. 实测设备与网络环境（**校内直连** / **校外 WebVPN**）
3. 关键界面或日志截图（确保已脱敏）
