# 稀疏亚克力闪粉（Issue #47）

> 本文是 Issue #47「参考 Pulse Windows 稀疏闪粉重做 Acrylic 颗粒质感」的落地说明：
> 出处、参数、生成物、DPR 映射、静态 vs 推迟的动效，以及**没有**验证到的边界。
> 相关：`@docs/agents/features.md` §1（材质配方）、`docs/design-guidelines.md` §2、
> `@docs/agents/testing.md`（测试清单）。

## 1. 一句话结论

把亚克力表面上的颗粒层从「64×64 逐像素白 / 黑噪点、约 21 逻辑 dp 周期」换成
「一张离线预生成的 **512×512 白色稀疏峰值**贴图、**256 逻辑 dp** 周期、**静态**」，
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
八度      = lattice 16 / 32 / 64 格（特征 ≈ 32 / 16 / 8 光栅像素 = 16 / 8 / 4 逻辑 dp），
           振幅 1.0 / 0.5 / 0.25
归一化    = z = (field - mean) / std            # 单位方差
alpha    = clamp((z - T) / R, 0, 1)            # T 阈值、R 斜坡，单位 σ
软化      = 可分离高斯，整数核 (2,5,10,14,10,5,2)/48，**环绕**（保证可平铺）
合成      = max(map_seed_11, map_seed_29)      # 并集，不做加性提亮
输出      = 8 位灰度 + alpha PNG，gray = 255（白色峰值），alpha = 峰值
```

**提交的档位**（`--variant sparse`，也是默认值）：`T = 1.95σ`、`R = 0.55σ`。

稀疏度对照（同一生成器换阈值即可复现，供人工取舍；只提交 sparse 一张）：

| variant | T / R (σ) | 覆盖比例 | 亮峰值 (α≥128) | 平均 α | 文件 |
|---|---|---|---|---|---|
| **sparse（提交）** | 1.95 / 0.55 | 7.86% | 1.36% | 4.54 | 27,948 B |
| medium | 1.70 / 0.60 | 14.46% | 3.15% | 9.90 | 48,164 B |
| dense | 1.45 / 0.65 | 23.71% | 6.34% | 18.81 | 74,981 B |

生成物（`assets/textures/frost_grain_peaks.png`）：

- 尺寸 **512×512**，8 位，色彩类型 4（灰度 + alpha），所有像素 `gray = 255`。
- sha256 `bb1ba33282b2ca759882228fc1b94c8affe7d215447be6918af06c9f619b6a16`。
- 实测：平均水平游程 **15.18 px = 7.59 逻辑 dp**（成片的柔和团块，不是逐像素噪点）；
  平铺接缝 / 内部相邻差 = **0.554**（< 1 即无缝）；两个种子图的差异像素占比 0.051。
- 对比旧实现（64×64 逐像素白 / 黑、α ≤ 33）：覆盖比例 97.12% → **7.86%**，
  相邻像素平均 |Δα| **11.18 → 0.86**（高频能量降到 **7.7%**）。

### 3.1 浅色模式的诚实边界（重要）

贴图峰值是**白色**。浅色档填充是乳白雾（≈纯白），因此**白色峰值在浅色模式几乎不可见**：
程序化测量 `texture_raw_light` 的「无颗粒」与「有颗粒」两块面板差值为 **0**。
旧实现浅色档是白 / 黑各半的噪点（黑点提供极淡的纹理），所以浅色模式**丢掉了一点点
几乎看不见的噪声**。这是白峰值配方的直接后果，也是刻意保留的取舍：

- 参考实现（Pulse）本身就是深色材质，没有浅色档可对照。
- 若之后需要浅色纹理，需要**第二张深色峰值贴图**，或对同一贴图加 `colorFilter` 染色
  ——两者都不在本 PR 范围内（本 PR 只提交**一张**贴图，不引入 tint / 设置项）。

深色模式（用户截图里最像皮革的那种表面）实测：填充灰度 22，颗粒峰值可达 **115**
（≈ 填充 + 40% 白），覆盖比例 1.36% —— 稀疏、柔和、可见。

## 4. DPR 与逻辑几何

- `DecorationImage(image: AssetImage(…), scale: 2.0)`：`DecorationImage` 的最终缩放 =
  `scale × imageInfo.scale`（见 `painting/decoration_image.dart`），`AssetImage` 无变体时
  `imageInfo.scale = 1.0`，故最终为 2.0 → **512 光栅像素铺成 256 逻辑 dp**。
- `DecorationImage.scale` 是**逻辑像素**单位，与设备 DPR 无关：1x / 2x / 3x 手机都是
  **256dp 重复一次**。旧实现 `scale 3.0` + 64px → 约 21dp 周期，且在 3x 屏上约
  1 个物理像素一个点（这就是「细碎 / 皮革感」的来源之一）。
- `FilterQuality.low`：贴图在 DPR 3 上被放大 1.5×，双线性让峰值边缘柔和；`none` 会画出
  方块像素。贴图本身可平铺（噪声环绕 + 高斯环绕），配合 `ImageRepeat.repeat` 无缝。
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
白色峰值 / 稀疏区间 / 平滑游程 / 无缝接缝 / **sha256**，以及「渲染后推进超过一个 5.2 s
周期仍无新帧排队」（静态的反向证明）。

## 7. 人工视觉 gate（模型没有图像输入）

本 PR 产出可人工审阅的 PNG（真实组件 `AppTileSurface` / `AppAppBar` / `GlassContainer`，
浅 / 深 × DPR 1 / 2 / 3）：

- `tiles_*`：首页功能区式磁贴网格（十几块）。
- `appbar_*`：内容滚到顶栏之下的毛玻璃。
- `overlay_*`：确认弹窗式 overlay 档。
- `texture_raw_*`：三块同尺寸面板——无颗粒 / 真实配方 / 1:1 原生分辨率（看结构）。

**不做**任何「看上去像 / 不像皮革」的结论：那需要人眼判断。程序化测量（见第 3 节、
第 8 节）只说明覆盖率、高频能量、峰值强度与稀疏度的变化，不等于材质感知。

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
