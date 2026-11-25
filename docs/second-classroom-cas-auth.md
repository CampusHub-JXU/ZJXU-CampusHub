# 第二课堂 CAS 认证契约（2026-11-09）

> 本文记录 `twdekt.zjxu.edu.cn` 的实测认证链路与代码约束。未标注「已验证」的内容一律是推测或待验证。

## 1. 已验证结论

| 项目 | 实测结果 |
|---|---|
| CAS service | 必须是 `https://twdekt.zjxu.edu.cn/dekt/`（带尾斜杠） |
| 入口 | `GET /dekt/login/getLoginUrl?returnUrl=<.../dekt/>&_auth_provider_=` 返回 `https://newca.zjxu.edu.cn/cas/login?service=<.../dekt/>` |
| Ticket 消费 | CAS 302 到 `/dekt/?ticket=ST-...`；`/dekt/` 消费 ticket 并下发 `SESSION` |
| 会话 Cookie | `SESSION`，host-only `twdekt.zjxu.edu.cn`，`Path=/dekt`，`HttpOnly`，`SameSite=Lax`，无 `Secure`，无 `Max-Age/Expires`（会话 Cookie） |
| 登录态探测 | `POST /dekt/mobile/index`，form `{".me":"c3lzLmluZGV4Lm0="}`；已登录返回 `extend.login=true`、`extend.userId=<学号>`、`extend.userSource="STUDENT"` |
| 个人页 | `POST /dekt/mobile/my` 在已登录时返回 `xsjg`、学时汇总等；游客只返回筛选配置 |
| 详情报名状态 | `POST /dekt/mobile/detail?hdId=<id>`：已登录且已报名时 `extend.sfbm=true`、`extend.hdbm` 为报名记录（含 `shzt.label`「审核通过/待审核」、`sfqd`、`sfqt`）；游客/未报名时 `extend.sfbm=false`、`extend.hdbm=null` |
| 游客列表 | `/dekt/mobile/hdList`、`/dekt/mobile/search` 公开可读；游客 `sfbm=null` |
| 身份绑定 | CAS 学号与第二课堂 `userId` 一致；`userSource=STUDENT` |

实测样本（脱敏）：`userId` 等于当前统一认证学号；活动 `hdId=2895` 的详情返回 `sfbm=true`，`hdbm.shzt.label=审核通过`；同活动游客请求返回 `sfbm=false`、`hdbm=null`。

## 2. 关键坑

1. **`/dekt/wx/index` 不能作为 CAS service。** CAS 会签发 ticket，但第二课堂不消费；`/dekt/mobile/index` 仍是 `login:false` / `ANONYMOUS`。只有 `/dekt/` 能完成 ticket 兑换。
2. **`mobile/search` 的 `sfbm` 不可信。** 已报名活动的搜索结果仍可能为 `null`；列表页不要用它判断报名状态。详情用 `extend.sfbm` + `extend.hdbm`，列表可用 `mobile/wdhd`。
3. **游客 `sfbm:false` 不等于未报名。** 未登录时服务端同样返回 `sfbm:false`；必须结合认证状态做三态（已报名 / 未报名 / 未知）。
4. **`mobile/wdhd` 的 `id` 是报名记录 ID，不是活动 ID。** 活动 ID 在 `record.hdjl.id`；`record.shzt` 是报名审核状态，`record.sfqd/sfqt` 是签到/签退。
5. **不能用全局 `UnifiedAuthService.validateSession` 探测第二课堂。** 该逻辑把 CAS 登录页当成全局会话失效，可能 `markLoggedOut` 并清 CAS Cookie；第二课堂探测失败不得撤销统一认证身份。
6. **不能用正方 `DioClient.dio`。** 第二课堂 `SESSION` 落在统一认证 jar；正方 jar 没有该 Cookie，只能拿游客数据。
7. **CAS 密码不是 RSA。** 统一认证是 AES-128-CBC（key `key_value_123456`、IV `0987654321123456`、hex 大写）；第二课堂本地登录页才是 RSA。两者不要混用。
8. **本地登录与 CAS 不是同一账号体系。** `/dekt/login` 的本地账号可能未开通；不要用它代替 CAS，也不要在失败后反复提交密码。

