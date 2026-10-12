# 图书馆登录说明（Issue 54）

> 范围：图书馆页（`lib/features/library/`）的**说明性 UX** 与手动验收清单。
> 只讲清楚边界，不新增登录方式、不改选路、不代填、不保存凭据。
> 研究来源见 §5（已脱敏），设备/自动填充结论见 §6。

## 1. 问题（Issue 54 的真实形态）

用户打开「图书馆」时，**统一认证已成功**，却仍然看到图书馆网页自己的
「一卡通 / 密码」登录页。Issue 的诉求是**便利性**（少一次困惑），而**不是**
已复现的登录失败或 CAS 夜间停服。用户从未在网页里输入卡证或密码，也没有点过
提交，所以任何「密码错误 / 服务故障」的说法都没有依据。

## 2. 做了什么

改动都在图书馆 feature 内部，**不碰**统一认证 / 教务 / 共享 WebView / 选路 / 会话：

| 文件 | 变化 |
|---|---|
| `lib/features/library/library_page.dart` | `authLoginDescription` 改为**条件化**文案；`appBarActions` 新增 help 图标（tooltip「图书馆登录说明」），保留既有「我的借阅」 |
| `lib/features/library/library_login_help.dart` | **新增** feature-local 说明弹层（`LibraryLoginHelp.show` + `LibraryLoginHelpSheet`），纯文案 |
| `test/features/library/library_page_test.dart` | 文案条件化断言、真实页面 help 开/关、未登录原生兜底态 |
| `test/features/library/library_login_help_test.dart` | **新增**弹层文案 / 开关 / 窄屏缩放的独立测试 |
| `test/preview/library_login_help_preview_test.dart` | **新增**可选预览渲染（默认 skip） |

### 2.1 文案（唯一来源，勿在别处复制）

`LibraryPage.authLoginDescription`（同时出现在 webview 说明与原生
`AuthRequiredView` 兜底两态，因此**只说前提、不声称成功**）：

> 统一认证是经 WebVPN 打开图书馆的前提，不是图书馆网站的账号登录；进入网页后可能仍需图书馆的卡证凭据。

`LibraryLoginHelp` 弹层：

> **图书馆登录说明**
>
> 统一认证用于访问校园服务，图书馆网页可能仍需独立登录。网页要求一卡通号和卡证密码时，请使用图书馆登记的凭据；密码问题请咨询图书馆。
>
> **在网页中输入**
> 请在网页输入框中使用键盘输入。
> CampusHub 不会代填或保存图书馆密码。系统密码管理器是否可用取决于网页与设备，尚未验证。
>
> **说明**
> 仅看到登录页并不表示统一认证失效或图书馆故障。
> 如果网页明确提示错误，请按网页提示处理，或咨询图书馆。

### 2.2 交互 / 设计

- help 图标是**非阻塞**入口：不进首访强制弹窗，不放大横幅；用户看到登录页时
  自己点开，随时点遮罩或返回键关闭。
- 弹层走 `AppFeedback.sheet`（亚克力底部弹层），内容为有界的可滚动列表；
  明暗主题、窄屏 360、文字缩放 2 均不溢出（见测试）。
- 文案取 `context.appText` / `textTheme` 与设计 token，无写死字号/颜色，
  `design_ratchet` 基线不动。

## 3. 明确**不做**的事（硬边界）

- 不新增/不替换登录方式，不新增 service 入口、不新增 origin、不改路由。
- 不代填、不注入脚本写 value、不改 `autocomplete`、不加 input controller、
  不存凭据、不展示用户名 / 密码表单。
- 不动全局统一认证会话：不 `markLoggedOut`、不清 Cookie、不登出、不改全局
  `ZhengfangAuth.mode`。
- 不把 `ssoFromDingDing` 当 WebView 入口（钉钉容器专属 oauth，会无限回跳）。
- 不把图书馆站点新的 CAS-SSO 门户（`lib.zjxu.edu.cn`）当作「免登录图书馆」接入：
  其会话与本 App 消费的汇图 token **不互通**，未经验证不做（UNKNOWN 产品范围）。
- 不引入「读 H5 报错 / 网络异常」的宽泛分类器：已知的
  `gatewayTimeoutMessage` / `authTimeoutMessage` 保持原样，`AppErrorView`
  既有重试行为不变。

## 4. 说明弹层解决什么 / 不解决什么

- **解决**：用户在统一认证成功后看到图书馆登录页时的困惑——统一认证只是打开
  网关（WebVPN）的前提，不是图书馆网站的账号登录，图书馆网页可能仍需它自己的
  凭据；并如实告知 App 不会代填/保存、系统密码管理器是否可用未验证。
- **不解决（也是刻意不做）**：它不会「静默 SSO」、不会自动登录、不会替用户
  重置网关或绑定令牌，也不会替网页的错误下结论。看到登录页**不等于**登录失败，
  更不等于统一认证失效或站点故障。

