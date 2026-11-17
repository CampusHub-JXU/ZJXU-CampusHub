# AGENTS.md

> **渐进式加载**：本文件只保留「常驻快照 + 行为契约」；领域细节见 `docs/agents/`，按表按需加载，**不要**全文通读。拆分文档与本文件同属一个维护单元（见文末）。
> **通用规则**（沟通、删除安全、代理设置等）见 `C:\Users\FHfanshu\.config\opencode\AGENTS.md`，不再重复。

## 拆分文档索引

| 任务场景 | 按需加载 |
|---|---|
| 找文件 / 加依赖 / 仓库结构 | `@docs/agents/project-structure.md` |
| 构建 / 测试 / 打包 / 模拟器 | `@docs/agents/build-and-run.md` |
| 写改 Dart（风格 / 命名 / Widget） | `@docs/agents/code-style.md` |
| 原生平台通道（微信 / 快捷方式 / 下载 / OCR） | `@docs/agents/platform-channels.md` |
| 网络 / 登录 / Cookie / 教务接口 | `@docs/agents/networking-auth-security.md` |
| 功能契约（设计系统 / 缓存 / 课表 / 日历 / 电费 / 通知 / helper） | `@docs/agents/features.md` |
| 逆向教务 / 抓包 / 新接口 | `@docs/agents/reverse-engineering.md` |
| 日志 / 错误处理 / 常见坑 | `@docs/agents/logging-errors.md` |
| 测试 / CI / 排障规则 | `@docs/agents/testing.md` |
| SDK / 工具链基线 / 依赖大版本 | `@docs/agents/sdk-upgrade.md` |
| 性能诊断仪器化 | `docs/performance-diagnostics.md` |
| 模拟器冷启动 / Timeline 对比 | `docs/emulator-performance-workflow.md` |
| APK 双源分发 / 发布 | `docs/r2-apk-distribution.md`、`docs/in-app-update.md` §6 |

## Project Snapshot

> 只保留踩了会立刻坏的架构与安全红线；实现细节、调参、历史事故全部留在 `docs/agents/*` 按需查阅。

- **App**：JXU-CampusHub（嘉兴大学），Flutter + Dart 3（SDK `^3.13.0`）+ Material 3 + `go_router` + `dio`，`0.12.2+58`。
- **工具链**：Flutter `3.47.2` / Dart `3.13.2` / Java `17`；本机 `LAPTOP-9GGN3PJU`：Flutter `F:\Coding\vibecoding\flutter`、Android SDK `C:\Users\FHfanshu\AppData\Local\Android\sdk`；`android/local.properties` 必须指向本机实际路径。
- **Android 工具链**：Gradle `9.3.1` / AGP `9.1.0` / Kotlin `2.4.0`（`settings.gradle.kts` 固定、插件 lockstep），minSdk `24`；debug/profile 用 `.dev` 后缀。
- **架构分层**：`lib/features/` feature-first；仅 `StatefulWidget` + `setState`，**禁止** Provider/Bloc/Riverpod。依赖方向 `app → features → core/shared`：`core/`、`shared/` 不得 import `app/`/`features/`，同级 feature 不得互 import；`import_layering_test.dart` 的 `_allowedFeatureEdges` 只许减不许增。
- **路由**：顶层 push MUST 在 `lib/app/routes.dart` 用 `_appRoute`（显式 `MaterialPage`）；裸 `builder:` 在 go_router 18 下丢失转场（shell 分支根除外）。
- **认证隔离**：CAS 走 `CasAuthBroker`（资源 URL 用 `getResource`，**不能传 `ensure`**）；教务走 `ZhengfangAuth`；epay100 只走 `epay100_gateway.dart`（**禁原生 dio 直连**，绑账号 + epoch，登出 / 换号即毁）。**never mutate `ZhengfangAuth.mode`、never `markLoggedOut`、never 清全局 CAS CookieJar**——选路 / bounce 失败只重试，不撤销会话。
- **后台自动登录**：后台允许（用户已授权），但必须统一经 `lib/core/auth/background_auth_run.dart`（`BackgroundAuthRun`：申领 + 让位 + 预算 + epoch 钉住 + release）；跨 isolate `PersistCookieJar` 竞争**未消除，不得宣称安全**。
- **日历同步**：默认关闭、仅前台；清理只删 `(calendarId, opaqueId, eventId)` 三元组核验过的自有事件，**绝不 `clearAll`**、绝不按标题匹配；设备 provider 端到端未验收。
- **应用内更新**：只做完整 APK（包名 / 签名 / versionCode 校验 + 窄 FileProvider），**绝不静默安装**、不接增量热更新；FileProvider `Downloads` vs `Download` 写错则安装器从不拉起。契约 `docs/in-app-update-state-machine.md`。
- **验证码 OCR**：ddddocr `common_old_alnum.ort` + 精简 ONNX Runtime `1.30.0` 本地 Maven AAR（**只能加载 `.ort`**）；**release 必须保留 R8 keep 规则**，删除或放松即 SIGABRT。
- **流体壁纸**：实例共用一份静态时钟，**不得改回 `Ticker`**。
- **AI 导出**：只依赖 core/shared、只输出 Markdown、**导出页永不自动登录**；账号切换 / 登出立即清空。
- **集成测试（破坏性）**：`flutter test integration_test/...` 与 `flutter drive` 默认卸载并清空数据，`--no-uninstall` 不可靠；只在**专用可丢弃 AVD** 跑；保数据设备用 `adb install -r -t` 装正常入口包，**不要** `flutter run`。

