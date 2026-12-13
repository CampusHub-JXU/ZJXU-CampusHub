# APK 双源分发：GitHub Release + Cloudflare R2（维护者手册）

> Issue #102。本文面向仓库维护者，说明发布 workflow 如何把**同一批已签名 APK**
> 额外镜像到 Cloudflare R2，以及维护者必须在 Cloudflare 控制台手动完成的配置。
>
> **状态声明：workflow 与静态守卫已落地；Cloudflare 侧（桶、自定义域、缓存 / 限流
> 规则、API Token、GitHub secrets）全部需要维护者手动配置，本文不代表任何一项已经配置。
> 整条链路尚未对真实 Cloudflare 账号做过端到端验证。** workflow 里的 bash 逻辑只用本地
> 桩（stub）的 `aws` / `curl` / `gh` / `jq` 在 Git Bash 里跑过正常 / 缺 secret / 上传失败 /
> 内容被篡改 / Content-Type 错误几条分支。

## 1. 它做了什么（以及不做什么）

文件：`.github/workflows/release-to-public-github.yml`，在「Publish GitHub release to
public repository」之后新增两步，随后是原有的汇总步骤：

| 顺序 | 步骤 | 作用 |
|---|---|---|
| 1 | `Upload APKs to Cloudflare R2 (best effort)` | 把 `APK_ASSETS` 里**已构建、已签名、已改名**的 APK 逐个上传到 R2，并校验 |
| 2 | `Reconcile R2 mirror marker on public release` | 全部校验通过才发布标记资产 `r2-mirror.json`；否则（跳过 / 失败）删除可能残留的旧标记 |
| 3 | `Summarize release distribution`（原有，已扩展） | 汇总里报告 R2 状态与标记状态 |

硬约束：

- **绝不重新构建 / 重新签名**：只上传 `build/app/outputs/flutter-apk/JXU-CampusHub-<tag>-<abi>.apk`，
  与上传到 GitHub Release 的是同一批文件。`tools/check_release_workflow.py` 静态断言 R2 步骤
  不碰 `flutter build` / keystore / `RELEASE_BODY.md` / 目录递归上传。
- **绝不阻塞或使 GitHub Release 失败**：两步均 `continue-on-error: true`，且排在发布步骤之后；
  所有已预期的失败都以 `::warning::` 报告并 `exit 0`。R2 步骤一开始就把状态记为 `failed`，
  意外崩溃时后续步骤也会据此撤回旧标记。
- **dry run 零副作用**：两步都带 `if: env.DRY_RUN != 'true'`。
- **缺配置只跳过**：任一必需 secret 为空 → `::notice::` 并 `skipped`，**不会**发布标记。
- 对象键：`<tag>/<apk 文件名>`，例如 `v0.11.4/JXU-CampusHub-v0.11.4-arm64-v8a.apk`。
- 上传头：`Content-Type: application/vnd.android.package-archive`，
  `Cache-Control: public, max-age=31536000, immutable`。
- 校验（每个 APK，全部通过才算成功）：`head-object` 的 `ContentLength` 等于本地大小、
  `ContentType` 正确；再经**公网 URL**（`${R2_DOWNLOAD_BASE_URL}/<tag>/<name>`，强制 HTTPS）
  下载并比对 SHA-256。
- 标记资产 `r2-mirror.json`（附加到公开 GitHub Release）为**信息性**内容，App 只检查
  该资产**名称**是否存在：

```json
{"schema":1,"tag":"v0.11.4","baseUrl":"https://download.fhfanshu.xyz",
 "assets":[{"name":"JXU-CampusHub-v0.11.4-arm64-v8a.apk","size":12345678,"sha256":"…"}]}
```

## 2. 需要配置的 GitHub secrets / variables

在**私有仓库**（运行该 workflow 的仓库）的 Settings → Secrets and variables → Actions：

| 名称 | 类型 | 必需 | 说明 |
|---|---|---|---|
| `R2_ACCOUNT_ID` | secret | 是 | Cloudflare 账号 ID（用于拼 `https://<id>.r2.cloudflarestorage.com`） |
| `R2_ACCESS_KEY_ID` | secret | 是 | R2 API Token 的 S3 Access Key ID |
| `R2_SECRET_ACCESS_KEY` | secret | 是 | R2 API Token 的 S3 Secret Access Key |
| `R2_BUCKET` | secret | 是 | 桶名（小写字母 / 数字 / 连字符） |
| `R2_DOWNLOAD_BASE_URL` | variable | 否 | 公网下载根地址，默认 `https://download.fhfanshu.xyz`，必须是 `https://` |
| `R2_KEEP_VERSIONS` | variable | 否 | R2 只保留最新 N 个版本目录，默认 `5`（约 5 × 75 MB），小于 2 或非整数时回退为 5 |

R2 API Token 建议：**只授予该桶的 Object Read & Write**（不要用账号级全局 key）。
workflow 只通过 step `env` 传凭据、`set +x`、不输出凭据 / 账号 ID / 桶名；GitHub 也会对
secret 值做日志脱敏，但这不是安全边界，不要在别处回显。

