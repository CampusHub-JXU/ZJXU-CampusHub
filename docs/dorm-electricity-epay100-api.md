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

1. **可见登录/充值入口**：内嵌 WebView 入口升级为
   `UnifiedAuthProtectedWebViewPage`（`DormElectricityService.newRechargeUrl`）。
   进入前校验/恢复 App 侧统一认证（一卡通 CAS）会话，`syncCookiesToWebView`
   把 CAS cookie 同步进 WebView——epay100 首次访问经 `open.auth.checkCas`
   （mh_tag `auth_cas_wisedu`）跳学校 CAS，同一套一卡通登录态下静默放行；
   WebView 撞到 CAS 登录页时保护壳自动重同步并重试，会话失效拉起统一认证
   登录弹窗。epay100 侧会话由 WebView cookie 持久保存。
   入口位置：选择寝室页（错误态 + 底部）与电费主页（详情卡下方）。
2. **已实现（原生查询方案）**：隐藏 WebView 常驻会话，Dart 在页面上下文执行
   `fetch` 发 RPC（同源同指纹同 token）；原生选房器按园区、楼幢、楼层、
   房间四级配置，首页和电费详情页直接读取余额，无需复刻指纹。
   传输约束（2026-08-31 实测定案）：Android WebView 的 `evaluateJavascript`
   不会等待 Promise，异步 IIFE 的返回值会被序列化成 `{}`，因此 RPC 结果由
   脚本写入 `window.__jxuRpc`，Dart 用同步求值轮询取回。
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