## 5. 研究来源与结论（已脱敏，Issue 54 研究冻结）

研究分支：`.slim/worktrees/issue-54-library-login-research`（从 master
`94b5567` 起，无生产改动 / 无提交 / 无推送），原始报告在其实例的
`output/issue54/research/issue-54-library-login-research.md`（git-ignored）。

浏览器执行环境：Playwright MCP（**服务器主机网络**），桌面 CDP 未连接；仅访问
匿名公开页，**未**输入任何凭据、未点登录、未清 Cookie；DOM 属性 / HTTP 状态 /
JSON 结构为证据，URL 只保留 scheme+origin+path（+ 查询 **键**）。

脱敏结论：

1. App 实际打开的 `https://libapp.zjxu.edu.cn/`：SPA 路由
   `#!/User/Index/login`，只显示「一卡通 / 密码」+ 一个硬编码**体验账号**；
   **无**统一认证 / 微信 / 钉钉 / 扫码登录。自研 `lrnw` 渲染的登录控件是
   `lrnw-touchable` 的 `DIV`（非原生 `<form>`/`submit`），字段无 `autocomplete`
   / `inputmode`；客户端 bundle 无 sso / oauth / cas 引用。**证据为负**。
2. `Info/Thirdparty/ssoFromDingDing`（图书馆注册的 CAS service）一次有界探测：
   `GET` → `302` 到 `newca.zjxu.edu.cn` 的 `/cas/login?service=…`；ticket 之后的
   链路是钉钉容器专属，**不构成**通用人工 SSO 入口。
3. 汇图读者登录页 `zjxu.huitu.zhishulib.com/User/Index/login`：真实
   `<form POST>`，页面官方说明「账号=完整一卡通号；密码=初始密码为身份证号后六位，
   末位 X 用 0 代替」——即**图书馆读者密码是独立于统一认证的凭据**。
   > 注意：这条规则针对**初始**凭据；**不**等于「每个用户当前的图书馆密码都一定
   > 不同于 CAS 密码」，也**未经**当前账号策略验证。因此：这条 ID 派生规则**只保留
   > 在本研究文档**，**不进入** App 文案，App 也**不**收集身份证号或提供
   > 「初始密码换算」捷径。App 侧一律表述为「图书馆登记的凭据 / 独立登录」。
4. 新门户 `lib.zjxu.edu.cn` 确与学校 CAS 打通（`login → newca … oauth_provider=thirdProvider`），
   但属**不同系统/后端**，与本 App 消费的汇图 token 的互通性**未知**。
5. WebVPN 页的「23:00-06:00 维护」是通用运维提示，**不是** CAS 停服证据；图书馆
   路径本就 `forceWebVpn:true`。
6. 会话隔离（`LibrarySession` owner + auth-epoch、`captureGuard`/`ensureGuard`）
   与「业务 bounce 不清全局会话」（`preserveSessionOnAuthBounce:true`）**已实现且
   有单测**，本次不动。

## 6. 手动验收清单（**未执行**，桌面测试不能替代）

以下都不能由 `flutter test` 证明，需真机 / 校园网或 VPN：

- [ ] **真键盘**：在图书馆网页输入框用系统键盘输入卡证号/密码，确认「登录」按钮
      可点（lrnw 只认真实键盘输入；JS 写 value 会让按钮保持 disabled）。
- [ ] **Android 自动填充 / 密码管理器**：分别验证「已启用密码管理器」与
      「未启用」两种设备状态；本 App **不承诺**可用——网页自有标记（无 `<form>`、
      密码字段无 `name/id/autocomplete`）由站点控制，兼容性取决于网页与设备，**未验证**。
      （`saveFormData` 是旧式表单缓存、已废弃，**不是** Autofill 的证据。）
- [ ] **首次登录 / 之后会话**：首次输入后再次进入是否还要求登录；登出后重进。
- [ ] **切号**：换统一认证账号后，`我的借阅` 不得显示上一账号数据（epoch 隔离）。
- [ ] **bounce**：业务页被 CAS 弹回时**有界**终止、不挂 CAS H5、**保持**全局登录。
- [ ] **网络矩阵**：校园 Wi-Fi vs 校外 4G/5G；白天 vs 23:00-06:00 维护时段；
      WebVPN 模式（图书馆固定 WebVPN，选路未设备验证）。
- [ ] **错误路径**：网页自身报错时按网页提示处理，不得由 App 制造「系统密码错误」映射。

## 7. 未验证声明

- 桌面 DOM 检查**不能**证明 Android WebView 的键盘 Autofill 行为。
- 研究浏览器跑在**服务器主机网络**，非用户手机 / 非校园网 / 非 4G-5G 矩阵。
- 未做任何带凭据的端到端登录；`test/features/library/` 的单测只证明单元契约，
  **不代表**真实认证端到端通过。
- help 弹层与文案逻辑由真实 `LibraryPage` + fake WebView 的 widget 测试覆盖；
  真机渲染外观见可选预览产物。