### 2.1 版本保留（免费额度 10 GB 的保护）

每次发布在 R2 上传并校验成功后，流水线的「Prune old R2 versions」步骤会按版本号排序
（`sort -V`，`v0.11.10` > `v0.11.5`），只保留最新 `R2_KEEP_VERSIONS` 个版本目录，删除更旧的
`<tag>/JXU-CampusHub-<tag>-*.apk`：

- 只在本次 R2 上传 `uploaded` 之后才运行；DRY_RUN、跳过、失败时不会删除任何对象。
- **永不删除本次发布的版本**；只删除符合 `<tag>/JXU-CampusHub-<tag>-<abi>.apk` 的对象，
  其它前缀 / 文件（例如手工放进去的东西）一律不动。
- 逐个 `delete-object`，不使用递归 / 批量删除；失败只告警，不影响发布。
- 被删版本在 GitHub 上的 `r2-mirror.json` 标记仍在，但应用只读取**最新** Release 的标记，
  不会去找旧版本对象。
- 估算：每个版本两个 APK 约 75 MB，默认保留 5 个约 375 MB，远低于 10 GB。
- 没有使用 R2 生命周期规则：它只能按时间过期，无法表达「保留最新 N 个」。

## 3. 维护者必须在 Cloudflare 控制台手动完成的事

> 菜单名称随 Cloudflare 改版可能变化，以现场为准。

### 3.0 已于 2026-10-16 通过 `cf` CLI 完成的配置（现状快照）

以下由维护者授权后经 `cf`（OAuth 登录）在账号 / `fhfanshu.xyz` zone 中创建，**仅此而已**，
未改动该 zone 既有 DNS 记录与其它子域：

| 项 | 现状 |
|---|---|
| R2 桶 | `jxu-campushub-apk`（位置提示 APAC，Standard） |
| 自定义域 | `download.fhfanshu.xyz` → 该桶，已启用，最低 TLS 1.2（会在 zone 内新增该子域的 DNS 记录） |
| `r2.dev` | 保持禁用（`enabled: false`，实测直连返回 401） |
| WAF 自定义规则（`http_request_firewall_custom`） | 仅对 `download.fhfanshu.xyz`：非 GET / HEAD / OPTIONS，或扩展名不在 `.apk` / `.ipa` / `.hdiff` / `.json` 中的请求 Block（2026-12-06 扩展增量补丁与策略清单；2026-12-13 扩展支持 iOS `.ipa`） |
| 缓存规则（`http_request_cache_settings`） | 仅对该主机的 `.apk` / `.ipa` / `.hdiff`：可缓存，Edge TTL 30 天，Browser TTL 1 天（覆盖源站）；`.json` 不做强缓存以便更新 `update-policy.json` |
| 速率限制（`http_ratelimit`） | 仅对该主机：同一 IP 在同一数据中心 10 秒 >100 次请求即 Block 10 秒（阈值刻意宽松以免误伤校园 NAT；免费套餐只允许这一档窗口 / 动作） |
| 账单提醒 | 账号已有自动创建的 `Default budget alert (auto-created)`（邮件，`billing_budget_alert`），未新增；它是提醒，不是硬上限 |

实测：`/<任意>/x.apk` → 404（到达 R2，证书有效）、`/` → 403（WAF）、POST → 403（WAF）。
**这些规则没有经过真实校园 NAT 多人并发 / DownloadManager Range 重试的误杀测试**，
速率阈值只是保守初值，见 §3 第 5 条。

### 3.1 仍须维护者手动完成

- **R2 S3 凭据（2026-10-16 已创建并配置）**：经 `cf user tokens create` 创建了名为
  `jxu-campushub-apk-ci` 的用户 API Token，**仅**授予桶 `jxu-campushub-apk` 的
  Object Read / Write（实测：list / put / head 200、delete 204，对其它桶 403）。
  S3 Access Key ID = Token id，Secret Access Key = Token 值的 SHA-256 十六进制。
  已写入私有仓库的 4 个 Actions secrets（`R2_ACCOUNT_ID` / `R2_ACCESS_KEY_ID` /
  `R2_SECRET_ACCESS_KEY` / `R2_BUCKET`），并在开发机持久化到
  `%USERPROFILE%\.config\jxu-campushub\r2-ci.env`（仅当前用户 + SYSTEM / 管理员可读，
  **不在仓库内**；文件里另有原始 Token 值与 id 的注释行，便于吊销 / 轮换）。
  轮换：在控制台撤销该 Token（或 `cf user tokens delete <id>`），重建后重新写入 secrets 与该文件。
- 首次真实发布后核对 `curl -I` 的 `cf-cache-status`（HIT / MISS）与 Range（206）行为。

### 3.2 原始步骤清单（供重建 / 他人参考）

1. **创建 R2 桶**，名称与 `R2_BUCKET` 一致；创建仅限该桶读写的 API Token，记下 S3 凭据。
2. **绑定自定义域**：桶 → Settings → Custom Domains，把 `download.fhfanshu.xyz` 绑定到该桶
   （域名所在 zone 须由 Cloudflare 托管）。公网校验与 App 下载都走这个域名。
