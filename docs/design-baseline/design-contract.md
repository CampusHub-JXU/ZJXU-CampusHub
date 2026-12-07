# Design Contract — JXU-CampusHub Design System v2

## 1. Goal & Target Artifacts

- **Goal**: Establish a complete, enforceable To-Be Design System (`v2`) and validate it first through a **standalone token/component library (`ds-v2-components.html`) and targeted multi-scenario examples (`ds-v2-examples.html`)** before refactoring all 8 full-screen prototypes or touching Flutter production code.
- **Audience**: Jiaxing University students using JXU-CampusHub (`385 × 837 dp` mobile viewport, Light / Dark / AMOLED modes) and the engineering/design agents implementing the redesign.
- **Immediate Scope Boundary**:
  - **In scope now**: `DESIGN.md`, `design-contract.md`, `implementation-handoff.md`, `ds-v2.css`, `ds-v2-components.html`, `ds-v2-examples.html`, and OpenDesign desktop project sync (`jxuc-as-is-cd54`).
  - **Deferred**: Mass-rewriting the existing 8 `to-be-*.html` / `to-be-ios27-*.html` screens, `T0-a/b/c` architecture spikes, and any edits under `lib/`.

---

## 2. Evidence Used

| Source | Type | Confidence | Key Finding Used in Contract |
|---|---|---|---|
| User direction & OpenChamber confirmation | User input | `provided` | Locked **Apple Glass Shell × Swiss Dividerless Content** and **Lightweight CJK Rhythm + Strong Tabular Numerals + 5 Whitelisted Overrides**; instructed to build component library & examples first rather than mass-refactoring. |
| `AGENTS.md` + `test/structure/decorative_dividers_test.dart` + `design_ratchet_test.dart` | Repo invariants | `observed` | Content areas ban decorative dividers; 7-tier squircle radii (`6/9/10/11/12/16/22/28`), `BackdropFilter.grouped` glass shell, My tab subtitle `"嘉兴大学"` only, Second Classroom read-only `sfbm`/`hdbm`. |
| `lib/core/theme/{app_typography,app_design_tokens,app_theme_builder,surface_material}.dart` | Production tokens | `observed` | Neutral-seed M3 Light/Dark/AMOLED `ColorScheme`; bundled `Inter` Latin/numeral subset; existing ratchet exceptions in `schedule_course_cell.dart`, `home_primary_status_hero.dart`, `home_asset_strip.dart`, and `app_dropdown.dart` prove why rigid 7-size rules fail without controlled overrides. |
| `docs/design-baseline/{ui-audit,design-debt-report,component-inventory,screen-inventory}.md` + `shots/{light,dark}/*.png` | Phase 0 real-device audit | `observed` | D1–D8 debt: 4-state coverage in only `5/41` screens; Notice Center conflated initial fetch failure with Empty (`17-notice-inbox-empty.png` vs `50-notice-inbox.png`); `51-notice-detail.png` (`~17sp / 1.75`) is the best long-form reading surface; trailing slot overload in Settings. |
| `jxuc-as-is-cd54/{to-be.css,ios27.css,type-candidates.css,JXUC-LAYOUT-NOTES.md}` | Prior canvas explorations | `observed` | `to-be-system.md` v0 lacked Dark/AMOLED, flattened radii to 4 tiers, used overly heavy `700/600` CJK list weights, and banned needed micro-scales; `ios27.css` improved glass chrome and lighter `500` row weights but introduced banned `0.5px` row hairlines, radial color washes, and competing `34/28/17/12` ad-hoc sizes. |
| `numUnit` (`14sp`/`12sp`) & `O4` length thresholds (`≤6` / `7–11` / `≥12` chars) | Ergonomic calibration | `inferred` | Derived from `353dp` inner card width (`385 - 32`) and real JXU course title lengths so hero titles wrap to at most 2 lines without clipping. |

---

## 3. Reference Semantics: Keep / Change / Do Not Copy

