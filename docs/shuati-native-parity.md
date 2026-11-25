# 刷题助手原生化 — 功能对照表与第一阶段契约（Issue #61）

> 状态：**第一阶段（领域 + 持久化 + 导入 / 备份）、第二阶段完整原生 UI（阶段 2b + `/shuati-practice` 入口切换）与第三阶段旧 WebView 数据自动迁移均已实现并有离线测试**。保留 `ShuatiWebViewPage` 作为 `/shuati-legacy` 旧版手动兜底入口，未改动 `assets/shuatipwa` 与发行流水线。**设备端到端验收（含自动迁移的真机验证）仍未做**。

## 0. 证据来源与方法

- 行为规格：`FHfanshu/shuatipwa` 源码（`src/types`、`src/domain/*`、`src/services/*`、
  `src/repositories/*`、`src/db/index.ts`、`src/pages/*`、`src/components/QuestionCard.tsx`）及其
  `tests/**`、`docs/{REGRESSION,TESTING,ARCHITECTURE}.md`。以**源代码**为准（README 里的 `fill` /
  `text` 旧别名在源码中**没有**映射，见 §2）。
- **差分测试**：`tools/shuati_golden/generate_golden.mjs` 用 Node（>= 22.18，原生剥离 TS 类型）
  直接加载 PWA 的 `questionParser.ts` / `questionFingerprint.ts` / `answerJudge.ts` /
  `wrongQuestion.ts`，以及 `importService.ts` 里的纯函数部分（`parseCSV` / `parseRows` /
  `parseTextQuestions` / `normalizeQuestion`），对 `test/fixtures/shuati/golden_corpus.json`
  里 200+ 条语料运行并记录输出到 `golden_expected.json`；`test/features/shuati/golden_parity_test.dart`
  把同一语料喂给 Dart 移植版并逐字段比对（含 SHA-256 去重 hash）。重新生成：
  `node tools/shuati_golden/generate_golden.mjs <shuatipwa 源码根目录>`。
- 状态记号：**完成** = 代码 + 测试；**阶段 2 UI** = 领域 / 数据 API 已备好，待 UI 接入（§16 的骨架只覆盖其中最基本的一小部分，逐行以 §16 为准）；
  **阶段 3 迁移** = 旧 WebView 数据自动迁移（本阶段只做备份导入这条路）；**范围外（AI）** =
  用户决定本阶段不做。

## 1. 页面与功能清单

PWA 路由（`HashRouter`）：`/` 首页、`/banks` 题库、`/import` 导入、`/settings` 设置，全屏
`/practice/:bankId/:mode` 与 `/wrong/:bankId`。

| PWA 功能 | 行为要点（源码） | 原生状态 |
|---|---|---|
| 首页统计 | 总体进度（按 (题库,题) 去重的已答数 / 总题数）、正确率（按**全部**有效作答记录，同题多次都计）、近 7 天每日正确率、「继续上次」卡（全局 `last` 会话） | 数据 API **完成**（`computeHomeStats` / `computeDailyAccuracy`、会话 `last`）；UI **阶段 2** |
| 题库列表 | 按更新时间倒序；搜索（名称包含，忽略大小写）；重命名；删除（级联）；卡片统计（错误作答次数、已答题数、进度%、正确率） | 仓库 / 统计 **完成**；UI **阶段 2** |
| 练习模式选择 | 顺序 / 随机 / 错题 / 收藏 / 模拟考试；题型过滤；考试题数选项 `[20,50,100]∩<总数 + 全部`；随机题数 `[10,20,50,100]∩<未做数 + 全部未做` + 自定义 | 选取 / 选项汇总 **完成**（`selectPracticeQuestions`、`summarizeForModes`、`clampCustomRandomCount`）；UI **阶段 2** |
| 练习页 | 题目卡、答题卡（总览，按 全部/选择/判断/填空简答 过滤）、上一题/下一题、进度、自动下一题、完成页（考试 / 随机抽题） | 会话 / 导航 / 统计 / 提交规则 **完成**；UI **阶段 2** |
| 错题本页 | 永久错题（最近答错在前）+ 搜索（题干/选项/答案/标签）+ 重做 + 错误次数 / 最近时间 | **完成**（`searchWrongQuestions`）；UI **阶段 2** |
| 导入页 | 选文件 / 拖拽；可选题库名；成功摘要（题数 / 跳过 / 冲突 / 同源更新）；失败分类提示 | 导入服务 + 类型化报告 **完成**；UI **阶段 2** |
| 设置页：备份导出 | 「下载全部数据为 ZIP」`刷题助手备份_YYYY-MM-DD.zip` | **完成**（`ShuatiBackupExporter.exportZip`）；UI / 文件保存 **阶段 2** |
| 设置页：恢复备份 | 接受 `.zip,.json`，确认后**覆盖全部数据** | 导入 **完成**（`BackupImportMode.replaceAll` 等价；默认改为幂等 `merge`）；UI **完成**；旧 WebView 自动读取 **完成**（阶段 3，见 §17） |
| 设置页：清空数据 | 两次确认后清空全部表 | **完成**（`BankRepository.clearAll`）；UI **阶段 2** |
| 设置页：主题 / 配色 | `theme` ∈ light/dark/system、`color_palette` ∈ 6 色（均在 **localStorage**，不在 IndexedDB） | **范围外**：原生沿用 CampusHub 主题（Issue 明确「禁止又做独立的 React 视觉子系统」） |
| 设置页：AI 配置 / 模型拉取 | endpoint / apiKey / model 存 IndexedDB `settings`（`ai_*`）与 localStorage | **复用 App 全局 AI 配置**（`LlmConfigController` / `/settings/ai`）；PWA `ai_*` 凭据仍**永不导入 / 保存**（§9.4） |
| AI 解析 / AI 提示 / AI 导题 | `aiService.ts`（OpenAI 兼容端点流式调用）、`aiExplanations` 缓存 | **完成（#117）**：`ShuatiAiService`（`shuati_ai_service.dart`）+ `CoreAiShuatiRunner`（非流式 `LlmClient`）；做题页 / 错题详情展示缓存解析、重新生成与「追问 AI」（全局 `AiChatSheet`）；导入页两步预览 + AI 补全缺答案。缓存行仍按不透明文本导出（§9.3） |
| 收藏 | 题卡星标；`toggleFavorite` | **完成**（`toggleFavorite`）；UI **阶段 2** |
| 选项解析浮层 | 已提交且立即展示答案时点选项显示 `optionExplanations[key]` | 数据 **完成**（导入 / 存储 / 导出）；UI **阶段 2** |
| PWA 更新提示 / 离线条 / 版本检查 | Service Worker 更新、`navigator.onLine` 提示、GitHub tags 版本检查 | **范围外**（原生 App 不需要） |

