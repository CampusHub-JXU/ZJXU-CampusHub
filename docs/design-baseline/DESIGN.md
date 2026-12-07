# JXUC-CampusHub Design System (v2)

> **Status**: Active To-Be Contract (supersedes `to-be-system.md` v0)
> **Platform**: Flutter (Android & Cross-platform Mobile), reference viewport `385 × 837 dp` (`1 css px = 1 dp`)
> **Stance**: **Apple Glass Shell × Swiss Dividerless Content** · **Lightweight CJK Rhythm + High-Contrast Tabular Numerals + 5 Whitelisted Overrides**

---

## 1. Visual Theme & Atmosphere

JXU-CampusHub is a daily utility app for Jiaxing University students (checking the next class, grades/exams, campus card & dorm electricity, campus notices, and Second Classroom records). Its visual atmosphere balances **calm architectural precision** with **instant glanceability under motion** (walking between教學楼, scanning a turnstile, checking a balance in bright daylight or a dark dorm).

- **Two-Layer Material Split**:
  - **Shell Layer (Apple Translucent Chrome)**: Only persistent navigation and transient overlays float above content with real blur (`FloatingDock`, scrolled `AppBar`, modal `BottomSheet` / `Popover`). Glass uses unified `BackdropFilter.grouped` blur (`sigma 20–24`), subtle milk-white mist (`18%` light / `6%` dark), and a `0.5dp` specular inner rim—never neon glow or heavy drop shadows.
  - **Content Layer (Swiss Tonal Planes)**: Content cards sit flat on a cool-neutral scaffold using surface luminance steps, crisp `16dp` left-edge alignment, and intentional vertical whitespace. **Content areas contain zero decorative `1px`/`0.5px` dividers.**
- **Density**: High signal-to-chrome ratio. Utility metrics (room, time, kWh, balance, GPA) lead; explanatory chrome recedes.

---

## 2. Color

### 2.1 Core Semantic & Surface Tokens (Light / Dark / AMOLED)

`ColorScheme` derives from a neutral cool-slate seed so surfaces stay neutral and never turn pink, while Jiaxing University Crimson (`#8B1A2D`) acts strictly as the brand & active-state accent.

| Token | Role | Light | Dark | AMOLED (`pureBlack`) |
|---|---|---|---|---|
| `--bg` | Page scaffold (`surface`) | `#F3F4F6` | `#111315` | `#000000` |
| `--surface-lowest` | Primary content card | `#FFFFFF` | `#1A1D21` | `#0D0F12` |
| `--surface-low` | Inset tile / secondary group | `#ECEEF2` | `#22262B` | `#16191E` |
| `--surface-mid` | Pressed row / inactive control track | `#E2E5EB` | `#2B3036` | `#20242B` |
| `--ink-1` | Primary text & numerals | `#141619` | `#F1F3F5` | `#F5F7FA` |
| `--ink-2` | Secondary label / row value / metadata | `#5A6068` | `#9AA1AB` | `#A0A7B1` |
| `--ink-3` | Placeholder / disabled / chevron | `#8C939D` | `#68707A` | `#6E7681` |
| `--brand` | Primary action / active tab / focus | `#8B1A2D` | `#E06C7E` | `#E57889` |
| `--brand-tint` | Active pill / icon container wash | `#F6E7EA` | `rgba(224,108,126,0.16)` | `rgba(229,120,137,0.18)` |
| `--success` / `--success-tint` | Normal / enrolled / sufficient | `#237A3B` / `#E5F3E8` | `#66CE82` / `rgba(102,206,130,0.15)` | `#66CE82` / `rgba(102,206,130,0.16)` |
| `--warning` / `--warning-tint` | Stale cache / low balance / pending | `#B85C00` / `#FDF0E1` | `#FFB357` / `rgba(255,179,87,0.15)` | `#FFB357` / `rgba(255,179,87,0.16)` |
| `--danger` / `--danger-tint` | Auth expired / fetch error / arrears | `#C62828` / `#FDE8E8` | `#FF7676` / `rgba(255,118,118,0.15)` | `#FF7676` / `rgba(255,118,118,0.16)` |
| `--glass-fill` | Dock & scrolled topbar fill | `rgba(255,255,255,0.82)` | `rgba(26,29,33,0.78)` | `rgba(18,20,24,0.82)` |
|  | *Dock only when liquid glass is active*: thin mist so refraction reads | `α0.08–0.14` of surface | same | same |
| `--glass-rim` | Specular rim on floating glass only | `rgba(255,255,255,0.72)` | `rgba(255,255,255,0.10)` | `rgba(255,255,255,0.12)` |