| Reference Source | Keep | Change | Do Not Copy |
|---|---|---|---|
| **Production Flutter Theme & `AGENTS.md`** | Neutral-seed Light/Dark/AMOLED surface hierarchy; JXU Crimson `#8B1A2D` accent; zero content dividers; 7-tier squircle shape vocabulary; bundled `Inter` tabular numerals; real data & read-only Second Classroom rules. | Replace ad-hoc hardcoded `fontSize:` exceptions with explicit `O1–O5` semantic sub-tokens; upgrade 4-state coverage to a strict 6-state feedback machine; lighten CJK row weights from `600/700` to `500`. | Legacy multi-card drift (`4` overlapping card wrappers), system-centric cache copy (`5 分钟内有效`), or silent section disappearance on Home. |
| **`to-be.css` / `to-be-system.md` (v0)** | `385 × 837 dp` frame geometry; crisp neutral scaffold (`#F3F4F6` / `#FFFFFF`); semantic status tint pairs (`brand`, `success`, `warning`, `danger`, `neutral`); `16dp` horizontal alignment rail. | Restore missing radii (`cell 9`, `control 10`, `segment 11`, `dock 22`, `sheet 28`); add Dark & AMOLED tokens; step down `display` (`40/800 → 36/700`), `section` (`20/700 → 19/600`), `rowTitle` (`16/600 → 16/500`); introduce `numUnit` and `O1–O5`. | Rigid ban on schedule/reading/compact overrides; missing dark-mode specification; replacing Schedule week grid with agenda-only list. |
| **`ios27.css` / `type-candidates.html`** | Translucent floating Dock & scrolled Topbar craftsmanship (`blur + subtle specular rim`); lighter `500` CJK row titles for effortless scanning; clear single-focal-point page headers. | Flatten `22dp` content cards back to `16dp` squircle (`22dp` belongs to floating Dock); remove background radial color washes from data pages so neutral cards stay crisp. | `.group.rowlist .row + .row::before` `0.5px` row separators (violates repository divider contract); fabricated Second Classroom `"立即报名"` CTA; hand-drawn `"As-Is"` comparison columns. |

---

## 4. Final Design Stance

JXU-CampusHub v2 uses an **Apple Glass Shell × Swiss Dividerless Content** architecture: floating navigation and transient overlays employ restrained grouped blur with a `0.5dp` specular rim, while scrollable content relies exclusively on neutral tonal planes (`Light` / `Dark` / `AMOLED`), strict `16dp` alignment rails, and calibrated vertical whitespace—with zero decorative dividers. Typography pairs **lightweight CJK hierarchy (`700` titles, `600` sections, `500` row titles, `400` prose)** with **high-contrast `Inter` tabular numerals (`68 / 46 / 24` + explicit `14/12` units)**, governed by **five whitelisted structural overrides (`O1` Schedule Grid, `O2` Long-Form Reading, `O3` Compact Multi-Column Metric, `O4` Adaptive Hero Course Title, `O5` Scale-Locked Chrome)** and a **6-state feedback model** that strictly separates `Empty` from `FetchFailed` and `StaleCache`.

---

## 5. Risks & Explicit Unknowns

1. **Dividerless Long-List Scannability**: Without `0.5px` separators, dense settings/grade rows can blur together if vertical padding is too tight or trailing alignments drift. *Mitigation*: Enforce `50–54dp` row height, `36dp` left icon badges or strict left rail, single-slot right alignment, and max `5–6` rows per logical group.
2. **Android System Font Scaling (`115%–135%`)**: `O1` (Schedule grid) and `O5` (Dock/Segmented chrome) require explicit `MediaQuery.textScaler` clamping in Flutter so large-font users get readable `O2` prose and `rowTitle` lists without breaking fixed-width grids.
3. **Deferred Architecture Spikes (`T0-a/b/c`)**: Navigation slot finalization (`T0-a`), WebView dark-mode shell wrapper (`T0-b`), and `BackdropFilter.grouped` frame-time profiling (`T0-c`) remain open and must be settled before Phase 2 Flutter implementation.

---

## 6. Quality Gate Checklist (P0)

- [x] `DESIGN.md` uses the exact 9 standard OpenDesign headings.
- [x] Light, Dark, and AMOLED tokens are all explicitly specified with neutral surfaces (no pink cast).
- [x] Every typography override (`O1`–`O5`) has an exact numeric spec, scope boundary, and `textScaler` rule.
- [x] Zero decorative dividers appear inside content cards or list groups in `ds-v2.css`, `ds-v2-components.html`, and `ds-v2-examples.html`.
- [x] `FetchFailed`, `StaleCacheBanner`, and `Empty` are visually and structurally distinct components.
- [x] Second Classroom examples show read-only `sfbm`/`hdbm` status with zero in-app sign-up buttons, and Schedule examples preserve the 7-day weekly grid alongside the Agenda toggle.
