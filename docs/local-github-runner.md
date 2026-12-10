# 本地 Runner

当前验证与发布工作流使用 GitHub 托管 Ubuntu runner。Windows 本机验证使用 `python tools/verify.py --profile full`，安装 Flutter、JDK 17、Android SDK、Gradle 和 Node 后可运行与云端相同的检查。详见 [CI 架构与迁移](ci-full-refactor.md)。

发布环境和候选证据按[双仓库发布架构](release-architecture.md)管理。旧 WSL 自托管 runner 的启动、代理和恢复配置可从本文件的 Git 历史查阅。