### 2.2 Color Budget & Semantic Discipline

- **Brand Crimson (`--brand`)** appears on at most **3 roles per screen**: (1) active Dock pill or primary CTA, (2) interactive text action (`编辑`, `切换视图`), (3) key hero anchor badge. Neutral list icons use `--ink-2` on `--surface-low` (`neutral` icon box) rather than painting every row crimson.
- **Schedule 8-Hue Course Palette**: Deterministic hash per course ID; WCAG AA text contrast (`≥ 4.5:1`) in both Light and Dark:
  1. **Crimson** (`#F9E6EA` / `#7A1829` light · `#3B1A22` / `#F7B4C0` dark)
  2. **Cobalt** (`#E6EEFA` / `#1B4580` light · `#192942` / `#ADC9F8` dark)
  3. **Teal** (`#E2F3F0` / `#135D53` light · `#153330` / `#97DFD4` dark)
  4. **Amber** (`#FDF0DC` / `#7C4800` light · `#3A2812` / `#FAD08C` dark)
  5. **Plum** (`#EFE7F8` / `#4E267A` light · `#2B1D3D` / `#D5B8F8` dark)
  6. **Forest** (`#E6F4E8` / `#1E5E2A` light · `#193420` / `#A3E0AE` dark)
  7. **Terracotta** (`#FCE9E3` / `#802F19` light · `#3B2019` / `#F7B9A6` dark)
  8. **Indigo** (`#E8EAFA` / `#2B3582` light · `#1E2242` / `#BAC2FA` dark)
  - *Non-current-week course cells*: desaturate to `--surface-low` with `--ink-3` text (`opacity: 0.72`), never invisible.

---

## 3. Typography

### 3.1 Font Stack

- **Latin & Numerals**: Bundled `Inter` subset (`font-variant-numeric: tabular-nums` mandatory on all times, dates, scores, balances, room numbers, and counters).
- **CJK**: System sans (`PingFang SC` / `HarmonyOS Sans SC` / `Noto Sans SC`), never bundled CJK fonts.
- **Weight Principle**: CJK strokes congest at `700–800` in dense lists. List and body weights step down (`500` row titles, `400` body, `600` section headers), reserving `700` strictly for top-level titles and `tabular-nums` data readouts.

### 3.2 Base Type Scale (7 Text Roles + 4 Numeric Roles)

| Token | Size / Weight | Line Height | Tracking | Usage |
|---|---|---|---|---|
| `display` | `36sp / 700` | `1.14` | `-0.8px` | Top-level hero headline (max 1 per screen) |
| `title` | `26sp / 700` | `1.20` | `-0.5px` | Page title (`成绩`, `一卡通`, `全部功能`) |
| `section` | `19sp / 600` | `1.28` | `-0.2px` | Section heading (`校园公告`, `本学期概览`) |
| `rowTitle` | `16sp / 500` | `1.35` | `0` | Standard list/card item title (`600` only for unread/alert emphasis) |
| `body` | `15sp / 400` | `1.55` | `0` | Explanatory copy, read-only row trailing value |
| `group` / `meta` | `13sp / 600` (group) · `400` (meta) | `1.42` | `+0.2px` / `0` | Group eyebrow above card; row subtitle & timestamp |
| `tag` | `11sp / 600` | `1.20` | `+0.3px` | Semantic status chip, dock label, freshness badge |
| `numReadout` | `68sp / 700` (`tnum`) | `1.00` | `-2.2px` | Single-metric utility page (`寝室电费` kWh) |
| `numStat` | `46sp / 700` (`tnum`) | `1.02` | `-1.2px` | Hero countdown / primary GPA stat (max 1 per screen) |
| `numValue` | `24sp / 700` (`tnum`) | `1.12` | `-0.4px` | Summary card metric |
| `numUnit` | `14sp / 500` (large) · `12sp / 500` (compact) | `1.00` | `0` | Explicit unit suffix (`kWh`, `元`, `学分`) baseline-aligned to numerals |

### 3.3 Five Whitelisted Typography Overrides (`O1`–`O5`)

Outside the base scale, **only** these five structural overrides are permitted. Arbitrary `14sp`, `17sp`, `22sp`, or `28sp` ad-hoc values remain banned by `design_ratchet_test`.

