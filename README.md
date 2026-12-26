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
   - Accessibility (broken images `naturalWidth === 0`, missing `alt`, unlabeled buttons/inputs including placeholder-only inputs, empty links, **mobile tap targets `<24px`**)
   - Responsive layout (exact desktop/mobile **horizontal overflow offending selectors**)
   - **Dark-mode verification** (compares effective canvas surface `body`/`html`/wrapper light vs `--dark` styles)
   - **Anti-bot / consent interstitial detection** & deduplicated unsettled-page `notes` / HTTP ≥ 400 errors
3. **Zero-Dependency Visual Regression Diff (`diff.ps1` / `diff.sh`)** — compares **two URLs** (e.g. prod vs `localhost`) or **two PNGs** using Blood Browser's built-in 2D `<canvas>` (`getImageData` + `toDataURL`), outputting changed pixel count, `% diff`, changed bounding box, and a highlighted magenta `diff.png`.
4. **Budgeted MCP & Zero-LLM Script Templates** — verified 24-tool MCP loop (`limit`/`offset` + short `e1` refs), `agent --no-llm --save flow.js` recorder, and Windows WSL2 `--exec` hardening.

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

### 1. Parallel Single-Pass Web QA Audit
```powershell
# Windows PowerShell
.\skills\bloodhound\scripts\audit.ps1 -Url "https://example.com" -OutDir ".\bh-audit"
.\skills\bloodhound\scripts\audit.ps1 -Url "http://localhost:3000" -NoScreenshots
```
```sh
# Linux / macOS / WSL
./skills/bloodhound/scripts/audit.sh "https://example.com" "./bh-audit"
./skills/bloodhound/scripts/audit.sh --no-screenshots "http://localhost:3000"
```

### 2. Zero-Dependency Visual Regression Diff (URL vs URL or PNG vs PNG)
```powershell
# Compare production vs local dev server
.\skills\bloodhound\scripts\diff.ps1 -Left "https://example.com" -Right "http://localhost:3000" -OutDir ".\bh-diff"

# Or compare two existing screenshots
.\skills\bloodhound\scripts\diff.ps1 -Left ".\before.png" -Right ".\after.png" -OutDir ".\bh-diff"
```
```sh
./skills/bloodhound/scripts/diff.sh "https://example.com" "http://localhost:3000" "./bh-diff"
./skills/bloodhound/scripts/diff.sh "./before.png" "./after.png" "./bh-diff"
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
├── .github/workflows/ci.yml               # ShellCheck, pwsh AST, manifest/link & offline tests
├── plugin.json                            # Antigravity plugin manifest
├── .claude-plugin/
│   ├── plugin.json                        # Claude Code plugin manifest
│   └── marketplace.json                   # Claude Code marketplace catalog
├── install.sh / install.ps1               # Zero-dep global & --project cross-agent installers
├── bench/
│   └── bench.sh                           # Reproducible sequential vs parallel audit benchmark
├── tests/
│   ├── run-tests.sh                       # Offline 13-scenario regression test suite
│   └── fixtures/                          # Local HTML QA, dark-mode, anti-bot, injection & diff fixtures
└── skills/bloodhound/
    ├── SKILL.md                           # Compact high-signal Agent Skill
    ├── references/
    │   ├── cli-cheatsheet.md              # Verified CLI flags, --actions, extract, serve, exit codes
    │   └── mcp-and-scripts.md             # 24 MCP tools, zero-LLM recorder & run templates
    └── scripts/
        ├── audit.sh / audit.ps1           # Parallel 3-pass visual + SEO + a11y + dark-mode audit
        ├── audit-checks.js                # Zero-dep in-page DOM/layout/anti-bot/tap-target checks
        ├── diff.sh / diff.ps1             # Zero-dep 2D Canvas pixel visual regression diff
        └── doctor.sh / doctor.ps1         # Host, WSL2 wrapper, fonts, TLS roots & MCP check
```

## Changelog & License

- Release history: [CHANGELOG.md](./CHANGELOG.md)
- License: [MIT](./LICENSE)
