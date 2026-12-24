# 稀疏亚克力闪粉（Issue #47）

> 本文是 Issue #47「参考 Pulse Windows 稀疏闪粉重做 Acrylic 颗粒质感」的落地说明：
> 出处、参数、生成物、DPR 映射、静态 vs 推迟的动效，以及**没有**验证到的边界。
> 相关：`@docs/agents/features.md` §1（材质配方）、`docs/design-guidelines.md` §2、
> `@docs/agents/testing.md`（测试清单）。

## 1. 一句话结论

把亚克力表面上的颗粒层从「64×64 逐像素白 / 黑噪点、约 21 逻辑 dp 周期」换成
「一张离线预生成的 **512×512 白色稀疏细小闪点**贴图（单点约 1–3 dp）、**256 逻辑 dp** 周期、**静态**」，
覆盖首页磁贴 / 顶栏 / 玻璃弹层。**只有颗粒层变了**：模糊、乳白雾、描边、裁剪、
`BackdropFilter.grouped`、bounded 提饱和等配方**一律未动**。

## 2. 参考出处（读的是公开源码，未用任何二手摘要 / 次级模型）

| 项 | 值 |
|---|---|
| 仓库 | `FHfanshu/Pulse-Windows`（公开，默认分支 `main`） |
| commit | `6941446340733ddd79e3742bf95d3d549814a19b` |
| 日期 | 2026-10-10T05:33:16Z |
| 许可 | Apache-2.0 |
| 读取的原始文件 | `ui/src/panel/glass.tsx`、`ui/src/panel/panel.css`、`src-tauri/src/backdrop.rs` |

参考实现里**真正可迁移的只有前景闪粉配方**：

- `glass.tsx`：两层 SVG `feTurbulence(type=fractalNoise, baseFrequency=0.42,
  numOctaves=1, seed=11 | 29, stitchTiles=stitch)` → `feColorMatrix`（把 RGB 提成白色、
  alpha 取噪声的 R 通道）→ `feComponentTransfer`（`feFuncA` 线性
  `slope = 1/(1-0.66) = 2.941`、`intercept = -0.66 × 2.941 = -1.941`，**只保留噪声 > 0.66
  的峰值**）→ `feGaussianBlur(stdDeviation=0.45)`。两层矩形叠加。
- `panel.css`：`.glitter` 以 **5.2 s ease-in-out** 改变 opacity（`0%,100% → 0.2`、
  `50% → 1`），第二层 `animation-delay: -2.6s`（反相位），
  `prefers-reduced-motion: reduce` 时动画关闭、固定 `opacity: .5`。
  **动画只改透明度，不逐帧重算滤镜纹理。**
- `backdrop.rs`：真正的模糊是 WebView 之下的 **Windows.UI.Composition HostBackdrop**
  （原生层），**不可移植到 Android Flutter**——它依赖 DWM / Composition 的窗口后景采样。
  CampusHub 的模糊继续走自己的 `BackdropFilter` 配方，本任务**没有**碰它。

## 3. 落地配方（我们自己的参数，不是逐位复刻）

生成器：`tools/materials/generate_frost_grain.py`（**纯标准库**，无 numpy / PIL 依赖；
整数或 IEEE double 运算、无 libm 超越函数，输出字节可复现）。

```
field    = Σ 八度 可平铺 value noise（smoothstep 插值，lattice 环绕）
八度      = lattice 112 / 176 格（格宽 ≈ 4.6 / 2.9 光栅像素 = 2.3 / 1.5 逻辑 dp），
           振幅 1.0 / 0.6 —— 只留**高频**
归一化    = z = (field - mean) / std            # 单位方差
alpha    = clamp((z - T) / R, 0, 1)            # T 阈值、R 斜坡，单位 σ
软化      = 可分离高斯，整数核 (1,2,1)/4，**环绕**（保证可平铺；很轻，对应参考的
           stdDeviation 0.45 亚像素模糊，更宽的核会把闪点糊成团）
合成      = max(map_seed_11, map_seed_29)      # 并集，不做加性提亮
输出      = 8 位灰度 + alpha PNG，gray = 255（白色峰值），alpha = 峰值
```

**提交的档位**（`--variant sparse`，也是默认值）：`T = 2.35σ`、`R = 0.40σ`。