## 2. 题型与别名

`QuestionType = single | multiple | judge | blank | short`（`QuestionType` 枚举，`name` 即线上取值）。

- `isQuestionType` **严格区分大小写**，只认这 5 个值。README 提到的 `fill` / `text` 在源码里**没有**
  别名映射：导入时 `type` 不是规范取值就走 `inferQuestionType`
  （判断：答案恰为一个 `true`/`false`；有非空选项：多答案→多选、否则单选；题干含 `____` /
  `（␣␣）`〔两个空格〕/ `（）`→填空；其余→简答）。因此 `{"type":"fill","question":"简述…"}` 会变成
  **简答**。原生保持一致（黄金测试 `alias-fill` / `alias-text` 覆盖）。
- 判断题答案规范化只在 `type == judge`（显式或推断）时发生：`对|正确|√|T|true|是` → `true`，
  `错|不正确|错误|×|F|false|否` → `false`（不区分大小写）。**注意**：JSON 里
  `{"question":"…","answer":"对"}` 不写 `type` 时，推断发生在规范化**之前**，`对` 不是
  `true/false`，结果是**简答题**（PWA 现状，原生一致）。
- 展示：自评题型 = `blank` / `short`；`isChoice` = `single` / `multiple`。

## 3. 导入格式（`ShuatiImportService`）

扩展名取 `fileName.split('.').pop().toLowerCase()`；格式表：

| 扩展名 | 解析方式 | 可「同源覆盖更新」 | 原生 |
|---|---|---|---|
| `json` | 根为数组，或 `{name?, questions:[…]}`（`name` 当题库名）；元素字段：`id? type? question options? answer explanation? optionExplanations?|explanations? tags?`；`options` 为对象（键转大写）或数组（`"A. xxx"` / `"A、xxx"` / 无前缀按下标 A、B、C…）；`answer` 字符串或数组 | 否 | **完成** |
| `csv` | 自写解析（逗号、双引号、`""` 转义、`\n` 换行、**丢弃所有 `\r`**）→ `parseRows` | 否 | **完成** |
| `xlsx` | SheetJS 取**第一个工作表**，`sheet_to_json(header:1, blankrows:false)` → `parseRows` | 否 | **完成**（`SafeZipReader` + `xml`，见 §3.2） |
| `xls` | SheetJS 也读（BIFF 二进制） | 否 | **不支持**：无成熟纯 Dart 解析器；明确报错「请另存为 .xlsx」（`ShuatiImportFailureCode.legacyXls`） |
| `docx` | mammoth `extractRawText` → `parseTextToQuestions` | **是** | **完成**（§3.2） |
| `txt` / `md` | `parseTextToQuestions`；**一道都没解析出来时**回退 `parseTextQuestions`（旧解析） | **是** | **完成** |

### 3.1 表格行规则（CSV 与 Excel 共用，`parseRows`）

- 丢弃全空行；**表头判定**：首行任一单元格（小写）含 `question|题目|题干|answer|答案`。
- 有表头：题干列取含 `question|题目|题干` 的第一列（缺省第 0 列）；答案列含 `answer|答案`；
  解析列含 `explanation|解析|解释|分析`；题型列 `^type$|题型`；选项列为表头恰为 `A` 或 `选项A`；
  选项解析列 `A解析` / `选项A解析` / `解析A` / `option A explanation` / `explanation A`…
- **无表头**：约定 `题干, 选项A, 选项B…, 答案, 解析`——**答案 / 解析取最后两列**
  （`cols.length-2` / `cols.length-1`），选项取第 2 列起到答案列之前。因此无表头文件缺解析列时
  会把最后一个选项当成答案（PWA 现状，原生一致）。
- 少于 2 列的行跳过；`type` 列不是规范取值则推断。
- 答案文本 `parseAnswerText(raw, hasOptions)`：去前缀 `答案：`/`正确答案：`/`answer:`/`答：`与尾部标点；
  判断字面量 → `true/false`；有选项 → 去掉 `、，, 空白` 后**逐字母**拆分并大写
  （`A,C`/`AC`/`A C` 等价；`Apple` 会被拆成 `A,P,P,L,E`）；无选项 → 整体作为答案。

### 3.2 xlsx / docx 的原生实现与差异

- 只用 `archive`（CRC 与编码器）+ `xml`；**读取 ZIP 用自己的中央目录解析**（`SafeZipReader`），
  每个条目流式 inflate、**超过上限立即中止**（单部件 40 MiB；备份 `backup.json` 10 MiB），
  校验 CRC-32，拒绝加密 / Zip64 / 非 stored+deflate，不信任头部声明的大小（zip 炸弹测试覆盖）。
