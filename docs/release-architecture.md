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

发布流水线通过 `workflow_dispatch`（传入经维护者审核合入公开仓 `main` 的 `public_commit_sha`）触发：

1. **校验 Secrets**：检查 `PUBLIC_REPO_TOKEN`、`RELEASE_KEYSTORE_BASE64`、`RELEASE_KEYSTORE_PASSWORD`、`RELEASE_KEY_PASSWORD` 均已注入。
2. **祖先核验**：调用 GitHub Compare API 校验 `public_commit_sha` 为 40 位小写 SHA 且确实是 `CampusHub-JXU/ZJXU-CampusHub@main` 的祖先提交，拒绝任意 fork/PR 提交访问构建凭据。
3. **检出与构建**：仅从 `CampusHub-JXU/ZJXU-CampusHub` 在 `${PUBLIC_COMMIT_SHA}` 检出业务源码构建；私有脚本工具由 `_pipeline/`（`FHfanshu/JXU-CampusHub`）提供。
4. **签名与门禁验证**：使用私有密钥签名分 ABI APK（`arm64-v8a` / `armeabi-v7a`），校验签名证书 SHA-256（`751c630b940bc6f4657e8d03ed412c390c9e117661ecee469fa19005c13c1980`）及 ONNX Runtime JNI / `.ort` 模型门禁。
5. **差分生成与校验（失败域与完整包隔离）**：下载 HDiffPatch v5.1.3 官方 Linux 包并先做固定 SHA-256 校验（workflow env `HDIFFPATCH_SHA256`）；按 semver 取与目标同主版本的**最新 3 个**正式版本、逐 ABI 下载官方 APK（缺失显式 `::warning::`，不静默跳过），执行 `tools/apk_delta/generate_deltas.py --max-bases 3` 生成 `.hdiff` 与 `delta-manifest.json`，用 `hpatchz` + SHA-256 逐字节校验还原产物，且仅保留小于目标 APK 70% 的补丁。
6. **精确打标与分发（完整包优先发布）**：在公开仓精确对 `${PUBLIC_COMMIT_SHA}` 创建/校验 Release Tag `vX.Y.Z`，**先**上传并发布完整 APK（完整包不等待、也不受差分结果影响）；随后差分步骤以 `continue-on-error` 独立生成并上传 `.hdiff` / `delta-manifest.json`，再逐资产回下载比对 SHA-256。二者随后按 best-effort 镜像至 R2 并清理超出保留数量的旧版本对象。

## 三、敏感信息同步前核查结论

对当前 `HEAD` 仓库已跟踪文件清单（`git ls-files`）核查结果：

- 未发现被跟踪的 `.jks`、`.keystore`、`.env*`、`keystore.properties` 或 `google-services.json`（均在 `.gitignore` 忽略列表中）；
- 本机 `.cloudflare/` 临时状态已补充加入 `.gitignore`；
- `workers/feedback/wrangler.toml` 与 `workers/telemetry/wrangler.toml` 包含 Cloudflare Workers 路由及 D1 resource ID，不含私钥或管理员 Token（Token 均通过 Cloudflare Secret / GitHub Secrets 管理）；
- 私有仓库早期历史中包含个人开发配置与迁移记录，**不得直接把完整私有 Git 历史 force-push 到公开仓**；同步到 `CampusHub-JXU/ZJXU-CampusHub` `main` 时应基于公开仓 `main` 生成干净的审核提交（squash / cherry-pick 业务提交），再以该提交的 `public_commit_sha` 触发私有发布流水线。
