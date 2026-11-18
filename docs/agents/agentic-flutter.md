# Agentic Flutter 日常开发工作流

> 本文件针对 CampusHub 的日常 Flutter UI 与业务功能迭代。以真实运行反馈为中心，按任务规模选择检查强度。原生部署、数据相关的设备限制独立见 device-data-disclaimer.md。

## 目标

Agent 应当主动完成一个短循环：

1. 定位要修改的页面、业务状态和入口。
2. 连接已有 Flutter Debug 会话，或在模拟器 / 真机启动 .dev 开发包。
3. 小范围改动 Dart 文件。
4. 立即 Hot Reload，保留当前页面和状态。
5. 自己操作 App 到目标页面，查看截图、Widget Tree 与运行时错误。
6. 根据视觉和行为结果继续修改，直到达到验收目标。

不要以“改了代码 / 测试通过”代替观察真实 UI。不要为了每次 Dart 修改重新编译安装 APK。

## 每次开发前检查一次运行时

- 检查 flutter devices 与 adb devices -l，确定设备 serial。
- 查询当前 Agent 已暴露的 Dart / Flutter MCP 工具、Dart Tooling Daemon (DTD) 连接、Phone Use / ADB 控制工具。
- 若有 DTD，可通过发现运行中的应用、连接目标 App 的方式继续已有 Debug Session。无法发现 DTD 时，检查 CLI/IDE Debug 会话来源，不要假称工具已经连接。
- 日常 UI 任务可使用模拟器或真机的 `.dev` 开发包，与 production 正式包隔离。使用 `flutter run -d <serial> --debug -t lib/main.dart` 建立可复用的 Debug Session；已有会话直接连接，Agent 持续管理该进程。
- 已存在 Debug App 时优先复用。包名以当前 Gradle 配置为准，确认目标为 `.dev`，不要无故停止会话。
- 仓库当前基线已升级至 Flutter 3.50.0，可直接使用 Dart MCP 能力；原生互操作迁移是独立任务，不作为启用 Hot Reload 的前置条件。

## 开发机（desktop-3090）与 APK 真机测试机

- 在 3090 上用 OpenChamber 打开 `master` 的仓库目录，并让 OpenCode 后端也运行在 3090 上。项目配置 [`.opencode/opencode.json`](../../.opencode/opencode.json) 通过 OpenCode V2 的 `mcp.servers` 启动 `dart-flutter-mcp`。从宿主终端检查 `flutter --version`（Flutter 3.50.0 / Dart 3.14.0）、`cmd.exe /d /c dart --version` 和 `adb version`；SDK 的 `bin` 和 Android SDK 的 `platform-tools` 要在后端进程的 PATH 中，不能只在临时终端中可用。
- 在项目目录运行 `opencode mcp list`，确认 `dart-flutter-mcp` 为 connected；再从 OpenChamber 会话确认能调用 MCP 工具。项目配置不需要 MCP 密钥，也不迁移宿主的模型凭据、代理配置或会话数据。
- 用 `adb devices -l` 和 `flutter devices` 找到开发设备。优先连接现有 Debug App；没有会话时用 `flutter run -d <serial> --debug -t lib/main.dart`。DTD 无法发现时，可用 MCP 的 `vm_service.connect` 连接该次运行输出的 VM Service URI。以运行时查询、Hot Reload 和实际 ADB 操作/截图确认闭环，不把 MCP connected 当作已连到 App。
- 原开发机只做 APK 真机测试：从 3090 或 CI 获取对应提交的 APK，通过 USB ADB 检查目标设备、有需要时执行 `adb -s <serial> install -r <apk>`，再验证关键交互；不在该机日常改代码、启动模拟器、构建或运行 Flutter/MCP 调试。签名不匹配时不要为了安装而卸载或清空真机数据，先读 [设备数据注意事项](device-data-disclaimer.md)。
- 不把机器专属路径、DTD / VM Service URI、设备 serial 写进版本控制；模拟器 GPU 模式也不是项目配置，不因换机而预设 Impeller 会选择 Vulkan 或 OpenGLES。

## 主动 Hot Reload 规则

借鉴官方 flutter/agent-plugins/rules/flutter-hot-reload.md：