- xlsx：共享字符串（跳过 `rPh` 注音）/ 内联字符串 / 公式字符串 / 数值（整数值不带 `.0`，与 JS `String(3)`
  一致）/ 布尔（`true`/`false`）；错误单元格视为空；列位置取 `r` 属性并按 `<dimension>` 起始列折算；
  行尾空洞不补（与 SheetJS 数组长度一致）；命名空间前缀 XML（`x:worksheet`）可读。
  **未做**：日期格式化（SheetJS 在 `raw` 模式下同样给序列号，所以一致）、合并单元格展开（SheetJS 也不展开）。
- docx：段落文本 + `\n\n`，`w:tab` → `\t`，**`w:br` 软换行不输出**（mammoth 纯文本转换就是丢弃它，
  所以「Shift+Enter 换行」的题干与选项会被连在一起；这一点依据 mammoth `extractRawText` 的实现，本仓库**没有**对真库做差分，
  见 §11.2），表格单元格内段落同样输出，
  删除痕迹（`w:delText`）与域代码不输出，`mc:Fallback` 跳过。

### 3.3 文本解析（`parseTextToQuestions`，`.docx/.txt/.md`）

- 按行 `trim`、丢空行；章节标题行（`一、` 单独成行）跳过；以 `^(第?\d+(.、．)）|题))` 识别新题；
  首行可含 Tab（`题干\t答案：B`）；行内选项（`A、甲 B、乙`）、行内答案 / 解析、
  `X解析：` / `解析X：` 选项解析、`答案`/`正确答案`/`(正确)答案`/`answer`/`答`＋冒号；
  判断 / 多选 / 连续字母（`ABCD`）答案；题干空括号 `（ ）`→`____`，`_{3,}`→`____`，HTML 实体
  `&quot; &amp; &lt; &gt;` 解码；**题干 < 4 个 UTF-16 码元或没有答案的题被丢弃**。
- 题型：判断（答案 `true/false`）→ 有选项（多答案多选，否则单选）→ 含 `____`/`（）` 填空 → 简答。

## 4. 去重规则（与 PWA 一致，含「怪点」）

- 指纹：`contentHash = SHA-256(type \n normalize(题干) \n 选项按 key 排序后 "K:normalize(值)" 以 | 连接)`，
  `answerHash = SHA-256(答案排序后以逗号连接，不 trim 不转小写)`；`normalize` = `trim` →
  `\s+`→单空格 → `，。；：`→`,.;:`。`jsTrim` / `\s` 字符集与 JS 逐码点一致（测试遍历整个 BMP），
  选项 key 排序用 ICU `localeCompare` 的近似（§11）。
- 批内：`contentHash` 已出现 → `answerHash` 相同则**跳过**，不同则**冲突仍导入**；注意 `seen` 只记录
  每个 hash 的**第一条**，所以「第 3、4 条与第 1 条答案不同」会各记一次冲突。
- 跨题库：仅**新建题库**时做；库内任一题 `contentHash` 相同 → 取主键最小的那一题比 `answerHash`，
  相同跳过、不同记冲突仍导入。**同源覆盖更新时不做跨库去重**（否则会因全部命中而更新为空）。
- 同源覆盖更新（docx/txt/md，按 `sourceFileName` 匹配）：新题按 `contentHash` 匹配旧题 →
  命中则**复用旧 id 覆盖内容**（作答记录 / 收藏 / 错题保留），未命中追加，旧题不在新文件里则删除并
  级联清理；清掉该题库的练习会话；`questionCount` 重算。
- 有意改动：① 全部是重复题时 PWA 会建一个**空题库**，原生不建并给 `allDuplicates` 提示；
  ② 题目 `id` 全库唯一——PWA 遇到冲突会让整次导入失败，原生**重新生成 id**并在报告里提示。

## 5. 练习模式

| 模式 | 题单 | 洗牌 | 恢复 | 备注 |
|---|---|---|---|---|
| sequential | 题库内全部题，**题库顺序** | 否 | 记录恢复 + 起始位置=第一道未处理题 | 见 §12 顺序差异 |
| random | 全部题；带 `randomCount` 时**只从未做题**里抽 N | 是 | 同上；`?resume=1` **不**续练（总是重建完整题单） | 全量随机只在未答题之间前后跳；抽题模式线性移动，答完出现「结束」 |
| wrong | 永久错题条目（最近答错在前），再按题型过滤、限本题库 | 否 | 只恢复 `results`，**不恢复** `questionStates`（允许重做） | 重做丢弃 `recordId` |
| favorite | 收藏先后顺序 | 否 | 同顺序 | |
| exam | 全部题（可按题型过滤），洗牌后取前 `examCount` | 是 | **不恢复历史**、**不保存会话** | 填空/简答直接判分（不自评），不自动前进 |

「未做」= 该题**最新**一条记录状态为 correct/wrong（`unanswered` 不算做过）；最新记录取
`timestamp` 大者，同时间戳取 `id` 大者。起始位置是第一道 `results[i]` 不存在的题（`unanswered`
的最新记录在 PWA 里因 JS 真值语义**仍算已处理**，原生保持）；全部处理过则停在最后一题。

## 6. 判分与作答流程

- `checkAnswer`：两边各自 `trim` + 小写 + 丢空串 + 排序后逐项相等；用户答案规范化后为空 → `unanswered`；
  题库答案为空而用户有答案 → `wrong`（不抛）。多选**无序**，大小写不敏感，填空同样（`Hello` = `hello`）。