| ID | Token / Scope | Exact Spec | Why Required & Text-Scale Guard |
|---|---|---|---|
| **O1** | **Schedule Grid Micro-Scale** (`ScheduleCourseCell`, `SlotColumn`, `DayHeaders`) | Cell title `11sp / 600 / 1.20` (3 chars/line × max 3 lines = 9 chars unclipped); room `@location` `9.5sp / 500 / 1.16`; slot index `12sp / 700` (`26dp` gutter); slot time `9.5sp / 400` (`tnum`); weekday `12sp / 600` + date `10.5sp / 400` | A 7-day + `26dp` slot-gutter grid inside `353dp` card width (`gap: 2dp`, cell padding `3.5dp`) gives `~38dp` inner text width (`3` CJK chars/line at `11sp` vs `2` chars/line at `13sp`). Clamp `textScaler` to `[0.95, 1.08]`. |
| **O2** | **Long-Form Reading** (`NoticeDetailPage`, policy/markdown views) | Body `17sp / 400 / 1.75`, paragraph gap `12dp`, Heading `21sp / 700 / 1.35` | Validated in Phase 0 audit (`51-notice-detail.png`) as the highest-readability surface in the app. Supports full system `textScaler` `[0.85, 1.35]`. |
| **O3** | **Compact Multi-Column Metric** (`HomeAssetStrip`, 3-col summary cells) | Value `20sp / 700 / 1.10` (`tnum`) + unit `12sp / 500` | In 2-up or 3-up horizontal strips on `385dp`, `24sp` overflows 4-digit decimals (`¥ 1,248.50`) when paired with status tags. |
| **O4** | **Adaptive Hero Subject** (`HomePrimaryStatusHero` course title) | `≤ 6` chars: `34sp / 700 / 1.14`; `7–11` chars: `28sp / 700 / 1.18`; `≥ 12` chars: `22sp / 600 / 1.24` (max 2 lines, ellipsis) | Real academic course names span 4 to 18 CJK characters; fixed `40sp` wraps into 4–5 lines or truncates critical suffixes (`（上）`, `实验`). |
| **O5** | **Scale-Locked Chrome** (`Dock`, `AppBar`, `SegmentedButton`, `StatusTag`, QR header) | Segmented label `13.5sp / 600`; AppBar `16sp / 600`; Dock `11sp / 600`; clamp `MediaQuery.textScalerOf` to `≤ 1.10` | Prevents navigation bars and segmented tabs from wrapping or overlapping at Android `130%` system font size. |

---

## 4. Spacing & Grid

- **Base Unit**: `4dp` (`s2: 2`, `s4: 4`, `s8: 8`, `s12: 12`, `s16: 16`, `s20: 20`, `s24: 24`, `s32: 32`).
- **Viewport & Margins**: Reference canvas `385 × 837 dp`. Outer horizontal margin `16dp` (`--page`); all top-level cards, section headers, and grids align strictly to the `16dp` left/right rails (`353dp` content width).
- **Vertical Rhythm**:
  - Group eyebrow (`13sp`) to its card: `6dp` bottom gap.
  - Adjacent cards in the same section: `10–12dp`.
  - Section to next section header: `22–24dp`.
  - Bottom scroll clearance on Dock pages: `110dp` (`68dp` Dock + `14dp` bottom offset + `~28dp` breathing room).
- **Shape / Squircle Radii (7-Tier Flutter Parity)**:
  - `--r-tag: 6dp` (inline semantic chip)
  - `--r-cell: 9dp` (schedule course block)
  - `--r-control: 10dp` (search box, input, stepper)
  - `--r-segment: 11dp` (segmented control container & thumb)
  - `--r-badge: 12dp` (36dp/40dp icon container)
  - `--r-card: 16dp` (standard content card & `PlainListGroup`)
  - `--r-dock: 22dp` (floating bottom dock) / `--r-sheet: 28dp` (modal bottom sheet top corners) / `--r-pill: 999dp`

---

## 5. Layout & Composition

