# Bloodhound — Zero-Chromium Web QA, Visual Diff & Scraping Skill

[![CI](https://github.com/Maulanahb/bloodhound/actions/workflows/ci.yml/badge.svg)](https://github.com/Maulanahb/bloodhound/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

An ultra-light, **zero-dependency** Agent Skill & Cross-Agent Plugin powered by [Blood Browser](https://github.com/context-dot-dev/blood-browser) — the ~26 MB single-file headless browser written from scratch in [Blood](https://blood-lang.org) (no Chromium, ~10 MB RAM, ~20 ms launch).

Built to the [Agent Skills](https://agentskills.io) open standard: works across **Antigravity**, **Claude Code**, **OpenAI Codex**, **T3 Code (ACP)**, **Cursor**, **OpenCode**, **Windsurf**, and 70+ coding agents.

---

## What Bloodhound Does

AI coding agents burn gigabytes of RAM and thousands of tokens spinning up Chromium or dumping raw HTML. **Bloodhound** sniffs out web issues and extracts clean data with **zero external dependencies** (no `node_modules`, no Python, no Playwright, no ImageMagick):

1. **Token-Smart Mode Routing & Honest Escalation Matrix** — routes automatically to `--prefer-markdown`, nested typed `extract --spec`, `tables --format csv`, CLI `--actions`, or parallel `-j` crawling, while clearly telling agents when to escalate (Cloudflare Turnstile, WebGL, media playback).
2. **Parallel Single-Pass Web QA Audit (`audit.ps1` / `audit.sh`)** — runs **3 concurrent single-pass `render --outputs screenshot,data`** loads (**2.48× faster** at 0 ms local latency: 62 ms → 25 ms; **4.70× faster** at 150 ms simulated latency: 822 ms → 175 ms; median of 5 runs via [bench/bench.sh](./bench/bench.sh) on WSL2 Ubuntu with `blood-browser 0.1.1` — exact speedup varies by host CPU and network) capturing deterministic **Desktop Light, Desktop Dark, and Mobile** PNGs while checking:
   - SEO (`title`, meta description, canonical, `<html lang>`, `viewport`, OG, JSON-LD, `noindex` traps)
   - Headings (`h1` count, skipped levels) & landmarks
   - Accessibility (broken images `naturalWidth === 0`, missing `alt`, unlabeled buttons/inputs including placeholder-only inputs, empty links, **WCAG 2.1/2.2 AA color contrast** in light & dark with CSS Color 4 `oklch()` parsing and alpha compositing, **mobile tap targets `<24px`**)
   - Responsive layout (exact desktop/mobile **horizontal overflow offending selectors**)
   - **Dark-mode verification** (compares effective canvas surface `body`/`html`/wrapper light vs `--dark` styles)
   - **CI gating & SARIF 2.1.0**: `--fail-on-warnings` (`exit 1` on any warning) and `--sarif` (`report.sarif`, rules `BH000`–`BH017`, ready for GitHub Code Scanning)
   - **Anti-bot / consent interstitial detection** & deduplicated unsettled-page `notes` / HTTP ≥ 400 errors
3. **Zero-Dependency Visual Regression Diff (`diff.ps1` / `diff.sh`)** — compares **two URLs** (e.g. prod vs `localhost`) or **two PNGs** using Blood Browser's built-in 2D `<canvas>` (`getImageData` + `toDataURL`), with repeatable **`--ignore x,y,w,h` mask regions** (rendered as a hatched cyan overlay) to exclude dynamic clocks/ads, outputting changed pixel count, `% diff`, changed bounding box, and a highlighted magenta `diff.png`.
4. **Budgeted MCP & Zero-LLM Script Templates** — verified 24-tool MCP loop (`limit`/`offset` + short `e1` refs), `agent --no-llm --save flow.js` recorder, and Windows WSL2 `--exec` hardening.

---

## Visual Showcase (Rendered by Blood Browser)

Generated directly with [bench/gen-assets.sh](./bench/gen-assets.sh) using Blood Browser itself (zero Chromium, zero ImageMagick):

| Desktop Light Audit | Desktop Dark Verification | Masked Diff (`--ignore` cyan hatch) |
| :---: | :---: | :---: |
| ![Desktop light mode audit](./assets/demo-light.png) | ![Desktop dark mode audit](./assets/demo-dark.png) | ![Masked visual regression diff](./assets/demo-diff.png) |

---

## Bloodhound (Blood Browser) vs Alternatives

| Tool | Footprint | Best For | Don't Use When |
| --- | --- | --- | --- |
| **Bloodhound + Blood Browser** | ~26 MB binary, ~10–30 MB RAM | Fast JS scraping, deterministic QA audits, parallel crawls, zero-dep visual diffs, budgeted MCP | Active Cloudflare/Akamai bot walls, WebGL/3D canvas, video playback |
| **Playwright / Chrome DevTools** | ~270+ MB Chromium, ~200–960 MB RAM | Full browser parity, WebGL, media, real user profile/DevTools | High-volume scraping or fast low-RAM agent loops |
| **Firecrawl** | Hosted API | Managed anti-bot bypass, site-wide crawls/search | Offline/local `localhost` dev QA or zero-cost local runs |
| **`curl`** | Built-in | Raw JSON APIs, static text | Any page needing JS execution, layout, or screenshots |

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

### Option 1: Universal Agent Skills CLI (70+ Coding Agents)
```sh
npx skills add Maulanahb/bloodhound
```

### Option 2: Zero-Dependency Native Installers (Global or Project-Scoped)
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

### 2. Zero-Dependency Visual Regression Diff (URL vs URL or PNG vs PNG)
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
│   └── gen-assets.sh                      # Zero-dep generator for assets/*.png showcase images
├── tests/
│   ├── run-tests.sh                       # Offline 17-scenario Unix/POSIX regression test suite
│   ├── run-tests.ps1                      # Offline mock-based Windows PS 5.1 & pwsh 7 test suite
│   └── fixtures/                          # Local HTML QA, contrast, dark-mode, anti-bot, injection & diff fixtures
└── skills/bloodhound/
    ├── SKILL.md                           # Compact high-signal Agent Skill
    ├── references/
    │   ├── cli-cheatsheet.md              # Verified CLI flags, --actions, extract, serve, exit codes
    │   └── mcp-and-scripts.md             # 24 MCP tools, zero-LLM recorder & run templates
    └── scripts/
        ├── audit.sh / audit.ps1           # Parallel 3-pass visual + SEO + a11y + contrast + SARIF audit
        ├── audit-checks.js                # Zero-dep in-page DOM/contrast/layout/anti-bot/tap-target checks
        ├── diff.sh / diff.ps1             # Zero-dep 2D Canvas pixel diff with --ignore masks
        └── doctor.sh / doctor.ps1         # Host, WSL2 wrapper, fonts, TLS roots & MCP check
```

## Changelog & License

- Release history: [CHANGELOG.md](./CHANGELOG.md)
- License: [MIT](./LICENSE)
