# 刷题助手原生迁移 — Stage A 契约草案（历史快照）

> **现况（2026-11 更新）**：本文是 Stage A 时期的历史草稿，其中大量「未实现 / 未支持」表述**已过期**。
> 当前真实状态以 `docs/shuati-native-parity.md` 为准，简言之：
> - ZIP 备份读写、SQLite 数据库与迁移、备份导入幂等写入**均已实现**（本文 §2 的「明确不支持」清单大半已完成）；
> - 完整原生 UI 已实现且 `/shuati-practice` 入口**已切换**到原生页，`/shuati-native*` 过渡路由已移除；
> - 旧 WebView IndexedDB / localStorage **自动迁移已实现**（parity 文档 §17）：headless 同源 WebView 只读导出 →
>   幂等 merge 导入 + 会话写入 + 完成标记；`/shuati-legacy` 保留为手动兜底；
> - 仍未做：真机 / 模拟器端到端验收（含自动迁移真机验证）、PWA 资产与发行流水线的移除（阶段 4）。
>
> 以下为 Stage A 原文，保留仅供追溯；**不要据此判断当前能力**。

---

> 状态（Stage A 当时）：**未验收的本地草稿**（`Refs #61`，仅 Stage A 基础设施）。
> 本文诚实记录「当前真正支持的备份 schema」与「尚未做的事」，不是完成声明。
> 未创建数据库、未执行迁移、未改 UI、未改默认入口、未动 PWA/WebView/资产/发行流水线。

## 1. 证据来源（源代码，非猜测）

- 源仓库：`FHfanshu/shuatipwa`（公开），`main` @ `660a3fe6129c4e2bd7418f0eb08210991e475787`（2026-06-28）。
- `src/types/index.ts`：`QuestionType = single | multiple | judge | blank | short`；
  `ExportData`(version `1`)、`ExportDataV2`(version `2`)、`ExportDataV3`(version `3`)；
  V2 起可选 `aiExplanations` / `settings`，V3 起可选 `wrongQuestions`。
- `src/services/exportService.ts`：`exportAllData` 产出 `ExportDataV3` 的 JSON；
  `exportAllAsZip` 打 ZIP，且**只含单个条目 `backup.json`**（`zipSync({ 'backup.json': … })`）。
- `src/services/importService.ts` `importFullBackup`：`const version = data.version ?? 1`，
  只接受 `1 / 2 / 3`，否则抛「备份版本不支持」；随后读取
  `banks / questions / records / favorites / aiExplanations / wrongQuestions`，
  并把 `settings` 中 `key.startsWith('ai_')` 的条目过滤掉（不上传/不恢复 AI 凭据）。
- `src/db/index.ts`：IndexedDB `ShuaTiDB` 当前版本 6，含
  `banks / questions / records / favorites / aiExplanations / practiceSessions / settings / wrongQuestions`。
- `src/services/practiceSessionStore.ts`：顺序练习断点在 `practiceSessions` 表（**不在 V3 备份里**），
  localStorage 兜底尚未核实其确切 key。

## 2. 已核对并落地的备份契约（Stage A）

新增纯 Dart helper：`lib/features/shuati/shuati_backup_schema.dart`
（`ShuatiBackupSchema.inspectJson` / `inspect`）。它只读 JSON、**不落盘/不写库/不发网络**。

### 支持的输入

| schema | 判定 |
|---|---|
| `version: 1` | 支持（`banks / questions / records / favorites`） |
| `version: 2` | 支持（额外可选 `aiExplanations / settings`） |
| `version: 3` | 支持（额外可选 `wrongQuestions`） |
| 缺省 `version` | 按源码 `?? 1` **视为 V1** |
| 其他版本 / 非整数版本 | **fail closed**：`isSupported == false` + `errorMessage` |

> 与源码一致：`aiExplanations / settings / wrongQuestions` **按出现即统计**，
> 不因声明版本不同而拒绝（PWA 自身也是无条件读取）。

