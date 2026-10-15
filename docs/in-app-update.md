# 应用内一键更新（In-App Update）

> Issue #42 第一阶段（Dart/core 契约）+ 第二阶段（原生实现）文档。
> 契约快照分支 `deepseek/issue-42-in-app-update-core`，Dart 契约冻结于
> `89de881`。**设备端到端验收：模拟器已完成**（2026-10-15，x86_64 `jxu_test`，A/B 对照见 §5）；
> **真机 / OEM ROM（MIUI 未知来源拦截）与 arm64 ABI 仍未验证**，不得声称「release-ready」。

## 1. 范围与不做的事

- **只做完整 APK 更新**：正式签名、按 ABI 构建、经公开分发仓库
  `FHfanshu/ZJXU-CampusHub` Releases 分发。
- **不做增量热更新**：Shorebird Code Push 未接入（未授权 appId / token /
  provisioning），评估见 [`shorebird-compatibility-assessment.md`](shorebird-compatibility-assessment.md)。
  UI **不得**伪造 patch 进度或「3 秒完成」。
- 原生 / assets / 插件 ABI / shader 等变化本就只能走完整 APK；APK 路径
  不依赖 Shorebird。
- 不新增下载框架：复用系统 `DownloadManager`；不新增依赖、不改 Gradle /
  签名 / 工具链。（Issue #102 起发布 workflow 额外把同一份已签名 APK 传到
  Cloudflare R2，应用端新增 R2 / EdgeOne 双线路与自动回退，见 §6。）

## 2. 通道契约

- 通道：`edu.zjxu.jxucampushub/app_update`（`MainActivity` 注册；平台调用 / UI 仅前台，
  系统 `DownloadManager` 下载与 manifest 完成广播可在后台，**不做**后台自动登录）。
- 方法：`isSupported` / `startDownload` / `queryActiveUpdate` /
  `cancelActiveUpdate` / `requestInstall` / `openInstallPermissionSettings`。
- Dart 门面：`lib/core/update/apk_update_controller.dart`
  （`ApkUpdateController`，单例 `instance` + 可注入 transport）。

### `startDownload` 参数（白名单，均由 `ApkUpdateRequest.toPlatformMap()` 构造）

`version` / `url` / `fileName` / `requestKey` + 可选 `assetId` / `sizeBytes` /
`sha256` / `abi`。**绝不**传账号 / Cookie / 任意本地路径 / 下载 id / URI。

### 状态投影（原生 → Dart，wire code = Dart 枚举名）

- phase：`idle` / `enqueued` / `downloading` / `paused` / `verifying` /
  `readyToInstall` / `permissionRequired` / `installerOpened` / `failed` /
  `canceled` / `unavailable`。
- 受管状态含 `version` 与资产 URL 的 `releaseTag`；弹窗与 Release 按 tag 绑定，
  安装时传 `expectedReleaseTag` 并由原生复核，拒绝展示版本与安装对象不一致。
- reason（仅 `failed` / `unavailable`）：安全枚举，**不含**原生异常字符串。
- 字节：`bytesDownloaded` / `totalBytes` 可空；总量未知时**不合成百分比**；
  已下载越界时收敛到总量（有限化）。

## 3. 安全不变量（原生强制）

