# Code Style Guidelines

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-08-29）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

Follow Dart/Flutter defaults first, then these project conventions.

### Imports
- Group imports in this order:
  1) Dart SDK (`dart:*`)
  2) Package imports (`package:*`)
  3) Relative project imports (`../`, `../../`)
- Keep one blank line between groups.
- Prefer relative imports for local files (matches existing codebase).

### Formatting and File Design
- Run `dart format <changed-files>` after edits; avoid repository-wide formatting for small tasks.
- Use trailing commas to keep formatter output stable.
- Keep files focused (one major widget/service/model per file).
- **Single file must not exceed 1000 lines.** If a file grows past ~800 lines, proactively extract widgets, helpers, or sub-services into separate files.
- After splitting files, keep dependencies as a DAG: lower-level models/services/widgets may be imported upward, but avoid circular imports between pages, widgets, controllers, and services.
- Prefer `const` constructors/widgets where possible.
- Prefer `final` for locals/fields unless mutation is needed.

### Types and Null Safety
- Keep strict null safety; avoid nullable fields unless required by flow.
- Use explicit return types for services/models (e.g., `Future<List<GradeEntry>>`).
- Parse remote payloads defensively (`as String? ?? ''`, `tryParse`, sane defaults).
- Prefer typed Dio calls (`get<Map<String, dynamic>>`, `post<String>`, etc.).

### Naming
- Files: `snake_case.dart`
- Classes/enums/typedefs: `PascalCase`
- Methods/variables/params: `camelCase`
- Private members: leading underscore (`_field`)
- Route names/paths: kebab-like strings (e.g., `'campus-card'`, `'/campus-card'`)
- Keep UI text Chinese when surrounding UI is Chinese.

### Widgets, State, and Routing
- Keep page state local inside `State` classes.
- Do not introduce Provider/Bloc/Riverpod unless explicitly requested.
- For async UI work, check `mounted` before `setState` after `await`.
- Keep loading/error/content branch patterns used by existing pages.
- Register new pages in `lib/app/routes.dart` and navigate by route name. Pushed top-level routes must use the `_appRoute` helper (explicit `MaterialPage`); go_router 18 mis-detects the app type under `MaterialApp.router`, so a plain `builder:` route is wrapped in `NoTransitionPage` and loses the global page transition (instant cut). Shell branch roots keep plain `builder:`; `RouteActionTarget`'s `extra` is passed through by `AppActionDispatcher` / the cold-start shortcut branch.
- Dropdown selectors: use only `AppDropdown` (`lib/shared/widgets/app_dropdown.dart`; pass `label` for form fields). Never `DropdownButton` / `DropdownButtonFormField` / `DropdownMenu` / `CupertinoPicker` sheets — `test/structure/dropdown_unification_test.dart` fails on them.

### Layering（分层）
- 依赖方向 `app → features → core/shared`：`core/` 与 `shared/` **不得** import `app/` 或 `features/`；同级 feature 之间不得互相 import。`test/structure/import_layering_test.dart` 强制执行；已知 P2 跨 feature 债务（home 聚合枢纽等）棘轮在其 `_allowedFeatureEdges` 白名单里——边消失就删条目，**绝不新增**。
- 主题 / 偏好 / 字号控制器与 `PersonalizationController` 放在 `lib/core/theme/`（不在 `app/`）；每个 feature 的后台任务逻辑放在各自的 `<feature>_background.dart`，由 `lib/app/background_task_dispatcher.dart` 组合。
- 共享 helper 先复用（`lib/core/academic/`、`lib/core/async/`、`lib/core/platform/safe_invoke.dart`、`lib/core/storage/atomic_json_file.dart`、`lib/core/network/cancel_token_x.dart`、`lib/core/network/webview_direct_route.dart` 等），清单见 `@docs/agents/features.md` §10。

### Flutter agent plugins
- For UI/Dart edits, follow `@docs/agents/agentic-flutter.md`: connect a persistent Debug Session, proactively Hot Reload, and use Phone Use/ADB to verify the actual page. Keep full build, global analyze and exhaustive tests for matching task scopes, not every UI tweak.
- Prefer `flutter-add-widget-test`, `flutter-add-widget-preview`, `flutter-fix-layout-issues`, and `flutter-build-responsive-layout` from `flutter/agent-plugins`. Use the Dart/Flutter MCP server (`dart mcp-server`) when available for live diagnostics. Do not apply the repository setup skills blindly: routing is already centralized with `go_router`, networking uses `dio`, and the feature-first architecture/state/auth rules in AGENTS.md are authoritative. `flutter-use-http-package`, broad architecture rewrites, and localization setup require an explicit task.

## 相关文档

- 命名约定与仓库结构：`@docs/agents/project-structure.md`
- 功能侧叙述 / 共享 UI 与缓存契约：`@docs/agents/features.md`
