# Blood Browser MCP & Script Automation Reference

## 1. MCP Tools Catalogue (24 Verified Tools)

Every tool accepts optional `timeoutMs` (1..60000, default 30000) and `browser`
(opaque handle on Streamable HTTP). Read tools accept `offset` and `limit`
(UTF-8 byte budget, default 8000, max 64000) and optional `frame` (main = `0`).

### Navigation & Session
- `goto(url)` — open absolute HTTP(S) URL and wait for load.
- `search(query)` — navigate to search results (DuckDuckGo default; override with `--search-url`).
- `tabs(action: "list"|"open"|"switch"|"close", tab?)` — manage tabs.
- `cookies(action: "list"|"clear")` — inspect cookie names/scopes (never values) or clear.

### Low-Token Inspection (Use Before Acting)
- `elements(offset?, limit?, frame?)` — list interactive controls with accessible names and stable refs (`e1`, `e2`...).
- `tree(offset?, limit?, frame?)` — inspect rendered accessibility/DOM tree, frames, shadow roots, and element refs.
- `find(selector?|role?|name?|text?|ref?)` — locate specific nodes.
- `forms(offset?, limit?, frame?)` — inspect form structure without exposing field values.

### Structured Reading (Prefer Over `html`)
- `extract(schema, selector?)` — extract structured JSON via CSS schema (supports nested `fields`, `attr`, `all`, `regex`, `type`).
- `markdown(selector?)` — rendered Markdown of page or subtree.
- `links(selector?)` — resolved links list.
- `structured_data()` — page metadata + embedded JSON-LD/microdata. *(Note: the MCP tool is `structured_data`, NOT `metadata`!)*
- `html(selector?)` — live serialized HTML (always scope with `selector`).
- `screenshot()` — capture visible viewport PNG (only when visual check is needed).

### Actions & Evaluation
- `click`, `hover`, `fill(value|secret)`, `select(value)`, `check(checked?)`,
  `press(key)`, `upload(filename, data)` — target via `ref`, `selector`,
  `role`+`name`, or `text`.
- `scroll(x?, y?)` — scroll viewport by CSS pixels (default: down one viewport).
- `wait(ref?|selector?|role?|name?|text?|ms?, timeoutMs?)` — wait for state or delay.
- `evaluate(expression)` — evaluate page JS and await JSON result (no host APIs).

## 2. Zero-LLM Script Recording & `blood-browser run` Templates

`blood-browser run FILE.js [FLAGS]` executes an async JS body directly inside
Blood Browser with `page.*` methods (no Node.js or Playwright required).
**Important:** `FILE.js` must come **before** `--trace` / `--secret` / `--attach`.

### Record a Verified Read-Only Script (Zero LLM)
```sh
blood-browser agent --no-llm --download-dir . \
  --url https://example.com \
  --task '/extract {"title":"h1","links":{"selector":"a","attr":"href","all":true}}' \
  --save flow.js
```
Read-only saved flows are automatically replayed once in a clean browser to verify.

### Template A: Search & Structured Extract
```js
await page.goto("https://example.com");
return await page.extract({
  heading: "h1",
  links: { selector: "a", attr: "href", all: true }
});
```

### Template B: Authenticated Form Flow (Scoped Secret + Upload)
```js
// Run with:
//   MY_PASS=... blood-browser run login.js \
//     --secret MY_PASS=https://app.example.com \
//     --allow-origin https://app.example.com \
//     --attach ./invoice.pdf --trace
await page.goto("https://app.example.com/login");
await page.fill({ selector: "#email", value: "demo@example.com" });
await page.fill({ selector: "#password", secret: "MY_PASS" });
await page.click({ role: "button", name: "Sign in" });
await page.wait({ selector: "#dashboard", timeoutMs: 5000 });
return await page.extract({ user: "#dashboard .user-name" });
```
- `--attach PATH` binds leaf filenames (up to 1 MiB) for `page.upload` without embedding base64 in scripts.
- `--trace` writes argument-free step timing JSONL to stderr without leaking secrets.

## 3. MCP Client Configuration Snippets

### Linux / macOS / WSL
```json
{
  "mcpServers": {
    "blood-browser": {
      "command": "blood-browser",
      "args": ["mcp"]
    }
  }
}
```

### Windows Host (via WSL2 Ubuntu)
Upstream `blood-browser v0.1.1` officially ships Linux (`x86_64`, `arm64`) and
macOS (`arm64`) binaries only. On Windows, install inside WSL2 (e.g., Ubuntu)
and expose `blood-browser.cmd` (`wsl.exe -d Ubuntu --exec /home/<user>/.local/bin/blood-browser %*`),
which Bloodhound's `.ps1` scripts unwrap automatically. For MCP, use `--exec`
to bypass shell parsing overhead and metacharacter mangling:
```json
{
  "mcpServers": {
    "blood-browser": {
      "command": "wsl.exe",
      "args": ["-d", "Ubuntu", "--exec", "/home/<user>/.local/bin/blood-browser", "mcp"]
    }
  }
}
```

### Read-Only Agent Allowlist (Verified Exact Tool Names)
```sh
blood-browser mcp --tools goto,markdown,extract,structured_data,links,tree,elements,tabs
```
