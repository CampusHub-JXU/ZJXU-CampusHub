# 测试排障系统

`tools/test_diagnostics.py` 是本仓库的结构性排障入口，用来补足 `flutter test` 和
`flutter analyze` 不容易发现的问题。它默认只让 `error` 级别阻断 CI，`warning` 用来把
需要人工巡检的风险集中到报告里。

## 本地运行

```powershell
python tools/test_diagnostics.py
python tools/test_diagnostics.py --fail-on warning
python tools/test_diagnostics.py --only route_catalog_consistency,navigation_named_routes
python tools/test_diagnostics.py --list-checks
```

报告输出到 `build/test_diagnostics/`：

- `test_diagnostics.md`：给人看的排障报告
- `test_diagnostics.json`：给后续脚本或 CI 汇总消费的结构化结果

## 当前检查项

- `route_catalog_consistency`：功能入口 `primaryActionId` 必须已在 `CampusActionRegistry` 注册，且注册表中 `RouteActionTarget` 的目标路由必须能在 `GoRouter` 中找到。
- `navigation_named_routes`：字面量 `context.pushNamed/goNamed` 必须引用已注册路由。
- `dart_file_naming`：`lib/`、`test/`、`integration_test/` 下 Dart 文件保持 snake_case。
- `test_file_naming`：`test/` 下测试文件必须以 `_test.dart` 结尾。
- `large_dart_files`：800 行以上提示，1600 行以上阻断。
- `feature_test_presence`：每个 `lib/features/<module>/` 应有对应 `test/features/<module>/`。
- `feature_network_discipline`：提示 feature 层直接创建 `Dio()` 的位置。
- `debug_output_discipline`：提示绕过 `AppLogger` 的 `print/debugPrint`。

## 扩展方式

1. 在 `tools/test_diagnostics.py` 中新增一个 `check_<name>(repo: RepoView)` 函数。
2. 返回 `DiagnosticIssue`，按风险选择 `error` 或 `warning`。
3. 把检查注册到 `CHECKS`。
4. 运行：

```powershell
python tools/test_diagnostics.py --self-test
python tools/test_diagnostics.py
python tools/verify.py --profile affected
```

新增检查应优先选择低误报规则。已有代码中的历史风险先用 `warning` 暴露；只有确定会导致
构建、路由、登录、数据或安全问题时，才升级为 `error`。
