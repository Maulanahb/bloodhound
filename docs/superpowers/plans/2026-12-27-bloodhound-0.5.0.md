# Bloodhound 0.5.0 Implementation Plan

> **For agentic workers:** Use the executing-plans skill to implement these tasks in order. Keep Gemini Neon at xhigh for the requested collaboration. Coordinate ownership of the shared merger before changing either launcher. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Make a failure unique to any one of the three views visible in every audit output and in CI, without tripling repeated warnings.

**Architecture:** Keep the page detectors in `audit-checks.js`. Move successful aggregation, summary formatting and SARIF into one local `audit-report.js` used by both launchers. Let the launchers manage processes and artifacts, including failure reports when the merger cannot run.

**Tech Stack:** Blood Browser 0.1.1, in-browser JavaScript, POSIX sh, Windows PowerShell 5.1 and PowerShell 7. Python 3 is a Unix test dependency only.

**Spec:** [Audit findings across viewports](../specs/2026-12-27-bloodhound-0.5.0-design.md) · baseline `795dc65`. All paths below are relative to the Bloodhound checkout. Run Unix commands under Linux, macOS or WSL with the native CLI first on PATH.

## Global constraints

- Three parallel target loads, always ordered desktop-light, desktop-dark, mobile-light in results. Local merge evaluation must never revisit the target URL.
- No new runtime dependencies, public flags or external traffic. Keep JSON field meanings, filenames, SARIF 2.1.0 rule IDs BH000–BH017 and existing exit codes.
- Preserve the desktop contrast total. Publish per-view contrast counters and explicit structured findings under schema `1.0`. Cap samples at five per group.
- Launchers must treat all page data as untrusted, avoid command-line payloads, validate artifacts and clean up temporary files. Keep the commands usable with and without screenshots.

## Review focus

| Failure to prevent | Test owner |
| --- | --- |
| A mobile-only contrast failure or dark-only overflow disappears | Task 3, repeated in Task 4 |
| Identical metrics hide a different affected control, or a note repeats three times | Tasks 1–2 |
| A missing mobile payload or failed gate read becomes a clean pass | Tasks 3–4 |
| Page text ends a script block, or a path with spaces breaks WSL evaluation | Tasks 3–4 |
| One-element arrays become objects or both platforms silently diverge | Tasks 4–5 |

---

### Task 1 — Emit detector observations

**Files** · Modify `skills/bloodhound/scripts/audit-checks.js` and `tests/run-tests.sh`. Reuse the existing HTML fixtures and local server.

**Interface** · Inside the existing IIFE, `emit(ruleId, kind, message, count, samples, extra = {})` appends a plain object with `evidence: {count, samples, ...extra}` to `observations`. Return that array alongside `warnings`, derived in order from the messages. HTTP and render notes belong to Task 2.

- [ ] Add a direct `blood-browser render --outputs data --json --script "$checks_js"` assertion to the Unix suite. Use the same one-line script preparation as the launcher. Read `d = envelope["data"]["data"]`. Check clean, buggy, contrast and an in-memory page with seven unnamed controls. Verify the following assertions on the corresponding pages.

```python
assert clean["observations"] == []
assert [o["message"] for o in d["observations"]] == d["warnings"]
assert {"BH005", "BH008", "BH013"} <= {o["ruleId"] for o in buggy["observations"]}
assert contrast["kind"] == "contrast-light" and contrast["evidence"]["samples"][0]["ratio"] < 4.5
assert buttons["evidence"]["count"] == 7 and len(buttons["evidence"]["samples"]) == 5
```

