# CampusHub · AGENTS.md

> 仓库：FHfanshu/JXU-CampusHub。开发代理的默认目标是快速实现并在运行中的 App 上验证修改。文档按任务加载，避免把历史案例、全量测试规则注入每一次开发。

## 一、首选 Agentic Flutter 开发流程

**阅读并执行：@docs/agents/agentic-flutter.md。**

- 对 lib/ 中的实际 Dart 代码改动，连接已有 Flutter Debug App，及时使用 Dart MCP 的 Hot Reload，再自行操作设备、看截图与运行时错误。不要等用户提醒。
- 日常 UI 迭代在现有模拟器或真机的 **.dev 开发包**中维持 Debug Session；正式包与开发包已分包。小范围修改、局部验证、重复迭代，不要每轮 build APK、adb install 或全量测试。
- 修改 main/initState 初始化需要 Hot Restart；修改 Kotlin/Java、Manifest、Gradle、原生资源等需要 Full Restart/重建。用实际工具反馈决定下一步，不靠猜测。
- Phone Use / ADB / Widget Inspector：主动操作到目标页，点击、滚动、截图、检查交互。Agent 应优先自己完成调试。没有工具时说明实际缺口，不得声称已验收。
- 不滥用 reviewer 子代理、格式化全仓、全量 analyze / test、coverage 或重复 CI；只为本次改动选择所需验证。发布与升级另走完整检查。
- 不为低概率假设追加无关防御代码、适配层、回退逻辑或冗余测试。已有真实缺陷和业务需求优先。

## 二、工程速记

- App：嘉兴大学 CampusHub。Flutter 3.50.0 / Dart 3.14.0，Material 3，go_router，dio；版本号以 pubspec.yaml 为准。
- 默认目标是维护现有 Flutter 主线，Kotlin/CMP v0.2 属单独分支；未明确要求时不要启动框架迁移。
- 结构：lib/app、lib/features、lib/core、lib/shared。保留 feature-first、StatefulWidget + setState；先复用现有 helpers 与组件。不要主动引入 Provider / Bloc / Riverpod。
- 路由从 lib/app/routes.dart 注册；顶层页面走已有 _appRoute 和命名路由。页面 UI 使用 lib/app/theme.dart、现有 AppFeedback、AppDropdown 与共享设计组件。
- 登录与教务以一卡通 **CAS-first** 为默认链路（`AcademicCasSsoAdapter` → `zfssologin` HTTPS 回调 → 业务正向验证），双 CookieJar 隔离，原生正方保留为手动兼容入口，WebVPN 仅留在 `WebVpnCompat` 按需兼容；修改相关功能时再加载认证/网络文档。
- Android 校园域名（`*.zjxu.edu.cn`）经原生 MethodChannel `edu.zjxu.jxucampushub/campus_network` 绑定物理非 VPN 网络直连，与外部 AI/更新/图书馆传输隔离，不调用 `bindProcessToNetwork`。
- 本仓库已升级至 Flutter 3.50：JNIgen（Kotlin/Java）已稳定，`wechat`、`system_settings`、`download`、`app_icon`、`widget`（前台）已迁为 `AndroidJniBridge` + JNIgen 直调（绑定 `lib/core/platform/android_platform_bindings.dart`，生成脚本 `tool/generate_jni_bindings.dart`，单测走 Gateway 注入）；`shortcut`、`deeplink`、`calendar_sync`、`app_update`、`campus_network`、`webview_cookie` 走 MethodChannel，Android 认证共享存储通道 `shared_auth_store` 由 `CampusHubApplication` 注册到主与后台引擎；`captcha_ocr` / `widget_store` 为独立插件。Swift 直接互操作为实验性，Pigeon native interop 仍是 Preview。

## 三、按需加载索引

