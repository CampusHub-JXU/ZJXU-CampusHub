# 历史设备数据事故与操作免责声明

> 按需查阅。本文件记录已经解决的历史问题及少数特定工具行为，不要求日常 UI 开发增加额外检查、测试、分包或防御代码。

## 历史事故（已解决）

- **当时的问题**：开发包尚未采用独立 `.dev` applicationId，调试包与 production 正式包发生安装目标重叠；签名不匹配引发覆盖安装／卸载重装，导致原包数据消失。
- **现在的状态**：Android 的 debug 和 profile 构建已使用 `applicationIdSuffix = ".dev"`，正式包仍为 `edu.zjxu.jxucampushub`。正式包与开发包可同时安装，原来的混装签名冲突问题已经解决。
- **开发方式**：正常的 `flutter run --debug`、Hot Reload、Hot Restart、MCP/Phone Use 可用于已正确分包的 `.dev` 应用，不需要因为这次旧事故改成每轮构建 APK 再安装。

## 特定场景

- `flutter test integration_test` / `flutter drive` 可能卸载测试包或留下测试入口 APK。这是独立于旧 production 签名事故的工具行为；需要保留 **.dev 自身数据**时不要在同一设备做破坏性集成测试，专用测试设备可按需使用。
- 涉及实际支付、真实报名、删除日历事件等副作用的设备自动化，限制在本次用户授权范围内。
- 诊断日志、截图和抓包不要主动公开账号、Cookie、密码及验证码。
- 签名、Native、R8、安装更新的发布验收依据 `build-and-run.md`，不要把它们误当普通 Dart UI 迭代的每轮门槛。

这是背景说明，不作为新增防御性代码或测试的依据。