- [ ] Run `sh tests/run-tests.sh`. Confirm the new assertion fails because observations are absent. Keep the existing baseline checks.
- [ ] Replace the detector warning pushes with calls to `emit` using the spec table. Preserve the existing warning phrases. Gather link samples from `emptyLinks` with `labelFor`. Store counts before slicing samples. Give distinct kinds to title, heading and contrast variants. Avoid inline line comments in the flattened detector.
- [ ] Run the suite again. All existing cases and raw observation checks must pass. Check the length of the final Win32-quoted command including executable, escaped detector, flags and URL. Keep a representative invocation under 32,767 UTF-16 code units including its terminator. Never append the report builder to this command.
- [ ] Commit the detector and tests as `feat: emit structured audit observations alongside legacy messages`.

### Task 2 — Build the shared report in isolation

**Files** · Create `skills/bloodhound/scripts/audit-report.js`. Extend `tests/run-tests.sh` with deterministic envelope variations using its existing Python and Blood Browser tools.

**Interface** · `buildAuditReport(dl, dd, ml, meta)` returns `{report, sarif, summary, warningCount}`. Each input is a render envelope without screenshot payloads. Metadata has native `reportPath`, `sarifPath`, `outAbs`, `screenshots: string[]`, `failOnWarnings: boolean`, `emitSarif: boolean` and `version: string`. The local document contains JSON blocks `dl`, `dd`, `ml`, `meta` and a `pre#summary`. Assign the return object to `window.__AUDIT` and the summary to the pre's `textContent`. Keep the function and bootstrap in one file.

- [ ] Build a temporary merge document from three clean captures. Vary only the observations, statuses and notes under test. Load it through `blood-browser eval` and read `window.__AUDIT`. Test repeated BH006 with different wording, BH011 at two different selectors, duplicate notes containing the literal text `noindex missing alt`, one mobile HTTP 503, BH008 variants, and an unrecognized kind. For the first four cases assert the following on the relevant groups.

```python
assert lang["passes"] == ["desktop-light", "desktop-dark", "mobile-light"]
assert len(button_groups) == 2
assert len(note_groups) == 1 and note_groups[0]["severity"] == "note"
assert [r["ruleId"] for r in results if "noindex missing alt" in r["message"]["text"]] == ["BH017"]
assert http["passes"] == ["mobile-light"] and http["evidence"]["samples"] == [503]
assert [r["ruleId"] for r in results] == [f["ruleId"] for f in report["findings"]]
assert bundle["warningCount"] == len(report["warnings"]) == len(report["findings"])
```

- [ ] Run `sh tests/run-tests.sh` and confirm the harness fails without the shared script.
- [ ] Extract the success report, rule definitions and summary from the shell merge block. Implement the spec's ordered grouping with a Map and deterministic evidence keys. Validate the pass shapes and rule/kind combinations before building the report. Invalid input must not expose a valid bundle. Use explicit rule IDs for SARIF, including BH017 for notes. Derive warnings, notes, counts and summary from the same groups. Do not use `classifyWarning` or localized message parsing.
- [ ] Run the suite. Assert two distinct heading kinds survive, invalid input has no valid report, empty arrays serialize correctly and the same envelopes produce the same bundle. Keep the old entry points operational until Tasks 3 and 4.
- [ ] Commit as `feat: build one audit report from all render passes`.

### Task 3 — Connect the POSIX launcher and prove the regressions

**Files** · Modify `skills/bloodhound/scripts/audit.sh` and `tests/run-tests.sh`. Generate three fixture variants from `tests/fixtures/clean-dark.html` in the suite's temporary directory. Serve them alongside a copy of the existing fixtures so the checkout stays clean.

**Interface** · Reuse Task 2's document blocks, `window.__AUDIT.report`, `.sarif`, `.warningCount` and the existing local text command. Keep the fatal path independent of JavaScript.

- [ ] Add separate mobile, dark and missing-language cases matching the spec. Give the mobile paragraph ID `price` and use `@media (max-width: 480px)`. Insert the dark block in main with `height: 42px`. Run each with `--sarif --no-screenshots --fail-on-warnings`, then repeat without the strict flag. Use the suite's actual fixture server and check the following.