- 提交（`submitAnswer`）：已提交 / 题目不可作答（无答案，或选择题无非空选项）/ 答案为空 → 无事发生；
  填空与简答取 `blankInput.trim()`；**立即展示答案的模式**（非考试）下填空/简答只进入「待自评」
  （`submitted=true, status=unanswered`，**不存记录**），用户点「对/错」后才存（可重复自评，更新同一条）；
  考试模式则像选择题一样直接判分并存。
- 自动下一题：仅当「保存记录成功」且结果为 correct 且立即展示答案时，延迟 **650 ms**；回看已答题
  （状态由记录恢复）不会触发；考试模式从不自动前进。
- 重做（错题本）：清空作答，`recordId=null`，下次作答**新增**记录而不是覆盖。
- 记录保存（`ShuatiStore.savePracticeAnswer`）：`recordId` 命中则就地更新，否则新增；答错同时累加
  永久错题本。**原生把这两步放进一个事务**（PWA 是两次独立写，可能半成功）。

## 7. 会话与断点续练

- `practiceSessions`：`id = ${bankId}:${mode}:${typeFilter|all}`（scoped）与全局 `last`，各存
  `currentIndex / questionIds / updatedAt`；保存时两行同事务；考试模式不保存。读取 scoped 无结果且
  无题型过滤时回退旧版 `${bankId}:${mode}`。
- `?resume=1`：优先 scoped，其次「`last` 且 bank/mode/typeFilter 三者都相同」；按保存的 `questionIds`
  顺序取回仍存在的题，位置钳在 `[0, len-1]`；题全没了则回退正常加载。
- **localStorage 兜底**：`practice-progress-${bankId}-sequential` = `{currentIndex, results}`，
  仅顺序模式；`results` 只保留非负整数键且值为 correct/wrong，`currentIndex` 取整 ≥ 0；
  原生**不再写**；`parseSavedProgress` 已在阶段 3 迁移中用于读取旧 key（§17）。
- **PWA V3 备份不含 `practiceSessions`**，所以备份路径迁移不会还原断点（只能按记录推断「第一道未答」）。

## 8. 错题、收藏、统计

- **永久错题本**（真正使用的）：每次保存一条 `wrong` 记录就 upsert `(bankId, questionId)`：
  新建 `wrongCount=1, firstWrongAt=lastWrongAt=ts`；已有则 `lastWrongAt=ts, wrongCount=max(1,旧)+1,
  lastRecordId=本次`（传空则清空）。**之后答对不会移除**（`removeWrongQuestion` 只在显式调用时才删，
  PWA UI 里没有入口）。原生沿用，并保留 `getCurrentWrongQuestionIds`（按最新有效作答派生，PWA 仅单测在用）
  供迁移校验。
- 错题列表排序：`lastWrongAt` 倒序，同时间 `id` 倒序；搜索：题干 / 答案 / 标签 / 选项值，空白折叠、忽略大小写。
- 收藏：`(bankId, questionId)` 唯一，`toggle`；收藏练习按收藏先后。
- 练习页统计（`computeStats`）：只算下标在题单内且 correct/wrong 的结果，`accuracy=round(正确/已答*100)`，
  `isFinished = 已答 >= 题数`。首页 / 题库页统计口径见 §1 表（三者口径不同是 PWA 既有行为）。

## 9. 导出与备份

### 9.1 `ExportDataV3`（`ShuatiBackupExporter`）

```jsonc
{ "version": 3, "exportedAt": 1700000000000,
  "banks": [{id,name,description?,createdAt,updatedAt,questionCount,sourceFileName?,sourceFileExt?}],
  "questions": { "<bankId>": [{id,bankId,type,question,options?,answer,explanation?,optionExplanations?,tags?,contentHash?,answerHash?}] },
  "records": [{id?,bankId,questionId,userAnswer,status,timestamp}],
  "favorites": [{id?,bankId,questionId,timestamp}],
  "aiExplanations": [...],   // 为空则省略
  "settings": [...],         // 为空则省略；AI / 凭据类 key 永不导出
  "wrongQuestions": [...] }  // 为空则省略
```

ZIP = 仅含 `backup.json` 的 deflate(9) 压缩包。V1 无 `aiExplanations/settings/wrongQuestions`，V2 加前两者，V3 加
`wrongQuestions`；PWA 读取时**无论声明版本都按出现读取**（缺省 `version` 视为 1），原生同。
**不含** `practiceSessions`。原生导出的文件可被旧 PWA「恢复备份」读取（往返测试用 Stage-A 检查器验证
无 issue），也可被 `ShuatiBackupImporter` 再次导入。

### 9.2 备份导入（`ShuatiBackupImporter`）

1. 读入：文件 > 64 MiB 拒；ZIP 以魔数 `PK` 识别（PWA 看文件名）；只读顶层 `backup.json`（缺失 →
   `missingBackupJson`），解压上限 10 MiB；裸 JSON 同上限。
2. `ShuatiBackupSchema.inspectJson`（Stage A）**fail closed**：非法 JSON / 根非对象 / 版本不是 1·2·3 /
   集合类型错 / 单集合 > 10 万条 / issue 过多 → 整体拒绝，库不变。
3. 后台 isolate 清洗：非法条目丢弃并计数；缺 `bankId` 用桶 key 补；`type` 非法按推断补；缺 hash 补算
   （自带 hash 原样保留）；**AI / 凭据类设置丢弃并计数**。
4. 单事务写入（`BackupImportMode.merge` 默认 / `replaceAll`）；提交前跑完整性检查（外键、题数、
   `lastRecordId` 引用），失败整体回滚。

**判重键（幂等）**

