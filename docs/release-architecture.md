# 公开/私有双仓库代码同步与受保护发布架构

## 一、职责分离原则

1. **公开业务仓库（`CampusHub-JXU/ZJXU-CampusHub`）**：
   - 作为唯一业务源码来源，承接日常开发、Issue、PR、Code Review 与公开 CI（`checks`、`flutter-test` 等）。
   - 不持有 Android 发布签名密钥（`.jks`）、`RELEASE_KEYSTORE_*`、R2 写凭据、`PUBLIC_REPO_TOKEN`、`TELEMETRY_ADMIN_TOKEN` 等敏感 Secrets。
   - **禁止**使用 `pull_request_target` 或任何可将密钥暴露给未审核 PR 代码的自动发布流程。

2. **私有发布仓库（`FHfanshu/JXU-CampusHub`）**：
   - 托管受保护的发布流水线（`.github/workflows/release-to-public-github.yml`）与发布签名 / R2 / CF Worker 凭据。
   - 不再长期与公开仓各自演进分叉的业务源码；业务源码统一以公开仓 `main` 为准。

## 二、受保护发布流程（Commit SHA 可追溯）

1. **候选包**。在私有 `master` 手动传入 `tag` 和公开 `main` 上已审核的完整 `public_commit_sha`，留空 `candidate_run_id`。私有 tag 触发只生成候选，要求指向私有 `master` HEAD，并通过同名公开 tag 解析业务 SHA。两条入口均要求公开仓该 SHA 的最新 `ci.yml` 主干运行及七个必需 job 全部成功。签名、APK 身份及 ORT 检查通过后，下载私有 `signed-candidate-<attempt>` 的 APK 和 `release-manifest.json` 做 L3。
2. **本地验收**。用候选原件执行真实业务检查，记录实测次数。签收（`L3_RELEASE_RECEIPT`）必须完整复制 `release-manifest.json` 的全部顶层绑定字段（`schema`、字符串 `candidateRunId`、`publicCommitSha`、`tag`、`updateType`、`minFloor`、`minFloorByAbi`、`policySha256` 和 `apks`），再加入 UTC `testedAt`（`YYYY-MM-DDTHH:MM:SSZ`）与 `checks`。`apks` 至少填已验收的 `arm64-v8a`，每个条目包含 `sha256`、`packageName`、`versionName`、整数 `versionCode`。另一 ABI 仍检查签名、身份和候选哈希。`L3_RELEASE_RECEIPT` 严禁出现台账状态值（如 `DEV_ONLY_PASS`、`INVALIDATED`、`NOT_RUN`），`checks` 的 20 项必须全部为 `{"status":"pass","count":N}`。
3. **提升**。同一私有流水线提交上再次手动触发，填相同 `tag`、`public_commit_sha` 及 `candidate_run_id`。维护者将签收放入受保护 `production-release` 环境的 `L3_RELEASE_RECEIPT` Secret。门禁重查 exact-commit CI、候选来源及 APK 字节、签收和三个线上强更源。完整 APK 上传至 GitHub 草稿，逐一核对 GitHub SHA-256 后公开。差分与 R2 独立降级，镜像只使用已验证的差分和完整包。

`checks` 必须恰好包含以下 20 项。每项只填 `{"status":"pass","count":1}` 这种结构，`count` 为实际验收的正整数次数。`release_install_migration` 包含覆盖安装后数据保留。设备、账号、截图、业务内容与原始日志留在本地。

**包类型证据不可互换**：

- `.dev` debug/profile 只用于开发期交互、布局、日志和缺陷定位，**不能**用于生成 `L3_RELEASE_RECEIPT`、满足 `checks` 或替代正式候选包验收。Debug 的 JIT、断言、插件行为、清单合并和签名配置均可能与 Release 不同，因而开发包通过不能证明 Release 通过。
- L3 的每项业务检查必须使用同一次 `release-manifest.json` 绑定的 `signed-candidate-<attempt>` 原件；至少对实际接受检查的 ABI 做覆盖安装并记录候选 `sha256`、`packageName`、`versionName`、`versionCode`。另一 ABI 仍按上节检查签名、身份和哈希。
- 任意会影响候选的业务/原生/依赖/清单改动都会使该候选和基于它的临时检查失效，必须重新生成候选并从受影响的真机项开始重跑。不能把旧候选上的 PASS 拼接到新 SHA 的签收。
- 消费开发包时，测试台账可记录 `DEV_ONLY_PASS`、`BLOCKED`、`NOT_RUN` 供排障，但这些状态都不计入 20 项正式签收状态。

当前 1.4.0 的分项进度、证据路径、开发包与非开发包边界及剩余阻塞项维护在 [`docs/release-acceptance-1.4.0.md`](release-acceptance-1.4.0.md)。发布前必须从该文件生成实际 `checks`，状态只能如实填写 `PASS`、`BLOCKED`、`NOT_RUN` 或 `INVALIDATED`。

```text
first_manual_login browser_comparison academic_sso schedule grades exams progress
campus_card service_hall second_classroom expired_session_concurrency cold_start warm_start
campus_network off_campus_network cellular vpn release_install_migration
mandatory_update mandatory_update_rollback
```

私有环境配置应将签名 Secrets 限定在 `release-candidate`，将签收、公开仓写 Token 及镜像凭据限定在 `production-release`，将独立策略写凭据限定在 `production-policy`。生产环境限制 `master` 并由维护者审批，`policy-check` 只读。自托管 runner 仅供受信任私有任务使用。签收的真实性由实际操作的维护者和环境审批确认，流水线校验签收与产物的绑定。

候选和提升还要求私有 `master` 上同一个流水线 SHA 的七个必需 CI job 成功。候选清单和签收都绑定 `updateType`、`minFloor`、`minFloorByAbi` 和 `policySha256`。`v1.4.0+2077` 使用 `regular`，沿用 v1.3.2 策略。`mandatory` 需要受保护环境中的 `MANDATORY_RELEASE_APPROVED_TAG` 精确匹配目标 tag，且私有策略必须指向该 tag 并提高阈值。

## 三、敏感信息同步前核查结论

对当前 `HEAD` 仓库已跟踪文件清单（`git ls-files`）核查结果：

- 未发现被跟踪的 `.jks`、`.keystore`、`.env*`、`keystore.properties` 或 `google-services.json`（均在 `.gitignore` 忽略列表中）；
- 本机 `.cloudflare/` 临时状态已补充加入 `.gitignore`；
- `workers/feedback/wrangler.toml` 与 `workers/telemetry/wrangler.toml` 包含 Cloudflare Workers 路由及 D1 resource ID，不含私钥或管理员 Token（Token 均通过 Cloudflare Secret / GitHub Secrets 管理）；
- 私有仓库早期历史中包含个人开发配置与迁移记录，**不得直接把完整私有 Git 历史 force-push 到公开仓**；同步到 `CampusHub-JXU/ZJXU-CampusHub` `main` 时应基于公开仓 `main` 生成干净的审核提交（squash / cherry-pick 业务提交），再以该提交的 `public_commit_sha` 触发私有发布流水线。
- 公开 CI 与候选/提升入口都会扫描提交树中的本机凭据路径、签收文件路径和常见密钥格式。私有策略提案、签收及候选产物留在私有侧，公开同步由维护者审查差异。
