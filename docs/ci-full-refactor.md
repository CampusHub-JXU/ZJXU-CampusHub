# CampusHub CI 架构决策与迁移

基线为私有 `master` 的 `de9afe00d87835085613b80d9c2f479721fc3bae`。Neon 审计的 `1f480af9` 属于并行的 Phase 1。私有基线实际已有五个 Flutter 分片、独立 Android job 和私有发布 YAML。公开仓的旧 CI 与私有拓扑不同。以当前代码、真实 Actions 记录和已生效规则为准。

## 验证入口

`python tools/verify.py --profile fast|affected|network-fault|full`。本地须安装 Python 3.10+、固定 Flutter SDK、JDK 17、Android SDK、Gradle 9.5.0 和 Node。YAML 解析依赖 `python -m pip install -r tools/ci/requirements.txt`。全量包含静态与契约检查、OCR 插件分析、Flutter、Android JVM、三套 Kotlin host、两套 Worker、网络重点回归及 Debug APK 的精简 OCR 打包检查。每次手动 Full 都验 APK，以覆盖快进、合并及 squash SHA 并统一两个仓的证据契约。`apk-smoke` 也可单独运行。完整报告输出到 `build/verification/`。

默认测试目录包含通知中心两条真实几何断言。预览渲染器从 `tools/previews/` 显式运行。Flutter 机器事件与 Android JUnit XML 提供用例数。`PASS` 表示实际执行通过；`FAIL` 表示执行失败、退出异常或必选套件不完整；`SKIP` 表示明确跳过；`NOT_RUN` 表示未得到执行证据。Full 要求每个必选套件 `PASS`，Flutter 和 Android 计数不得有失败、跳过或开始后无结论的用例。其余套件记录命令级结论。真机业务与候选签收保有独立证据。

Phase 1 可移植统一入口和预览迁移，工作流会发现 `test/core/network`、`test/core/auth`、成绩、考试和课表测试目录。网络 profile 额外执行原生 network 包的 JVM 测试。`AuthFileLock` 的抢占创建、写 token 与回读确认，以及 `AtomicJsonFile` 的 flush 后 rename 是需要守住的接口边界。Windows 的 sharing violation 与 delete-pending 需要带上下文区分真实权限错误和限时瞬态重试，且须验证锁所有权和旧文件内容。这里保留这些生产代码及 Phase 1 的故障注入测试，由网络会话负责补齐。校园裸 Dio 守卫先产生定位诊断，当前文件级启发式会命中共享或外部路由代码。

## SHA 和 GitHub 检查归属

- `ci.yml` 保留路径以复用 GitHub 默认分支已注册的手动 workflow ID。原 push、PR、可选 Android JVM 路径已移除。分支开发、Draft、Ready 及后续同步均无全量触发。若选中的 ref 已移动，首个 job 拒绝与 `expected_sha` 不一致的事件。任意历史提交需要独立、受控的 ref，并且该 ref 的 tree 包含新版工作流；发布门禁只接受各仓目标主干上的手动运行。
- 使用唯一的 `Verify Gate` 检查名，来源为 `github-actions`。选中分支触发时，`GITHUB_SHA`、工作流运行和证据均须一致。输入 SHA 只作断言。直接 checkout 另一提交会改变测试内容，Check Run 仍属于触发提交。采用 Actions 原生检查，权限为 `contents: read`。
- PR 历史 run `48451966801` 的 REST `head_sha` 和 `Flutter Analyze And Test` Check Run 挂在 `86c1b7f7`；GitHub 文档定义 `pull_request` 的 `GITHUB_SHA` 为临时合并 ref 的提交。最终私有主干 merge run `48452247702` 属于 `de9afe00`。要求基线最新只能约束 PR HEAD；squash、merge commit 或 merge queue 合成的新 SHA 需要独立证据。此分支不启用 merge queue。启用前须接入 `merge_group` 并验证 queue SHA，或保证部署前重新手动验证最终主干 SHA。
- 发布侧从 GitHub API 核对来源仓、主干、工作流路径、事件类型、精确 SHA、最新 run、当前 attempt 和唯一成功的 `Verify Gate`。随后下载该 attempt 的聚合证据，重新检查必选套件及真实计数。部分 job 重跑会缺少同 attempt 证据，操作上应重新手动 dispatch 整轮。Fast、本地脏树、旧 workflow、缺件、伪造 SHA 或跳过都不能作为候选依据。

参考 [GitHub Actions 事件](https://docs.github.com/actions/using-workflows/events-that-trigger-workflows#workflow_dispatch) · [必选检查与合并提交](https://docs.github.com/pull-requests/collaborating-with-pull-requests/collaborating-on-repositories-with-code-quality-features/troubleshooting-required-status-checks)。

## 迁移顺序

1. 从私有审计分支复核及演练。上线前由维护者同步公开仓验证工作流和 `tools/` 依赖，避免复制私有审批/签名工作流，确认该仓注册的 `ci.yml`。私有仓的构建、签名、发布及强更定义随已审核提交进入默认分支后才可手动执行。
2. 两仓当前查询都未返回生效的 required checks。由维护者先在可丢弃分支测试 `Verify Gate` 的 GitHub Actions 来源，再在各自目标分支要求该检查和 up-to-date，并评估规则的 bypass 列表及工作流变更审查。当前代码中的发布门禁已闭合，实际合并门禁以 Ruleset 部署后的观测为准。
3. `gh workflow run ci.yml --ref <branch> -f expected_sha=<40位SHA>`。Ready PR 复用其当前 HEAD 上的手动检查。合并后仅在准备发版时对实际公开 `main` / 私有 `master` SHA 各手动验证一次。手动 API 返回接受后用运行详情和 Check Runs API 核对 SHA、`Verify Gate` 和 attempt artifact。
4. 迁移期间暂停新候选。旧签名产物来源于被废弃的工作流，没有本次阶段身份。上线后从新入口重新构建并重新签收。按[发布架构](release-architecture.md)配置受保护环境与审批。回退时恢复最近一个已审计的整套工作流和工具版本并暂停发布，已有规则及证据契约随切换一起核对。
