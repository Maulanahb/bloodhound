# Blood Browser CLI Cheatsheet (`v0.1.1`)

All page commands accept one or more URLs (`https://` default; `http://` for
`localhost`), `file:///path/to/local.html`, or `--html '<html>...'`.

## Core Commands

| Command | Output | Key Flags |
| --- | --- | --- |
| `markdown` | Clean Markdown | `--prefer-markdown`, `--main-only`, `--no-links`, `--no-images`, `--selector CSS` |
| `extract` | Structured JSON | `--spec JSON` (supports nested `fields`, `regex`, `type`, `attr`, `absolute`) |
| `tables` | Extracted tables | `--format csv` or `--format json` |
| `metadata` | SEO/OG/Twitter/JSON-LD JSON | `title`, `description`, `canonical`, `language`, `robots`, `open_graph`, `twitter`, `json_ld`, `microdata` |
| `links` | Resolved links JSON | `--selector CSS` |
| `text` | Plain visible text | `--main-only`, `--selector CSS` |
| `html` | Post-JS serialized HTML | `--selector CSS` |
| `eval` | JS evaluation result as JSON | `--script 'expression'` |
| `render` | Single-pass multi-output JSON | `--outputs screenshot,markdown,html,text,data --json --timings --script '...'` |
| `screenshot` | PNG or JPEG | `-o out.png` (or `-`), `--full-page`, `--viewport 1280x720`, `--scale 2`, `--dark`, `--transparent`, `--animations freeze\|finish\|run` |
| `pdf` | Printable PDF | `-o out.pdf`, `--paper A4\|letter`, `--margin 28pt`, `--landscape`, `--print-background`, `--header-footer`, `--page-ranges 1,3-5` |
| `run` | Deterministic async script | `blood-browser run FILE.js [--allow-origin URL] [--allow-private-networks] [--secret NAME=URL] [--attach PATH] [--trace]` |
| `agent` | Interactive / one-shot / recorder | `blood-browser agent --no-llm --url URL --task '...' [--download-dir . --save flow.js]` |
| `serve` | HTTP API / CDP / WebDriver / MCP | `--cdp`, `--webdriver`, `--mcp`, `--port 9222`, `--token-file FILE` |
| `reference` | Machine-readable env & error map | Outputs all `BLOOD_*` env vars and `FailKind` → HTTP/CLI exit mappings as JSON |
| `doctor` | Host diagnostics | Version, system font count, trusted TLS roots, resident RAM |

## Single-Pass `render` Envelope Schema

Passing `--json` or `--timings` (or multiple URLs) wraps results in an envelope:
```json
{
  "url": "https://example.com/",
  "status": 200,
  "title": "Example Domain",
  "data": {
    "screenshot": { "content_type": "image/png", "width": 1280, "height": 720, "base64": "..." },
    "data": {}
  },
  "notes": [],
  "timings": { "parse": 90, "style": 404, "layout": 539, "paint": 5270, "total": 16915 }
}
```
- `timings.*` are **microseconds (`µs`)** — divide by `1000` for milliseconds.
- `notes` records soft warnings such as `"page did not settle"` (exit code stays `0`).

## Exact `--actions` JSON Array Schema

Up to 1,000 sequential actions run **after** initial `--wait-until` / top-level `--wait-for` / `--delay-ms`. First error aborts.

| Action Object | Behavior & Gotchas |
| --- | --- |
| `{"click": "#save"}` | Waits until visible/enabled/unobstructed, then clicks. |
| `{"type": "#q", "text": "Ada"}` | Focuses & types keystrokes. **Does NOT clear existing value first.** |
| `{"press": "Enter"}` | Presses key (`Enter`, `Tab`, `Backspace`, `Escape`, `ArrowDown`, etc.). |
| `{"select": "#size", "value": "m"}` | Matches `<option>` by **`value` attribute only** (not label/index). |
| `{"hover": ".menu"}` | Moves pointer over element. |
| `{"scroll": {"x": 0, "y": 400}}` | Mouse-wheels by CSS pixels; add `"selector": ".pane"` for nested scrollers. |
| `{"wait_for": ".done"}` | Waits for selector to appear in DOM (put inside `--actions` after clicks). |
| `{"delay_ms": 100}` | Runs page event loop for `N` ms. |
| `{"evaluate": "document.querySelector('#q').value=''"}` | Runs JS in page (return value discarded). |

## Advanced `extract --spec` Schema

Supports nested `fields` (scoped per parent item so missing values never shift across rows), `type` (`text`, `number`, `markdown`, `html`, `outer_html`), `attr`, `absolute: true`, and `regex` + `group` / `replace`:

```json
{
  "products": {
    "selector": ".product-card",
    "all": true,
    "fields": {
      "name": "h2",
      "url": { "selector": "a", "attr": "href", "absolute": true },
      "price": { "selector": ".price", "regex": "([0-9]+\\.?[0-9]*)", "group": 1, "type": "number" },
      "summary": { "selector": ".desc", "type": "markdown" }
    }
  }
}
```

## Timing, Determinism & Session Controls

- **Native Markdown negotiation**: `--prefer-markdown` sends `Accept: text/markdown, text/html;q=0.9`; returns native Markdown verbatim when supported.
- **Virtual time jump**: `--advance-ms 4000` fast-forwards `setTimeout`/animations without sleeping wall-clock seconds.
- **Determinism**: `--animations freeze --clock-ms 1700000000000 --seed qa` (plus env `BLOOD_REPLAY_TASKS=1`, `BLOOD_REPLAY_IO=1` for deterministic task/network ordering).
- **Cookies**: `--cookie-file FILE` (read-only seed: JSON, Netscape, or `name=value`) vs `--cookie-jar FILE` (read+write JSON cookie array for one sequential session — never share across parallel agents!).
- **Parallel batches**: `-j 1..64` (default 4). Stdout is ordered JSONL; use `{n}` (1-based) in `-o 'shot-{n}.png'`.

## Warm HTTP Service & Protocol Servers

```sh
# Authenticated warm HTTP API (/health, /ready, /metrics, /openapi.json, /v1/*)
BLOOD_BROWSER_TOKEN=secret blood-browser serve --port 9222
# Pass {"url":"...","session":"user-1"} to POST /v1/render for in-memory cookies + cache affinity (15 min TTL)

# Playwright / Puppeteer (CDP) or Selenium (WebDriver)
blood-browser serve --cdp --port 9222
blood-browser serve --webdriver --port 9222
```

## Exit Codes & Key Environment Variables (`blood-browser reference`)

| Exit | Meaning | Key Env Vars |
| --- | --- | --- |
| `0` | Success (check `status` & `notes` for HTTP 4xx/5xx or unsettled pages!) | `BLOOD_BROWSER_TOKEN` — bearer auth for `serve` |
| `2` | Usage / invalid flag or JSON | `BLOOD_TRACE_CLI=1` — CLI timing trace |
| `3` | Local I/O error | `BLOOD_LOAD_TRACE=1` — network/load diagnostics |
| `4` | Load / DNS / TLS / policy failure | `BLOOD_REPLAY_TASKS=1`, `BLOOD_REPLAY_IO=1` — replay determinism |
| `5` | Timeout | `BLOOD_DATA_CAP` — override data cap |
| `6` | Render, script, or worker error | `BLOOD_JS_CACHE` — bytecode cache control |