| 集合 | merge 时的身份 | 命中时 |
|---|---|---|
| 题库 | `id` | 保留本地元数据，不改名 / 不改 `updatedAt` |
| 题目 | `(bankId, id)`；同 id 属于**另一题库** → 换新 id 并重映射其全部引用 | 保留本地版本，计 `duplicate` |
| 作答记录 | `(bank, question, timestamp, status, userAnswer)`，**与 PWA 自增 id 无关**；备份 id 空闲则沿用，否则重新编号 | 计 `duplicate`，`lastRecordId` 映射到已有行 |
| 收藏 | `(bank, question)` | 跳过 |
| 永久错题 | `(bank, question)` | 合并：更早的首次、更晚的最近一次、更大的次数；无变化记 `duplicate` |
| AI 解析 | `(bank, question, createdAt, explanation)`；缺 `bankId`（v4 前旧行）按题回填 | 跳过 |
| 设置 | `key`（本地优先） | 跳过 |

孤儿（引用不存在的题库 / 题）丢弃并计 `orphan`；`question_count` 以实际题数为准（备份里的值可能过期）。
`replaceAll` 在**同一事务内**先清空再写，失败时旧数据完好。

### 9.3 AI 解析行

`aiExplanations` 是模型生成的**文本缓存**（不含端点 / 密钥），可以无损地作为不透明行保存
（`ai_explanations` 表）并回导出，以便与 PWA 往返。

**#117 起原生可生成 / 读取**：`ShuatiAiService.getOrGenerateExplanation` 先查缓存（`getCached` 取同题最新行），
未命中或「重新生成」（`forceRefresh`）时调 LLM 写入 `upsertForQuestion`——同一 `question_id` 只保留最新一行；
有 `optionExplanations` 时整段存 JSON，纯文本旧行向后兼容（`AiExplanation.fromStorage`）。

### 9.4 AI 凭据与设置

**#117 起 AI 凭据走 App 全局 `LlmConfigController` / `LlmConfigRepository`（secure storage + `settings`/配置仓库），
不再写入刷题 `settings` 表**；下文 PWA `ai_*` 的拒入 / 拒出规则保持不变。

`ShuatiBackupSchema.isAiOrSecretSettingKey`：`ai_` / `ai-` / `ai.` 前缀（不区分大小写），或含
`apikey` / `api_key` / `api-key` / `secret` / `token` / `password` 的 key——**比 PWA 更严**（PWA 只丢 `ai_` 前缀）。
备份导入丢弃并计数；`SettingsRepository.set` 直接抛 `ArgumentError`；导出再过滤一遍。测试在多版本 × 多模式
导入后扫描全部文本列，确认凭据字符串不存在。AI 设置未经用户确认**不会**静默转用。

## 10. 存储：IndexedDB `ShuaTiDB` v6 → SQLite（`shuati.db`，`PRAGMA user_version = 1`）

> 注意：v6 是**上游源码**的版本；随 App 打包的 PWA 产物（v0.2.5）schema 只到 **v5**，没有 `wrongQuestions`
> 表（见 §17.1）。下表按上游 v6 记录以便对照，迁移按运行时实际枚举到的 store 读取。

| PWA 表（索引） | SQLite 表 | 说明 |
|---|---|---|
| `banks` (`id, name, createdAt, updatedAt, sourceFileName`) | `banks` | `updated_at`、`source_file_name` 索引 |
| `questions` (`id, bankId, type, contentHash, [bankId+contentHash]`) | `questions` | `options/answer/optionExplanations/tags` 存 JSON 文本；新增 `sort_order`；索引 `(bank_id,sort_order)`、`content_hash`、`(bank_id,content_hash)`、`(bank_id,type)`；`type` CHECK |
| `records` (`++id, bankId, questionId, status, timestamp, [bankId+questionId]`) | `records` | 自增 id；索引 `(bank_id,question_id)`、`question_id`、`timestamp`；`status` CHECK |
| `favorites` (`++id, …, [bankId+questionId]`) | `favorites` | `UNIQUE(bank_id,question_id)` |
| `wrongQuestions` (`++id, …, [bankId+questionId]`) | `wrong_questions` | `UNIQUE(bank_id,question_id)`；`last_record_id` 外键 `ON DELETE SET NULL` |
| `practiceSessions` (`id, bankId, mode, updatedAt`) | `practice_sessions` | `id` 保持 PWA 取值；`mode` CHECK |
| `settings` (`key, updatedAt`) | `settings` | `value_json`；拒绝 AI / 凭据 key |
| `aiExplanations` (`++id, bankId, questionId, createdAt, [bankId+questionId]`) | `ai_explanations` | 不透明缓存行 |

- 外键 `PRAGMA foreign_keys=ON`：题库→题目→记录 / 收藏 / 错题 / AI 解析 **级联删除**，不再靠应用层逐表删除。
- 迁移：`ShuatiSchema.migrations`（目标版本 → 迁移函数，当前为空，v1 由 `create` 直接建出）；缺某一级
  迁移 → 抛异常（升级事务回滚、旧库不动）；**降级拒绝，绝不删库**（测试覆盖）。
- **PWA 的 Dexie v1–v6 升级回填**（contentHash 回填、aiExplanations.bankId 回填、wrongQuestions 由 records
  回填）不需要重做：原生从备份导入时，缺 hash 补算、缺 bankId 回填；`wrongQuestions` 缺失（V1/V2 备份）时
  **不会**自动由 records 推导（PWA 的 v6 升级会）——见 §11。
- 题目顺序：`questions.sort_order` = 导入 / 备份数组顺序（§12）。

### 依赖与理由