1. **URL 双重校验**：Dart `ApkUpdateUrlPolicy` 与原生
   `AppUpdateContract.parseCanonicalAssetUrl` 都只接受三种固定形态（Issue #102）：
   GitHub 规范 `https://github.com/FHfanshu/ZJXU-CampusHub/releases/download/<tag>/<apk>`；
   EdgeOne 镜像 = 精确前缀 `https://edgeone.gh-proxy.org/` + 上一形态（内层须小写
   字面 `https://github.com/` 开头）；R2 `https://download.fhfanshu.xyz/<tag>/<apk>`
   （恰好两段）。其余一律 fail closed。以下规则对三种形态同样适用：
   拒绝 userinfo / 端口 / query / fragment / 编码路径穿越 / 非可信主机或仓库 /
   非 `.apk`。`fileName` 必须等于 URL 解码后最后一段。Dart 侧先对**原始字符串**
   做 fail-closed 检查（字面 `\`、控制字符、authority 字面端口含 `:443`、编码的
   `.` / `/` / `\`），再做 `Uri` 结构校验；原生侧不做等价归一（`android.net.Uri`
   + `isSafeApkFileName` / `isSafePathSegment`），两侧结论一致。
2. **下载无凭据**：`DownloadManager` 请求**不**注入 Cookie / 认证头；目标是
   应用外部私有目录 `Download/updates/`（`Environment.DIRECTORY_DOWNLOADS`
   的值是单数 `Download` + `MANAGED_SUBDIR`，**不是**公共 `Downloads/`）。
3. **单一权威持久化**：原生 `AppUpdateStore`（SharedPreferences 私有档）是受管
   请求 id 的唯一权威；Dart 状态只是投影，**不做**双 JsonCache。尝试代际独立持久化，
   清除请求不重置计数；关键 `commit()` 失败即中止操作，pending 日志未落盘不入队。
4. **归属判定（精确）**：对账 / 取消只认 **URL 精确相等 + 本地目标 URI 解析出的
   规范文件与记录的受管文件完全一致** 的 DownloadManager 行（`file://` 且无
   authority；`content://` / 带 host / 编码穿越 / `..` 一律 fail closed，不查任意
   ContentResolver）。绝不按 URL 单独认领——否则会把「通用 WebView 附件下载」到公共
   目录的同名 canonical URL 误认成自己的下载，进而让取消 / 删除误伤无关附件。
5. **幂等 + 单活动请求**：稳定 `requestKey` 去重；双击 / 弹窗重入 / 进程重启复用同一
   受管记录。替换旧请求前必须先**权威退役**旧的自己行（确认归属 →
   `DownloadManager.remove` → 确认已移除），退役失败 / 归属不明时**绝不**丢弃旧记录
   或盲目入队新请求，而是返回当前原生权威状态。
6. **崩溃对账 fail closed**：入队前写 pending 日志。`queryActiveUpdate` 对账时：
   唯一匹配 → 认领；多行匹配 / 扫描达到 500 行上限仍未扫完 / 查询失败或权限拒绝
   → **绝不重新入队**，保守标记失败（可重试）；有界扫描完整且无匹配 → 仅当自有目标
   文件也不存在时才可断定「从未入队」并重新入队，若残留自有目标文件（崩溃在 DM 写
   文件之后）则保守失败、绝不覆盖 / 盲目新建。
7. **安装校验（强制）**：`archive.packageName` **精确等于**
   `context.packageName`（release 与 `.dev` debug 天然互斥）、签名集合与已安装
   一致（轮换不确定 fail closed）、`versionCode` **严格大于**已安装（绝不从
   semver 推导）、ABI 与 `Build.SUPPORTED_ABIS` 兼容、`minSdk` 不高于当前 SDK。
   归档 sha256 仅在来源提供摘要时校验；未提供时如实标注「非摘要校验」。
8. **FileProvider 窄路径**：authority `${applicationId}.app_update_files`，
   非导出、`grantUriPermissions`、路径仅 `Download/updates/`（`update_file_paths.xml`，
   必须与 `AppUpdateManager` 的 `getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)`
   逐字一致，否则 `getUriForFile` 抛 `IllegalArgumentException` 导致安装器永远拉不起来），
   绝不放行根路径 / 公共目录。
9. **非静默安装**：经非导出 `AppUpdateInstallActivity` + 系统安装确认；
   `REQUEST_INSTALL_PACKAGES` 只用于发起系统安装器，用户仍须手动确认。
   缺「未知来源」权限时原生状态为 `permissionRequired`，`requestInstall` 返回
   `false`（Dart 以原生状态为准刷新，绝不假失败）。通知中转页会打开权限设置，
   返回后重新校验并继续安装；拒绝授权不反复跳设置。
10. **后台不拉起 UI**：manifest 导出 `AppUpdateDownloadReceiver`，以签名权限
    `android.permission.SEND_DOWNLOAD_COMPLETED_INTENTS` 限制发送者（只认自己的受管 id）→ 后台只发显式不可变 PendingIntent
    的完成通知（直达 `AppUpdateInstallActivity`，只带不透明 `requestKey`）；
    前台且用户此前点过「更新」时自动打开一次安装器（意图在发起前消费）。
    校验前先查询 DM 状态，仅成功任务进入校验；失败原因保留系统语义（如空间不足）。
    `goAsync()` 的完成回调覆盖实际校验；在途任务结束后补处理最新请求，迟到结果作废。
    绝不 background-activity-launch / trampoline / WorkManager 自动登录。