### 3.1 为什么是高频（v1 的教训）

首版（lattice 16 / 32 / 64、特征 16 / 8 / 4 dp、斜坡 0.55σ）把阈值峰值叠在**低频**场上，
合成到深色背景（DPR 3）后是 **10–20 dp 的不规则白团**，看起来是灰尘 / 污渍，不是闪粉
（平均水平游程 15.18 px = 7.6 dp，覆盖 7.86%）。参考实现的 `feTurbulence`
`baseFrequency = 0.42`（≈ 2.4 CSS px 一个特征）本来就是高频，再经 `> 0.66` 阈值与
`stdDeviation 0.45` 的亚像素模糊，得到的是**细小、清脆、稀疏**的点。所以 v2 去掉所有低频八度，
只用 ≈ 3–5 光栅像素的格子，并把斜坡收紧。

稀疏度对照（同一生成器换阈值即可复现，供人工取舍；只提交 sparse 一张）：

| variant | T / R (σ) | 覆盖比例 (α>0) | 亮峰值 (α≥128) | α≥64 闪点数 | 最大外接框 |
|---|---|---|---|---|---|
| **sparse（提交）** | 2.35 / 0.40 | **4.27%** | 0.13% | 312 | 7 px = 3.5 dp |
| medium | 2.10 / 0.40 | 9.84% | 0.48% | 731 | 9 px = 4.5 dp |
| dense | 1.85 / 0.45 | 18.43% | 1.55% | 1343 | 14 px = 7 dp |

生成物（`assets/textures/frost_grain_peaks.png`）：

- 尺寸 **512×512**，8 位，色彩类型 4（灰度 + alpha），所有像素 `gray = 255`，**18,468 B**。
- sha256 `96936912df3f84b90dd98b0d0ef96f79e4110098a42a0df5a8a437776df48251`。
- 实测（`02-generator-stats.json`）：覆盖比例（α>0）**4.27%**，亮峰值（α≥128）**0.13%**，
  平均 α **1.20**，最大 α 255；平均水平游程 **3.66 px = 1.83 dp**，最长水平游程 12 px = 6 dp
  （垂直 13 px）；α≥64 的独立闪点 **312 个**，外接框平均 **2.6 px = 1.3 dp**、最大 **7 px = 3.5 dp**，
  平均面积 4.4 px；两个种子图差异像素占比 0.028。
- 无缝：噪声与高斯都环绕，tile 接缝处有峰值的像素对重叠率（交并比）与内部相邻像素同量级
  （接缝约 0.94、内部约 0.58；两列独立时只有约 0.04）。注意稀疏贴图上「接缝差 <= 内部差」
  这种均值差指标**无法**区分无缝与否，故测试改用重叠率。
- 目视（合成到 RGB(40,40,48)、alpha × 0.55、放大 1.5× 模拟 DPR 3）：稀疏、细小、清晰的亮点，
  没有成片团块。

### 3.2 浅色模式

贴图峰值是**白色**，浅色档填充是乳白雾（≈ 纯白），白点天然几乎看不见——这是白峰值配方的
直接后果。处理方式（刻意只做最简单的一件事）：把 `kFrostGrainOpacityLight` 从 0.30 提到
**0.90**，让白点在浅色填充上有「若隐若现」的提亮，仍然很克制；深色档因为闪点缩小且更稀疏，
`kFrostGrainOpacityDark` 从 0.40 提到 **0.55**。**没有**引入第二张深色峰值贴图、tint 或设置项。
目视（填充 RGB(232,234,240)、opacity 1.0 的合成）：浅色下仍然是低对比度的细点，
这是白点叠浅底的物理上限，**不声称**浅色模式的颗粒强度与深色相当。

## 4. DPR 与逻辑几何

- `DecorationImage(image: AssetImage(…), scale: 2.0)`：`DecorationImage` 的最终缩放 =
  `scale × imageInfo.scale`（见 `painting/decoration_image.dart`），`AssetImage` 无变体时
  `imageInfo.scale = 1.0`，故最终为 2.0 → **512 光栅像素铺成 256 逻辑 dp**。
- `DecorationImage.scale` 是**逻辑像素**单位，与设备 DPR 无关：1x / 2x / 3x 手机都是
  **256dp 重复一次**。旧实现 `scale 3.0` + 64px → 约 21dp 周期，且在 3x 屏上约
  1 个物理像素一个点（这就是「细碎 / 皮革感」的来源之一）。
