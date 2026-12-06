# APK 差分更新基准（#37）

第一阶段仅离线验证，不修改应用内更新状态机、生产分发或发布流水线。

## 运行

从 [HDiffPatch](https://github.com/sisong/HDiffPatch) 获取同一固定版本的 hdiffz / hpatchz（包含 zstd 支持），核对来源和校验值，放入 PATH。使用 Python 3，无需额外 Python 包。

从官方 Release 下载目标 APK 和最近三个历史版本的**同 ABI 原始签名 APK**；先验证发布摘要、签名证书、包名、versionCode、ABI。不能使用解包后重新打包的 APK 或跨 ABI APK。分别对 arm64-v8a、armeabi-v7a 运行。

```sh
python tools/apk_delta/benchmark.py --target latest-arm64-v8a.apk --base old1-arm64-v8a.apk old2-arm64-v8a.apk old3-arm64-v8a.apk
```

支持 --hdiffz / --hpatchz 指定可执行文件、--max-ratio（默认 0.7）、--timeout（每条原生命令默认 300 秒）。输出 JSON，含原始与目标哈希、补丁哈希与大小、比例、生成及还原耗时、还原验证结果。退出码非零表示至少一组未验证成功。超过阈值仍报告实测数据；临时补丁和还原产物自动清理，不发布任何资产。

请记录工具版本、参数、机器配置和峰值 RSS（本脚本暂不采集 RSS）。正式客户端的原生库增加的包体也需计入成本。桌面端耗时不能替代 Android 真机测试。

## 后续接入设计

- 复用 `lib/core/update/update_source.dart` 和 `update_model.dart` 的 Release 资产模型；可选版本化差分清单，旧客户端不受影响。必须与可信目标 APK 的摘要、大小、版本及 ABI 绑定。仅接受现有可信主机与严格资产路径，不接受清单任意外链。
- 发布 CI 对最终签名 APK 生成补丁，验证还原后 SHA-256 与签名；仅保留小于目标 70% 的补丁。先上传并验证对象，再对外提供差分清单和镜像可用信号。任何差分失败均不阻断完整 APK 发布。
- 原生端读取 applicationInfo.sourceDir，存在 splitSourceDirs、源文件哈希不符、未知 ABI 时回退。固定 native decoder 版本/格式，使用后台线程、私有目录、磁盘与输出大小上限；不修改已安装文件。下载补丁前验证基线，下载后验证补丁摘要及大小，输出再验证目标摘要、大小和现有原生安装安全契约。安装仍由用户确认。
- 复用 `apk_update_controller.dart` 及既有原生更新管理器；补丁失败回退完整下载，用户取消不触发回退。进程重启和过期临时产物沿用既有世代/状态清理原则。
- 扩展 `tools/update_e2e`，覆盖成功、无补丁、损坏补丁、基线错误、错误 ABI、不可信路径、空间不足、取消、进程重启与完整回退。Release/profile 不得开放 debug 测试源；真机确认覆盖安装保留数据。

尚未运行真实 APK 基准；本阶段仅提交测量工具，不能据此宣称任何实际节省比例或客户端已经支持增量更新。