| 任务 | 文档 |
|---|---|
| **Hot Reload、Phone Use、运行时调试、快速验证** | @docs/agents/agentic-flutter.md |
| 历史签名事故、集成测试数据影响及敏感操作免责声明 | @docs/agents/device-data-disclaimer.md |
| 仓库结构、模块与依赖 | @docs/agents/project-structure.md |
| 构建、运行、模拟器、发行 APK | @docs/agents/build-and-run.md |
| Dart 风格、Widgets、架构 | @docs/agents/code-style.md |
| Native / Kotlin / OCR / 平台通道 | @docs/agents/platform-channels.md |
| 网络、教务认证、Cookie、会话 | @docs/agents/networking-auth-security.md、docs/academic-cas-first-design.md |
| 校园原生直连传输、mihomo 诊断与强更审计 | docs/network-architecture.md |
| 功能契约、缓存、课表、设计组件 | @docs/agents/features.md |
| 教务逆向与抓包 | @docs/agents/reverse-engineering.md |
| 日志与故障 | @docs/agents/logging-errors.md |
| 测试、CI、结构检查、发布级设备验收 | @docs/agents/testing.md |
| Flutter / Dart / Gradle 升级 | @docs/agents/sdk-upgrade.md |
| UI 设计系统 | docs/design-guidelines.md |
| 性能诊断 | docs/performance-diagnostics.md |
| APK 分发 | docs/r2-apk-distribution.md、docs/in-app-update.md |

其它历史技术细节见 docs/archive/agents-before-agentic-workflow-2026-11-18.md。历史快照仅在需要追查对应老问题时阅读，不是所有任务的常驻指令。

## 四、最小工作契约

1. 先读本次要改的代码与相关一份文档，确认真实问题和验收目标。
2. 最小差异实现；避免超出任务的架构优化、依赖升级与抽象。
3. 对改动文件格式化，用 MCP diagnostics / 局部 analyze 查语法问题；必要时跑相关测试。
4. UI 改动执行运行时闭环：Hot Reload → Phone Use → 截图/日志 → 修复；重要变化复核返回、滚动、键盘或弹层。
5. 修改原生逻辑、发布、全局架构或 SDK 才按 build-and-run.md / testing.md / sdk-upgrade.md 提升验证强度。
6. 结束时报告修改内容、实际运行时验证和剩余缺口。未经操作不得把“已验证”写成完成。

## 五、倒金字塔工程原则与协作

- 已确认的用户反馈和开发事故要留下能复现的自动检查。先用旧行为证明测试能失败，再验证修复。交互测真实点击、手势和请求次数，样式测实际组件或语法树。记录触发条件与本地命令，见 [贡献指南第 6 节](CONTRIBUTING.md#6-提交前必检清单)。不要靠跳过测试、扩大白名单或重置基线变绿。
- 用户提出的界面回归要求要写成组件或手势测试，并列入 `.github/workflows/ci.yml` 的 `ui` 分片对应步骤。优先验证渲染后的尺寸、显隐和真实交互，不能用源代码关键词代替行为测试。同步维护贡献指南中的反馈表。
- UI 改动复用主题、AppSpacing、AppRadius 和全局玻璃设置。说明移到文档站，保留必要状态、操作和错误恢复入口。改到 prism_ui 时先验证子仓提交可拉取，再更新主仓指针。真机反馈附构建、设备和复现步骤，自动检查无法判断的观感单列。
- Agent 犯错后，优先把复发条件写成 `tools/architecture/` 守卫、类型约束、Lint 或自动化测试，提交前本地运行，CI 再拦截。少写 `lessons.md` 式备忘。
- 不做脱离运行的抽象代码 Review 或多模型对抗挑刺。算力和 Token 优先用于确定性约束与实机、测试验证（Proof）。
- 主对话（Gemini）只做全局调度，派活给 Astra / DeepSeek 执行，不亲自写业务代码。并行编辑前协调文件归属。
- 新增架构或工具链长期约定才更新 AGENTS.md；普通功能变化写到相应文档或代码。不要因为修改一句规范而要求同步重写整套 docs。
- PR 合并由服务端 `author-merge-gate` 必过检查硬拦截：仅作者为 `FHfanshu` 的 PR 可自动放行并使用 `gh pr merge <num> --auto --squash` 等必过 CI 通过后自动合入，不加 `--admin` 绕过检查。其他贡献者/维护者（如 `ctlliao123` 等）的 PR 在 `FHfanshu` 对当前 `head.sha` 提交 `APPROVED` 前无法合并，agent 也不得代为执行 `--auto` 或手动合入；对方推新 commit 后旧 Approve 失效需重新审批。
- UI 不铺小论文：`tool/check_ui_copy.dart` 硬拦截单行多句说明（≥24 字且 ≥2 个句读符号）和超长句子（≥56 字，弹窗 message 同样受限，折叠详情豁免）。界面只留一句短提示或动作，解释收进文档站。

- 安全与真实设备数据的历史事件不作为常驻开发程序。确实要操作相关设备时再读 @docs/agents/device-data-disclaimer.md。
