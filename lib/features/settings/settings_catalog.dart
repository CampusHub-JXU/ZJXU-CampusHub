enum SettingsGroup {
  appearance('外观'),
  semesterCalendar('学期与日历'),
  appMaintenance('应用与维护');

  const SettingsGroup(this.title);
  final String title;
}

/// 同一节中的双列磁贴和列表分别排版。子页条目没有正文分组。
enum SettingsBlock {
  appearance(SettingsGroup.appearance, bento: true),
  semester(SettingsGroup.semesterCalendar, bento: true),
  calendar(SettingsGroup.semesterCalendar),
  reminders(SettingsGroup.semesterCalendar),
  app(SettingsGroup.appMaintenance),
  maintenance(SettingsGroup.appMaintenance);

  const SettingsBlock(this.group, {this.bento = false});
  final SettingsGroup group;
  final bool bento;
}

enum SettingsAction {
  theme,
  personalization,
  semester,
  calendar,
  status,
  scan,
  cleanup,
  reminder,
  advance,
  notifications,
  channel,
  promoted,
  alarm,
  campus,
  update,
  route,
  telemetry,
  cache,
  welcome,
}

class SettingsItem {
  const SettingsItem({
    required this.title,
    required this.keywords,
    this.block,
    this.action,
    this.routeName,
    this.breadcrumb,
    this.androidOnly = false,
  }) : assert(action != null || routeName != null);
  final String title;
  final String keywords;
  final SettingsBlock? block;
  final SettingsAction? action;
  final String? routeName;
  final String? breadcrumb;
  final bool androidOnly;
  String get searchText => "$title ${breadcrumb ?? ''} $keywords".toLowerCase();
}

