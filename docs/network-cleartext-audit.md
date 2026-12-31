# 校园明文 HTTP 白名单审计与跟踪

> 对应 Issue #78。本文件集中记录 Android 明文流量白名单（`android/app/src/main/res/xml/network_security_config.xml`、debug 变体与原生 `CampusDirectHttpClient.isCleartextRequestAllowed`）中保留项、已移除项、原因和收紧条件。

## 1. 配置边界

1. `network_security_config.xml` 不配置 `base-config`，不全局放开明文，所有条目均为 `includeSubdomains="false"`（精确主机匹配）。
2. 原生直连 `CampusDirectHttpClient` 另有应用层路径白名单：`jwc.zjxu.edu.cn` 仅允许 `/system/resource/code/auth/` 路径前缀，`zhx.zjxu.edu.cn` 仅允许 `/api/wap/cas_login_back` 路径前缀，其余非白名单 HTTP 请求在建立 socket 前直接抛 `cleartext_blocked`。
3. `test/core/network/network_security_config_test.dart` 自动校验 XML 域名集合、`includeSubdomains="false"` 与 Kotlin `CLEARTEXT_HOSTS` 三方一致。

## 2. 2026-12-31 实测与本次调整

以下 HTTPS 探测在公网环境下执行并校验系统证书链（`ssl_verify_result=0`）。注意校外访问部分校内站点会被学校边缘网关 302 改道到 `webvpn.zjxu.edu.cn`，但已足以证明 443/8443 端口 TLS 服务与证书有效。

### 已移除明文白名单

| 域名 | 处理 | 依据 |
|---|---|---|
| `sjjx.zjxu.edu.cn` | 从 XML 与 `CLEARTEXT_HOSTS` 移除；实践通知直连与详情链接改为 `https://` | 原 `http://sjjx.zjxu.edu.cn/sjjx/...` 服务器本身返回 `307` 跳到同路径 `https://`；`https://sjjx.zjxu.edu.cn/sjjx/` 证书有效。WebVPN 外层始终为 `https://webvpn.zjxu.edu.cn/...` |
| `job.zjxu.edu.cn` | 从 XML 与 `CLEARTEXT_HOSTS` 移除 | 代码中无 `http://` 引用（服务大厅测试与跳转使用 `https://`），`https://job.zjxu.edu.cn/` 实测 200 且证书链有效 |
| `jdxljk.zjxu.edu.cn` | 从 XML 与 `CLEARTEXT_HOSTS` 移除 | 代码中无引用，`https://jdxljk.zjxu.edu.cn/` 实测 200 且证书链有效 |

### 仍需保留明文的域名与原因

| 域名 / 端口 | 代码位置 | 保留原因 | 收紧条件 |
|---|---|---|---|
| `ecard.zjxu.edu.cn:8012`、`:8013` | `ecard_service.dart`、一卡通卡记录页 | `:8012` / `:8013` 的 HTTPS 实测连接超时（仅 HTTP 监听）。443 端口虽支持 HTTPS，但未确认 443 提供同一套一卡通接口 | 学校一卡通确认同一接口提供 HTTPS 后切换 base URL，并从白名单删除 `ecard` |
| `jkjy.zjxu.edu.cn` | `cas_auth_broker.dart`、`physical_test_service.dart` | CAS service 回调绑定 `http://jkjy.zjxu.edu.cn/...`；HTTPS 443 可达（证书有效），但未在校内真机验证改成 HTTPS service 后 CAS 票据校验不失败 | 校内实测 HTTPS service 可通过 CAS 验证后切换并移除 |
| `zhx.zjxu.edu.cn:8443`（仅 `/api/wap/cas_login_back` 前缀） | `cas_auth_broker.dart`（畅行嘉大） | CAS 回调地址绑定 `http://...:8443/api/wap/cas_login_back`；8443 HTTPS 证书虽有效，但回调 service 串改动需学校侧配合 | 畅行嘉大确认支持 HTTPS 回调后改 URL 并删除 XML `zhx` 条目 |
| `jwc.zjxu.edu.cn`（仅 `/system/resource/code/auth/` 前缀） | 教务处博达 CAS 回调 | 学校博达站群 CAS `clogin.jsp` 回调仍为明文 HTTP（原生已做路径级收窄） | 学校博达站群提供 HTTPS 回调后收紧 |
| `jdhq.wap.zjxu.edu.cn` | `campus_action_registry.dart` 外部跳转入口 | HTTPS 握手失败；仍保留外部入口跳转（仅精确域名，已关闭子域名泛化） | 若入口下线或确认仅走外部浏览器，从应用内直连白名单移除 |
| `lxxt.zjxu.edu.cn` | 仅配置白名单，无 lib 硬编码 HTTP 调用 | HTTPS 握手失败；离校业务可能经动态链接访问，保守保留精确域名 | 向信息化部门确认 HTTPS 可用后移除 |

### 同时收紧的子域名开关

`jdhq.wap`、`ecard`、`lxxt` 原先为 `includeSubdomains="true"`，已统一改为 `false`，与原生 `CLEARTEXT_HOSTS` 精确匹配行为一致（WebView 加载也不再泛化放行任意子域明文）。

## 3. 定期复查建议

每次大版本发布前抽查一次上表「收紧条件」，学校侧接口升级 HTTPS 后先改调用地址并跑对应 feature 测试，再同步删除 `network_security_config.xml`（main/debug）与 `CampusDirectHttpClient.CLEARTEXT_HOSTS` 中的条目。