| 依赖 | 版本（`pubspec.lock`） | 用途 / 为什么 |
|---|---|---|
| `sqflite` | 2.4.4+2 | Android 原生 SQLite，事务 / 批量 / 索引 / `user_version` 迁移；Flutter 官方生态最成熟，仓库已有 `path_provider` 定位文档目录 |
| `path` | 1.9.1 | 拼接 `shuati.db` 路径（原为传递依赖） |
| `archive` | 4.5.2 | 仅用 `ZipEncoder`（导出 ZIP）与 CRC-32；读取用自写 `SafeZipReader` 以便限流 / 防炸弹。原为传递依赖（4.3.0），`pub add` 解析到 4.5.2 |
| `xml` | 7.1.0 | xlsx / docx 的 XML 部件（不解析 DTD / 外部实体）。原为传递依赖 |
| `crypto` | 3.0.7 | SHA-256（与 PWA `crypto.subtle` 同输出）。原为传递依赖 |
| `uuid` | 4.6.0 | 题目 / 题库 id（v4）。原为传递依赖 |
| `sqflite_common_ffi` (dev) | 2.4.4（sqlite3 3.7.1） | 测试用内存 SQLite；不进 App 包 |

均为 pub.dev 当前稳定版，与 Flutter 3.47 / Dart 3.13 兼容（`flutter pub get`、`flutter analyze`、`flutter test` 与
`flutter build apk --debug` 已通过）。`pubspec.yaml` 沿用仓库的 `^` 约束，**实际版本由 `pubspec.lock` 钉死**。
`sqflite_common_ffi` 的 `sqlite3` 3.x 在测试时通过 native assets 获取原生库——CI 需要能联网拉取（本机 Windows 已验证；
Linux CI **未验证**）。

## 11. 未能 1:1 复刻 / 有意偏差（诚实清单）

1. **`.xls`（BIFF）不支持**：明确报错。
2. **xlsx / docx 无 SheetJS / mammoth 的黄金样本**：本机没有它们的 `node_modules`，所以 xlsx / docx 读取器
   只用**合成 OOXML** 测试（按两个库的文档化语义实现），没有对真实 Excel / Word 产出文件做差分。真实教师题库 docx
   的兼容性（样式、文本框、域代码、修订痕迹）**需要用真实文件验收**。
3. **`localeCompare`**：选项 key 排序用 ASCII 友好的近似（数字 < 字母，忽略大小写，同字母小写在前），与 ICU 对
   `A–Z / a–z / 0–9 / true / false` 一致（黄金样本含 `a,B,true,1,Z,z`）；含罕见标点 / 非 ASCII 的 key 顺序可能不同。
4. **JSON 坏元素**：PWA 非对象 / 缺题干直接 `TypeError` 让整个导入失败；原生逐条拒绝并计入报告。`answer` 缺失
   PWA 会存成字面量 `"undefined"`，原生存空答案（计入 `withoutAnswer`）。数字 / 布尔标量按 JS `String()` 转字符串，
   对象 / 数组标量元素丢弃。
5. **无答案的题仍导入**（PWA 同样）：练习页无法作答（`Question.isPracticeReady == false`），报告里计数并告警。
6. **编码**：PWA 只有 UTF-8；原生额外支持 UTF-16 BOM 与 GBK 兜底（Excel 另存 CSV 的常见情形），并在报告里标记。
7. **V1/V2 备份没有 `wrongQuestions`**：PWA v6 升级会由 records 回填；文件备份导入路径**原生不推导**（导入只写备份里有的）。
   **但旧 WebView 自动迁移会推导**（见 §17）：随 App 打包的 PWA 产物（v0.2.5）的 IndexedDB schema 只到 v5、
   **没有 `wrongQuestions` 表**，其「错题本」页本身就是由记录实时推导的，所以迁移按「每题最新有效作答为 wrong」
   生成永久错题条目，与用户最后在旧版里看到的错题本一致。
8. **题目 id 全库唯一**：见 §4；备份中同 id 属于不同题库时换新 id 并重映射。
9. **全部重复不建空题库**：见 §4。
10. **`Isolate.run` 而非 `runIsolated`**：任务书里提到的 `lib/core/async/run_isolated.dart` 是「异常隔离」，
    不是 isolate 工具；解码 / 解析 / SHA-256 / 备份清洗 / JSON 编码用 `Isolate.run` 放后台。
11. **物理设备未验证**：sqflite 的 Android 原生路径、isolate 在低端机上的耗时、xlsx / docx 真文件均未在设备上验证；
    性能数据只来自 Windows 开发机的 ffi 内存库（1000 题 JSON 导入 ≈ 0.3 s；整个 `backup/` 目录 44 个用例含
    「2000 题 + 2 万条记录」备份冒烟在 1–2 s 内跑完；测试断言只设 30–60 s 的宽松上限，用来抓数量级退化而不是基准）。

## 12. 与 PWA 不同的「顺序」语义（需要产品确认）

PWA 的顺序练习 / 随机 / 考试题单来自 `db.questions.where('bankId').equals(id).toArray()`，Dexie 在 `bankId`
索引上同键按**主键（题目 id 字符串）升序**返回。导入文件的题目 id 是 UUID，所以 PWA 里「顺序练习」的实际顺序是
**按 UUID 排序的稳定乱序**，并不是文件顺序。原生把顺序固定为**导入 / 备份数组顺序**（`sort_order`）：
- 对 PWA 导出的备份：`exportAllData` 用 `toArray()` 即按主键序导出，所以备份数组顺序 = PWA 里的练习顺序，导入后**保持不变**；
- 对原生新导入的文件：按文件顺序。

按题 id（而非下标）存储的作答记录 / 错题 / 收藏不受影响。

## 13. 阶段划分与不做的事

