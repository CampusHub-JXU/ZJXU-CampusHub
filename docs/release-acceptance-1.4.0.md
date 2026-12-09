# CampusHub 1.4.0 发布验收台账

更新时间：2026-12-09 14:05（Asia/Shanghai）

本台账只记录可复核的验收证据，不是发布签收文件。正式签收必须从最终 `release-manifest.json` 生成，并且只能包含 `docs/release-architecture.md` 规定的 20 项。

## 一、候选与包类型

| 项目 | 当前值 | 结论 |
|---|---|---|
| 私有发布源码前序基线与候选流水线 | `ae390241f2db9ab5194098e21d7de27acc3f8380`, run `48091003027` | 历史候选流水线成功 |
| 公开业务 SHA | `b0e957532442aa68cbd27935547df93185de9892` | 历史候选绑定值 |
| 历史候选 arm64-v8a | `77ebde36807c82122efde5ab0bb9683612168e3c8c51c7fadffa716bb4b359ce`, `1.4.0+4077` | 已失效，不能继续签收 |
| 历史候选 armeabi-v7a | `9772cb0c8a0ccea5a14879a59c708f117716131350870b1c3eedfbf3d413e5c8`, `1.4.0+3077` | 已失效，不能继续签收 |
| 当前工作区修复 | Fake-IP 回退到系统 VPN/代理 | 已改代码，尚未进入任一正式候选 |
| 当前真机包 | 本机构建 Release `1.4.0+4077`，SHA-256 `6822dabf8b92adba655843d31cead2fd340dd3b5d8068823f7b5610c8236b967` | 仅验证本地 Release 行为，不能替代流水线候选 |

历史候选失效原因：2026-12-09 修改了 [AndroidDirectHttpAdapter](../lib/core/network/android_direct_http_adapter.dart)，旧候选不包含该修复。最终签收必须引用新候选的 `candidateRunId`、`publicCommitSha`、APK `sha256` 与流水线 SHA。

## 二、包类型矩阵与规则

### 2.1 Debug / Profile / Release 验收边界

| 包类型 | 可以验证 | 不能替代 | 记录方式 |
|---|---|---|---|
| `.dev` debug | 开发期点击、布局、日志、Fake-IP 回退、即时排障 | R8/AOT、签名、系统策略、最终候选安装迁移、正式 L3 | `DEV_ONLY_PASS` + 包名/版本，不计 `checks` |
| 本机构建 release | 本机 R8/AOT 与打包差异、release 下编译和基本运行 | 流水线签名身份、候选哈希、exact-commit CI、最终 L3 | `LOCAL_RELEASE_ONLY`，不计 `checks` |
| 流水线 `signed-candidate-<attempt>` | 正式 L3、覆盖安装迁移、真实业务、强更、网络矩阵 | 不可用其它 SHA 或重建包替代 | 绑定 manifest + APK `sha256`，可填 `checks` |

Release 候选的每一项至少应完成“首次验收 + 新包覆盖安装后复验”中的适用项；同一候选不得因安装不同 ABI 而改写为另一候选。Debug 通过后还需要 Release 候选验证，尤其要覆盖 R8/JNI、原生 Channel、插件、网络证书、系统 Manifest、签名保护、更新安装和文件权限差异。

1. `.dev` debug/profile 通过只能证明开发包当时的行为，记为 `DEV_ONLY_PASS`，不计入 20 项正式签收。
2. 正式 L3 的每项业务检查必须使用 `signed-candidate-<attempt>` 原件；文档、截图和 UI dump 也要注明包名、版本和候选哈希。
3. Debug 与 Release 在 JIT/AOT、断言、R8、插件、Manifest 合并、签名和系统策略上可能不同；不得用开发包结果填 `checks`。
4. 任何会改变候选包的代码、原生代码、依赖、资源或清单修改，都会使已有候选检查失效；新候选生成后必须重跑受影响项。
5. 当前手机上的正式包数据在 2026-12-08 被误执行 `pm clear`。这是一次破坏性验收操作，不能当作正常安装迁移证据。
6. 2026-12-09 本机构建 release APK 已覆盖安装并启动；证书 SHA-256 为 `751c630b940bc6f4657e8d03ed412c390c9e117661ecee469fa19005c13c1980`，`firstInstallTime` 仍为 `2026-08-28`。本次仅验证本地 release 二进制，不计 L3。

