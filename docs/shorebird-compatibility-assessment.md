# Shorebird Code Push 兼容性评估（Issue #42）

> 状态：**未接入 / 未授权 / 未验证**。本文只记录评估结论与必须先行确认的事项，
> 不构成接入承诺，也不代表已做官方文档逐条核实。

- 评估日期：2026-10-11。
- 事实来源：Issue #42 计划交接（本地生成阶段）中给出的官方文档入口，**本阶段未
  重新联网逐条核实**；引用如下（启用前必须由维护者核对最新版本与条款）：
  - 入门：<https://docs.shorebird.dev/>
  - Flutter 版本：<https://docs.shorebird.dev/flutter-version>
  - Code Push：<https://docs.shorebird.dev/code-push/>
  - FAQ：<https://docs.shorebird.dev/faq>
  - 定价：<https://shorebird.dev/pricing>
- 官方文档若与实际不符，以官方最新文档为准。

## 结论

- **本阶段不接入 Shorebird**：未获 appId / token / provisioning 授权，未添加
  `shorebird_code_push` 包，未改工具链 / 发布 workflow，UI 也不得伪造 patch 进度。
- **APK 一键更新（本仓库已实现）不依赖 Shorebird**：原生 / assets / 插件 ABI /
  shader / 新权限等变化本就只能走完整 APK。
- 即使未来接入，增量补丁**只能覆盖 Dart 代码**，且通常**下次启动生效**；
  禁止承诺「每次 3 秒内完成」。

## 必须先确认的事项（启用前）

1. **精确 Flutter 版本支持**：本仓库基线 Flutter `3.47.2` / Dart `3.13.2`。
   Shorebird 是否已发布对应的 Flutter fork 版本**未知**；版本不匹配时无法构建
   可打补丁的 release。
2. **Provisioning**：需要 `shorebird` 账号、`appId`、CI 注入的 token，以及
   `shorebird release` / `shorebird patch` 流程与现有 GitHub tag + APK 签名链路
   的一致性评估（避免升级路径分叉）。
3. **额度 / 费用**：据计划交接，免费档约 5,000 patch/月、Pro 档约 20,000–50,000
   patch/月（**暂定、以官方定价页为准**）。需评估实际发布频率与团队额度。
4. **限制**：原生代码 / assets / shader / 插件 ABI / `AndroidManifest` 变化
   **不能**通过 patch 下发，必须走完整 APK；补丁生效时机通常为下次启动。
5. **安全 / 合规**：不得把 token / keystore / 校园服务凭据暴露到公开仓库；
   patch 分发链与现有签名一致性需单独评审。

## 与 APK 更新的关系

- APK 更新是**兜底且唯一已落地**的路径，覆盖所有原生 / 资产 / ABI 变化。
- 若未来同时存在两条路径，UI 必须明确区分「patch 可用（下次启动生效）」与
  「完整 APK 可用（需下载安装）」，并如实显示来源与生效时机；两条路径都不得
  伪造进度或完成状态。
- 在 Shorebird 正式接入前，应用内更新**只实现 APK 路径**（见
  [`in-app-update.md`](in-app-update.md)）。
