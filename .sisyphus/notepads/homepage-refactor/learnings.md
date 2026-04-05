## 2026-04-05 Task: homepage-refactor

### 项目约定
- Flutter + Dart 3 + Material 3 + go_router
- 状态管理：StatefulWidget + setState（不引入新框架）
- 颜色：AppColors.primary = #8B1A2D（酒红色）
- 导航：context.pushNamed(routeName)
- 文件：lib/features/home/home_page.dart（唯一修改目标）

### 设计令牌
- background: #F5F5F5（页面底色，页面级 override）
- surface: #FFFFFF（卡片/内容区）
- divider: #E0E0E0（垂直分割线）
- radius: lg=12, md=8, sm=4
- spacing: xs=4, sm=8, md=12, lg=16, xl=24

### 重要发现
- ShipCard 有不对称圆角（上16/下8），重构后首页不再使用，但不修改组件本身
- _campusCardBalanceValue 字段未使用（flutter analyze 报告）
- _dormElectricity 字段未使用
- _openDormElectricity 方法未使用
- _currentNoticeIndex 字段未使用
- NoticeService/NoticeModel 在移除 CampusNews 后不再需要

### Task 2 完成情况 (2026-04-05 22:45)

**重构目标**: 替换 CustomScrollView + SliverAppBar 为 SingleChildScrollView + Column

**实现细节**:
1. 移除 _headerSolid 状态变量及相关 NotificationListener
2. 新增 _buildHeader() 方法：固定酒红色头部卡片 (AppColors.primary, radius 12, padding 16)
3. 新增 _buildCourseContent() 方法：保留三种状态逻辑
4. 设置页面底色为 #F5F5F5 (浅色模式), 暗色模式保持系统默认
5. 移除 _buildSliverAppBar()、_buildNextClassCard() 方法
6. 移除 _NextClassCard 类 (234 行)
7. 保留 _CardActionButton 类

**文件变化**: 878 行 → 737 行 (减少 141 行)

**验证结果**: flutter analyze 0 errors

**经验总结**:
- 使用 SingleChildScrollView + Column 替代 CustomScrollView + SliverAppBar 简化布局
- 固定头部卡片避免滚动状态管理复杂性
- 将业务逻辑从独立类迁移到状态类方法，减少代码分散
- GestureDetector 包裹整个卡片实现点击跳转
- withValues(alpha: 0.7) 替代 withOpacity(0.7) 符合新 API 规范