- `fit: BoxFit.none`（**必须显式写**）：`DecorationImage.fit` 缺省时 Flutter 用
  `BoxFit.scaleDown`（`paintImage` 里 `fit ??= …scaleDown`），任何短边 < 256dp 的组件
  （顶栏、搜索框、小磁贴——几乎所有调用点）都会先把整张贴图等比缩小到短边再平铺，闪点按
  `短边 / 256` 缩小、变密，42dp 高的搜索框上只剩亚像素灰尘。v0.11.3 及之前都有此问题；
  `none` 后所有组件闪点同为 1–3 dp。`frost_grain_test.dart` 有回归断言。
- `FilterQuality.low`：贴图在 DPR 3 上被放大 1.5×，双线性让闪点边缘柔和；`none` 会画出
  方块像素（闪点只有 2–6 光栅像素，对这一点更敏感）。贴图本身可平铺（噪声环绕 + 高斯环绕），配合 `ImageRepeat.repeat` 无缝。
- 缓存：`ImageCache` 以 (asset, scale) 为键，`frostGrainImage` 另外缓存浅 / 深两个
  `DecorationImage` 实例 —— widget 重建、切主题、滚动都**不会**重新解码 PNG。

## 5. 静态，以及被推迟的动效

本 PR 只落地**静态**颗粒，理由与边界：

- Issue #49 的离线帧时仪器化（PR #80，Draft）**已就绪**，但**还没有真实默认视觉 / 性能
  基线**。在拿到基线之前，**不引入**新的持续动画：不加 `Ticker` /
  `scheduleFrameCallback` / `Timer` / 动画 opacity / 多个 `Opacity` save layer。
- 静态意味着**没有帧**：天然尊重系统「移除动画」（`MediaQuery.disableAnimations`）、
  后台 / 被遮挡 / 转场让路，也不需要额外的生命周期分支。
- 参考实现的 **5.2 s 反相位呼吸未实现**（baseline-gated，不是「已实现但关着」）。
  落地它需要两套 opacity 层按相位错开，属于「拿到 #49 真实数据后再评估」的后续项。

## 6. 生成 / 复现 / 验证

```powershell
# 重新生成（幂等；会打印 sha256 与统计）
python tools/materials/generate_frost_grain.py                 # 默认 = sparse
python tools/materials/generate_frost_grain.py --verify        # 跑两次断言字节一致
python tools/materials/generate_frost_grain.py --variant medium --out /tmp/x.png --stats /tmp/x.json

# 测试（CI 不需要 Python：Dart 侧直接解析已提交的 PNG）
flutter test test/shared/widgets/frost_grain_test.dart
flutter test test/structure/sparse_grain_asset_test.dart

# 预览（产物写到 preview/render/sparse_grain/，已 gitignore）
$env:JXU_PREVIEW_RENDER='1'
flutter test --update-goldens test/preview/sparse_acrylic_preview_test.dart
```

守卫（`test/structure/sparse_grain_asset_test.dart`）：pubspec 必须注册
`assets/textures/`；`frost_grain.dart` 不得再出现 `ZLibCodec` / `_buildNoisePng` /
`MemoryImage` / `dart:typed_data`（防止退回运行时逐像素生成）；三个调用点必须继续经
`frostGrainImage`；生成器不得引入 numpy / PIL / scipy。

`test/shared/widgets/frost_grain_test.dart` 另外锁住：配方常量、贴图尺寸 / 色彩类型 /
白色峰值 / 稀疏区间（覆盖 1–8%）/ 闪点尺寸（平均游程 2–6 px、最长 <= 16 px）/ 无缝接缝（重叠率）/ **sha256**，以及「渲染后推进超过一个 5.2 s
周期仍无新帧排队」（静态的反向证明）。

## 7. 人工视觉 gate（模型没有图像输入）

本 PR 产出可人工审阅的 PNG（真实组件 `AppTileSurface` / `GlassTopBar` / `GlassContainer`，
浅 / 深 × DPR 1 / 2 / 3）：