## 三、20 项门禁状态

下列“证据”允许为开发包或历史包证据，用于说明开发进度；`正式状态` 只表示能否用于最终 release receipt。

| # | 门禁 | 现有证据 | 正式状态 |
|---:|---|---|---|
| 1 | `first_manual_login` | 2026-12-08 历史注册登录截图可见，但当前会话和候选包均已变化 | `INVALIDATED` |
| 2 | `browser_comparison` | 未找到同一账号、同一时刻 App 与浏览器的脱敏对照记录 | `NOT_RUN` |
| 3 | `academic_sso` | 历史交接称 `.dev` 教务正向验证与成绩页通过，未绑定当前候选 | `DEV_ONLY_PASS`；正式 `INVALIDATED` |
| 4 | `schedule` | 历史 `.dev` 真实课表通过；现正式包被清数据 | `DEV_ONLY_PASS`；正式 `INVALIDATED` |
| 5 | `grades` | 历史 `.dev` 真实学期、GPA、学分与课程成绩通过 | `DEV_ONLY_PASS`；正式 `INVALIDATED` |
| 6 | `exams` | 单元测试覆盖考试页与出分逻辑，未找到当前候选真机考试数据证据 | `NOT_RUN` |
| 7 | `progress` | 单元/离线测试存在，未找到当前候选真机真实学业进度证据 | `NOT_RUN` |
| 8 | `campus_card` | 历史 `.dev` 余额与 FineReport 真实消费数据通过；当前修复后在 dev 上余额查询成功 | `DEV_ONLY_PASS`；正式 `INVALIDATED` |
| 9 | `service_hall` | 2026-12-09 dev 在 FlClash 开启时完成 CAS 302、校园卡查询、`index.html` 渲染；历史正式包曾通过但随后被 `pm clear` | `DEV_ONLY_PASS`；正式 `INVALIDATED` |
| 10 | `second_classroom` | 历史 `.dev` 活动列表、详情与 `userSource=STUDENT` 通过 | `DEV_ONLY_PASS`；正式 `INVALIDATED` |
| 11 | `expired_session_concurrency` | 未找到当前候选的过期会话与并发实测记录 | `NOT_RUN` |
| 12 | `cold_start` | 2026-12-08 正式包冷启动截图，早于 Fake-IP 修复 | `INVALIDATED` |
| 13 | `warm_start` | 未找到最终候选包前后台/warm start 实测 | `NOT_RUN` |
| 14 | `campus_network` | 当前手机 Wi-Fi/蜂窝物理网络快照可读；未覆盖最终候选完整矩阵 | `NOT_RUN` |
| 15 | `off_campus_network` | 当前为 FlClash/蜂窝环境，服务大厅 dev 已可达；最终候选和浏览器对照未做 | `NOT_RUN` |
| 16 | `cellular` | 当前 VPN 底层网络为蜂窝，具有环境证据，但没有最终 release 候选的逐业务记录 | `NOT_RUN` |
| 17 | `vpn` | 2026-12-09 dev 验证 FlClash Fake-IP 回退；最终 release 候选未重跑 | `DEV_ONLY_PASS`；正式 `NOT_RUN` |
| 18 | `release_install_migration` | 2026-12-08 历史正式候选覆盖安装后曾保留数据，之后数据被清 | `INVALIDATED` |
| 19 | `mandatory_update` | 历史自动化测试通过；最终候选版本 `1.4.0` 为 `regular`，未见正式候选上的强更实测 | `NOT_RUN` |
| 20 | `mandatory_update_rollback` | 单元测试存在，未找到最终候选真机的策略撤回放行证据 | `NOT_RUN` |

## 四、当前计数

| 状态 | 数量 | 可否签收 |
|---|---:|---|
| 最终 release 候选 `PASS` | 0 / 20 | 只有此类可填 `{"status":"pass","count":N}` |
| 历史/开发包 `DEV_ONLY_PASS` | 7 | 否 |
| 已失效 `INVALIDATED` | 3 | 否 |
| 未运行 `NOT_RUN` | 10 | 否 |
| 明确阻塞 `BLOCKED` | 0 | 否 |

因此当前 **20 项正式门禁全部未签收，剩余 20 项**。这不是说所有业务都未实现，而是没有一项具备“最终 release 候选原件 + 真实操作证据”的可签收状态。

