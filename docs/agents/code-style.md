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
- Run `dart format .` after edits.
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
- Register new pages in `lib/app/routes.dart` and navigate by route name. Pushed top-level routes must use the `_appRoute` helper (explicit `MaterialPage`); a plain `builder:` route gets `NoTransitionPage` from go_router 18 and loses the global page transition.
- Dropdown selectors: use only `AppDropdown` (`lib/shared/widgets/app_dropdown.dart`; pass `label` for form fields). Never `DropdownButton` / `DropdownButtonFormField` / `DropdownMenu` / `CupertinoPicker` sheets — `test/structure/dropdown_unification_test.dart` fails on them.

## 相关文档

- 命名约定与仓库结构：`@docs/agents/project-structure.md`
