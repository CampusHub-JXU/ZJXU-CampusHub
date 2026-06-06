# AGENT.md

AI Agent 工作指南 — 针对自动化代码修改、测试、CI 的规范。

## 核心原则

1. **改完必须跑测试**：`flutter test` 全量通过才能提交，不允许提交有回归的代码
2. **遵循现有模式**：先读同类文件（如同模块的其他 Service）再写，不要发明新模式
3. **最小变更**：只改需求涉及的文件，不做无关重构、不顺手清理、不加未来可能用到的抽象
4. **中文 Commit Message**：格式 `<type>: <描述>`，body 用中文列出变更点

## 修改前必读

开始改代码前，先读以下文件理解上下文：

| 文件 | 用途 |
|------|------|
| `CLAUDE.md` | 项目全貌、架构、测试规范 |
| `lib/app/app_bootstrap_controller.dart` | 启动阶段，理解数据何时可用 |
| `test/helpers/test_setup.dart` | 测试环境重置，新增 Service 必须同步更新 |
| `test/helpers/mock_http_client_adapter.dart` | HTTP mock 工具 |

## 新增 Service 模板

新增功能 Service 时，遵循以下结构：

```dart
class XxxService {
  XxxService._();
  static final XxxService instance = XxxService._();

  static const _cacheKey = 'xxx_cached_data';
  static const _cacheTimeKey = 'xxx_cached_at';
  static const _refreshWindow = Duration(hours: N);

  List<XxxEntry>? _cachedXxx;
  DateTime? _lastSavedAt;

  List<XxxEntry>? get cachedXxx => _cachedXxx;
  bool get isCacheFresh { /* ... */ }

  Future<bool> restoreCache() async {
    // SharedPreferences → JSON decode → _cachedXxx + _lastSavedAt
  }

  Future<List<XxxEntry>> fetchXxx({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedXxx != null && isCacheFresh) return _cachedXxx!;
    // ... 网络请求 ...
    _cachedXxx = result;
    await _persistCache(result);
    return result;
  }

  Future<void> _persistCache(List<XxxEntry> data) async {
    // SharedPreferences.setString + setInt
  }

  @visibleForTesting
  void debugReset() {
    _cachedXxx = null;
    _lastSavedAt = null;
  }
}
```

**必须同步做的事**：
- `lib/app/app_bootstrap_controller.dart`：在 `_runWarmUp()` 的 `Future.wait` 中加 `XxxService.instance.restoreCache()`
- `test/helpers/test_setup.dart`：在 `resetTestEnvironment()` 中加 `XxxService.instance.debugReset()`

## 新增页面测试模板

```dart
// test/features/xxx/xxx_page_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/features/xxx/xxx_page.dart';
import 'package:jxu_campus_hub/features/xxx/xxx_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    XxxService.instance.debugReset();
  });

  testWidgets('renders cached data immediately', (tester) async {
    // 预填缓存
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('xxx_cached_data', jsonEncode([...]));
    await XxxService.instance.restoreCache();

    await tester.pumpWidget(const MaterialApp(home: XxxPage()));
    await tester.pump();

    expect(find.text('期望内容'), findsOneWidget);
  });
}
```

## 通知/后台任务修改规范

修改 `lib/core/notification/background_task_service.dart` 时注意：

1. **主机制是 `zonedSchedule` + `alarmClock`**，不要删除或降级
2. **WorkManager 是备用**，用 `ExistingPeriodicWorkPolicy.keep`，不要改成 `replace`
3. **`foregroundCheckAndNotify()`** 是前台恢复时调用的，必须在 `main.dart` 的 `AppLifecycleListener` 中触发
4. **通知 ID 常量**：`_immediateNotificationId = 100`（前台/WorkManager）、`_scheduledNotificationId = 200`（定时），不要冲突
5. 修改后必须在真机上测试：App 被杀后定时通知是否仍能触发

## CI 相关

- CI 配置：`.github/workflows/ci.yml`
- 自动执行：`dart format` → `flutter analyze` → `flutter test --coverage`
- 不需要手动修改 CI 来覆盖新测试文件，`flutter test` 自动发现 `test/` 下所有 `*_test.dart`
- 新增依赖后必须跑 `flutter pub get` 并提交 `pubspec.lock`

## 常见陷阱

| 陷阱 | 正确做法 |
|------|---------|
| Singleton 测试状态泄漏 | `setUp()` 里调 `debugReset()` + `SharedPreferences.setMockInitialValues({})` |
| `pumpAndSettle` 卡死 | 有无限动画的页面用 `pump()` + `pump(Duration(...))` |
| 校园卡页面自动弹 WebView | 必须监听 `AppBootstrapController.phase`，等 `localStateReady` 后再决定 |
| 考试数据每次重启都请求 | 已有 SharedPreferences 缓存，`fetchExams()` 默认走缓存，只有 `forceRefresh: true` 才重新请求 |
| WorkManager 国产手机不触发 | 主机制已改用 `zonedSchedule + alarmClock`，WorkManager 仅作备用 |