11. **体积上限（非网络硬限）**：`MAX_APK_BYTES` = 512 MiB 只用于**入队前校验清单
    声明的 `sizeBytes`** 与**下载完成后校验实际文件长度**，**不是** `DownloadManager`
    下载过程中的网络限速 / 硬中断；下载中途不承诺按该值提前终止。
12. **取消语义（不静默清除）**：`cancelActiveUpdate` 复用与替换请求**完全相同**的
    权威退役路径（确认归属 → `DownloadManager.remove` → 确认已移除 → 删自有受管文件）；
    **只有退役确认后才**清除记录并返回 `canceled`。若归属不明 / 查询不可用 /
    `remove` 失败 / 确认仍有行，则**保留 exact 记录**（含 id / generation，可重试取消）、
    **不删文件、不 `clear`、不谎报 `canceled`**；此时用户已明确要求取消，故消费自动
    安装意图（`userWantsInstall=false`，避免随后自动拉起安装器），并返回既有
    `failed` / `nativeError` 类型化失败（不是静默清除）。无记录时无活动请求，幂等返回
    `canceled`。取消成功后，在途校验 / 安装回调因记录被清除而经代际守卫自动作废。
13. **安装回调代际守卫**：`requestInstall` / 安装中转页的校验结果回填与发起安装**全程**
    以 `(requestKey, generation)` 守卫（与取消共用 `mutationLock`，检查与写入相对
    start / cancel 原子）。取消或新请求会让迟到结果作废：绝不在**更新后的记录**上回填
    `verified` / `failureReason` / `permissionRequired` / `installerOpened`，也绝不在
    记录已变时返回「已发起安装」（`callback(true)`）；发起安装使用**最新匹配记录**而非
    旧结果记录。

**已安装即过期（Dart 侧，2026-10-16）**：`ApkUpdateController.refreshActiveUpdate` 拿到原生活动记录后，若其版本**不新于**当前已安装版本（`PackageInfo.version`，`AppRelease.isVersionNewer`），视为过期：调 `cancelActiveUpdate` 删除受管文件与记录并回到 idle，「检查更新」随后照常查询线上版本。背景：用户在安装器拉不起来时从文件管理器手动装了下载好的包，旧记录仍是 `verified`，设置页一直弹「已有更新 vX · 可安装」且不再查线上新版（v0.11.0–v0.11.2）。已安装版本读不到时保守保留记录。模拟器验收：`.dev` 0.11.2 写入同版本 verified 记录，修复前弹「已有更新 v0.11.2」，修复后提示「当前已是最新版本」且记录被清除。

## 4. 测试

- Activity 的 manager 在调用 `super.onCreate` 前初始化，因为 Flutter 会在其内部
  同步回调 `configureFlutterEngine`。结构守卫检查该顺序，APK 构建检查 Kotlin 编译。
- 回前台时原生重新读取安装权限并清除旧 `installerOpened` 标志；授权后保留首次
  自动安装意图，已经打开过安装器的请求则只恢复手动安装，避免取消后反复弹出。
- 可复现的 JVM 回归入口：`python tools/update_native_tests/run.py`（JDK 与 Gradle
  缓存中的仓库 Kotlin 编译器，无新增依赖；编译并运行生产 `AppUpdateOwnership`，
  覆盖权限授权/撤销、取消返回、重复恢复、取消及迟到代际、前台安装门禁，17 个场景）。
  它不安装 APK、不读写设备，也不替代真实系统安装器验收。
- 安装校验跨线程返回后再次核对 Activity 仍为当前 resumed 实例且未销毁；退后台、
  Activity 被替换或正在结束时保留 APK 并返回未发起，回前台仅手动重试。