3. **关闭 `r2.dev`**：桶 → Settings → Public Development URL 保持禁用。`r2.dev` 有限流且不应
   作为正式下载入口，也避免绕过下面的 WAF / 缓存规则。
4. **缓存规则**：为 `download.fhfanshu.xyz` 增加 Cache Rule，URI Path 匹配 `/*.apk`（或后缀
   `.apk`），设为 Eligible for cache，Edge TTL 取较长值（对象带 `immutable` 与一年
   `max-age`）。配置后用 `curl -I` 看 `cf-cache-status` 确认是否真的命中缓存，**不要假设**。
5. **WAF / Rate limiting（谨慎）**：
   - 校园网大量学生常共用少数出口 NAT IP，按 IP 的低阈值会误伤正常学生。
   - Android `DownloadManager` 断点续传会发 `Range` 请求，一次下载可能产生多个请求，
     阈值要按「一次下载 = 多次请求」估算。
   - 「Managed Challenge」类动作 `DownloadManager` 无法完成，会直接下载失败；优先用较高阈值
     + 短时封禁，或先只记录（Log）观察一段时间再决定。
   - 可用规则种类 / 计数维度依套餐而异，以控制台实际可选项为准。
6. **用量告警 ≠ 硬上限**：Cloudflare 的账单 / 用量通知只是提醒，**不会**自动停服或封顶。
   R2 免费额度与计费以 Cloudflare 官方当前定价为准（本文不写具体数字，避免过期）。
7. **GitHub 侧**：按 §2 配置 secrets；首次建议用 `workflow_dispatch` 的非 dry-run 在一个
   测试 tag 上跑一次并检查 Actions 汇总（见 §5）。

## 4. 紧急止损

按影响面由小到大，任选其一或组合：

1. **让 App 不再认为 R2 可用**：在公开 Release 上删除 `r2-mirror.json` 资产
   （`gh release delete-asset <tag> r2-mirror.json --repo CampusHub-JXU/ZJXU-CampusHub --yes`）。
   这是 App 侧开关，不影响 GitHub 源。
2. **停止后续镜像**：清空任一必需 secret（如 `R2_BUCKET`）。下次发布 R2 步骤只会 `skipped`，
   并撤回该 tag 上的旧标记。
3. **在边缘拦截**：Cloudflare WAF 新建自定义规则，对 `download.fhfanshu.xyz` 的 `/*.apk`
   直接 Block；或在桶的 Custom Domains 里解绑域名（立刻下线公网入口）。
4. **吊销凭据**：在 Cloudflare 撤销 / 轮换该 R2 API Token，并同步更新或清空 GitHub secrets。

## 5. 如何读取 R2 用量（Metrics）

- Cloudflare 控制台 → R2 → 选择桶 → Metrics：查看存储量、Class A（写 / 列表）与
  Class B（读）操作数、出站流量。
- 账号级概览：控制台 → R2 → Overview 的 Usage。
- 也可用 Cloudflare GraphQL Analytics API 的 R2 数据集按时间窗聚合（数据集 / 字段名以官方文档
  为准，本文未对真实账号验证）。
- 每次发布的汇总（Actions → Job summary）会写明：R2 镜像 `uploaded` / `skipped` / `failed`
  与原因，以及 `r2-mirror.json` 是否发布 / 已撤回。`skipped` 与 `failed` 的原因只含固定短语，
  不含 secret。

## 6. 诚实边界（别过度解读）

- **R2 GET ≠ 完成的下载 ≠ 安装数**：一次 GET 可能是 Range 片段、重试、中断、扫描器或
  CDN 回源；R2 指标不能直接当成「多少人下载完 / 安装了」。安装数没有任何可观测来源
  （应用不含遥测）。
- **CDN 命中不回源 R2**：命中 Cloudflare 缓存的请求不会产生 R2 Class B 操作，所以 R2 Metrics
  **低估**真实下载请求数；边缘侧请求量需看该域名 zone 的分析，而且同样不等于完成下载。
- **EdgeOne 不计入**：若 App 另有 EdgeOne 等其它源，其流量不在 R2 Metrics 里，需要在对应
  平台单独统计，二者不能直接相加成「总下载量」。
- **同一 tag 不要用不同构建重跑发布**：对象 `immutable` + 一年缓存，覆盖上传后边缘缓存可能
  继续返回旧文件（公网 SHA-256 校验也会因此失败而撤回标记）。需要重发请递增版本号；
  确需覆盖时先在 Cloudflare 清除对应 URL 缓存。
- **标记只表示「发布时 R2 校验通过」**：之后桶对象被删、域名解绑、缓存规则变更，标记不会
  自动撤销；App 侧在下载 / 校验失败时由原生自动回退到 EdgeOne（自动线路模式下）。
- **已验证 / 未验证**：v0.11.4 起的真实发布已完成上传、公网 SHA-256 校验与标记资产
  （服务端实测结果见 `docs/in-app-update.md` §6）；应用经 R2 实际下载、国内真机吞吐、
  `gh release delete-asset` 撤回标记的分支仍未实测。
