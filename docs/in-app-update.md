# 应用内一键更新（In-App Update）

> Issue #42 第一阶段（Dart/core 契约）+ 第二阶段（原生实现）文档。
> 契约快照分支 `deepseek/issue-42-in-app-update-core`，Dart 契约冻结于
> `89de881`。**本功能尚未做设备端到端验收**，不得声称「release-ready」。

## 1. 范围与不做的事

- **只做完整 APK 更新**：正式签名、按 ABI 构建、经公开分发仓库
  `FHfanshu/ZJXU-CampusHub` Releases 分发。
- **不做增量热更新**：Shorebird Code Push 未接入（未授权 appId / token /
  provisioning），评估见 [`shorebird-compatibility-assessment.md`](shorebird-compatibility-assessment.md)。
  UI **不得**伪造 patch 进度或「3 秒完成」。
- 原生 / assets / 插件 ABI / shader 等变化本就只能走完整 APK；APK 路径
  不依赖 Shorebird。
- 不新增下载框架：复用系统 `DownloadManager`；不新增依赖、不改 Gradle /
  签名 / 工具链 / CI / 发布 workflow。

## 2. 通道契约

- 通道：`edu.zjxu.jxucampushub/app_update`（仅前台，`MainActivity` 注册）。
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
- reason（仅 `failed` / `unavailable`）：安全枚举，**不含**原生异常字符串。
- 字节：`bytesDownloaded` / `totalBytes` 可空；总量未知时**不合成百分比**；
  已下载越界时收敛到总量（有限化）。

## 3. 安全不变量（原生强制）

1. **URL 双重校验**：Dart `ApkUpdateUrlPolicy` 与原生
   `AppUpdateContract.parseCanonicalAssetUrl` 都只接受
   `https://github.com/FHfanshu/ZJXU-CampusHub/releases/download/<tag>/<apk>`；
   拒绝 userinfo / 端口 / query / fragment / 编码路径穿越 / 非可信主机或仓库 /
   非 `.apk`。`fileName` 必须等于 URL 解码后最后一段。
2. **下载无凭据**：`DownloadManager` 请求**不**注入 Cookie / 认证头；目标是
   应用外部私有目录 `Downloads/updates/`（`MANAGED_SUBDIR`）。
3. **单一权威持久化**：原生 `AppUpdateStore`（SharedPreferences 私有档）是受管
   请求 id 的唯一权威；Dart 状态只是投影，**不做**双 JsonCache。
4. **幂等**：单活动请求 + 稳定 `requestKey`；双击 / 弹窗重入 / 进程重启复用同
   一受管记录。入队前写 pending 日志，`queryActiveUpdate` 按自己的 canonical
   URL + 唯一目标文件对账，绝不盲目重开。
5. **安装校验（强制）**：`archive.packageName` **精确等于**
   `context.packageName`（release 与 `.dev` debug 天然互斥）、签名集合与已安装
   一致（轮换不确定 fail closed）、`versionCode` **严格大于**已安装（绝不从
   semver 推导）、ABI 与 `Build.SUPPORTED_ABIS` 兼容、`minSdk` 不高于当前 SDK。
   归档 sha256 仅在来源提供摘要时校验；未提供时如实标注「非摘要校验」。
6. **FileProvider 窄路径**：authority `${applicationId}.app_update_files`，
   非导出、`grantUriPermissions`、路径仅 `Downloads/updates/`（`update_file_paths.xml`），
   绝不放行根路径 / 公共目录。
7. **非静默安装**：经非导出 `AppUpdateInstallActivity` + 系统安装确认；
   `REQUEST_INSTALL_PACKAGES` 只用于发起系统安装器，用户仍须手动确认。
   缺「未知来源」权限时原生状态为 `permissionRequired`，`requestInstall` 返回
   `false`（Dart 以原生状态为准刷新，绝不假失败）。
8. **后台不拉起 UI**：manifest 非导出 `AppUpdateDownloadReceiver`（`goAsync` +
   单线程 executor 有界，只认自己的受管 id）→ 后台只发显式不可变 PendingIntent
   的完成通知（直达 `AppUpdateInstallActivity`，只带不透明 `requestKey`）；
   前台且用户此前点过「更新」时自动打开一次安装器（意图在发起前消费）。
   绝不 background-activity-launch / trampoline / WorkManager 自动登录。

## 4. 测试

- Dart：`test/core/update/apk_update_controller_test.dart`（契约 / URL 策略 /
  解码 / 幂等 / epoch / 权限保留）、`update_model_test.dart`、
  `update_service_test.dart`（资产元数据 / 向后兼容）。
- 结构性安全断言：`test/structure/app_update_security_test.dart`
  （manifest 非导出组件 / 窄 FileProvider / 无 Cookie 注入 / 安装校验存在性 /
  `requestInstall` 不再假失败）。**结构性断言不等于原生运行时安全证明。**

## 5. 手动验收 gate（**尚未完成**）

以下必须在真机 / 专用可丢弃 AVD 上人工验证，本阶段只保证
`flutter build apk --debug` 可编译：

- [ ] 真实发布升级：下载 → 校验 → 系统安装器 → 覆盖安装成功。
- [ ] 「未知来源」未授权 → `permissionRequired` → 打开设置页授权 → 回前台重试。
- [ ] 完成通知点击进入安装中转页（后台 / 前台各一次）。
- [ ] 下载中杀进程 → 重启后 `queryActiveUpdate` 对账恢复。
- [ ] ABI 不兼容 / 包名不符 / 签名不符 / 旧 versionCode 一律拒绝安装。
- [ ] arm64-v8a / armeabi-v7a 真机 ABI 兼容（仅 x86_64 模拟器构建验证过编译）。
- [ ] 通知权限被拒（Android 13+）时安静降级，不误报成功。
