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