- 对 lib/ 下实质性的 Dart 代码修改，在 Debug Session 已连接时主动调用 MCP hot_reload。不要等用户提醒。
- 不涉及代码执行的注释、空格、纯文档以及 test/ 目录的修改无需 Hot Reload。
- Hot Reload 成功后立即到实际设备确认效果。它会保留大部分已有状态，也不会重跑 main() / initState()。
- 修改 main()、initState() 中的初始化、应用启动流程或现有状态无法更新时，优先 Hot Restart，并说明状态会重置。
- Kotlin / Java / Swift / Objective-C、Manifest、Gradle、依赖与原生资源修改，需要 Full Restart / 重新构建。热重载失败时判断原因，再选择 Hot Restart、重建，不要一失败就清缓存。
- 若当前 MCP 没暴露 hot_reload，使用已有 flutter run 会话的交互指令 r；Hot Restart 用 R。不要在没有运行会话时向新终端盲发 r。
- 运行时工具由当前 MCP 服务器实际能力决定，不硬编码未确认的工具名。官方 Dart MCP 的部分生命周期工具可能需要按其当前配置启用。

## Phone Use：Agent 自行调试 UI

- 页面开发、布局修复、交互修改之后，Agent 主动使用当前可用的 Phone Use / Android 自动化工具操作模拟器：打开页面、点击、滚动、输入非敏感测试值、返回、截图。
- 优先使用 UI 语义节点 / accessibility、Widget Inspector 与实际控件信息定位；只有无法定位时才考虑截图坐标。按设备实际截图分辨率换算坐标，避免缩放导致误触。
- 至少检查本次改动相关的一个正常状态和一个关键交互；涉及页面返回、弹层、键盘遮挡时实际走完整路径。
- 错误排查顺序：运行时异常与日志 → Widget Tree / 布局约束 → Screenshot → 具体代码；不要通过猜想反复调整 padding。
- 视觉任务尽可能复用已有 preview/render/ 和 tools/render_previews.ps1 -Filter <name> 的离线预览。预览不能替代关键交互的运行时确认。
- 没有 Phone Use 工具或设备连接失败时，明说具体缺口，完成能做的局部检查；不要把设备截图或点击结果编造出来。

## 快速验证预算

- 小型 UI / Dart 改动：对本次变更文件做 dart format；运行影响范围的 analyzer（或 Dart MCP diagnostics），Hot Reload + 设备实际操作与截图。
- 修改业务逻辑：在上述基础上运行直接相关的测试，优先 python tools/test_affected.py 或单个 flutter test test/path/to/file_test.dart。
- 改动架构、依赖、原生通道、构建脚本：检查对应代码路径和构建/测试，不扩大到无关模块。
- 发版、Flutter SDK 升级、重大跨模块重构：运行项目完整 CI 和发布级验证，见 build-and-run.md、sdk-upgrade.md。
- 不要每轮强制 flutter analyze 全仓、flutter test 全量、APK 重打包、Coverage 或额外 reviewer 子代理。仅在必要时使用这些工具。
- Dart 格式化仅覆盖改动文件，避免无关 diff；不要习惯性执行 dart format .。
- 当目标问题已有直观运行时证据，避免为了“理论上更安全”追加无关防御分支、兼容垫片、抽象层或测试。复杂度必须有真实需求支撑。

## 已有架构与 UI 约定

- 维持仓库当前 feature-first、setState、go_router、dio 的实践，除非任务明确要求调整。先复用已有共享组件；勿无理由引入全新路由、状态管理和网络框架。
- 实际 UI 以 lib/app/theme.dart、docs/design-guidelines.md 和邻近页面为准。注意文案、密度、字阶、动效和 Android 系统行为。
- Flutter Agent Plugins 的 widget preview、layout issue、widget test 等 skill 按问题选择使用；禁止为用 skill 而重构架构。
- Flutter 3.50 JNIgen / FFIgen 可减少部分原生 MethodChannel 胶水代码，但既有九个通道不需要为技术新颖性全量迁移。需要迁移时单独比较 API、生命周期、回调及收益；3.50 的 Pigeon native interop 目前仍为 Preview。
- 不要把“Flutter 直接调 Kotlin / Objective-C”理解为能删除平台原生实现。Flutter 3.50 的直接 Swift 互操作仍为实验性。

## 交付要求

完成开发后简短报告：修改了什么；是否完成 Hot Reload 或为何需要 Restart；自动操作了哪个页面及观察到的结果；做了哪些与改动相关的检查；仍有何明确未验证项。所有“已验证”必须有实际工具执行结果支持。

来源：
- https://github.com/flutter/agent-plugins/blob/main/rules/flutter-hot-reload.md
- https://docs.flutter.dev/tools/hot-reload
- https://docs.flutter.dev/ai/get-started
- https://docs.flutter.dev/interop
