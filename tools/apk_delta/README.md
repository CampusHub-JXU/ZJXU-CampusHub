# APK 差分更新工具（#37）

- `benchmark.py`：对同 ABI 官方签名 APK 使用固定版本 HDiffPatch（`v5.1.3` `hdiffz -c-zstd` / `hpatchz`）生成差分、还原并校验目标 SHA-256，输出实测 JSON。实测数据见 `docs/apk-delta-benchmark.md`。
- `generate_deltas.py`：发布流水线在签名完成后调用本脚本，为最近历史正式版本（同 ABI）生成 `.hdiff` 补丁、逐字节还原验证目标 SHA-256、按 `< 70%` 门槛过滤并产出 `delta-manifest.json`。

## 用法

```sh
python tools/apk_delta/benchmark.py --target latest-arm64-v8a.apk --base old1-arm64-v8a.apk old2-arm64-v8a.apk
python tools/apk_delta/generate_deltas.py --target-tag v1.2.2 --target-dir build/release-apks --bases-dir build/base-apks --output-dir build/deltas
```