| 阶段 | 内容 | 状态 |
|---|---|---|
| 1（本 PR） | 特性对照、领域层、SQLite、文件导入、备份导入 / 导出、测试 | **完成**（离线） |
| 2 | 原生 UI（首页统计 / 继续上次 / 搜索重命名 / 练习五模式与参数 / 收藏 / 答题卡 / 自动前进 / 错题详情与重做 / 导入快捷开练 / 备份合并与覆盖 / `/shuati-legacy` 旧版入口），沿用 CampusHub 设计系统并切换 `/shuati-practice` | **完成**（离线 widget 测试；设备端验收未做） |
| 3 | 旧 WebView IndexedDB / localStorage 的显式、可验证、可重试迁移（需用户确认；确认前不得删旧数据） | **完成**（离线；实现见 §17）：自动探测 + 设置页手动「从旧版自动迁移」，均为只读、幂等合并、不删旧数据；**真机 E2E 未验收** |
| 4 | 验收 shortcut / deep link / 返回行为 / Release CI 后移除 `ShuatiWebViewPage`、`assets/shuatipwa`、同步脚本与发行 PWA 步骤，并改 `tools/check_release_workflow.py` | 未开始；**本 PR 一个都没碰** |

不做：PWA 主题与配色；PWA 更新 / 离线提示；`.xls`；断点续练的备份还原（V3 不含）；PWA 独立 AI 配置存储（原生复用全局 AI 配置，#117 已实现 AI 解析 / 追问 / 导入补全）。

## 14. 测试与验证

- `flutter test test/features/shuati test/structure`（本阶段新增 301 个用例：domain 152、persistence 53、import 41、
  backup 44、黄金差分 + 日志隐私 11；另有阶段 A 既有 15 个；全部离线；SQLite 用
  `sqflite_common_ffi` 内存库；分层测试 `import_layering_test` 通过，未新增 `_allowedFeatureEdges`）。
- 覆盖：PWA `tests/domain`、`tests/services/{practiceService,practiceSessionStore,wrongQuestionService,
  practiceAnswerService,importService,exportService}`、`tests/repositories/*`、`tests/pages/{HomePage,ImportPage,PracticePage}`
  中可移植的用例（用例说明里写了源测试名）；黄金差分 200+ 条；空库创建 / 迁移 / 降级拒绝 / 事务回滚 /
  幂等备份导入 / V1·V2·V3 合成 fixture / 孤儿 / id 冲突 / 坏文件 / zip 炸弹 / 千题与 2 万记录性能冒烟 /
  AI 凭据不落库 / 日志不含题目内容。
- 备份 fixture 全部为合成数据（`test/helpers/shuati_test_support.dart#syntheticBackup`），无真实用户数据 / 密钥。
- 重新生成黄金样本需要 PWA 源码；日常 `flutter test` 只读已提交的 JSON，不依赖 Node。

## 15. 第二阶段 UI 可直接使用的入口

| 需求 | API（均在 `lib/features/shuati/`） |
|---|---|
| 打开库 | `ShuatiStore.openDefault()`（文档目录 `shuati.db`）；测试用 `ShuatiDatabase.open(path:, factory:)` |
| 题库 / 题目 / 记录 / 收藏 / 错题 / 会话 / 设置 | `store.banks / questions / records / favorites / wrongQuestions / sessions / settings`，组合写用 `store.runInTransaction` |
| 取练习题单 + 恢复 | `store.loadPracticeSession(...)` / `store.resumeOrLoadPracticeSession(...)`（返回 `PracticeSession`） |
| 题间导航 / 结束判定 | `PracticeNavigator`、`computeStats` |
| 提交 / 自评 / 重做 / 自动前进 | `submitAnswer` / `selfGrade` / `redo` / `shouldAutoAdvance` + `store.savePracticeAnswer` |
| 保存断点 | `store.saveLastPracticeSession(...)` |
| 错题本 | `store.searchWrongQuestions(bankId, query:)` |
| 首页 / 题库统计 | `computeHomeStats` / `computeBankStats` / `summarizeForModes` |
| 导入题库文件 | `ShuatiImportService(store).importFile(bytes:, fileName:, bankName:)` → `ShuatiImportReport`（失败抛 `ShuatiImportFailure`） |
| 导入备份 | `ShuatiBackupImporter(store).importBytes(bytes, mode:)` → `ShuatiBackupImportReport`（失败抛 `ShuatiBackupFailure`）；也可 `prepareBackup` + `importPrepared` 喂入阶段 3 的旧 WebView 导出 |
| 导出备份 | `ShuatiBackupExporter(store).exportZip()` / `exportJson()` / `exportBankQuestionsJson(bankId)` |

## 16. 第二阶段界面（已完成，本节为历史记录）

> **本节描述的是阶段 2 初期的「骨架」状态，已全部过期**：完整原生 UI（阶段 2b）已实现——
> `/shuati-practice` 入口**已切换**到原生首页（`ShuatiNativeHomePage`），`shuati-native*` 独立路由已移除，
> 旧 WebView 仅保留在 `/shuati-legacy` 作为手动兜底入口。首页概览 / 继续上次 / 题库搜索 / 重命名 / 题型过滤 /
> 考试与随机抽题数 / 断点续练 / 自动前进 / 答题卡 / 收藏 / 选项解析 / 备份覆盖模式等曾经的待办均已实现并有离线
> widget 测试（`test/features/shuati/ui/`）。**设备端验收仍未做**。
> 保留下文仅供追溯骨架阶段的取舍。

用户决定第二阶段先只做骨架，完整界面之后再做（**此决定已被阶段 2b 取代**）：

