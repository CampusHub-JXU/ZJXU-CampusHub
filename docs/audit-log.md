## 2026-04-04 23:36:04

**提交哈希**: `6f6b69b`
**修改类型**: chore
**修改范围**: android/gradle.properties, android/gradle/wrapper/gradle-wrapper.properties, android/.gitignore
**修改摘要**: 优化 Android Gradle 构建参数并将缓存目录优先落在项目目录。
**详细说明**:
- 启用 Kotlin 增量编译与 Gradle 并行/缓存以提升后续构建速度
- 将 Gradle Wrapper 分发与压缩包存储从用户目录切换到项目目录
- 新增 /.gradle-user-home/ 忽略规则，避免误提交本地缓存
**关联文件**:
- `android/gradle.properties`
- `android/gradle/wrapper/gradle-wrapper.properties`
- `android/.gitignore`

## 2026-04-05 00:16:44

**提交哈希**: $hash
**修改类型**: chore
**修改范围**: tools/flutter_with_system_proxy.ps1
**修改摘要**: 新增按系统代理同步并执行 Flutter 的一键脚本。
**详细说明**:
- 读取 Windows 用户系统代理配置（ProxyEnable/ProxyServer）
- 将系统代理强制映射到当前终端 HTTP_PROXY/HTTPS_PROXY/ALL_PROXY
- 当系统代理关闭时自动清理代理变量，避免 Gradle 继承旧值
- 支持参数透传到 flutter，并提供 -SkipFlutter 仅同步代理模式
**关联文件**:
- 	ools/flutter_with_system_proxy.ps1

## 2026-04-05 00:27:00

**提交哈希**: $hash
**修改类型**: chore
**修改范围**: android/build.gradle.kts, android/settings.gradle.kts, tools/flutter_with_system_proxy.ps1
**修改摘要**: 配置 Gradle 阿里云镜像并统一 Flutter 国内源环境变量。
**详细说明**:
- 在 allprojects 与 pluginManagement 仓库中增加阿里云 google/public/jcenter 镜像
- 保留官方仓库作为回退，避免单镜像故障导致完全不可用
- 脚本启动时固定写入 PUB_HOSTED_URL 与 FLUTTER_STORAGE_BASE_URL
**关联文件**:
- ndroid/build.gradle.kts
- ndroid/settings.gradle.kts
- 	ools/flutter_with_system_proxy.ps1


## 2026-04-05 13:52:59

**提交哈希**: $hash
**修改类型**: fix
**修改范围**: lib/shared/widgets/ship_card.dart
**修改摘要**: 修复 ShipCard 在 Flutter 3.41.6 下的 InkWell 参数不兼容问题
**详细说明**:
- 移除 InkWell 上不受支持的 clipBehavior 命名参数
- 使用 ClipRRect 对点击区域进行圆角裁剪
- 保留 ShipCard 的 clipBehavior 可配置能力
**关联文件**:
- lib/shared/widgets/ship_card.dart


## 2026-04-05 14:08:39

**提交哈希**: $hash
**修改类型**: fix
**修改范围**: lib/core/auth/zhengfang_auth.dart, lib/shared/widgets/login_widget.dart
**修改摘要**: 排查并修复正方教务登录失败的会话初始化与结果判定问题
**详细说明**:
- 登录前增加上下文预热，先获取登录页并缓存 csrftoken
- 验证码请求与登录提交补充 Referer/Origin 等关键头，提高与网页端一致性
- 扩展登录成功判定逻辑，避免仅匹配 index_initMenu 导致误判
- 强化登录失败提示提取并补充验证码加载失败提示
- 登录表单保留密码原始输入，避免 trim 导致密码失真
**关联文件**:
- lib/core/auth/zhengfang_auth.dart
- lib/shared/widgets/login_widget.dart

## 2026-04-05 22:02:16

**提交哈希**: `57705a0`
**修改类型**: feat
**修改范围**: lib/core/logging, lib/main.dart, lib/features/settings, lib/shared/widgets/webview_page.dart, lib/core/network/dio_client.dart
**修改摘要**: 添加集中式日志系统 AppLogger
**详细说明**:
- 新增 AppLogger 单例：debug/info/error 三级日志，500 条环形缓冲
- 文件存储 app_YYYYMMDD.log，3 天自动轮转
- PII 脱敏：学号、密码、JSESSIONID、手机号自动替换为 [REDACTED]
- kDebugMode 编译期门控，生产环境零开销
- SharedPreferences 持久化开关，设置页新增调试日志切换
- DioClient 添加日志拦截器记录 HTTP 请求/响应/错误
- WebView 控制台日志改用 AppLogger 统一输出
**关联文件**:
- lib/core/logging/app_logger.dart
- lib/core/network/dio_client.dart
- lib/features/settings/settings_page.dart
- lib/main.dart
- lib/shared/widgets/webview_page.dart

## 2026-04-05 22:07:00

**提交哈希**: `8264ec5`
**修改类型**: feat
**修改范围**: 宿舍电量、课表、依赖管理
**修改摘要**: Phase 1 基础设施修复 — 宿舍电量明文流量 + 课表重叠课程 + path_provider
**详细说明**:
- 新增 network_security_config.xml 仅允许 jdhq.wap.zjxu.edu.cn 明文通信 (Task 1.2)
- AndroidManifest 添加 networkSecurityConfig 属性 (Task 1.2)
- DormElectricityService 区分网络超时/连接失败，新增 lastError getter (Task 1.2)
- DormElectricityPage 显示「请确认已连接校园网络」错误提示 (Task 1.2)
- 课表 _DayColumn 改用 Map<int, List<CourseEntry>> 支持同时段多门课 (Task 1.3)
- 冲突课程用 Union-Find 分组，Row 并排渲染 (Task 1.3)
- 添加 path_provider 依赖供 AppLogger 文件存储使用 (Task 1.1 补充)
**关联文件**:
- android/app/src/main/res/xml/network_security_config.xml
- android/app/src/main/AndroidManifest.xml
- lib/features/dorm_electricity/dorm_electricity_service.dart
- lib/features/dorm_electricity/dorm_electricity_page.dart
- lib/features/schedule/schedule_page.dart
- pubspec.yaml

## 2026-04-05 22:15:00

**提交哈希**: `f1e1588`
**修改类型**: feat
**修改范围**: 性能优化、依赖管理、设置页
**修改摘要**: Phase 2 性能优化 + 依赖引入
**详细说明**:
- settings_page: 代理切换改用 Future.microtask 避免阻塞动画 (Task 2.1)
- home_page: 4 次独立刷新合并为 Future.wait + _refreshAll() (Task 2.1)
- notice_service: 缓存 Dio 实例替代每次创建新 Dio() (Task 2.1)
- 新增依赖: connectivity_plus, internet_connection_checker_plus, package_info_plus (Task 2.2)
- settings_page: 底部显示 App 版本号 (Task 2.2)
**关联文件**:
- lib/features/settings/settings_page.dart
- lib/features/home/home_page.dart
- lib/features/notice/notice_service.dart
- pubspec.yaml

