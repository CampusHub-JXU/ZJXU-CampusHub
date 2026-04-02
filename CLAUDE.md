# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

**嘉大通 (Jiadatong)** — 嘉兴学院校园服务聚合 App，将校园内分散的服务整合到一个 Flutter App 中。功能模块：课表查询、成绩查询、校园卡、服务大厅、设置。

## Commands

```bash
# 运行应用
flutter run

# 构建
flutter build apk           # Android
flutter build ios           # iOS

# 静态分析（lint）
flutter analyze

# 运行测试
flutter test

# 运行单个测试文件
flutter test test/widget_test.dart

# 获取/更新依赖
flutter pub get
```

## Architecture

**无状态管理库**，当前仅使用 Flutter 内置 `StatelessWidget` / `StatefulWidget`，未引入 Riverpod / Bloc / Provider 等。

**路由**：`go_router ^14`，集中定义在 `lib/app/routes.dart`，所有路由以命名路由方式跳转（`context.pushNamed('route-name')`）。

**主题**：Material 3，seed color `#1565C0`（深蓝），light/dark 双主题定义于 `lib/app/theme.dart`，跟随系统。

**目录结构**：

```
lib/
├── main.dart               # 入口
├── app/
│   ├── app.dart            # MaterialApp.router 根组件
│   ├── routes.dart         # GoRouter 路由表
│   └── theme.dart          # AppTheme（light + dark）
└── features/               # 按功能模块划分
    ├── home/               # 首页（2×2 功能卡片入口）
    ├── schedule/           # 课表（开发中）
    ├── grades/             # 成绩（开发中）
    ├── campus_card/        # 校园卡（开发中）
    ├── service_hall/       # 服务大厅（开发中）
    └── settings/           # 设置（开发中）
```

新功能模块放在 `lib/features/<module_name>/` 下，页面文件命名为 `<module_name>_page.dart`，并在 `lib/app/routes.dart` 中注册路由。