1. **Single Focal Anchor**: Every screen has at most **one** `display`/`numStat`/`numReadout` anchor in the upper viewport. Page chrome (`AppBar` or eyebrow) never competes at equal size with the hero card.
2. **Dividerless Swiss Grouping (Zero `1px` Content Lines)**:
   - Inside a `PlainListGroup` (`--surface-lowest`, radius `16dp`, vertical padding `4dp`), rows separate via **`10dp` vertical padding (`50–54dp` row height)**, consistent left icon/text alignment, and a pressed/hover tonal container (`--surface-low` inset `6dp` with `10dp` radius)—**never** `border-bottom` or `0.5px` hairlines.
   - Structural hairlines are permitted **only** inside the 2D `Schedule` time-slot coordinate matrix where row/column alignment requires spatial guides (`rgba(120,125,135,0.12)`).
3. **Single-Responsibility Trailing Slot**: Each list row carries at most **one** trailing pattern:
   - Navigation: `[optional read-only value] + chevron`
   - Immediate toggle: `Switch` (never paired with a chevron)
   - Inline parameter: `Stepper` or `AppDropdown` pill
   - Read-only state: `StatusTag` or `tabular-nums` metric
   - Contextual help (`InfoPopoverButton`) sits **beside the row title**, never stuffed into `trailing`.
4. **Dual-View Schedule**: Weekly 7-column grid remains the default view; `今日议程` (Agenda) is a peer mode switched via `SegmentedControl`, never replacing the grid.

---

## 6. Components

- **Surfaces**:
  - `ContentCard` / `PlainListGroup`: `--surface-lowest`, `16dp` squircle, Light `0 1px 2px rgba(20,22,25,0.04)`, Dark `0 4px 16px -8px rgba(0,0,0,0.45)`, zero border.
  - `TonalTile`: `--surface-low`, `12–16dp` squircle, used for nested stats, search bars, or non-clickable readouts inside a card.
  - `GlassShell`: Floating Dock (`68dp` height, `22dp` radius) & scrolled `AppBar` (`56dp` height), `backdrop-filter: blur(22px) saturate(1.25)`, `--glass-fill` + `0.5dp` `--glass-rim`. On Impeller the Dock upgrades to liquid glass—an SDF-driven edge refraction layer composed `refraction(blur(source))` (`band 26dp`, `displacement 17dp`, `chroma 2.8dp`, specular highlight + rim darkening): blur relaxes to `≈0.5×` (`σ≈9.4dp`), fill compresses to `α0.08–0.14`, and the white rim thins to `0.35×` so the curved edge reads. Falls back to plain frosted glass when the shader is unavailable; refraction stays exclusive to `GlassTier.nav`.
- **Icon Badge (`ib`)**: `36 × 36 dp` (`12dp` radius, `20dp` stroke icon `1.8px`). Default list rows use `--surface-low` + `--ink-2`; only primary category anchors use `--brand-tint` + `--brand` or functional tints.
- **SegmentedControl**: Height `38dp` (touch target `48dp`), track `--surface-low`, radius `11dp`, active thumb `--surface-lowest` with subtle shadow (`0 1px 3px rgba(0,0,0,0.08)`), label `13.5sp / 600`, zero segment dividers.
- **Freshness & Cache Stamp**: Inline row or card header pill (`更新于 3 分钟前` · `缓存` warning dot when offline/stale), replacing developer jargon like `5 分钟内有效`.
- **Second Classroom Status & Enrollment**: 3-state representation driven by `sfbm`/`hdbm` (`已报名` `--success`, `未报名 · 报名中` `--brand`, `未报名 · 已截止` `--neutral`), paired with a native `我的二课` tab (`mobile/my` + `mobile/wdhd`), in-app manual enrollment (`mobile/bm`) / cancellation (`mobile/qxbm`), and authenticated WebView fallback for form-based activities and PC web portal (`/dekt/`).
- **Six-State Feedback Machine**:
  1. `Loading`: Shimmer-free `SkeletonBox` matching target card geometry (`--surface-low` pulse `0.55–0.90`).
  2. `Empty`: Calm icon (`44dp` circle) + factual conclusion (`暂无校园公告`) + optional subtle pull hint—**only** when server confirmed `0` items.
  3. `FetchFailed`: Distinct warning/error card (`公告拉取失败` + reason `校园网连接超时` + `重试` pill button `>= 44dp`)—**never** disguised as `Empty`.
  4. `StaleCacheBanner`: Compact top tonal bar (`当前显示 14:20 缓存数据 · 重试`) while keeping cached grades/schedule/card visible underneath.
  5. `AuthRequired`: Native `AuthRequiredView` card (`教务会话已过期` + `重新验证`), never exposing raw CAS H5 login pages.
  6. `EnvironmentNotice`: Non-blocking inline banner for proxy/WebVPN route fallback, never cold-start alarmist SnackBars.
