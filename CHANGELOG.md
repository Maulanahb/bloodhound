# Changelog

All notable changes to **Bloodhound** are documented in this file.

## [0.3.0] - 2026-12-26

### Added
- **Reproducible benchmark (`bench/bench.sh`)**: compares median runtime of legacy 5-pass sequential audits vs Bloodhound's 3-pass parallel single-pass audits, supporting `--runs N` and optional `--latency-ms MS` simulated network delay.
- **Offline 13-scenario regression suite (`tests/run-tests.sh` + `tests/fixtures/`)**: local loopback HTTP test harness covering `doctor.sh`, missing option values, unknown flags, invalid numeric/viewport args, unreachable host failure reports, clean dark-mode resolution, full buggy-page detection + deduplicated settle notes, anti-bot detection, shell-injection safety, `--no-screenshots`, identical/different visual diffs (`--fail-over`), and `--project` install/uninstall + benchmark smoke test.
- **GitHub Actions CI (`.github/workflows/ci.yml`)**: caches `blood-browser v0.1.1` on `ubuntu-latest` and runs `shellcheck -s sh`, `pwsh` AST syntax checks, manifest/version/`agentskills.io`/relative-link validation, and the 13-scenario regression suite.
- **Structured error `report.json` (`ok: false`)**: `audit.sh` and `audit.ps1` now reap all 3 parallel passes on failure, preserve the highest non-zero exit code (`4`/`5`/`6`), print a clear stderr summary, and write structured failure metadata to `report.json`.
- **WCAG sample reporting**: `audit-checks.js` adds `unlabeledButtonSamples` and `unlabeledInputSamples` (explicitly tagging `(placeholder-only)` inputs).

### Fixed
- **Critical silent CI failure on invalid args (`diff.sh`, `diff.ps1`, `audit.sh`, `audit.ps1`, `install.sh`)**: strictly validates `--threshold` (`0..255`), `--fail-over` (`0..100`), `--viewport` (`1..16384`), `--timeout` (`1..600000`), and `--settle-ms` (`1..3600000`), rejects missing option values and unknown `-*` flags with `exit 2` (eliminating `$2: parameter not set`), supports `--opt=value`, and verifies non-null JSON & PNG magic header (`89504e47`, >67 bytes) before exiting `0`.
- **Single-pass Canvas diff in `diff.sh`**: runs the pixel diff loop once instead of twice and avoids deleting user input PNGs when `Left`/`Right` shares the output directory and capture fails.
- **Deduplicated render `notes`**: merges identical render notes across desktop-light, desktop-dark, and mobile-light passes so warning counts are not inflated 3×.
- **WCAG-accurate input labels**: stops treating `placeholder` as an accessible label, verifies `aria-labelledby` targets exist with non-empty text, and checks non-empty `<label>` text and `<input type="image" alt>`.
- **Effective dark-mode surface display**: resolves effective background in CSS paint order (`body` → `html` → root wrapper → `ua-default`) alongside foreground color so summaries no longer print misleading `rgba(0, 0, 0, 0)` when `<html>` owns the canvas background.
- **PowerShell 5.1 exit code hygiene**: explicit `exit 0`/`exit 1` in `audit.ps1`, `diff.ps1`, and `doctor.ps1` to prevent stale `$LASTEXITCODE` bleed-through.
- **Spec & docs consistency**: expanded `SKILL.md` `allowed-tools` to space-separated `agentskills.io` format covering bundled `.sh`/`.ps1` scripts and `Read`; aligned Windows WSL2 platform documentation across `SKILL.md`, `README.md`, `doctor.ps1`, and `references/mcp-and-scripts.md`.

## [0.2.0] - 2026-12-26

### Added
- Renamed skill and plugin bundle to **Bloodhound** (`skills/bloodhound`) to avoid colliding with `blood-browser` binary/MCP names.
- Zero-dependency 2D Canvas pixel visual regression diff (`diff.sh` / `diff.ps1`) with `--fail-over` CI threshold and magenta overlay `diff.png`.
- Parallel 3-pass single-pass `render --outputs screenshot,data` audit with anti-bot/Cloudflare interstitial detection, dark-mode check, mobile `<24×24px` tap-target check, broken images, `noindex` SEO trap, and render `notes`.
- Windows `doctor.ps1`, project-scoped installers (`--project` / `-Project`), and Cursor/OpenCode targets.
- Honest escalation matrix in `SKILL.md` and expanded CLI/MCP references (`--actions`, nested `extract --spec`, `--prefer-markdown`, `--advance-ms`, `agent --no-llm --save`, `serve` sessions).

### Fixed
- Eliminated shell command expansion in `audit.sh` by passing scraped JSON via `file://` `<script type="application/json">`.
- Fixed invalid MCP tool name `metadata` → `structured_data` in `references/mcp-and-scripts.md`.
- Bypassed `cmd.exe` and PowerShell 5.1 quote stripping / UTF-8 BOM in Windows `.ps1` scripts via `[System.Diagnostics.Process]`.

## [0.1.0] - 2026-12-26

### Added
- Initial zero-dependency Agent Skill, sequential QA audit (`audit.sh` / `audit.ps1`), `doctor.sh`, and cross-agent installers.