- ~~**入口没有切换**~~（2b 已切换）：当时 `/shuati-practice` 等全部仍指向 `ShuatiWebViewPage`，骨架挂在
  `/shuati-native*` 独立路由。现况：`/shuati-practice` → `ShuatiNativeHomePage`，`/shuati-legacy` → `ShuatiWebViewPage`。
- **错题移出是原生新增**：PWA UI 没有移除入口（§8），原生提供显式「移出错题本」；答对仍不会自动移出。

## 17. 第三阶段：旧 WebView 数据自动迁移（已实现，设备验收未做）

### 17.1 数据源（以对打包产物 `assets/shuatipwa/assets/index-*.js` 的精确核实为准）

- **IndexedDB**：库名 `ShuaTiDB`（Dexie；内部版本号 = 声明版本 × 10）。打包产物（v0.2.5）schema 只到 **v5**，
  实际存在的 ObjectStore：`banks` / `questions` / `records` / `favorites` / `aiExplanations` / `practiceSessions` /
  `settings`——**没有 `wrongQuestions` 表**（§10 表格里的 v6 是上游后续版本；迁移代码按运行时实际枚举的 store
  读取，若将来出现 `wrongQuestions` 表会原样透传而不推导）。该行结构即 §10 的 PWA 列。
  `practiceSessions` 行：`{id, bankId, mode, typeFilter?, currentIndex, questionIds, updatedAt}`，
  `id` 为 `${bankId}:${mode}:${typeFilter|all}` 或全局 `last`；考试模式从不写。
- **localStorage**：`practice-progress-${bankId}-sequential`（JSON `{currentIndex, results}`，bankId 本身
  可含连字符，解析从尾部剥 `-sequential`）；`theme` / `color_palette` 属主题偏好，**不迁移**（范围外，§1）。
  打包版 PWA 在恢复记录后就会删掉该 key，因此它只是旧版本残留兜底。
- **AI 凭据**：`settings` 表里的 `ai_endpoint` / `ai_apiKey` / `ai_model` 与文件备份同一条管线清洗，
  **永不落库**（§9.4）。

### 17.2 实现（`lib/features/shuati/migration/`）

- `shuati_legacy_extractor.dart`：`HeadlessInAppWebView` 加载与 `ShuatiAssetService` 完全同源、同拦截器的
  不可见页面（`https://shuati.local.app/shuatipwa/`），`callAsyncJavaScript` 执行只读导出脚本：
  先用 `indexedDB.databases()` 探测 `ShuaTiDB` 是否存在（不存在直接返回空，**不会创建空库**），
  `open` 不带版本号且 `onupgradeneeded` 立即 abort 作为老 WebView 的双保险；然后枚举 store 名逐表 `getAll()`，
  再收集 `practice-progress-*` localStorage。整个过程**只读**，绝不删除或改写旧数据。
- `legacy_payload.dart`（纯 Dart，离线可测）：行结构校验 → `questions` 按 `bankId` 归桶 → 产出 V3 形态备份 JSON；
  无 `wrongQuestions` 表时按「每题最新有效作答为 wrong」推导错题条目（`firstWrongAt` / `wrongCount` 统计全部
  wrong 记录，`lastWrongAt` / `lastRecordId` 取最新 wrong 记录）；`practiceSessions` 校验后进入会话写入计划，
  localStorage 进度仅对**没有 IndexedDB 顺序会话**的题库补合成（题单取题库顺序，`parseSavedProgress` 解析）。
- `shuati_legacy_migration_service.dart`：备份 JSON 走与文件备份**完全相同**的 `prepareBackup` + 幂等 merge
  导入管线（因此重复执行行数不变）；会话在导入成功后以 `INSERT OR IGNORE` 写入（本地已有断点优先，不被旧数据
  覆盖）。完成 / 空数据写入 `SharedPreferences` `shuati_legacy_migration_completed`；失败不写标记、
  `shuati_legacy_migration_failures` 计数 +1，连续 3 次失败后自动路径停试（手动入口不受影响），成功清零。

### 17.3 触发路径

- **自动**：原生首页每次加载时检查——未完成标记 + 失败未达上限 + **原生库为空**（题库 / 题目 / 记录三表全空）
  才执行；迁移出实际内容时 toast 提示题库数 / 题目数并刷新列表。用户一旦在原生里有过任何数据就不再自动跑。
- **手动**：设置页「从旧版自动迁移」——确认对话框（明示只读、幂等、不删旧数据）后强制执行，合并到现有数据，
  完成后展示与备份恢复相同的逐项报告（标题「迁移结果」）。
- **兜底保留**：`/shuati-legacy` 旧 WebView 入口仍在（设置页「打开旧版刷题助手（手动导出）」），
  自动迁移失败或用户想手动导出 ZIP 时可用。
- 测试注入：`ShuatiServices.legacyMigrationFactory`（`debugUse` 默认置 `null` 禁用自动迁移）。

### 17.4 诚实边界

- **未在真机 / 模拟器上验收**：headless WebView 在 Android 的创建、同源 IndexedDB 可见性、`callAsyncJavaScript`
  的 Promise 桥接、老设备无 `indexedDB.databases()` 的回退路径都没有真机验证——这是阶段 3 剩余的最大风险，
  也是自动迁移失败时保留 `/shuati-legacy` 手动兜底的原因。
- V3 备份本就不含 `practiceSessions`，迁移把会话**直接写库**而不经过备份 JSON（schema 不认识该集合）。
- `exam` 会话 PWA 本就不保存；`random` 会话虽会被迁移，但原生 `?resume=1` 对 random 从不续练（与 PWA 一致）。
- localStorage 进度只有顺序模式且只有 `currentIndex` / 对错结果，题单按题库当前顺序重建，与 PWA 语义一致。
