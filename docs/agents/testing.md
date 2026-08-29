# Testing Guidance

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-08-29）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

- Add or update tests for parsing, auth flows, and non-trivial widgets.
- Prefer unit tests for model parsing and service mapping boundaries.
- Use widget tests for state transitions (loading -> error -> content).
- Name tests in `snake_case` and end files with `_test.dart`.
- 新增 feature 时，应同步补充 `test/features/<module>/` 下的 parser/service/widget 覆盖；暂未覆盖会被 `feature_test_presence` 诊断为 warning。
- 新增或修改路由、功能入口、日志、网络调用、文件拆分时，必须运行 `python tools/test_diagnostics.py` 或 `.\tools\ci_test.ps1 -SkipFullTest`，不要只依赖 `flutter analyze`。
- 扩展排障规则时，按 `docs/test-diagnostics.md` 注册新的 `DiagnosticCheck`，先用低误报规则；历史问题先以 warning 暴露，确定会破坏构建、路由、登录、数据或安全时再升级为 error。
- 测试基线重置统一走 `test/helpers/test_setup.dart`，新增可缓存状态的 service 时补充 `debugReset()` 或等价测试钩子。
- 涉及 `PopupMenuButton`、对话框、平台通道等交互时，测试需先触发真实 UI 入口，再断言菜单项或回调结果，避免直接查找懒加载菜单内容。
- 变更日志、认证、WebView、网络层时，优先回归 `test/core/auth/`、`test/core/update/`、`test/shared/widgets/`、`test/features/campus_card/`、`test/features/grades/`。

## 相关文档

- 构建 / 测试命令：`@docs/agents/build-and-run.md`
- 日志与错误处理约定：`@docs/agents/logging-errors.md`