```python
assert strict_rc == 1 and default_rc == 0 and report["ok"] is True
assert len(report["findings"]) == len(report["warnings"]) == len(results) == 1
assert results[0]["ruleId"] == report["findings"][0]["ruleId"] == expected_id
assert results[0]["properties"]["passes"] == report["findings"][0]["passes"] == expected_passes
assert mobile["a11y"]["contrast"]["totalFailCount"] == 0
assert mobile["coverage"]["passes"][2]["contrast"]["failCount"] == 1
assert dark["findings"][0]["evidence"]["overflowPx"] > 0
```

- [ ] Run `sh tests/run-tests.sh`. Confirm both single-view strict runs incorrectly exit 0 before switching launchers. The language case must already exit 1.
- [ ] Replace the inline merger with the shared script and input blocks. Preserve base64 removal, escape literal less-than characters inside JSON blocks, and pass the screenshot list as an array. Keep the existing file and case conventions. Set the driver version from launcher metadata.
- [ ] Retain the existing S9 literal closing script and shell metacharacter checks. Repeat with a mixed-case closing tag in an untrusted note and verify literal text survives. Add a temporary CLI shim scoped to the test to return malformed mobile JSON, a corrupt capture or a failed count evaluation, one at a time. First put a successful report in the same output directory. Assert `rc == 6 and fatal["ok"] is False and fatal["exitCode"] == 6` and exactly one BH000 with SARIF enabled. Confirm these cases fail before updating the error paths.
- [ ] Route all invalid pass, screenshot, merge and count paths through a single shell fatal writer. Capture evaluation exit status before normalizing whitespace. Accept only a nonnegative integer count. Remove the `echo 0` fallback. Write requested results before the warning exit, keeping failure status distinct from an ordinary finding.
- [ ] Run `sh tests/run-tests.sh` and `shellcheck -s sh skills/bloodhound/scripts/audit.sh tests/run-tests.sh`. All cases must pass, including the new grouped warning, note, injection and stale file checks.
- [ ] Commit as `fix: surface mobile and dark audit findings in POSIX reports`.

### Task 4 — Use the same merger from PowerShell

**Files** · Modify `skills/bloodhound/scripts/audit.ps1` and `tests/run-tests.ps1`. Follow the WSL file URL and asynchronous process patterns in `skills/bloodhound/scripts/diff.ps1`.

**Interface** · Use one local `eval` of `window.__AUDIT` that returns a transport object with `reportJson` and `sarifJson` serialized by JSON.stringify, plus the summary and numeric warningCount. This avoids PowerShell rewriting dates or collapsing arrays. Keep process startup, PNG checks and the fatal BH000 writer in PowerShell. The Windows mock validates the input blocks and supplies canned bundles to test transport and exit handling. It does not reimplement grouping or require Node.js. The real merger remains covered by Tasks 2, 3 and 5.

- [ ] Extend the shim to distinguish audit eval from diff eval by the exact script argument. Add structured observations to the mocked render envelopes. Cover the three spec cases, malformed dark data, a missing mobile body, a null bundle, a stale report, a missing count, the title `2026-01-01T00:00:00Z` and the output folder `audit #1 50%`. Preserve the existing diff mock. Assert singleton findings and pass lists stay arrays after JSON round-trip.

```powershell
if ($report.findings -isnot [array] -or $report.findings.Count -ne 1) { throw "Expected one finding" }
if ($report.findings[0].passes -isnot [array]) { throw "Expected pass array" }
if ($report.findings[0].ruleId -ne "BH016" -or $rc -ne 1) { throw "Mobile gate failed" }
if ($fatal.ok -ne $false -or $fatal.exitCode -ne 6) { throw "Expected fatal report" }
```