## 五、已确认真机问题与修复状态

### 5.1 Fake-IP 导致带代理登录失败

现场：2026-12-09 13:22，手机 `8d0d9702` 的 FlClash 建立 `tun0`，地址 `198.18.0.1/30`，DNS `198.18.0.2`。正式包在校园原生直连中命中 `fake_ip_detected`，统一认证弹窗显示“检测到代理返回虚构 IP（Fake-IP）”。

修复：`AndroidDirectHttpAdapter` 命中该类型化错误时，用同一请求流经系统 VPN/代理重试一次；其他错误仍按原分类处理，原生直连不重复发送。

验证：

- `flutter test --no-pub test/core/network/android_direct_http_adapter_test.dart`：6/6 通过，包含 POST 请求体重放。
- 设备 `.dev` 在 FlClash 保持开启时进入服务大厅，日志显示 `newca` 多次 302 后进入 `mobilehall/.../index.html`，校园卡余额查询成功，不再出现 Fake-IP 错误。
- 本机 Release 覆盖安装在 FlClash 保持开启时进入服务大厅，正常显示统一认证登录弹窗，并由 WebView 请求验证码，未显示 Fake-IP 错误。
- 证据：[fakeip_fix_dev_start.png](../evidence/device_e2e/fakeip_fix_dev_start.png)、[fakeip_fix_hall_entered.png](../evidence/device_e2e/fakeip_fix_hall_entered.png)、[fakeip_fix_hall_entered.xml](../evidence/device_e2e/fakeip_fix_hall_entered.xml)、[local_release_hall.png](../evidence/device_e2e/local_release_hall.png)、[local_release_hall.xml](../evidence/device_e2e/local_release_hall.xml)。

开发包和本机 release 均完成初步验证，但本机 APK 绑定本机源码、并非流水线候选，所以正式状态仍是 `NOT_RUN`。最终 release 候选必须重新覆盖安装，并在 FlClash 开启下重验 `first_manual_login`、`academic_sso`、`service_hall`、`campus_card`、`vpn` 和 `release_install_migration`。

### 5.2 体测页面与返回

2026-12-09 Qwen4 真机操作确认：体测入口可见，页面为“我的成绩 / 成绩计算”扁平分栏，离线计算器无药丸嵌套，返回正常；真实成绩被统一认证阻断。该轮操作用正式历史候选，但随后候选已因其后的源码修复失效。

证据：[20261209_afternoon_02_physical_test_entry.png](../evidence/device_e2e/20261209_afternoon_02_physical_test_entry.png)、[20261209_afternoon_03_physical_calc_offline.png](../evidence/device_e2e/20261209_afternoon_03_physical_calc_offline.png)。注意：Qwen4 生成的该批 PNG 文件头被 PowerShell 管道写入 BOM，部分图片阅读器会拒读；UI dump 可作为结构证据，截图不能作为最终候选证据。

### 5.3 服务大厅 WebView 返回

历史正式包开发验收记录包含普通返回、连续两次返回和左上角 Home：

- [08_step2_after_first_subpage.png](../evidence/device_e2e/08_step2_after_first_subpage.png)
- [09_step3_after_double_back.png](../evidence/device_e2e/09_step3_after_double_back.png)
- [10_final_state.png](../evidence/device_e2e/10_final_state.png)

该批证据早于当前修复，正式 `service_hall` 仍需在最终候选重跑，并至少记录“上一层 Web 历史 → 返回上一层 → 双返回/Home → Homepage”三次。

## 六、剩余工作

1. 完成当前源码的全仓审计、定向测试和发布级静态检查。
2. 提交修复并生成新的隔离发布候选，得到新的 `release-manifest.json`。
3. 在新候选原件上重做 20 项 L3，包括同一账号的浏览器对照、过期会话并发、冷/暖启动、Wi-Fi/蜂窝/VPN 矩阵、安装迁移、强更及撤回。
4. 由维护者在手机上手工完成统一认证后，重建业务数据并执行真实只读业务检查。
5. 生成绑定新候选的 `L3_RELEASE_RECEIPT`，上传到受保护 `production-release` 环境后提升。

当前不能发布 `v1.4.0`，也不能沿用 `48091003027` 的候选签收。

