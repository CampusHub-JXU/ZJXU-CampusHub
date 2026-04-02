# AGENTS.md

Guidance for agentic coding assistants working in `jiadatong`.
This file is derived from current repo state (`CLAUDE.md`, `pubspec.yaml`, `analysis_options.yaml`, and `lib/`).

## Project Snapshot
- App: **嘉大通 (Jiadatong)**, a Flutter campus portal for 嘉兴大学.
- Stack: Flutter + Dart 3 + Material 3 + `go_router` + `dio`.
- Architecture: feature-first modules under `lib/features/`.
- State: Flutter local state only (`StatefulWidget` + `setState`).
- Routing: centralized in `lib/app/routes.dart`, navigation via `context.pushNamed(...)`.
- Theme: Material 3 seed theme in `lib/app/theme.dart`, light/dark follows system.

## Rule Files (Cursor/Copilot)
- `.cursor/rules/`: not found
- `.cursorrules`: not found
- `.github/copilot-instructions.md`: not found
No additional Cursor/Copilot rule files are active.

## Build / Lint / Test Commands
Run commands at repo root: `E:\Coding\vibecoding\jiadatong`

### Setup
```bash
flutter pub get
```

### Run
```bash
flutter run
```

### Lint / Analyze
```bash
flutter analyze
```
Lint config is inherited from `package:flutter_lints/flutter.yaml` via `analysis_options.yaml`.

### Tests
```bash
flutter test
```
```bash
flutter test test/path/to/file_test.dart
```
```bash
flutter test --plain-name "case name substring" test/path/to/file_test.dart
```
Current state: no committed tests yet under `test/`; add tests when implementing/changing logic.

### Build
```bash
flutter build apk
flutter build ios
```

## Repository Structure
```text
lib/
  main.dart
  app/
    app.dart
    routes.dart
    theme.dart
  core/
    auth/
    network/
  features/
    <module>/
  shared/
    widgets/
```
Feature naming convention:
- Page: `<module_name>_page.dart`
- Service: `<module_name>_service.dart`
- Model: `<module_name>_model.dart`

## Code Style Guidelines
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
- Register new pages in `lib/app/routes.dart` and navigate by route name.

### Networking, Auth, and Security
- Use shared `DioClient.instance.dio`; do not instantiate ad-hoc Dio clients.
- Keep HTTP calls in `*_service.dart`, not in widget build methods.
- Preserve cookie/session handling through existing cookie interceptor setup.
- Store credentials only via `CredentialStore` (`flutter_secure_storage`).
- Never log plaintext credentials, tokens, or cookies.

### Error Handling
- Catch `DioException` for network failures with user-friendly messages.
- Use broad `catch` as fallback to avoid UI crashes.
- Surface errors to UI state (`_error`) and provide retry actions.
- Swallow errors only when intentionally non-blocking (e.g., captcha refresh).

### Common Pitfalls
- Do not create a new `Dio()` in features; always use `DioClient.instance`.
- Do not put HTTP calls directly in `build`; keep them in services.
- Do not call `setState` after `await` without verifying `mounted`.
- Do not add new routes without updating `lib/app/routes.dart`.
- Do not edit generated output in `build/` or `.dart_tool/`.

## Testing Guidance
- Add or update tests for parsing, auth flows, and non-trivial widgets.
- Prefer unit tests for model parsing and service mapping boundaries.
- Use widget tests for state transitions (loading -> error -> content).
- Name tests in `snake_case` and end files with `_test.dart`.

## Agent Workflow Checklist
1. Read related files first (`routes.dart`, feature page/service/model, core auth/network).
2. Make minimal edits consistent with nearby code.
3. Run `flutter analyze` after changes.
4. Run relevant tests (`flutter test` or single-file command).
5. Avoid new state-management frameworks unless requested.
6. Do not edit generated artifacts (`build/`, `.dart_tool/`, generated platform files).