- [ ] Run `powershell.exe -NoProfile -File tests/run-tests.ps1` on Windows. Confirm the new mobile/dark and malformed-input tests expose the old behavior.
- [ ] Validate all envelopes. Use the original UTF-8 render output as the merge input after stripping the screenshot base64 and escaping literal less-than characters. Avoid reserializing page values through PowerShell. Serialize only trusted metadata with explicit depth. Write a uniquely named UTF-8 document without a BOM under the output directory. Track WSL launch mode and escape each converted path segment with `[Uri]::EscapeDataString`. Remove only that document in `finally`, including on eval failure.
- [ ] Replace the independent success merger, rule classifier and summary with the returned bundle. Parse a copy of the returned JSON strings for validation. Validate count equality with findings and warnings, then write the original strings verbatim as UTF-8 without BOM. Check the exact date-like title and ensure no temporary merge file survives success or failure. Retain only BH000 on the native fatal path. Treat a missing bundle, merge script or invalid requested artifact as an execution error.
- [ ] Run the suite in Windows PowerShell 5.1 and `pwsh -NoProfile -File tests/run-tests.ps1` on PowerShell 7. Confirm the original nine groups, new groups and diff shim all pass. A missing host is an unverified matrix entry.
- [ ] Commit as `fix: use the shared report contract in PowerShell`.

### Task 5 — Verify native parity and prepare release metadata

**Files** · Modify `tests/run-tests.sh`, `tests/run-tests.ps1`, `.github/workflows/ci.yml`, `README.md`, `CHANGELOG.md`, `skills/bloodhound/SKILL.md`, `plugin.json`, `.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json` and both audit launchers.

**Interface** · A Linux CI step runs both launchers with the same installed Blood Browser and fixture origin, using the existing Unix suite's server. Keep the Windows mocked jobs. Use the existing WSL wrapper for a real Windows smoke test when available.

- [ ] Extend the Unix suite with a parity check when `pwsh` is available. Require it on the Linux CI job. Run the three new cases and the existing clean, buggy and unreachable cases through both launchers. Compare exit codes, finding order, rule IDs, coverage, warnings, legacy fields, note deduplication, screenshot basenames and SARIF results. Normalize only timings, output paths and fixture origins. Confirm zero and one result arrays survive. Check a clean no-screenshot run and a three-screenshot run. Add installer checks for `scripts/audit-report.js` in both project targets on each OS.
- [ ] Exercise actual PowerShell on Linux before claiming parity. If the path is Unix, use a native absolute file URI. Verify `Start-BBAsync` passes the flattened script and local URL intact. Run the same three fixture variants from Windows via WSL and compare against shell results. Record any unsupported host explicitly.
- [ ] Set expected SARIF driver versions to `0.5.0` in both suites. Check both success and fatal driver versions. Replace the workflow's whitespace-sensitive PowerShell version match with a check against the shared launcher version value if the literal moves. Run the suites before changing the implementation values and confirm the version assertions turn red.
- [ ] Synchronize the manifests, skill metadata and both launchers to `0.5.0`. Update the CI step name that still says 17 scenarios. Document the mobile-only example, how to read coverage, the desktop-only total, strict gate change and tested environments. Preserve the existing unreleased notes. Do not publish a release as part of verification.
- [ ] Run the checks below from the repository root on the appropriate hosts. Require zero failures and inspect the exact per-view JSON and SARIF for the three regression cases.

```sh
sh tests/run-tests.sh
shellcheck -s sh install.sh skills/bloodhound/scripts/*.sh bench/*.sh tests/run-tests.sh
pwsh -NoProfile -File tests/run-tests.ps1
git diff --check
```

```powershell
powershell.exe -NoProfile -File tests/run-tests.ps1
pwsh -NoProfile -File tests/run-tests.ps1
```

- [ ] Verify the manifest, relative link and version checks from `.github/workflows/ci.yml`. Confirm only three target renders per audit, that a clean run still has empty findings and that strict failures leave readable output. Record the real OS and browser versions next to the test totals.
- [ ] Commit as `test: verify native report parity and document Bloodhound 0.5.0`.
