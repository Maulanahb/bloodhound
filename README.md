# Bloodhound — Zero-Chromium Web QA, Visual Diff & Scraping Skill

[![CI](https://github.com/Maulanahb/bloodhound/actions/workflows/ci.yml/badge.svg)](https://github.com/Maulanahb/bloodhound/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

Bloodhound is an [Agent Skill](https://agentskills.io) for page audits, pixel comparisons, and structured extraction. It requires the [Blood Browser CLI](https://github.com/context-dot-dev/blood-browser) and either POSIX sh or PowerShell. The installed skill runs without Chromium, Node.js, Python, or ImageMagick. The optional benchmarks and development tests have separate prerequisites.

---

## What Bloodhound Does

1. **Choose a mode** with the [routing guide](./skills/bloodhound/SKILL.md). Request fields with `extract`, tables with `tables`, or article text with `markdown`. The guide also covers when to switch browsers.
2. **Audit a page** with `audit.ps1` or `audit.sh`. Three concurrent renders capture desktop light, desktop dark, and mobile light. The audit checks the following areas.
   - SEO (`title`, meta description, canonical, `<html lang>`, `viewport`, OG, JSON-LD, `noindex` traps)
   - Headings (`h1` count, skipped levels) & landmarks
   - Accessibility (broken images `naturalWidth === 0`, missing `alt`, unlabeled buttons/inputs including placeholder-only inputs, empty links, text contrast against WCAG AA thresholds in light & dark with CSS Color 4 `oklch()` parsing and alpha compositing, **mobile tap targets `<24px`**)
   - Responsive layout (exact desktop/mobile **horizontal overflow offending selectors**)
   - **Dark-mode verification** (compares effective canvas surface `body`/`html`/wrapper light vs `--dark` styles)
   - **CI gating & SARIF 2.1.0**: `--fail-on-warnings` (`exit 1` on any warning) and `--sarif` (`report.sarif`, rules `BH000`–`BH017`, ready for GitHub Code Scanning)
   - **Challenge page signals** & deduplicated unsettled-page `notes` / HTTP ≥ 400 errors
3. **Visual Regression Diff (`diff.ps1` / `diff.sh`)** — compares **two URLs** (e.g. prod vs `localhost`) or **two PNGs** using Blood Browser's built-in 2D `<canvas>` (`getImageData` + `toDataURL`), with repeatable **`--ignore x,y,w,h` mask regions** (rendered as a hatched cyan overlay) to exclude dynamic clocks/ads, outputting changed pixel count, `% diff`, changed bounding box, and a highlighted magenta `diff.png`.
4. **Budgeted MCP & Zero-LLM Script Templates** — verified 24-tool MCP loop (`limit`/`offset` + short `e1` refs), `agent --no-llm --save flow.js` recorder, and Windows WSL2 `--exec` hardening.

---

## Visual Showcase (Rendered by Blood Browser)

Generated directly with [bench/gen-assets.sh](./bench/gen-assets.sh) using Blood Browser itself (zero Chromium, zero ImageMagick):

| Desktop Light Audit | Desktop Dark Verification | Masked Diff (`--ignore` cyan hatch) |
| :---: | :---: | :---: |
| ![Desktop light mode audit](./assets/demo-light.png) | ![Desktop dark mode audit](./assets/demo-dark.png) | ![Masked visual regression diff](./assets/demo-diff.png) |

---

## Choosing a tool

| Task | Suggested tool |
| --- | --- |
| Read static JSON or plain text | `curl` or PowerShell |
| Extract a few fields from a rendered page, audit layout, or compare PNGs | Bloodhound with Blood Browser |
| Check Chromium rendering, WebGL, media, or an existing signed-in session | Playwright or an authorized browser session |

## Reproduce the measurements

[bench/compare.cjs](./bench/compare.cjs) compares two fresh processes extracting the same two headings from [one local fixture](./tests/fixtures/clean-dark.html). Both must return the expected JSON. The script alternates execution order, discards one warmup per tool and reports medians over five runs.

| One WSL2 Ubuntu run, Node 22.22.1 | Wall time | Max RSS | JSON tokens |
| --- | ---: | ---: | ---: |
| Blood Browser CLI 0.1.1 | 20.9 ms | 13.6 MiB | 13 |
| Playwright 1.66.1 with Chromium headless shell | 627.8 ms | 126.5 MiB | 13 |

Wall time includes process startup and shutdown, including Node for the Playwright command. GNU time reports the largest individual process RSS. Combined process-tree memory, warm browser sessions, and performance on other sites can differ substantially.

The same page yielded **510 tokens of rendered HTML**, **44 of Markdown** and **13 of heading JSON** using `o200k_base`. The smaller outputs contain less information. Equal JSON yielded equal token counts. These measurements exclude prompts and tool overhead.

On Linux or WSL, use GNU time, a native `blood-browser` executable, Node.js and Chromium's system libraries. Install the optional comparison tools in a temporary directory.

```sh
bench_dir=$(mktemp -d)
npm install --prefix "$bench_dir" playwright@1.66.1 js-tiktoken@1.0.21
export PLAYWRIGHT_BROWSERS_PATH="$bench_dir/browsers"
"$bench_dir/node_modules/.bin/playwright" install chromium --only-shell
NODE_PATH="$bench_dir/node_modules" node bench/compare.cjs
```

The separate [audit benchmark](./bench/bench.sh) uses Python 3 for its local server. It compares five sequential browser calls with three combined parallel calls. On the same host, the median went from 68 to 26 ms with no added latency and from 820 to 176 ms with 150 ms added per request.

```sh
sh bench/bench.sh --runs 5
sh bench/bench.sh --runs 5 --latency-ms 150
```

---

## Prerequisites

Install **Blood Browser** first:
- **Linux / macOS / WSL:**
  ```sh
  curl -fsSL https://raw.githubusercontent.com/context-dot-dev/blood-browser/main/install.sh | sh
  ```
- **Windows:** upstream `blood-browser v0.1.1` officially ships **Linux (`x86_64`, `arm64`) and macOS (`arm64`)** binaries only. Install inside **WSL2 (e.g., Ubuntu)** and expose `blood-browser.cmd` (`wsl.exe -d Ubuntu --exec /home/<user>/.local/bin/blood-browser %*`), which Bloodhound's `.ps1` scripts unwrap automatically.

---

## Install Bloodhound

### Option 1: Agent Skills CLI
```sh
npx skills add Maulanahb/bloodhound
```

### Option 2: Native Installers (Global or Project-Scoped)
```sh
# Linux / macOS / WSL (auto-detects Antigravity, Claude Code, Codex, OpenCode, Cursor, ~/.agents)
./install.sh
./install.sh --project          # Install into ./.agents/skills & ./.claude/skills for a repo/T3 Code
```
```powershell
# Windows PowerShell
.\install.ps1
.\install.ps1 -Project          # Project-scoped install
```

### Option 3: Claude Code Plugin Marketplace
```text
/plugin install bloodhound --marketplace Maulanahb/bloodhound
```

---

## Quick Demos

### 1. Parallel Single-Pass Web QA Audit (WCAG Contrast + CI Gate + SARIF)
```powershell
# Windows PowerShell
.\skills\bloodhound\scripts\audit.ps1 -Url "https://example.com" -OutDir ".\bh-audit"
.\skills\bloodhound\scripts\audit.ps1 -Url "http://localhost:3000" -NoScreenshots -FailOnWarnings -Sarif
```
```sh
# Linux / macOS / WSL
./skills/bloodhound/scripts/audit.sh "https://example.com" "./bh-audit"
./skills/bloodhound/scripts/audit.sh --no-screenshots --fail-on-warnings --sarif "http://localhost:3000" "./bh-audit"
```

The audit checks eligible text throughout the DOM and reports the five lowest failing ratios per mode. Inspect `checkedCount`, `skippedCount` and `failCount` in `a11y.contrast.light` and `dark`. Complex backgrounds, blending and other indeterminate cases may be skipped. Link-name checks cover text, ARIA labels and references, image alternatives, and title fallback. These heuristics cannot certify WCAG conformance or replace an accessibility tree review.

#### Reading the report in 0.5.0

Check `ok` first. A completed audit can have findings and still return `ok: true`. With the warning gate enabled, any finding in any view causes exit 1, including a render note. By default completed audits return 0. A failed audit writes `ok: false` and, when requested, a BH000 SARIF error.

`report.json` keeps the original fields and adds `schemaVersion: "1.0"`, `findings` and `coverage.passes`. Each finding names the rule, kind, severity, confidence, affected views and evidence. One group may represent many elements. The count covers all detections in that view and up to five samples are shown. The same rule, kind and evidence across views produce one warning and one SARIF result.

For example, text that becomes hard to read only on a phone produces a finding like this one.

```json
{
  "ruleId": "BH016",
  "kind": "contrast-light",
  "severity": "warning",
  "confidence": "medium",
  "message": "Low color contrast (light): 1 text element(s) below WCAG AA (lowest 1.16:1 on p#price)",
  "passes": ["mobile-light"],
  "evidence": {
    "count": 1,
    "samples": [{"selector": "p#price", "ratio": 1.16, "required": 4.5}]
  }
}
```

Use `ruleId` and `kind` for automation. Read `coverage.passes` for each view's HTTP status and contrast counts. The legacy `a11y.contrast.totalFailCount` still sums the two desktop views. It can be zero in the mobile example above. Previously hidden mobile and dark-mode issues can now fail CI.

#### GitHub Code Scanning (SARIF 2.1.0)
```yaml
- name: Run Bloodhound QA audit
  run: sh skills/bloodhound/scripts/audit.sh --sarif --fail-on-warnings "https://example.com" "./bh-audit"
- name: Upload SARIF to GitHub Code Scanning
  if: always()
  uses: github/codeql-action/upload-sarif@v3
  with:
    sarif_file: bh-audit/report.sarif
```

### 2. Visual Regression Diff (URL vs URL or PNG vs PNG)
```powershell
# Compare production vs local dev server, masking dynamic regions
.\skills\bloodhound\scripts\diff.ps1 -Left "https://example.com" -Right "http://localhost:3000" -Ignore "764,15,164,38" -FailOverPercent 1.0 -OutDir ".\bh-diff"

# Or compare two existing screenshots (comma-separate multiple -Ignore regions in PowerShell)
.\skills\bloodhound\scripts\diff.ps1 -Left ".\before.png" -Right ".\after.png" -Ignore "0,0,200,60","400,300,120,40" -OutDir ".\bh-diff"
```
```sh
./skills/bloodhound/scripts/diff.sh --ignore 764,15,164,38 --fail-over 1.0 "https://example.com" "http://localhost:3000" "./bh-diff"
./skills/bloodhound/scripts/diff.sh --ignore 0,0,200,60 --ignore 400,300,120,40 "./before.png" "./after.png" "./bh-diff"
```

The per-channel threshold defaults to 10. The percentage gate fails only when the unrounded percentage of changed, unmasked pixels is greater than the configured limit. For exact equality, use `--threshold 0 --fail-over 0` or `-Threshold 0 -FailOverPercent 0`.

### 3. Host & MCP Readiness Check
```powershell
.\skills\bloodhound\scripts\doctor.ps1
```
```sh
./skills/bloodhound/scripts/doctor.sh
```

---

## Repository Layout

```text
bloodhound/
├── .github/workflows/ci.yml               # 3-OS CI: Ubuntu, macOS 15, Windows (PS 5.1 & pwsh 7)
├── assets/                                # Dogfooded PNG showcase & social preview (Blood Browser rendered)
├── plugin.json                            # Antigravity plugin manifest
├── .claude-plugin/
│   ├── plugin.json                        # Claude Code plugin manifest
│   └── marketplace.json                   # Claude Code marketplace catalog
├── install.sh / install.ps1               # Zero-dep global & --project cross-agent installers
├── bench/
│   ├── bench.sh                           # Reproducible sequential vs parallel audit benchmark
│   ├── compare.cjs                        # Optional Playwright and token comparison
│   └── gen-assets.sh                      # Zero-dep generator for assets/*.png showcase images
├── tests/
│   ├── run-tests.sh                       # Offline Unix/POSIX regression test suite
│   ├── run-tests.ps1                      # Offline mock-based Windows PS 5.1 & pwsh 7 test suite
│   └── fixtures/                          # Local HTML QA, contrast, dark-mode, anti-bot, injection & diff fixtures
└── skills/bloodhound/
    ├── SKILL.md                           # Compact high-signal Agent Skill
    ├── references/
    │   ├── cli-cheatsheet.md              # Verified CLI flags, --actions, extract, serve, exit codes
    │   └── mcp-and-scripts.md             # 24 MCP tools, zero-LLM recorder & run templates
    └── scripts/
        ├── audit-report.js                # Shared findings, coverage, summary and SARIF
        ├── audit.sh / audit.ps1           # Parallel 3-pass visual + SEO + a11y + contrast + SARIF audit
        ├── audit-checks.js                # Zero-dep in-page DOM/contrast/layout/anti-bot/tap-target checks
        ├── diff.sh / diff.ps1             # Zero-dep 2D Canvas pixel diff with --ignore masks
        ├── diff-pixels.js                 # Shared pixel comparison and percentage gate
        └── doctor.sh / doctor.ps1         # Host, WSL2 wrapper, fonts, TLS roots & MCP check
```

## Changelog & License

- Release history: [CHANGELOG.md](./CHANGELOG.md)
- License: [MIT](./LICENSE)
