# 双仓库发布与强更

公开仓 `CampusHub-JXU/ZJXU-CampusHub` 的 `main` 提供业务源码。私有仓 `FHfanshu/JXU-CampusHub` 的 `master` 承载发布编排。两仓的目标 SHA 都须先通过 [Verify Gate](ci-full-refactor.md)。主干 push 和手动 Verify 的完整结果均可复用，PR 快速检查不参与发布。以下发布入口均为手动执行。私有发布任务使用本机 `jxu-laptop-wsl`，离线时在 Windows 运行 `Start-ScheduledTask -TaskName 'JXU Actions Runner'` 并确认在线。

| 阶段 | 工作流 | 产物与权限 |
| --- | --- | --- |
| 候选构建 | `candidate-build.yml` | `verify_only` 默认为 `true`。实际构建生成两个未经签名的 Release APK、SHA-256 清单与 Dart 符号。构建 job 仅用只读权限。 |
| 正式签名 | `sign-candidate.yml` | `release-candidate` 环境，消费同一私有 SHA 的可信构建 attempt，匹配公开 SHA、tag 和每个 ABI 的输入摘要。对齐、签名、校验生产证书及 ORT R8，生成 schema 2 `release-manifest.json` 与 `signed-candidate-<attempt>`。 |
| 真机 L3 | 本地维护者 | 从签名产物安装原件。记录真实结果、次数、时间、包名、版本和 APK SHA-256。设备证据保存在本地。 |
| 正式提升 | `release-promote.yml` | `production-release` 环境，消费签名 run ID。重查证书、ORT、两个 SHA 的质量证据、候选 APK 清单及现行策略。核对 GitHub 草稿的资产 SHA-256 后公开，差分与 R2 镜像可降级。真机验收保留为发布记录，不再阻断 Promote。 |
| 强更 | `publish-update-policy.yml` | `policy-check` 用于 dry-run，`production-policy` 实施策略。提高阈值要有受保护的批准 tag 和成功的 mandatory promotion run ID。核对该 attempt 的策略授权清单、策略 digest、线上双 ABI 摘要与 R2 下载回读，然后将目标设为 latest。 |

真机验收仍建议从签名候选清单记录 `testedAt`、`checks` 和 APK SHA-256。它作为发布记录保存，不再作为 Promote 的云端阻断条件。普通版本建议覆盖 `first_manual_login`、`academic_sso`、`schedule` 和 `grades`。强更还要覆盖浏览器对照、考试、学业进度、校园卡、服务大厅、第二课堂、冷启动、热启动、校内、校外、蜂窝、VPN 和覆盖安装数据迁移，共 17 项。

维护者在启用前将签名凭据限于 `release-candidate`，公开仓和镜像写入凭据限于 `production-release`，策略写入、设 latest 权限与 `MANDATORY_RELEASE_APPROVED_TAG` 限于 `production-policy`。`policy-check` 无写权限。审批环境限制 `master` 并要求维护者批准。启用发布前核对私有仓和公开仓的工作流写权限及主干规则。公开仓同步配置以实际质量门禁与现网一致的策略文件为准。

正式提升生成的策略授权有效期和签名候选 artifact 均为 14 天。正式提升使用 `--latest=false` 暂存 mandatory 版本，独立策略任务把已验证并已公开的目标置为 latest。策略写入后须按维护窗口同步已经与 R2 一致的公开基线内容。旧单体工作流和历史候选不纳入新签验契约。