## 验证策略（分级）

- **日常迭代**：增量编译、`flutter analyze`、运行时反馈；必要时 `python tools/test_affected.py`（import 图触达改动）或 `python tools/test_diagnostics.py`（结构性改动）。**不强制**全量 `flutter test`、APK 构建或每次 UI 修改后的模拟器端到端验收。
- **高风险逻辑变更**（认证 / CAS、Cookie 与账号隔离、支付 / WebView、缓存持久化、后台任务、更新安装、日历 / 原生通道）：跑针对该行为的回归测试，并在相关环境（模拟器 / 真机 / 校园网）实际验证。
- **CI / 发版**：完整构建、全量测试与设备验收门禁（`.\tools\ci_test.ps1` / GitHub Actions）；流程见 `docs/agents/build-and-run.md`。
- **诚实汇报**：准确报告验证范围与未验证事项；不把「未跑全量测试」视为失败，也**不得**把未运行的场景宣称为已验证。

## Subagent orchestration

Non-trivial 任务以编排为主：≥2 条独立工作流即并行派发，优先 3–6 个聚焦 subagent，不同 agent 拥有不同文件 / 模块（可能重叠用 worktree 隔离）。每个任务必须含目标、文件范围、约束与架构上下文、交付物、验收标准、禁改边界。编排者用昂贵前沿模型时 subagent 必须显式用较小模型。实质变更后派独立 reviewer/tester 验证，修复后再宣布完成。

## AGENTS.md 维护约束

仅在模块 / 依赖 / 认证与授权 / 平台通道 / CI 与测试入口 / `docs/agents/` 拆分结构等**架构级大改**时同步更新本文件（索引、快照、约束）；纯功能细节改动不必逐处同步。对应的 `docs/agents/*.md` 与 `docs/design-guidelines.md` 属同一维护单元，随变更范围更新。

## 验证状态

- **已验收**：更新安装链路 / FileProvider（`jxu_test` A/B）、R2 服务端、离线 OCR（CAS 100% / 正方 99.5%）。
- **未验收（不得宣称完成）**：真机 / OEM（MIUI）/ arm64、通知中转、权限拒授、真实联网下载、日历 provider、教务 / 通知 / 学业进度 / AI 导出 / 体测 / 教务 H5、OCR 真机与在线登录、真机 120 Hz、桌面组件过期重登、跨 isolate CookieJar 竞争。
