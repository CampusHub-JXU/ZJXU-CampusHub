---
name: flutter-web-live-preview
description: 为 JXU-CampusHub 搭建/运行 Flutter Web 实时预览服务（web-server + 浏览器），边写 UI 边让用户看效果；含 web 兼容性预检、harness 模板、热重载与截图核对流程。适用于 UI 迭代与视觉评审，不用于真机行为验收。
---

# Flutter Web 实时预览（JXU-CampusHub）

## 适用场景与硬约束

- **用途**：UI 迭代时给用户一个可刷新的浏览器地址，边写边看、边改边核对。
- **全量 App 不能编译到 Web**：仓库没有 `web/` 平台目录，且大量 core 模块把
  `dart:ffi` 拉进依赖图（实测链路：`shared/widgets/app_card.dart →
  app_surface_style.dart → core/theme/glass_refraction.dart →
  core/logging/app_logger.dart → … → core/auth/auth_file_lock.dart →
  dart:ffi`），另有 jni / ONNX 原生依赖。
- **因此预览 = `build/web_preview/`（gitignored）里的最小 harness**，只挂载
  web 安全的 UI；登录 / 网络 / 真实业务一律不在预览里跑，全部用假数据。
- 真机行为验收走 `campushub-device-qa` skill；离线视觉回归走
  `tools/render_previews.ps1`；预览不能替代运行时与真机确认。

## 1. 创建 / 复用 harness（`build/web_preview/`，不入库）

```powershell
New-Item -ItemType Directory -Force build\web_preview | Out-Null
flutter create --platforms=web --project-name campus_web_preview --no-pub build\web_preview
```

`build/web_preview/pubspec.yaml`：

```yaml
name: campus_web_preview
description: Local live web preview harness for JXU-CampusHub widgets.
publish_to: none
environment:
  sdk: ^3.14.0
dependencies:
  flutter:
    sdk: flutter
  material_ui: ^1.11.1
  jxu_campus_hub:
    path: ../..
dev_dependencies:
  flutter_test:
    sdk: flutter
flutter:
  uses-material-design: true
```

`build/web_preview/lib/main.dart`（按需替换挂载的组件）：

```dart
import 'package:material_ui/material_ui.dart';

import 'package:jxu_campus_hub/app/theme.dart';
import 'package:jxu_campus_hub/shared/widgets/app_empty_view.dart';
import 'package:jxu_campus_hub/shared/widgets/skeleton_box.dart';

void main() {
  runApp(
    MaterialApp(
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      home: Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: const [
              AppEmptyView(title: 'Preview', message: 'web-safe widgets only'),
              SizedBox(height: 16),
              SkeletonBox(width: 200, height: 24),
            ],
          ),
        ),
      ),
    ),
  );
}
```

预检编译（必须先过这一步）：

```powershell
cd build\web_preview
flutter pub get
flutter build web --debug --no-wasm-dry-run
```

- 成功 → 进入第 2 步。
- 失败且报 `dart:ffi` / `dart:io`：在 “Detailed import paths” 里找到触发文件，
  换更底层的 widget，或按第 4 节约定让该 UI 文件不 import core/logging/network。

> 参考记录（2026-12-11 实测）：`AppTheme` + `AppEmptyView` + `SkeletonBox` 可编译
> 并正常提供服务；`AppCard` 因上述 ffi 链路不可用，挂载前先跑预检。

## 2. 启动预览服务

```powershell
cd build\web_preview
flutter run -d web-server --web-port=8090 --web-hostname=127.0.0.1
```

- 把 `http://127.0.0.1:8090` 发给用户；端口占用时换 8091，先用
  `Get-NetTCPConnection -LocalPort 8090` 确认。
- **需要热重载时**：在可写 PTY 终端（Orca / Netcatty 终端或本机前台窗口）里跑同一
  条命令，agent 向终端发送 `r`（热重载）/ `R`（热重启），用户刷新页面即可。
- **没有可写 PTY 时**：改完代码终止并重启进程（debug 增量编译通常 5–20 秒），
  让用户刷新；不要在后台进程里空等。
- 后台启动示例（Windows）：

```powershell
Start-Process -FilePath pwsh -ArgumentList '-NoProfile','-Command',
  'cd D:\code\jxuc\build\web_preview; flutter run -d web-server --web-port=8090 --web-hostname=127.0.0.1'
```

## 3. 迭代与核对

- 每轮改动：保存 → 热重载 / 重启 → 用浏览器面板（openchamber_web 或 Playwright
  MCP）打开地址截图，核对布局、断点、主题与空态；必要时把截图发给用户。
- 主题双态：harness 同时设置 `lightTheme` / `darkTheme`，加一个切换按钮便于核对。
- 预览只验证「看起来对不对」；行为（缓存、并发、登录态）仍在测试与真机上确认。

## 4. 让新 UI 可预览的约定（推荐）

- 新增 / 重构的 UI 文件尽量不 import `core/logging`、`core/network`、`core/auth`；
  纯视觉组件只依赖 `material_ui` + `core/theme` 的 token，这样天然可进 web 预览。
- 页面级复杂依赖：先在 harness 里用同一套 token / 组件拼视觉稿，确认后再接线；
  **不要把预览专用分支写进生产页面**。

## 5. 清理

- 预览服务进程、`build/web_preview/`、日志与截图都不提交（`/build/` 已在
  `.gitignore`）；结束后停止进程（按端口找 PID 后 `Stop-Process`）。

## 命令速查

| 目的 | 命令 |
| --- | --- |
| 建 harness | `flutter create --platforms=web --project-name campus_web_preview --no-pub build\web_preview` |
| 预检编译 | `cd build\web_preview; flutter build web --debug --no-wasm-dry-run` |
| 起服务 | `flutter run -d web-server --web-port=8090 --web-hostname=127.0.0.1` |
| 校验服务 | `curl.exe -sS -o NUL -w "%{http_code}" --noproxy "*" http://127.0.0.1:8090/` |
| 停服务 | `Get-NetTCPConnection -LocalPort 8090 \| Stop-Process -Id {$_.OwningProcess}` |

## 安全红线

- 预览 harness **禁止**连接真实教务 / CAS / 校园卡 / 电费服务，禁止放置真实账号、
  密码、Cookie 或 Ticket；全部使用 fixture 数据。
- 不把 `build/` 下的截图、日志或 harness 提交进仓库；报告与截图只留在本地。
