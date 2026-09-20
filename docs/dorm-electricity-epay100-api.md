# 宿舍电费 epay100 新系统协议规格（2026-08 抓包）

> 抓包方式：ZCode 内置浏览器（登录态会话）+ 页面上下文 XHR 记录器。
> 老系统 `jdhq.wap.zjxu.edu.cn`（DormCharge/BaseElect/*）已于 2026-08 全站下线，
> 所有路径返回 HTTP 200「该功能暂未开放」HTML 维护页。

## 入口

- 充值/查询 H5：`https://www.epay100.cn/901/6279/elecService/recharge`
- `901` = 平台标识，`6279` = 嘉兴大学租户 uni_id。
- 首次进入会经 `open.epay100.cn/904/api/v2/6279/1001?method=open.auth.checkCas`
  重定向到学校统一身份认证（CAS）；登录后发放 `mh901_access_token_h5_6279`。
- 电表数据经「麦狐统一前置 API」适配器：
  `adapter_id=6279260700100006`（mh_tag `elec_maihu`，mer_id `62796001`），
  从 `sessionStorage['mh901_elecService_getPayUnit_B64']` base64 解码可得适配器列表。

## 网关

> 实现位置（2026-09 下沉）：共享网关在 `lib/core/epay100/epay100_gateway.dart`
> （`Epay100Gateway` / `HeadlessEpay100Gateway`），电费查询与一卡通付款码共用；
> 旧 `lib/features/dorm_electricity/epay_electricity_gateway.dart` 仅保留薄兼容
> export 与 `EpayElectricityGateway` / `HeadlessEpayElectricityGateway` typedef 别名，
> 新调用方请直接 import `core/epay100`。

```
POST https://www.epay100.cn/901/6279/server/index.php
  ?mh901_method={method}
  &mh901_client_uuid={client_uuid}
  &mh901_rand={毫秒时间戳}-{8位随机}
Content-Type: application/x-www-form-urlencoded
Authorization: {mh901_access_token_h5_6279}
Cookie: 会话 cookie（withCredentials）
```

表单体（PHP 风格 data 数组 + 公共字段）：

```
method=app.electric.{ApiName}
uni_id=6279
client_uuid={finger-xxx}
attach=5.6.2607315
data[adapter_id]=6279260700100006
data[L1_area_id]=3            # 按接口逐级追加
...
```

## 五级接口（响应统一 `{"code":"200","msg":"SUC0000","data":{...}}`）

| 接口 | data 参数 | data 响应 |
|---|---|---|
| `app.electric.getAreaList` | `adapter_id` | `area_list[{id,name}]`（梁林校区=3、平湖校区=5） |
| `app.electric.getBuildingList` | `+ L1_area_id` | `building_list[{id,name}]`（和兴苑4号楼=114 …） |
| `app.electric.getFloorList` | `+ L2_building_id` | `floor_list[{id,name}]`（多数楼只有 F00000「默认楼层」） |
| `app.electric.getRoomList` | `+ L3_floor_id` | `room_list[{id,name}]`（HX4-101=10700 …，含走廊灯等非寝室项） |
| `app.electric.getRoomBalance` | `+ L4_room_id` | `balance_list[{id,name,balance,unit}]`（balance 为字符串度数） |

抓包实测（2026-08-30，和兴苑4号楼 HX4-111 = room_id 10720）：余额 152.73 度。

## 服务端校验（对照实验结论）

服务端把 **access_token + client_uuid（浏览器指纹）+ 注册环境** 绑成一组校验：

| 实验 | 结果 |
|---|---|
| 有效 token + 伪造 uuid | `C900903 客户端识别码已失效B` |
| 注册 uuid + 无 Authorization | `C900903 客户端识别码已失效A` |
| 有效 token + 注册 uuid 从宿主机 curl（同公网 IP） | `C900903 客户端识别码已失效B` |

结论：**原生 dio 直连不可行**（无头复刻指纹注册 + CAS→epay100 token 链路成本高且脆弱）。

## App 侧承接方案

1. **充值入口（已实现，微信内支付）**：电费主页详情卡底部主位为整宽
   「刷新电量」，其下方为次级小号「去微信充值」→
   `WechatLauncher.openUrl(DormElectricityService.rechargeUrl)`，即
   `https://www.epay100.cn/901/6279/elecService/recharge`。epay100 充值页加载
   `jweixin-1.6.0.js`，并按容器（localStorage `mh901_portal_client_app_inc`）
   过滤支付方式：微信内保留 `pay_wechat`、隐藏 `pay_alipay`；页面含
   `WeixinJSBridge` 处理。因此**必须在微信内打开才能走微信支付**；打开失败
   时复制链接并提示用户到微信中打开。进入充值页仍需在微信里完成 epay100
   一卡通认证/绑定，与 App 内 WebView 会话不共享。
   （原「可见 WebView 充值入口」方案未实现——epay100 内嵌 WebView 无法完成
   微信 JSAPI 支付。）
2. **已实现（原生查询方案）**：隐藏 WebView 常驻会话，Dart 在页面上下文执行
   `fetch` 发 RPC（同源同指纹同 token）；原生选房器按园区、楼幢、楼层、
   房间四级配置，首页和电费详情页直接读取余额，无需复刻指纹。
    传输约束（2026-08-31 实测定案）：Android WebView 的 `evaluateJavascript`
    不会等待 Promise，异步 IIFE 的返回值会被序列化成 `{}`，因此 RPC 结果由
    脚本写入 `window.__jxuRpc`，Dart 用同步求值轮询取回。
    **已证实问题 1 — DingTalk UA 首屏阻断（2026-09 同 WebView 单变量）**：
    `applicationNameForUserAgent: ' DingTalk/7.0.0'` 时 `/portal/register`
    卡在「应用加载中」、无 CAS 按钮、console `H5 OR MINI EXCEPTION`；去掉
    该后缀后页面渲染，`getOAuthUrl` / `getOAuthUuid` / `getMemberBindHas`
    成功。隐藏网关已去掉该 UA；官方付款页调用点传
    `emulateDingTalkEnvironment: false`（同时关可见页 dd stub + UA）。
    **已证实问题 2 — 隐藏网关导航 flag 无 handler → CANCEL**：
    `useShouldOverrideUrlLoading: true` 且 Dart 未设
    `shouldOverrideUrlLoading` 时，插件把决策交给 native，默认 CANCEL，
    外跳（含签名 CAS URL）被拦。隐藏网关已删除该 flag。
    以上两处 **不能** 声称 CAS 用户会话或真实取码已经打通。隐藏网关
    DingTalk JS stub 本轮未证明有害，仍注入。
3. **会话稳定性（2026-08-31 复测修订）**：服务端把 token + client_uuid 绑成
   一组校验，**任何一次会话重建都必须让页面重走 checkCas 换发新 token**——
   localStorage 里遗留的 token 与本次注册的指纹不是同一组，RPC 必撞
   `C900903`。实现要点：
   - 凭据清理放在 `AT_DOCUMENT_START` 注入脚本里（页面 boot 之前、每会话
     一次，用 `sessionStorage['__jxu_elec_cleaned']` 标记）。旧实现是
     「先判定就绪 → 再清 token → `reload()`」，页面带着半初始化状态重入
     CAS 链，实测频繁卡到 30 秒超时，已废弃。
   - 就绪判定读页面探针 `{token, uuid, ts}`：`ts` 由挂钩
     `localStorage.setItem` 的注入脚本写入，用于区分「本次会话新签发」与
     「上次会话遗留」。优先等新签发的 token；页面若认为遗留凭据仍有效就不
     重写，等满 10 秒宽限期后接受它，避免干等到 30 秒超时。
    - `C900903` / `no-session` / 未知信封 → 作废会话重建后重试（最多两轮，
      第二轮起连同 client_uuid 一起清除重新注册），重试预算用尽才判定会话
      不可用并引导重新登录。实测偶发 `C900903` 能在第一轮自愈。
    - `C900901` 不是会话失效：门户身份需认证/注册绑定，网关直接抛
      `EpayBindingRequiredException`，**绝不** `_rebuildForRetry`。
   - 会话启动超时等网关侧故障抛 `EpayGatewayException`（提示重试），只有
     真正撞到 CAS 登录页 / 换过凭据仍被拒才抛
     `EpaySessionUnavailableException`（提示重新登录）——避免动不动让用户
     去重登。
   - 每代会话带 `generation` 代号：作废时递增，上一代会话的迟到回调
     （`onWebViewCreated` / 启动收尾）据此丢弃，杜绝旧回调覆盖新会话的
     controller 或把新会话的 WebView 一起 dispose。
4. **提醒策略**：epay100 的指纹会话依赖 WebView，WorkManager 后台 isolate
   不尝试联网创建 WebView，仅按最近缓存值做低电提醒；App 回到前台时再通过
   隐藏 WebView 强制刷新余额并更新缓存。

## 一卡通付款码（2026-09 实测，复用同一网关）

服务实现：`lib/features/campus_card/epay_payment_code_service.dart`
（`EpayPaymentCodeService.fetch()` → `EpayPaymentCode{qrcode, refreshAfter}`），
经共享 `Epay100Gateway` 在页面上下文发 RPC，配置每次现取、不做持久缓存。

- 官方网页入口：`https://www.epay100.cn/901/6279/cardService/PayCode`
  （与旧 CCB 付款码入口 `app.xiaoyuan.ccb.com/...` 不同）。App 为**原生取码**
  （RPC 拉纯文本凭证 + qr_flutter 渲染），不做页面自动化、不自动点击。
- `app.yktservice.getSetting`：无额外 data 字段。响应配置在
  **`data.mod_settings` 之下**（不是 `data.basic_settings`）。本次真实响应的相关
  路径为：
  `data.mod_settings.basic_settings.paycode_refresh_time=60`、
  `data.mod_settings.basic_settings.pay_code_type=2`、
  `data.mod_settings.enable_settings.pay_code_enabled=false`、
  `data.mod_settings.page_settings.pay_select_enabled=false`。
  `page_settings` 是 RPC 配置的一部分，不是前端凭空新增的字段；但它可能在某些
  裁剪响应中缺失，不能因此拒绝正常取码。
- `app.yktservice.getPayQrcode`：data=`{withhold_pay_type:'pay_yktpay', refresh:'1'}`；
  响应 `data={status:'0', qrcode:'纯文本支付凭证', short_qrcode,
  tag:'ykt_zhengyuan5.0', percode, status_name:'待核销'}`。
- 解析与安全约束：
  - 信封错误不吞；空码按失败抛 `EpayGatewayException`，异常与日志均不携带
    响应原文；二维码/响应不写日志、不缓存、不持久化。
  - 官方 `PayCode` 计算属性通过可选链读取
    `mod_settings.page_settings.pay_select_enabled`；缺失时为 `undefined`，随后
    `getUserAgreementList` 走 false 分支，默认 `pay_yktpay` 并继续取码。
    服务实现仅在该字段明确为开启值时安全 fallback 到官方页；缺失/false 不阻断。
  - `paycode_refresh_time` 正数尊重服务端值、上限 60 秒（不向上下限 clamp），
    缺失/无效默认 60 秒。
  - 不实现支付密码、不处理支付结果状态（待核销即止）。
- 账户隔离：网关会话绑定统一认证账号并带 auth-epoch；RPC 入队即固定
  身份与 epoch（冷启动未登录的调用在 restoreSession 正常建立身份后采样
  一次，递归重试不重采样），启动/等待 origin/发送/响应处理/错误重试前
  都复核，启动等待中发生登录态变化则整个 startup 作废；登出 / 切换账号 /
   同账号重新登录都会销毁 WebView 会话并定向清除 epay token 与
   client_uuid（不动全局 Cookie），旧 epoch 的迟到 RPC 结果一律拒绝。

## 一卡通余额（2026-09 实测，复用同一网关）

入口页：`https://www.epay100.cn/901/6279/cardService/index`（`cardService_index`
路由，chunk-7b4070aa）。页面 `getBalance()` 直接调用
`mhApi.getBalance(inst, null, ...)`：

- `app.yktservice.getBalance`：**无 data 参数**；响应
  `data={balance:<卡内余额>, wallets:[...]}`（页面读取 `a.data.data.balance`，
  另有 `wallets` 列表；`balance<=0` 时页面提示无补贴可取）。
- App 实现：`CampusCardService.fetchBalance()` 经共享 `Epay100Gateway`
  在同一隐藏会话上下文调用该 RPC，响应 `data.balance` 解析为余额；不再渲染
  `mobilehall` FineReport 页面。会话失效抛 `EpaySessionUnavailableException`
  （清缓存），门户未绑定抛 `EpayBindingRequiredException`（保留缓存），其它
  网关/网络失败保留缓存。账单页仍走 `prepareStatusPage` 的移动大厅链路。

## 错误码（C900901 vs C900903，2026-09 实机）

| code | 官网行为（PayCode JS） | App 处理 | 不是什么 |
|---|---|---|---|
| `C900901` | `F.removeCacheall` → `setSession` 绑定回跳 → `goPage('/portal/register')` | 抛 `EpayBindingRequiredException`，引导官方付款页人工绑定 | 不是风控限流、不是登录过期、不是指纹失效 |
| `C900903` | `getOAuthUrl` / `getOAuthUuid` 重建客户端识别码 | 清 token+uuid 重建会话后重试；预算用尽才当会话不可用 | 不是绑定缺失 |

实机证据（模拟器 CDP，2026-09）：当前页已在 `/901/6279/portal/register`，可见 `token` / `clientUuid` / `bindTarget`。**未捕获原始 response/msg**，不得伪造服务端原文。约 8 秒间隔不是已证明的自动重试：普通失败路径没有 timer，切前后台 / auth / 路由都可能重新 fetch。

人工流程：用户去官方付款页完成一卡通认证或绑定，再返回 App 重新取码。App **不得**自动调用 `setMemberRegiestCas`、改手机号、清全局 Cookie、或对认证失败无限重试。

桌面无 JSBridge 也能完成部分页面流程，只说明 bridge 不是唯一入口；**不能**据此声称已解决首屏性能或已打通绑定。隐藏网关 DingTalk JS stub 仍注入（未证明有害）。官方付款页已关 DingTalk 环境伪装，shared WebView 默认未改。
