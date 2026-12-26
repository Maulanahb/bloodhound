# Bloodhound 0.5.0 — Audit findings across viewports

**Scope** · Proposed report contract for the single-page audit, based on commit `795dc65`. The examples below describe the next release. The current CLI still uses the 0.4.0 format.

## Decision

A problem found in any completed render must reach the CLI, JSON, optional SARIF and the existing warning gate. Report each distinct observation once and retain the views in which it occurred. Give people a short explanation and give automation a stable rule ID, the evidence and the affected views.

Keep Blood Browser as the only browser required by the installed skill. Keep the current three concurrent page renders, the POSIX shell and PowerShell commands, and the screenshot filenames. This release adds no crawler, scores, profiles, fourth render, standalone HTML report, optional browser integration or new runtime dependency. These can consume the same findings later.

## Reproduced failures

On WSL2 with Blood Browser 0.1.1, each case used a separate variation of [clean-dark.html](../../../tests/fixtures/clean-dark.html). The command used `--no-screenshots --fail-on-warnings --sarif`. The current [shell merger](../../../skills/bloodhound/scripts/audit.sh#L475-L488) selects all desktop-light warnings, only contrast in desktop-dark, and only overflow and tap size in mobile-light. [PowerShell](../../../skills/bloodhound/scripts/audit.ps1#L437-L452) makes the same selection.

| Single change to a clean page | Raw observation | 0.4.0 shell output | Required output |
| --- | --- | --- | --- |
| At widths up to 480px, set `p#price` to #eee on white | Mobile contrast 1.16 to 1 | Exit 0, empty warnings and SARIF results | Exit 1, one BH016 for mobile-light |
| Only in dark mode, make a 1800px-wide block inside the padded main area | Desktop-dark overflow of 536px | Exit 0, empty warnings and SARIF results | Exit 1, one BH014 for desktop-dark |
| Remove the document language | All three renders lack a language | Exit 1, one BH006 | Keep one BH006 and identify all three views |

The first two cases are regressions to fix. The third prevents duplicate warnings. The current [SARIF classifier](../../../skills/bloodhound/scripts/audit.sh#L549-L566) also matches substrings such as `noindex` before checking render notes. A note mentioning `noindex` must remain BH017 even when its text resembles an SEO warning.

## Data flow

1. Both launchers collect `desktop-light` (1280×720), `desktop-dark` (1280×720) and `mobile-light` (390×844), in this order regardless of completion time. Preserve the current clock, seed, timeout, settle and screenshot behavior.
2. [audit-checks.js](../../../skills/bloodhound/scripts/audit-checks.js) emits structured observations at the existing detector branches alongside the current per-pass metrics. It retains the internal `warnings` string array as a projection for compatibility. The merger never infers a rule from that text.
3. A shared local script, `skills/bloodhound/scripts/audit-report.js`, combines the three envelopes and trusted run metadata. It owns validation, grouping, rule metadata, summary, the successful JSON report and SARIF. The shell already runs a local merge document. PowerShell adopts the same document pattern used by [diff.ps1](../../../skills/bloodhound/scripts/diff.ps1). No additional target URL is loaded.
4. Launchers own process status, screenshot decoding, file paths, artifact checks, output writing, cleanup and a small BH000 fallback that works even when the browser cannot start a merge. Keep one source of successful reporting logic. Use the existing executable for local evaluation. A Node.js requirement for the installed skill would break the portability goal.

## Successful report

Add `schemaVersion: "1.0"`, `findings` and `coverage` to `report.json`. The `findings` list is empty on a clean run. The schema version denotes the new additive contract, separate from the plugin and SARIF driver version. This excerpt shows the mobile failure above.

```json
{
  "schemaVersion": "1.0",
  "findings": [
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
  ],
  "coverage": {
    "passes": [
      {"id": "desktop-light", "httpStatus": 200, "contrast": {"checkedCount": 8, "skippedCount": 0, "failCount": 0}},
      {"id": "desktop-dark", "httpStatus": 200, "contrast": {"checkedCount": 8, "skippedCount": 0, "failCount": 0}},
      {"id": "mobile-light", "httpStatus": 200, "contrast": {"checkedCount": 8, "skippedCount": 0, "failCount": 1}}
    ]
  }
}
```

Coverage describes the renders performed and existing contrast counters. A skipped contrast case means the current detector encountered an indeterminate case. Hidden or ineligible elements are outside the counter. A zero count never proves compliance. No invented percentage or blanket claim of full coverage.

### Rule semantics

One observation describes one detector outcome per pass, at the granularity of today's warnings. A count of 12 missing alternatives stays one finding with 12 affected images. Keep at most five samples, even when the count is larger. Each observation has `ruleId`, `kind`, `message` and `evidence`. The aggregator assigns severity, confidence and passes. Use `evidence.count` for affected items or one for a single page condition, and `evidence.samples` for the listed details. Empty samples are valid. Use the detector's numeric values directly, without parsing the formatted message. This release leaves detector thresholds and rounding unchanged.

| Rule | Kind | Evidence samples | Confidence |
| --- | --- | --- | --- |
| BH001 | http-status | HTTP status number from each affected envelope, ≥400 | high |
| BH002 | challenge | Existing bot signal codes | medium |
| BH003 | title-missing, title-long | Empty for missing, length for long | high |
| BH004–BH007 | description-missing, noindex, lang-missing, viewport-missing respectively | Robots value for noindex, otherwise empty | high |
| BH008 | h1-missing, h1-multiple, heading-skip | H1 count or skipped transitions | high |
| BH009–BH010 | alt-missing, image-broken | Existing image source samples | high for BH009, medium for BH010 |
| BH011–BH013 | button-name, input-name, link-name-or-href | Existing control samples and equivalent link labels | medium |
| BH014 | overflow | Offender labels, plus numeric `evidence.overflowPx` and `evidence.innerWidth` | high |
| BH015 | tap-size | Existing mobile target samples | medium |
| BH016 | contrast-light, contrast-dark | Five lowest ratios with selector, ratio and required ratio | medium |
| BH017 | render-note | One trimmed, nonempty note per observation | high |

BH000 is reserved for fatal failures. Keep existing SARIF levels as severity, with error for BH000/BH001, note for BH017 and warning for all other rules. Confidence describes the certainty of the observation. It does not change CI behavior. BH017 always describes a browser note, regardless of keywords in its text. For example, the presence of a noindex directive is certain even when it is intentional.

### Identity and ordering

Process observations in pass order and detector order, with HTTP status first within a pass. Append grouped render notes last. Within one audit, group by the tuple `[ruleId, kind, evidence]` using a stable serialization of explicitly ordered fields. Compare sample arrays in their recorded order. Avoid joining untrusted text with separators. Exclude timing, localized messages, paths and pass name from identity. Identical keys keep the first message and the ordered set of affected passes. Repeated notes in one pass contribute one pass ID.

A changed status, count, selector, ratio, heading variant or note yields a distinct group. Light and dark contrast remain separate. Identical bounded samples and counts can describe different DOM nodes. This is report-level grouping, not persistent node identity across revisions. Each group records a per-pass count and its pass list. Never sum repeated measures as a number of unique DOM elements.

## Compatibility and errors

| Consumer | Guarantee |
| --- | --- |
| Existing JSON readers | Keep all current fields, types and sources. `ok` means execution succeeded, including when the warning gate fails. `httpStatus`, `url`, SEO, headings, landmarks, bot signals and most accessibility counters still represent desktop-light. Keep mobile tap counts, both existing layouts, theme comparison, render timings and screenshot paths. |
| Contrast readers | Preserve `a11y.contrast.light` and `.dark` as the desktop summaries and `.totalFailCount` as their sum. Read `coverage.passes` for the mobile count. A desktop total of zero can coexist with a mobile finding. |
| CLI and `warnings` | Emit one warning string per finding in the same order. Retain legacy phrases. Append affected passes in brackets for a subset of views. Keep the existing note formatting and `notes` list. Keep the desktop contrast pair in the summary and add a separate mobile count. |
| SARIF 2.1.0 | Emit one result per finding, same order, using the explicit rule ID, existing driver names, levels, used-rule definitions and `report.json` location at line 1. Keep `properties.targetUrl`. Add `passes`, `kind` and `confidence` to result properties. Clean output has an empty results array. |
| CI | Default exit 0 for completed audits. With `--fail-on-warnings` or `-FailOnWarnings`, exit 1 if any finding exists, including BH017. Write requested artifacts before exit 1. Invalid arguments remain exit 2. |

The intentional behavior change is that a previously suppressed issue can now fail CI. Consumers should use `ruleId` and `kind` rather than matching warning prose. The JSON arrays `findings`, `passes`, `warnings`, `notes`, `samples`, `screenshots` and SARIF `results` must remain arrays at lengths zero and one on both platforms.

### Failures and trust boundaries

- Preserve existing render failure exit codes 4, 5 and 6 and the highest nonzero render code when multiple renders fail. Validate each pass before aggregation. Require a root URL and numeric status, a nested `data.data` object with SEO, headings, landmarks, accessibility, theme and layout metrics, a bot-signal array and an observations array. Require nonnegative integer contrast counters, recognized rule/kind combinations and a count and samples array for every observation. A missing observations array indicates a mismatched detector and merger. Reject malformed input, corrupt requested screenshots, invalid merge output or an unreadable gate count with exit 6. Never coerce a missing count to zero.
- When the output directory is writable, replace stale success artifacts with the existing fatal JSON shape (`ok: false`, URL, exit code, error kind, message, HTTP status 0, warning and empty screenshots). Add `schemaVersion` and, if requested, write exactly one BH000 SARIF error. Omit successful findings and coverage on fatal output. Do not publish a partial clean audit. Report file-write failures to stderr and return nonzero.
- Treat URLs, markup, notes, selectors and page text as data. Keep screenshot bytes out of merge input. Encode each JSON payload safely inside inert script blocks, escaping literal `<` as `\u003c`. Parse only with JSON.parse, render text via textContent and keep untrusted values out of executable script and shell syntax. Use unique temporary files and cleanup on every exit. Preserve Unicode, quoted paths and WSL file URL conversion.
- Desktop and WSL file URLs must preserve spaces, Unicode, percent signs and hash characters. Encode path segments individually. Preserve date-like titles as strings through the JSON round-trip.
- Keep the installed audit independent of npm and Python. Local HTML for merging is a transient transport, not a public report. Avoid sending full render JSON through the Windows command line.

## Release criteria

1. Both previously lost findings fail the strict gate individually and survive unchanged in JSON and SARIF. The three-pass language case produces one finding with three pass IDs.
2. The existing 19 POSIX scenarios and nine PowerShell groups still pass after updating only version expectations and intentional schema additions. Add regression cases for grouping, failure paths, injection-safe transport, no screenshots and parity. Exercise the real shared merger on Linux and at least one real PowerShell path. Mocked PowerShell runs alone cannot establish parity.
3. The optional SARIF flag and warning gate never change detector output. Compare the same data on both launchers after normalizing only environment-dependent paths, elapsed time and the local fixture origin.
4. Update the skill, both plugin formats, marketplace, SARIF driver and release notes together at implementation time. Keep package versions at 0.4.0 while these are planning documents.
