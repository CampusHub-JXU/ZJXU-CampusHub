# 设计基线（Phase 0 交付）

> 目标：在动任何 UI 之前，把 **JXU-CampusHub 0.11.9 现在的样子**变成可追溯、可编辑、可对照的基线。
> 本轮**没有修改**任何 Flutter 生产代码、业务逻辑或现有设计文档的结论；只新增了这份基线与采集工具。

---

## 交付清单

| 文件 | 内容 | 怎么用 |
|---|---|---|
| `screen-inventory.md` | 41 个页面级文件的 7 项盘点 + **状态覆盖矩阵**（按代码实际引用判定） | 查「某页有没有空/错/加载态」 |
| `navigation-map.md` | 33 条 GoRoute 全表、深度分布、深链 action 表、弹层清单、三方核对 | 查「某页从哪进、能返回到哪」 |
| `component-inventory.md` | 44 个共享组件 / 51 个 class / 23 个 helper，逐文件调用点计数 | 查「某个控件被改会炸多少地方」 |
| `ui-audit.md` | 逐页视觉审计（P0–P3）+ 横向不一致对照表 | 查「这一屏具体哪里不对」 |
| `design-debt-report.md` | **0D 主交付**：8 条根因、旧规范冲突 10 条、量化、To-Be 约束、T0–T9 计划 | 决定「下一阶段做什么、不做什么」 |
| `screenshots/` | 63 张真机截图（light 35 / dark 23 / current 5） | 视觉证据 |
| `screenshots/INDEX.md` | 每张图的页面 / 状态 / 采集方式 / 设备参数 | 溯源 |
| `od/` | 8 页可编辑 HTML/CSS 原型 + 索引页 | 0C 复现 |
| `_work/` | 原始观察记录、图标审计、子代理视觉笔记 | 过程材料，不必通读 |

**OpenDesign 项目**：`JXUC / As-Is`，id `jxuc-as-is-cd54`，9 个页面 artifact（含索引页），截图与 `as-is.css` 已就位，画布内已能预览。

- 项目磁盘目录：`%APPDATA%\Open Design\namespaces\release-stable-win\data\projects\jxuc-as-is-cd54`
  （内含 `*.html`、`*.html.artifact.json`、`as-is.css`、`shots/`）
- 注意：`opendesign --no-open`（CLI）用的是另一套数据根 `…\Programs\Open Design\resources\app\prebundled\.od\`，
  **在 CLI 里建的项目不会出现在桌面 App 里**。要让 App 看到，必须写进上面那个 `namespaces\release-stable-win` 目录，
  或用 `--daemon-url` 指向 App 的 daemon（App 每次启动端口都会变，先 `netstat` 找 `/api/health` 有响应的那个）。
- 若 App 显示「账号连接中断，正在自动恢复…」并导致 **全部项目为空**：那是云身份没解析出来（钱包缓存 `stale: true`），
  项目数据仍在。执行 `opendesign amr login` 刷新登录态即可，`stale` 变 `false` 后列表恢复。

---

## 0C：8 页可编辑原型

| 原型 | 路由 | 为什么选它 |
|---|---|---|
| `home.html` | `/` | 唯一无 AppBar 的 shell 分支，流体壁纸，三个互不相关任务的合流处 |
| `function-directory.html` | 无 | 证明「功能区不是页面」——它是首页的滚动位置 |
| `my.html` | `/my` | 第二分支，账号状态 + 设置入口 |
| `settings.html` | `/settings` | 控件密度最高，四种右缘控件 |
| `second-classroom.html` | `/second-classroom` | 信息裁切最严重，空占比最大 |
| `schedule.html` | `/schedule` | 7×9 网格，最挤的排版 |
| `grades.html` | `/grades` | 两套成绩语言并排 |
| `campus-card.html` | `/campus-card` | 大字读值骨架，工程文案外露 |

每页结构一致：左侧按真机截图重建（385×837 dp 画布），右侧同一时刻的真机截图，下方这一屏的具体债务。

**没有使用任何图像模型生成界面。** 所有像素要么是 CSS 画的，要么是真机截图。

### 复现方法

```bash
# 真机（包名带 .dev，与生产包并存，不卸载）
flutter build apk --debug --target lib/main.dart
adb -s <serial> install -r -t build/app/outputs/flutter-apk/app-debug.apk