## 3. 代码契约

| 位置 | 约束 |
|---|---|
| `lib/core/auth/cas_auth_broker.dart` | `CasService.secondClassroom` = `https://twdekt.zjxu.edu.cn/dekt/`；注释写明不能改成 `/dekt/wx/index` |
| `lib/features/second_classroom/second_classroom_auth.dart` | 独立 `SecondClassroomAuth`：用统一认证 Dio 请求 CAS ticket、跟随 `/dekt/`、探测 `/mobile/index`；只清 `twdekt` host-only Cookie；不提交凭据、不调用全局校验/登出 |
| `SecondClassroomAuth` 状态 | `authenticated` / `needsLogin` / `identityMismatch` / `failed` / `unavailable`；网络异常保留 Cookie |
| `lib/features/second_classroom/second_classroom_service.dart` | 默认使用 `DioClient.instance.unifiedAuthDio`；`fetchActivityDetail(..., authenticated:)` 传递认证态 |
| `lib/features/second_classroom/second_classroom_model.dart` | `SecondClassroomRegistrationState` 三态；`registrationStatusLabel` 取 `hdbm.shzt.label` |
| `lib/features/second_classroom/second_classroom_page.dart` | 登录入口复用 `showUnifiedAuthLoginModal`；`needsLogin` 显示登录条；微信跳转保留为降级；AppBar「关键词订阅」入口到 `second_classroom_rules_page.dart` |
| `lib/features/second_classroom/second_classroom_enroll_gateway.dart` | 自动报名（2026-11-18 起实装）：`POST /dekt/mobile/bm?hdId=N` 空 body、SESSION 鉴权、不依赖微信；prefs 开关 `second_classroom_auto_enroll` 默认关；pending/done/failed 三态 + `detail.sfbm` 二次核验；`sfthdmb=true` 需填表不自动提交；`qxbm`/`qxdwbm`/`dwbm` 为禁止自动触发的黑名单 |

## 4. 验证命令

```powershell
D:\flutter\bin\flutter.bat analyze lib\features\second_classroom lib\core\auth\cas_auth_broker.dart
D:\flutter\bin\flutter.bat test --no-pub test\features\second_classroom
```

本次结果：analyze 无问题；第二课堂测试 53 项全部通过；`python tools/test_affected.py` 1028 项通过。

App 端到端（2026-11-09，`jxu_test`）：CAS 已登录时进入第二课堂无登录条；`hdId=2895` 详情显示「审核通过」；未报名活动显示「未报名」；杀进程冷启动后仍无登录条且 `2895` 仍为「审核通过」。该模拟器直连 `twdekt` 出现 `ERR_CONNECTION_RESET`（宿主直连正常），E2E 通过宿主临时 CONNECT 代理完成；这是测试环境 workaround，不是产品代码路径。

## 5. 未验证 / 边界

- App 端到端（登录弹窗 → CAS → `/dekt/` ticket → 详情 `sfbm`）需在 `jxu_test` 模拟器实走；诊断脚本已验证协议，但脚本不等于 App。
- `mobile/bm` 写接口已由 2026-11-18 探测 + 真实 SESSION 实测确认：参数 `hdId` 在 query、空 body、服务端自带时间窗/重复报名校验（已报名活动实测返回 `报名已结束，无法提交报名`）。表单活动（`extend.sfthdmb=true`）需 `hdmb/getByHdid` 取题 + `hdmb/save` 提交，未接入自动化。`hdmb/save` 匿名也返回「提交成功」——鉴权薄弱，接入方必须自行确保会话有效。**未验证**：已登录下对「报名中」活动的真实提交（只对已截止活动验证过拒绝路径）、满员/学院限制的报错形态。
- `mobile/wdhd` 已接入「我的二课」UI 与列表报名徽标（徽标以 `wdhd` 为准，不用 `search.sfbm`）；分页按 `page/limit` 逐页拉取，安全上限 20 页，分页元信息缺失时按单页处理。
- 统一认证 jar 与后台 WorkManager 跨 isolate 竞争仍未消除；后台只读复用，不登录、不宣称安全。
- 第二课堂 `SESSION` 无 `Secure` 标记；App 只通过 HTTPS 访问，不降级 HTTP。