- Dart：`test/core/update/apk_update_controller_test.dart`（契约 / URL 策略 /
  解码 / 幂等 / epoch / 权限保留；含原始字符串 URL 回归：`:443` / 字面 `\` /
  控制字符 / 编码 `.` `/` `\` 拒绝、编码空格接受）、`update_model_test.dart`、
  `update_service_test.dart`（资产元数据 / 向后兼容）。
- 原生归属纯逻辑：`AppUpdateOwnership`（URL 精确 + 本地目标精确匹配 / 有界扫描分类 /
  fail-closed / 取消决策 / 迟到回调代际 `isStale`）有**可执行**的桌面 JVM 用例
  （编译生产源码 + 断言，非结构性正则），记录在
  `output/issue42/followup-ownership/native-harness/` 与
  `output/issue42/followup-cancel-race/native-harness/`；它不是设备运行时证明。
- 结构性安全断言：`test/structure/app_update_security_test.dart`
  （manifest 签名权限接收器与非导出安装页 / 窄 FileProvider / 无 Cookie 注入 / 安装校验存在性 /
  归属判定与单活动请求退役存在性 / **取消复用权威退役且不静默清除** /
  **安装回调 `(requestKey, generation)` 代际守卫** / `requestInstall` 不再假失败）
  与 `test/structure/update_file_provider_paths_test.dart`（`update_file_paths.xml`
  白名单路径 == `Environment.DIRECTORY_DOWNLOADS` + `MANAGED_SUBDIR`；原生仍从
  `Environment` 派生受管目录；manifest 仍把该白名单接到更新 FileProvider authority）。
  **结构性断言不等于原生运行时安全证明。**

> **FileProvider 路径不变量（曾真实失效）**：受管 APK 在
> `getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)/updates/`，即
> `.../files/Download/updates/`（`DIRECTORY_DOWNLOADS` 是单数 `Download`），
> `update_file_paths.xml` 必须**逐字**匹配该前缀。v0.11.0 / v0.11.1 写成公共目录
> `Downloads/updates/`，`FileProvider.getUriForFile` 抛
> `IllegalArgumentException: Failed to find configured root ...`，被
> `launchInstaller` 的 `catch` 吞掉 → **应用内「安装更新」自功能引入（be12686）起
> 在所有设备上静默失效**（原生 `requestInstall` 恒 `false`，`verified=true` 又让
> `computePhase` 始终显示 `readyToInstall`，故障因此完全不可见）。本轮已修 +
> 结构回归锁定，并让 Dart 在原生未发起安装器时如实提示。

## 5. 手动验收 gate（**安装链路已在模拟器验收；其余仍待验**）

以下必须在真机 / 专用可丢弃 AVD 上人工验证，本阶段只保证
`flutter build apk --debug` 可编译：

- [ ] 真实发布升级：下载 → 校验 → 系统安装器 → 覆盖安装成功。
      （**后半段已在模拟器验收**：2026-10-15，x86_64 `jxu_test`，用受管记录种子把弹窗停在
      「下载完成，可安装更新」⇒ 点「安装更新」→ FileProvider content URI →
      `PackageInstallerActivity` → `InstallSuccess` → 应用升级为 `0.11.2`（`versionCode=48`）且数据保留。
      **仍缺**：真实联网下载与完成广播这一段本次用本地种子包替代，未验证。）
- [ ] 「未知来源」未授权 → `permissionRequired` → 打开设置页授权 → 回前台重试。
- [ ] 完成通知点击进入安装中转页（后台 / 前台各一次）。
- [ ] 下载中杀进程 → 重启后 `queryActiveUpdate` 对账恢复。
- [ ] ABI 不兼容 / 包名不符 / 签名不符 / 旧 versionCode 一律拒绝安装。
- [ ] arm64-v8a / armeabi-v7a 真机 ABI 兼容（仅 x86_64 模拟器构建验证过编译）。
- [ ] 通知权限被拒（Android 13+）时安静降级，不误报成功。

> **2026-10-15 故障复盘（本清单第 1 项失守的实例）**：用户报「应用内提示 v0.11.1，
> MIUI 安装器却显示 `0.11.0 -> 0.11.0`，安装来源：文件管理」。录屏逐帧复核确认：
> 2.88s 内全程只有更新弹窗，点「安装更新」约 20 次从未拉起任何系统界面
> （原生 `requestInstall` 恒 `false`）→ 即上节 FileProvider 路径不匹配。修复
> （`update_file_paths.xml` → `Download/updates/` + 结构回归 + Dart 在原生未发起
> 安装器时如实提示）已通过全量单测、原生宿主回归与 `flutter build apk --debug`
> 打包核对（APK 内 `res/xml/update_file_paths.xml` 确认 `path="Download/updates/"`），
> 但**仍未经设备端到端验收**：本机 adb 只有 `emulator-5554`（x86_64，装不了 arm64
> 发布包），用户手机未连接。

## 6. 双下载线路：Cloudflare R2 + EdgeOne（Issue #102）

> 维护者手册（Cloudflare 控制台配置 / 密钥 / 止损 / Metrics 口径）见
> [`r2-apk-distribution.md`](r2-apk-distribution.md)。

- **线路与元数据**：Release 元数据仍只提供 GitHub 规范资产 URL（`canonicalAssetUrl`）
  + 大小 + SHA-256（GitHub `digest`）。EdgeOne URL 由规范 URL 加前缀派生；R2 URL 为
  `https://download.fhfanshu.xyz/<tag>/<apk>`，**仅当**该 Release 带发布流水线在 R2
  上传并校验成功后才附加的标记资产 `r2-mirror.json` 时才使用（只检查资产名，不额外
  请求），否则只剩 EdgeOne——元数据不指向未确认存在的对象。三条线路同一文件名 /
  大小 / SHA-256，由原生统一校验（包名 / 签名 / versionCode / ABI / 可选 SHA-256）。
