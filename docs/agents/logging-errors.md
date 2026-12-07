# Logging & Error Handling

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-08-29）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

## Logging Conventions
- 使用 `AppLogger.instance.log(...)` 或分类快捷方法（如 `auth/network/webview/ui`），不要继续新增无分类字符串日志。
- 日志级别使用原则：`debug` 仅保留排障细节，`info` 用于关键状态变化，`warn` 用于可恢复异常或回退分支，`error` 用于真实失败。
- `webview` 与 `network` 明细日志默认视为高噪音信号，应受 `LogConfig` 开关控制，不要默认常开。
- 需要捕获异常时优先传入 `error` / `stackTrace` 参数，不要把完整堆栈硬编码拼进 message。
- 调整日志系统时，应同时检查 `main.dart` 全局异常捕获、`settings_page.dart` 调试开关、`about_page.dart` 诊断导出与相关测试。

## Diagnostic Log Export
- `auth` 类 info+ 日志始终进入内存认证轨迹（300 条，Release 也保留）；异常等 `force` 日志也会进入普通缓冲。
- Release 完整诊断日志默认关闭；「关于 → 诊断 → 记录完整诊断日志」写入 `app_logger_diagnostic_capture`，开启后所有分类按 `LogConfig` 进入 500 条内存缓冲并追加到应用私有目录 `logs/app_YYYYMMDD.log`（保留 3 天）。Debug 构建始终记录。
- 「关于 → 诊断」提供复制登录诊断日志与「导出诊断日志」：后者生成 `JXU-diagnostics-<时间>.md`，经系统分享发出；分享不可用时回退复制全文。报告含环境元数据、认证轨迹、非认证日志以及开启采集时今天的持久化日志尾部（最后 200 行，可能重复）。
- 报告只读本机、不联网、不上传；所有条目沿用 `AppLogger._scrub`。新增日志字段必须继续走脱敏，不得写入密码、验证码答案、Cookie、ticket、完整学号等。

## Error Handling
- Catch `DioException` for network failures with user-friendly messages.
- Use broad `catch` as fallback to avoid UI crashes.
- Surface errors to UI state (`_error`) and provide retry actions.
- Swallow errors only when intentionally non-blocking (e.g., captcha refresh).

## Common Pitfalls
- Do not create a new `Dio()` in features; always use `DioClient.instance`.
- Do not put HTTP calls directly in `build`; keep them in services.
- Do not call `setState` after `await` without verifying `mounted`.
- Do not add new routes without updating `lib/app/routes.dart`.
- Do not edit generated output in `build/` or `.dart_tool/`.