# 采集（图片落 docs/design-baseline/screenshots/<主题>/<名称>.png）
pwsh -File tools/design_baseline/capture.ps1 -Name "light/00-slug"
pwsh -File tools/design_baseline/batch.ps1 -Manifest tools/design_baseline/manifest-light-1.txt -Theme light

# OpenDesign
opendesign --no-open          # 注意：不要用裸 `od`，那是 GNU coreutils 的 octal dump
opendesign artifacts create --name home.html --input docs/design-baseline/od/home.html --project jxuc-as-is
```

---

## 三方交叉核对（页面清单是否可信）

| 口径 | 数量 | 差异原因 |
|---|---|---|
| `routes.dart` 里的 GoRoute | **33** | 含 1 条纯别名（`academic-progress` → 成绩页分段）、1 条需 `extra` 否则空白 |
| 页面级 Dart 文件 | **41** | 33 条路由实例化 + 8 个运行时构造/页内子视图（不占路由） |
| 功能区 catalog 条目 | **16** | 由 `FeatureEntryDefinition` 声明 |
| 功能区实际渲染的磁贴 | **17** | catalog 之外还有「教务系统」等直接写入的条目，且 5 条与「常用」重复 |
| 实跑可达页面 | 与上表一致 | 有 1 个孤儿：`ai-export` 无 catalog 条目、无深链 action、只能从「我的」进入 |

结论：**路由表不能当页面清单用**。差异集中在「不是页面但占满一屏」（功能区、若干 sheet）与「是页面但没有入口」（孤儿）两类。

---

## 八条必须在 To-Be 前回答的问题

1. **功能区到底是页面还是首页的一段？** 现在是后者，导致无 URL、无返回栈、选中态由滚动位置决定（`HomeZoneController`）。三选一：升为 `/functions` 路由 / dock 缩成两项 / 换导航原语。**这是 T0 决策，不定就动不了 dock 与首页。**
2. **五个 WebView 页面归谁管？** 图书馆、服务大厅、校务服务、微生活、刷题、教务——深色模式 4/4 失败且失败静默（白屏或深灰空白，无 spinner、无错误、无重试）。
3. **层级能不能不靠字号？** 现在同一层级有三种段标题（22/20/13）与三套排版（列表 15–16 / 详情 17 行高 1.75 / 网页 13–14）。
4. **状态模型要不要统一？** 41 个页面里只有 5 个真正做全四态；首页、我的、设置等 7 个零状态分支；电费与 AI 导出无错误态。
5. **材质要不要真的分层？** 亚克力恒定开启，首页 22 个磁贴各建一个 `BackdropFilter.grouped`；成绩/通知/第二课堂/设置/体测/电费全是不透明平面。规范自述「十几块磁贴各读壁纸会掉到 30fps」但**无测量出处**，且仪器化默认关闭。
6. **深色模式谁负责？** 原生页面基本可用，WebView 全崩；分段控件选中态几乎不可辨；`alert` maroon 被当正面色用（体测 68.2「及格」画成警示色）。
7. **文案由谁写？** 工程说明（「余额 5 分钟内有效，离开页面也会在后台补齐」）、状态词分裂（未设置 / 未配置）、精度分裂（¥10.9 / 10.90 元、GPA 2.60 / 2.544）。
8. **图标要不要收敛？** 256 处 `Icons.*`、132 outlined / 65 filled / 59 rounded 混用；`FeatureEntryDefinition.accentColor` 是死数据（全部渲染 primary）；无 monochrome 自适应图标（Android 13+ 主题图标不生效）。

---

## 边界与未完成

- **不声称**任何帧率或 GPU 结论。`docs/performance-diagnostics.md` 的仪器化默认关闭，本轮未开启；模拟器光栅计时不能预测真机 `BackdropFilter` 成本。
- **未捕获**：统一认证登录弹层、退出确认、更新弹窗、寝室选择 sheet、搜索无结果、功能区搜索过滤态、活动详情展开态、图书馆借阅有数据态。原因见 `screenshots/INDEX.md` 末节。
- **原型不包含**：转场动画、滚动惯性、模糊的真实 GPU 成本。流体壁纸用 CSS 渐变复现静态帧。
- `_work/` 下的观察记录含真实学号、姓名、手机号，**不对外**。