const settingsCatalog = <SettingsItem>[
  SettingsItem(
    block: SettingsBlock.appearance,
    title: '主题与材质',
    keywords: '主题 材质 模式 浅色 深色 跟随系统 色彩 配色 颜色 字体 排版',
    action: SettingsAction.theme,
    routeName: 'appearance-theme',
  ),
  SettingsItem(
    block: SettingsBlock.appearance,
    title: '首页个性化',
    keywords: '首页 个性化 壁纸 流体 背景 视效',
    action: SettingsAction.personalization,
    routeName: 'appearance-personalization',
  ),
  SettingsItem(
    block: SettingsBlock.semester,
    title: '开学日',
    keywords: '开学 学期 日期 校历 恢复默认',
    action: SettingsAction.semester,
  ),
  SettingsItem(
    block: SettingsBlock.semester,
    title: '写入系统日历',
    keywords: '写入 系统 日历 同步 课表 导出',
    action: SettingsAction.calendar,
  ),
  SettingsItem(
    block: SettingsBlock.calendar,
    title: '同步状态',
    keywords: '日历 同步',
    action: SettingsAction.status,
  ),
  SettingsItem(
    block: SettingsBlock.calendar,
    title: '扫描遗留日程',
    keywords: '扫描 遗留 日程 清理 日历',
    action: SettingsAction.scan,
  ),
  SettingsItem(
    block: SettingsBlock.calendar,
    title: '上次清理结果',
    keywords: '日历 遗留',
    action: SettingsAction.cleanup,
  ),
  SettingsItem(
    block: SettingsBlock.reminders,
    title: '课前提醒',
    keywords: '课前 提醒 通知 原生 闹钟',
    action: SettingsAction.reminder,
    androidOnly: true,
  ),
  SettingsItem(
    block: SettingsBlock.reminders,
    title: '提前提醒',
    keywords: '课前提醒 提醒 时间 提前 分钟',
    action: SettingsAction.advance,
    androidOnly: true,
  ),
  SettingsItem(
    block: SettingsBlock.reminders,
    title: '课前通知暂不可用',
    keywords: '通知 权限',
    action: SettingsAction.notifications,
    androidOnly: true,
  ),
  SettingsItem(
    block: SettingsBlock.reminders,
    title: '通知横幅与悬浮设置',
    keywords: '频道 课前提醒',
    action: SettingsAction.channel,
    androidOnly: true,
  ),
  SettingsItem(
    block: SettingsBlock.reminders,
    title: '课前实时通知',
    keywords: '倒计时',
    action: SettingsAction.promoted,
    androidOnly: true,
  ),
  SettingsItem(
    block: SettingsBlock.reminders,
    title: '精确闹钟设置',
    keywords: '授权 延迟',
    action: SettingsAction.alarm,
    androidOnly: true,
  ),
  SettingsItem(
    block: SettingsBlock.app,
    title: '所在校区',
    keywords: '梁林 平湖',
    action: SettingsAction.campus,
  ),
  SettingsItem(
    block: SettingsBlock.app,
    title: '桌面组件',
    keywords: '桌面 组件 小组件 快捷方式 课表 widget',
    routeName: 'desktop-background',
    androidOnly: true,
  ),
  SettingsItem(
    block: SettingsBlock.app,
    title: '权限与后台',
    keywords: '权限 后台 保活 通知 日历 闹钟 电池 自启动 快捷方式',
    routeName: 'permissions',
    androidOnly: true,
  ),
  SettingsItem(
    block: SettingsBlock.app,
    title: 'AI 模型与接口',
    keywords: '模型 接口 大模型 api 密钥 key',
    routeName: 'ai-settings',
  ),
  SettingsItem(
    block: SettingsBlock.maintenance,
    title: '检查更新',
    keywords: '检查 更新 版本 升级 新版本',
    action: SettingsAction.update,
  ),
  SettingsItem(
    block: SettingsBlock.maintenance,
    title: '更新下载线路',
    keywords: '更新 下载 线路 节点 自动 r2 cloudflare edgeone',
    action: SettingsAction.route,
    androidOnly: true,
  ),
  SettingsItem(
    block: SettingsBlock.maintenance,
    title: '匿名活跃统计',
    keywords: '遥测 统计 隐私 活跃 dau telemetry',
    action: SettingsAction.telemetry,
  ),
  SettingsItem(
    block: SettingsBlock.maintenance,
    title: '清除离线缓存',
    keywords: '清除 离线 缓存 清理',
    action: SettingsAction.cache,
  ),
  SettingsItem(
    block: SettingsBlock.maintenance,
    title: '重放新手引导',
    keywords: '重放 新手 引导 欢迎 向导',
    action: SettingsAction.welcome,
  ),
  // ── 主题与材质（appearance-theme）──────────────────────────────────────
  SettingsItem(
    title: '主题模式',
    keywords: '跟随系统 浅色 深色 夜间 暗黑 自动 theme mode dark light',
    breadcrumb: '主题与材质',
    routeName: 'appearance-theme',
  ),
  SettingsItem(
    title: '液态玻璃',
    keywords: '通透度 标准 极致 清透 均衡 磨砂 折射 glass',
    breadcrumb: '主题与材质',
    routeName: 'appearance-theme',
  ),
  SettingsItem(
    title: '主题色彩',
    keywords:
        '嘉大红 嘉大蓝 湖青 紫罗兰 樱粉 暖橙 松绿 石墨 自定义主题色 配色 颜色 种子色 色卡 color palette seed',
    breadcrumb: '主题与材质',
    routeName: 'appearance-theme',
  ),
  SettingsItem(
    title: '深色主题纯黑背景',
    keywords: '纯黑模式 oled 纯黑 背景 黑色 省电 amoled black dark',
    breadcrumb: '主题与材质 › 显示与排版',
    routeName: 'appearance-theme',
  ),
  SettingsItem(
    title: '文本缩放',
    keywords: '字体大小 缩放比例 恢复默认缩放 字号 文字 排版 font size scale text',
    breadcrumb: '主题与材质 › 显示与排版',
    routeName: 'appearance-theme',
  ),

  SettingsItem(
    title: '应用图标',
    keywords: '黑白互换 跟随主题色 嘉大红 图标样式 icon launcher',
    breadcrumb: '主题与材质 › 应用图标',
    routeName: 'appearance-theme',
  ),

  // ── 首页个性化（appearance-personalization）───────────────────────────
  SettingsItem(
    title: '壁纸',
    keywords: '更换壁纸 铺满 适应 居中 填充方式 位置 缩放 移除壁纸 背景图片 wallpaper background image',
    breadcrumb: '首页个性化 › 壁纸',
    routeName: 'appearance-personalization',
  ),
  SettingsItem(
    title: '流体背景',
    keywords: '动态背景 效果 流体 动画 shader 耗电 液态',
    breadcrumb: '首页个性化 › 壁纸',
    routeName: 'appearance-personalization',
  ),
  SettingsItem(
    title: '校徽水印',
    keywords: '校徽 水印 状态区 logo watermark badge',
    breadcrumb: '首页个性化 › 首页内容',
    routeName: 'appearance-personalization',
  ),
  SettingsItem(
    title: '今日全部课程',
    keywords: '今日课程 全部课程 首页课程 课程卡片',
    breadcrumb: '首页个性化 › 首页内容',
    routeName: 'appearance-personalization',
  ),
  SettingsItem(
    title: '教务处公告',
    keywords: '公告 教务 通知 首页公告 jw 教务处',
    breadcrumb: '首页个性化 › 首页内容',
    routeName: 'appearance-personalization',
  ),

  // ── 桌面组件（desktop-background，仅 Android）───────────────────────────
  SettingsItem(
    title: '桌面组件',
    keywords: '2×2 4×2 4×4 下一节课 今日课表 校园总览 小组件 widget 添加到桌面',
    breadcrumb: '桌面组件 › 桌面组件',
    routeName: 'desktop-background',
    androidOnly: true,
  ),
  SettingsItem(
    title: '今日课表快捷方式',
    keywords: '快捷方式 桌面 shortcut 固定 课表',
    breadcrumb: '桌面组件 › 快捷方式',
    routeName: 'desktop-background',
    androidOnly: true,
  ),

  // ── 权限与后台（permissions，仅 Android）────────────────────────────────
  SettingsItem(
    title: '通知权限',
    keywords: '通知 权限 notification 开启通知',
    breadcrumb: '权限与后台 › 应用权限',
    routeName: 'permissions',
    androidOnly: true,
  ),
  SettingsItem(
    title: '日历权限',
    keywords: '日历读写权限 日历 读写 权限 同步 课表 calendar permission',
    breadcrumb: '权限与后台 › 应用权限',
    routeName: 'permissions',
    androidOnly: true,
  ),
  SettingsItem(
    title: '桌面快捷方式权限',
    keywords: '快捷方式 权限 创建 shortcut permission 小米 hyperos',
    breadcrumb: '权限与后台 › 应用权限',
    routeName: 'permissions',
    androidOnly: true,
  ),
  SettingsItem(
    title: '精确闹钟',
    keywords: '闹钟 精确 alarm 提醒 exact',
    breadcrumb: '权限与后台 › 后台运行',
    routeName: 'permissions',
    androidOnly: true,
  ),
  SettingsItem(
    title: '电池优化',
    keywords: '电池 优化 后台 保活 省电 battery optimization 无限制',
    breadcrumb: '权限与后台 › 后台运行',
    routeName: 'permissions',
    androidOnly: true,
  ),
  SettingsItem(
    title: '自启动',
    keywords: '自启动 开机启动 小米 autostart 后台',
    breadcrumb: '权限与后台 › 后台运行',
    routeName: 'permissions',
    androidOnly: true,
  ),
  SettingsItem(
    title: '系统应用信息',
    keywords: '应用信息 系统设置 app info 应用详情',
    breadcrumb: '权限与后台 › 后台运行',
    routeName: 'permissions',
    androidOnly: true,
  ),

  // ── AI 模型与接口（ai-settings）───────────────────────────────────────
  SettingsItem(
    title: 'AI 服务配置',
    keywords:
        'deepseek openai 兼容 base url 模型 api key 密钥 温度 测试连接 '
        '大模型 接口 配置 服务 llm provider apikey temperature',
    breadcrumb: 'AI 模型与接口',
    routeName: 'ai-settings',
  ),
];