- **Appearance & Personalization (`外观与个性化`)**: Theme mode, palette, wallpaper, effects, home content and app-icon settings live on a **single merged page**—no thumbnail preview box; a top-right **hold-to-preview** button fades in a 1:1 live home entity (wallpaper / fluid shader / home content / liquid-glass Dock inside `BackdropGroup`) while held, then restores the scroll position on release. **Retired toggles—never reintroduce**: `柔和强调色按钮`, `磨砂闪粉` (`frost_grain_enabled_v1` is a retired `GlassStyleController` key, pinned off at `restore()`; the texture + `frostGrainImage` call sites stay for structure guards), `亚克力材质` (always on), `课表卡片毛玻璃` preview switch. The `效果` group now holds only the fluid-shader toggle and its sliders; the `应用图标` group offers 4 fixed icon styles (each row shows a live mini icon preview; the retired `图标跟随主题色` / `深色模式深色图标` toggles are gone—users pick a style directly), switched through the `app_icon` channel over Android `<activity-alias>` with the actual alias flip deferred to `Activity.onStop` (disabling the alias that launched the foreground task bounces it to the launcher); dark variants render via `drawable-night`/`values-night` resource qualifiers and are color-system-derived (sail = seed tonalSpot T80, base = `_darkSeedTone` seed-tinted dark), not a crude invert.

---

## 7. Motion & Interaction

- **Touch Targets**: Minimum `44 × 44 dp` (`SegmentedControl` & primary buttons `48dp`).
- **Press Feedback**: Content cards & list rows scale `0.985` or shift background to `--surface-mid` within `90ms` (`Curves.easeOutCubic`), releasing in `160ms`.
- **Navigation Transitions**:
  - Top-level push: `MaterialPage` platform slide/fade with explicit `reverseCurve`.
  - Shell tab switch: New branch cross-fades over previous branch (`180ms`, **zero translation**, never fading the shell/dock itself).
- **Accessibility**: Respect system `disableAnimations` (`MediaQuery.disableAnimationsOf(context)`), collapsing transitions and pausing `HomeFluidBackground` shader clock immediately.

---

## 8. Voice & Brand

- **Identity**: `我的` tab header displays user name/avatar + static subtitle `嘉兴大学`—no student ID number watermark or exposed raw account strings in primary headers.
- **Copy Principle — User Action over System Internals**:
  - Write **what the number means and what the user can do**, not how the cache or gateway works.
  - Good: `更新于 刚刚` / `离线缓存 · 下拉刷新` / `报名由微信端「第二课堂」处理`
  - Banned: `5 分钟内有效` / `CAS Ticket 校验失败` / `回退 WebVPN 节点重试`
- **Honest Semantics**: Never conflate `已报名`, `已签到`, and `已认定学时`. Keep GPA and credit formulas verbatim from the academic system without invented conversion claims.

---

## 9. Anti-patterns

1. **NO Decorative Content Dividers**: Do not use `<hr>`, `Divider`, `VerticalDivider`, or `.row + .row::before { height: 0.5px }` inside settings groups, notice lists, grade lists, or function directories.
2. **NO Fabricated Product Capabilities**: Never add in-app registration CTAs (`立即报名` / `一键签到`) to Second Classroom, AI course recommendations, or automatic dorm top-up mutations that do not exist in production.
3. **NO Redrawn "As-Is" Mockups in Reviews**: Side-by-side comparison boards must use real device captures from `shots/light/*.png` or `shots/dark/*.png` on the left—never hand-coded approximations labeled "当前版".
4. **NO Empty-as-Error State Conflation**: Never reuse `Empty` copy (`暂无数据`) when a network request timed out or bounced.
5. **NO Unlisted Font Sizes or Heavy CJK Body**: Do not invent `12.5px`, `14px`, `17px` (outside `O2`), `18px`, or `34px` (outside `O4`), and never set CJK list row titles to `700/800`.
6. **NO Schedule Grid Deletion**: Never replace the 7-day weekly course grid with an agenda-only list; both views must coexist.
7. **NO Pink-Tinted Neutral Surfaces**: Never seed surface containers directly from `#8B1A2D`; keep scaffolds and cards neutral cool-gray/slate in Light, Dark, and AMOLED modes.
