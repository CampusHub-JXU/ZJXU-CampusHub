# Implementation Handoff — JXUC Design System v2

> Paste or reference this file when generating or reviewing new To-Be artifacts in OpenDesign (`jxuc-as-is-cd54`) or preparing Phase 1 Flutter theme tokens.

## 1. Authoritative Files to Read First

1. `DESIGN.md` — Binding tokens: Light/Dark/AMOLED colors, 8-hue schedule palette, 7+4 base typography, `O1–O5` whitelisted overrides, 7-tier radii, dividerless layout, and 6-state machine.
2. `design-contract.md` — Keep / Change / Do-not-copy boundaries and P0 review gates.
3. `ds-v2.css` — Canonical CSS implementation of v2 variables, `[data-theme="light|dark|amoled"]`, surfaces, typography, controls, and states.
4. `ds-v2-components.html` & `ds-v2-examples.html` — Reference component catalog and `385 × 837 dp` scenario exemplars.
5. `shots/light/*.png` & `shots/dark/*.png` — Real-device As-Is baseline evidence (mandatory left column in any comparison board).

## 2. Non-Negotiable Constraints

- **Viewport**: `385 × 837 dp` (`1px = 1dp`), outer rail `16px`, bottom Dock clearance `96px`.
- **Material & Dividers**:
  - Glass (`backdrop-filter: blur(22px)`) **only** on `.ds-dock`, `.ds-topbar.glass`, and floating overlays.
  - Content uses `.ds-card` (`--surface-lowest`, `16px` radius) and `.ds-tile` (`--surface-low`, `12px` radius).
  - **Zero `1px`/`0.5px` dividers in content lists**—only the 2D Schedule slot matrix may render coordinate grid lines.
- **Typography**:
  - Base CJK/Latin: `36/700` · `26/700` · `19/600` · `16/500` · `15/400` · `13/600|400` · `11/600`.
  - Tabular Numerals (`Inter`, `tabular-nums`): `68/700` · `46/700` · `24/700` + explicit `.t-unit` (`14/500` or `12/500`).
  - Whitelisted Overrides **only**:
    - `O1` Schedule Grid (`11.5/600` title, `10/500` room, `12/700` slot, `9.5/400` slot time, `12/600` + `10.5/400` day header)
    - `O2` Long-Form Article (`17/400/1.75`)
    - `O3` Multi-Column Compact Metric (`20/700` + `12/500` unit)
    - `O4` Adaptive Hero Course Name (`34/700` ≤6 chars, `28/700` 7–11 chars, `22/600` ≥12 chars)
    - `O5` Scale-Locked Chrome (`13.5/600` segment, `16/600` topbar, `11/600` dock/tag)
- **Product Honesty**:
  - Keep 3-tab Dock unchanged until `T0-a` is decided.
  - Schedule must default to the 7-day weekly grid with `周视图 | 今日议程` `SegmentedControl`.
  - Second Classroom is read-only (`已报名` / `未报名 · 报名中` / `未报名 · 已截止`); **no** `"立即报名"` CTA.
  - `My` tab subtitle is `"嘉兴大学"` only (no student ID number).
  - Never merge `Empty` with `FetchFailed`; always show `StaleCacheBanner` above cached content when refresh fails.

## 3. Scope Discipline

- Do **not** touch `lib/` Flutter production files until the user explicitly approves transitioning from OpenDesign validation to code implementation.
- Do **not** overwrite As-Is files (`home.html`, `as-is.css`, `shots/*`) or mass-rewrite existing `to-be-*.html` pages unless requested; build or migrate against `ds-v2.css` incrementally.

## 4. Acceptance Proof ("First Artifact Should Prove...")

1. **Component Library (`ds-v2-components.html`)** renders cleanly in Light, Dark, and AMOLED themes, demonstrating all surface tiers, the 8-hue schedule palette, base + `O1–O5` typography, dividerless `PlainListGroup` + single-trailing-slot controls, and all 6 state views.
2. **Scenario Examples (`ds-v2-examples.html`)** prove on exact `385 × 837 dp` phone frames that:
   - Home handles long 14-char course titles (`O4`) and 2-up decimal balances (`O3`) in both Light and Dark modes without crowding or dividers;
   - Schedule's 7-column grid (`O1`) is crisp and paired with an interactive `周视图 / 今日议程` segmented toggle;
   - Dividerless Settings groups, `FetchFailed` vs `Empty` notices, and read-only Second Classroom cards remain immediately scannable.