- **用户选线**：在「设置 → 更新下载线路」选 `自动（默认）` / `Cloudflare R2` / `EdgeOne`，
  偏好存 `update_download_route_v1`（只存枚举名）；**更新弹窗本身不再展示选线**，只在点
  「更新」时读取偏好并显示当前线路 / 回退说明。手动线路**不静默改线**，失败后提示去
  设置更换。手动选 R2 但该版本无 R2 镜像时改用 EdgeOne 并如实提示，不让按钮没反应。
- **自动回退（轮询近似）**：`ApkDownloadRouter`（`lib/core/update/apk_download_route.dart`）
  在弹窗每秒一次的轮询回调里读取 DownloadManager 已投影的 `bytesDownloaded`，用
  `DownloadStallDetector` 判定：开始后 8 秒仍 0 字节（连接超时近似）、已有数据后连续
  10 秒无新增（停滞）、15 秒窗口平均 <100 KiB/s（低速，起步 3 秒缓冲与剩余 <1 MiB
  收尾保护）、暂停 >12 秒；以及 DownloadManager 直接报失败（`network` /
  `verificationFailed` / `unknown`）。候选顺序 `R2 → EdgeOne`，**每条线路最多一次，
  不循环**；最后一条也失败则只报告「所有线路均未成功」，等用户手动重试。
- **换线语义**：取消（复用 §3 第 12 条的权威退役路径，确认移除并删临时文件）后以带
  线路后缀的新 `requestKey` 入队。DownloadManager 无法跨 URL 续传，因此**换线从零
  重下，绝不拼接不同来源字节**；同一 URL 内的断点续传由系统 DownloadManager 自行
  处理，本应用无法验证其 206 / Content-Range 行为。
- **诚实边界**：只有弹窗打开且应用在前台时才观察与回退（关闭弹窗后下载继续在当前
  线路，重开后重新计时）；DownloadManager 约每 2 秒 / 64 KiB 才更新一次进度，阈值
  是近似而非逐包测速；DownloadManager 的内部重试与暂停状态可能让「卡住」判定晚到。
  **2026-10-16 v0.11.4 首次真实发布**：流水线把两个 APK 上传 R2 并通过公网 SHA-256
  校验，Release 带 `r2-mirror.json`；服务端实测 `Content-Type: application/vnd.android.package-archive`、
  第二次请求 `cf-cache-status: HIT`、`Range` 返回 `206` + `Content-Range`。**应用端经 R2
  下载仍未在设备上验证**（需要一台更低版本的设备检查到 v0.11.4），国内无代理真机吞吐也
  未实测。

### 6.1 模拟器实测发现并修复的既有缺陷：应用自建 `updates` 目录让 DownloadManager 写入失败

2026-10-16 在 API 35 x86_64 模拟器上首次做**真实联网下载**（此前只用本地种子包替代，
见 §5）：入队后 DownloadManager 永远停在「下载已暂停 / 0 B」，logcat 为
`Failed to generate filename: java.io.IOException: Permission denied`。原因：`startDownload`
在入队前自己 `mkdirs()` 出 `Android/data/<pkg>/files/Download/updates`，该目录属主 / 组是
应用进程，DownloadProvider（`media` uid）不可写；删掉该目录后由 DownloadProvider 自己
创建（`setDestinationInExternalFilesDir` 会建目录），同一请求随即下完整个 40 MB APK。
修复：API ≥ 29 不再自己 `mkdirs()`，仅清理旧版本遗留的**空**目录（非空目录绝不动）；
API < 29 保持原行为。该缺陷与线路无关（GitHub 直链同样受影响），在真机 / OEM 上是否
同样触发未验证。