### 校验 / 统计（成功时）

- 计数：`bankCount / questionCount / recordCount / favoriteCount / aiExplanationCount /
  settingCount / ignoredAiSettingCount / wrongQuestionCount`。
- `questionCount` 为跨全部 bank 桶累加。
- `ignoredAiSettingCount`：key 以 `ai_` 开头、原 PWA 恢复时会丢弃的设置条数（隐私相关提示）。
- `issues`（非致命，逐条 `code` 可断言）：题库/题目缺 `id`、`id` 重复、
  题目 `bankId` 缺失或不在题库列表中、`type` 不在 5 种内、`answer` 缺失或为空、
  条目类型不是对象、题目列表不是数组。
- 题目 `bankId` 必须命中题库 ID；即使 `banks` 为空，题目仍报告为 orphan。
- 输入边界：JSON 文本最大 **10 MiB UTF-8**；`banks / records / favorites /
  aiExplanations / settings / wrongQuestions` 各数组最大 **100,000** 条；`questions`
  的所有题库桶合计最大 **100,000** 道题，题库桶数量也最多 **100,000**。
  超限整体 fail closed（计数归零且 issues 为空）。最多收集 **100** 条 issue；若发现
  第 101 条则整体 fail closed，避免返回被截断、看似完整的校验结果。`inspect` 对已解析对象
  按 JSON 编码后的 UTF-8 字节数执行相同大小限制。
- 致命（`errorMessage != null`）：JSON 非法、根节点非对象、版本不支持、
  顶层 `banks / questions / records / favorites / aiExplanations / settings / wrongQuestions`
  类型错误（数组/对象不符）或超过上述输入边界——一律 fail closed，计数归零。

### 明确**不**支持（诚实边界）

- **ZIP (`backup.zip`) 解包**：需要新增依赖（如 `archive`），本 Stage **未引入**。
  目前只能校验 `backup.json` 的 JSON 文本；ZIP 需用户/后续步骤先取出 `backup.json`。
- **IndexedDB / WebView 直接读取**：未实现，也未评估可行性。
- **`practiceSessions` / 断点续练还原**：V3 备份不含该数组，未处理。
- **数据库、迁移执行、事务写入、重复迁移幂等**：未实现。
- **AI 设置/凭据迁移**：未实现；`ai_` key 仅统计为「将被忽略」。
- **UI、默认入口切换、路由/快捷方式/深链改动**：未做。
- **删除 `ShuatiWebViewPage` / `ShuatiAssetService` / `assets/shuatipwa` / 同步脚本 /
  Release PWA 步骤**：未做，也不应在迁移验证前做。

## 3. 继承的不变量（Issue #61）

- 保留旧 `/shuati-practice` 路由、`shuati.open`、功能区磁贴、Android 快捷方式/深链与返回行为。
- 不删旧 WebView IndexedDB / localStorage / PWA 目录，不引导用户清应用数据。
- 普通题库与作答记录默认纯本地；AI 相关默认不迁移、不上传。
- 提交只走 Draft PR（`draft:true`），标 `Claude review pending`；不转 Ready、不合并、不发布。

## 4. 下一步（未开始）

- Stage B：Dart 领域模型（题型推断/答案判定/去重 hash/错题资格/抽题/统计）+ 本地持久化。
- Stage C：在确认备份契约后接入导入（含 ZIP，需先定依赖策略）、V1/V2/V3 → Dart 模型、
  事务写入与幂等、校验关联完整性后再允许替换；旧 WebView 只读导出评估。
- Stage D：功能对等验收后，才移除 PWA bundle / 同步脚本 / Release checkout，并同步
  `tools/check_release_workflow.py` 断言。

## 5. 本地验证（Stage A）

- `dart format`（新增文件）
- `flutter analyze`
- `flutter test test/features/shuati/shuati_backup_schema_test.dart`

具体命令与结果见提交说明 / PR 描述（本 Stage 未在设备上验收）。
