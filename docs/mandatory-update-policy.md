# 强制更新与最低支持版本策略说明

## 一、历史版本远程控制能力核查（v0.6.15 ～ v1.2.1）

对仓库历史发布标签源码核查结果如下：

1. **v0.6.15 ～ v0.13.3**：
   - 无任何远程强制更新、最低 `versionCode` 拦截或远程停用开关；
   - `AppConfig` 硬编码历史仓库名 `FHfanshu/ZJXU-CampusHub`，部分老版本甚至无法正确连接迁库后的公开 Release 源。
2. **v1.0.0 ～ v1.2.1**：
   - 仅具备被动提示能力（`UpdateChecker` + `UpdateService` 查询最新 GitHub Release 并展示弹窗）；
   - 没有启动闸门、没有 `go_router` 强更重定向、没有后台 `WorkManager` 门控。
3. **结论**：
   - **v0.6.15 ～ v1.2.1 均不具备服务端强制拦截或远程停用能力**。对于这部分存量极旧版本，无法通过远端策略直接令其自锁，只能通过学校通知 / 公告渠道引导升级、并在必要时由网关侧做 UA / 版本治理。
   - **自 v1.2.2（`versionCode: 2072`，split APK 为 `armeabi-v7a: 3072` / `arm64-v8a: 4072`）起**，客户端完整引入本策略闸门，之后所有新版本均受远端 `update-policy.json` 受控门控。

## 二、`update-policy.json` 协议与分 ABI 阈值

策略文件同时托管于：
1. R2：`https://download.fhfanshu.xyz/update-policy.json`
2. EdgeOne 代理：`https://edgeone.gh-proxy.org/https://raw.githubusercontent.com/CampusHub-JXU/ZJXU-CampusHub/main/update-policy.json`
3. GitHub Raw：`https://raw.githubusercontent.com/CampusHub-JXU/ZJXU-CampusHub/main/update-policy.json`

Schema v1：

```json
{
  "schemaVersion": 1,
  "minSupportedVersionCode": 2072,
  "minSupportedVersionCodeByAbi": {
    "armeabi-v7a": 3072,
    "arm64-v8a": 4072
  },
  "updatedAt": "2026-12-06T00:00:00Z",
  "message": "当前版本存在严重缺陷，请更新后再继续使用。",
  "releaseTag": "v1.2.2"
}
```

### Split-APK `versionCode` 偏移规则

Flutter `--split-per-abi` 构建时：
- 通用 / Debug 包：`baseVersionCode`（如 `2072`）
- `armeabi-v7a`：`baseVersionCode + 1000`（如 `3072`）
- `arm64-v8a`：`baseVersionCode + 2000`（如 `4072`）

**运维警告**：切勿只把 `minSupportedVersionCode` 设为 `4072` 而不填 `minSupportedVersionCodeByAbi`，否则会让已升级到最新版的 32 位 `armeabi-v7a`（`3072`）用户被误拦截。

## 三、门控与安全不变量

1. **早于业务与认证初始化**：`main.dart`、`AppBootstrapController._runWarmUp()` 与 `appBackgroundTaskDispatcher`（WorkManager 后台 isolate）均在认证恢复、自动登录及任何校园业务 HTTP 请求之前求值门控。
2. **禁止绕过**：
   - `go_router` 顶层 `redirect` + `refreshListenable` 拦截深链、通知跳转、快捷方式与冷启动恢复；
   - `MandatoryUpdatePage` 使用 `PopScope(canPop: false)` 屏蔽返回键；
   - 取消下载、关闭系统安装器不解除拦截状态；
   - 已被确认拦截的 `versionCode` 会写入本地锁存（`SharedPreferences`），断网重启仍维持拦截。
3. **优先差分 + 完整包兜底**：通过 `ApkUpdateController.startDownload()` 自动优先匹配 `.hdiff` 补丁，校验失败 / 不支持 / Split APK / 空间不足自动回退完整包；完整 APK 与差分在入队前都做磁盘余量闸门（读不到余量时放行，交由 DownloadManager 裁决），差分不可用时原生只记一行 `delta skipped: <reason>` 便于现场诊断。
4. **Fail-open 与撤回恢复**：
   - 更新策略接口 HTTP 5xx / 404 / 超时 / JSON 畸形时，**正常（未曾被拦截）版本保持放行**，绝不因策略服务故障封禁正常用户；
   - 如维护者误配置过高的最低版本，只要将 `update-policy.json` 阈值调低并保持 `updatedAt` 不早于前一策略时间，受影响客户端重启或点击「重新检查更新策略」即可自动解除拦截。
5. **有界求值（不阻塞首帧）**：首帧前 `ensureEvaluatedBeforeNetwork()` 最多等待 8 秒；超时沿用当前缓存 / 锁存状态 fail-open（已锁存阻断仍生效，在途评估完成后仍会按真实结果翻转闸门）。身份识别（platform channel / PackageInfo）或本地存储读取异常同样 fail-open，绝不因更新服务或平台通道故障导致 `runApp` 不执行。

## 四、发布运维顺序（强制要求）

1. 发布 `vX.Y.Z` 时先确保 `update-policy.json` 为非拦截基线；
2. 完成新版本 APK、`.hdiff`、`delta-manifest.json` 在 GitHub Release 与 R2 的全量上传和下载验证；
3. 再提交 `update-policy.json` 并将对应文件同步至 R2 根目录，**不得**先于可用产物发布拦截阈值。

第 3 步由发布工作流的 `Publish update policy to R2 root (best effort)` 自动完成，调用
`tools/sync_update_policy.sh`：

| 检查 | 不通过时 |
| --- | --- |
| 工作树里 `update-policy.json` 的 `releaseTag` 必须等于本次 tag | 拒绝发布 |
| 全局 / 分 ABI 阈值不得高于该 tag 的 `versionCode` | 拒绝发布 |
| `<tag>/JXU-CampusHub-<tag>-<abi>.apk` 必须已可下载 | 拒绝发布 |
| 上传后回读公网 `https://download.fhfanshu.xyz/update-policy.json` 并比对 SHA-256 | 标记失败，不阻断已完成的 APK 发布 |

只有这一步跑完，阈值才真正生效：客户端按 R2 根 → EdgeOne → GitHub Raw 的顺序解析策略，
仓库里的文件和 `<tag>/` 目录下的副本都不会被客户端读取。该步骤可反复重跑，用来补发某次
发布漏掉的策略。