- `tiles_*`：首页功能区式磁贴网格（十几块）。
- `appbar_*`：内容滚到顶栏之下的毛玻璃。
- `overlay_*`：确认弹窗式 overlay 档。
- `texture_raw_*`：三块同尺寸面板——无颗粒 / 真实配方 / 1:1 原生分辨率（看结构）。

**不做**任何「看上去像 / 不像皮革」的结论：那需要人眼判断。程序化测量（见第 3 节、
第 8 节）只说明覆盖率、闪点尺寸、峰值强度与稀疏度的变化，不等于材质感知。

## 8. 未验证 / 不声称

- **没有**真机（Snapdragon 8 Elite / 120 Hz）数据，**没有** GPU / 帧时 / FPS 结论。
  本机只有 mock 渲染与离线统计，**不构成 jank gate**。
- **不是** SVG `feTurbulence` 的逐位等价：我们没有那个生成器。参考的
  `baseFrequency=0.42` / `threshold=0.66` 作用在 `feTurbulence` 自己的 alpha 分布上；
  我们用**单位方差 + σ 阈值 + 短斜坡**，只对齐「稀疏阈值提亮」的**意图**，
  **不声称**任何频率 / 阈值数值等价。
- **不是** Windows Composition / HostBackdrop 的移植。
- **没有**改模糊 / tint / 描边 / 裁剪 / `BackdropFilter.grouped` / bounded 提饱和：
  `core/theme/surface_material.dart`、`app_surface_style.dart`、
  `home_fluid_background.dart`、personalization / sidebar / shell 一律未动。
- 未做设备安装 / 运行（无 ADB / 模拟器 / 真机），未重新生成既有预览场景集。
- 后续：Issue #49 拿到真实默认视觉 / 性能基线后，再评估是否落地 5.2 s 反相位呼吸。

## 9. 本 PR 的原始证据

`output/issue47/raw/`（已 gitignore，本地留存）：`00-plan.md`、`01-baseline-manifest.txt`
（master `94b5567` 的 blob 清单）、生成器日志与统计 JSON、`04-grain-tests.log`、
`05-preview-after.log` / `06-preview-before.log`（基线 worktree
`.slim/worktrees/issue-47-baseline` @ master）、`07-compare-stats.json`（贴图 + 渲染前后对比）、
`08-grain-visibility.json`（深 / 浅色颗粒可见性），以及各阶段 analyze / test / build 日志。

## 用户开关（已下线）

闪粉层的用户开关**已移除**：原个性化 →「效果」→「磨砂闪粉」一行不复存在
（`personalization_frost_grain` 开关连同「亚克力材质」「课表卡片毛玻璃」
一起下线，「效果」分组现只剩流体 Shader）。

- 状态：`GlassStyleController.frostGrainEnabled`（`ValueNotifier<bool>`）
  **恒为 false**；旧持久化键 `frost_grain_enabled_v1` 已并入
  `GlassStyleController._retiredKeys`，`AppBootstrapController` 在首帧前
  `restore()` 时将其清除并复位（旧版本开过闪粉的用户升级后回到默认关闭，
  旧的「开」取值不会复活）。
- 保留部分：`frost_grain.dart`（`frostGrainImage`）、
  `assets/textures/frost_grain_peaks.png` 与
  `@visibleForTesting` 的 `setFrostGrainEnabled` 全部保留——
  `AppTileSurface` / `GlassTopBar` / `GlassContainer` 三个调用点仍经
  `frostGrainImage` 接贴图层，`sparse_grain_asset_test` / `frost_grain_test`
  继续守住配方常量、贴图结构与「静态无新帧」契约；只是生产路径上
  `grain` 恒为 false，贴图不会被画上去。
- 作用范围（测试手动打开时）：只去掉 `DecorationImage` 贴图层；
  模糊、乳白雾、白亮边不变。
- 重建：三处调用点监听 `GlassStyleController.surfaceChanged`（`enabled` 与
  `frostGrainEnabled` 的合并 `Listenable`）。
- **不声称性能收益**：贴图层不绘制的帧时差异没有真机数据支撑。
- 测试：`test/core/theme/glass_style_controller_test.dart`（恒 false /
  旧键清理 / 不重复通知）、
  `test/shared/widgets/frost_grain_test.dart`（手动开启路径）、
  `test/features/settings/personalization_page_test.dart`（开关已移除）。
