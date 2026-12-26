#!/bin/sh
# Zero-dependency parallel single-pass visual, SEO, accessibility, WCAG contrast,
# dark-mode, and responsive overflow audit powered by Blood Browser.
# Injection-safe: untrusted page JSON is never shell-interpolated.
# Usage: audit.sh [--no-screenshots] [--fail-on-warnings] [--sarif] [--settle-ms MS] [--timeout MS] URL [OUT_DIR]
set -eu

usage() {
  echo "Usage: audit.sh [--no-screenshots] [--fail-on-warnings] [--sarif] [--settle-ms MS] [--timeout MS] URL [OUT_DIR]"
}

need_arg() {
  if [ "$1" -lt 2 ] || [ -z "$2" ]; then
    echo "Error: option '$3' requires a value." >&2
    usage >&2
    exit 2
  fi
  case "$2" in
    -*)
      echo "Error: option '$3' requires a value." >&2
      usage >&2
      exit 2 ;;
  esac
}

validate_int_range() {
  _name=$1
  _val=$2
  _min=$3
  _max=$4
  if ! LC_ALL=C awk -v v="$_val" -v lo="$_min" -v hi="$_max" 'BEGIN{ if (v !~ /^[0-9]+$/ || v+0 < lo || v+0 > hi) exit 1 }'; then
    echo "Error: invalid $_name '$_val' (expected integer ${_min}..${_max})." >&2
    exit 2
  fi
}

json_escape() {
  tr -d '\000-\010\013\014\016-\037' | LC_ALL=C awk 'BEGIN { first=1 }
  {
    gsub(/\\/, "\\\\")
    gsub(/"/, "\\\"")
    gsub(/\t/, "\\t")
    gsub(/\r/, "")
    gsub(/</, "\\u003c")
    if (!first) printf "\\n"
    printf "%s", $0
    first=0
  }'
}

# Zero-regex awk base64 extractor (safe on BSD/macOS awk and multi-MB single lines)
extract_b64_key() {
  _key=$1
  _file=$2
  LC_ALL=C awk -v k="\"$_key\"" '
    {
      p = index($0, k)
      if (p == 0) next
      s = substr($0, p + length(k))
      c = index(s, ":")
      if (c == 0) next
      s = substr(s, c + 1)
      ws = 0
      n = length(s)
      while (ws < n) {
        ch = substr(s, ws + 1, 1)
        if (ch == " " || ch == "\t") ws++
        else break
      }
      if (substr(s, ws + 1, 1) != "\"") next
      s = substr(s, ws + 2)
      e = index(s, "\"")
      if (e == 0) next
      print substr(s, 1, e - 1)
      exit
    }
  ' "$_file"
}

# Zero-regex awk strip of "base64":"..." + escape "</" for safe <script> embedding
strip_json() {
  LC_ALL=C awk '
    {
      line = $0
      out = ""
      while ((p = index(line, "\"base64\"")) > 0) {
        out = out substr(line, 1, p + 7)
        rest = substr(line, p + 8)
        c = index(rest, ":")
        if (c == 0) { line = rest; break }
        after_c = substr(rest, c + 1)
        ws = 0
        n = length(after_c)
        while (ws < n) {
          ch = substr(after_c, ws + 1, 1)
          if (ch == " " || ch == "\t") ws++
          else break
        }
        if (substr(after_c, ws + 1, 1) == "\"") {
          qrest = substr(after_c, ws + 2)
          e = index(qrest, "\"")
          if (e > 0) {
            out = out substr(rest, 1, c) substr(after_c, 1, ws) "\"\""
            line = substr(qrest, e + 1)
            continue
          }
        }
        out = out substr(rest, 1, c)
        line = after_c
      }
      out = out line
      while ((s = index(out, "</")) > 0) {
        printf "%s<\\/", substr(out, 1, s - 1)
        out = substr(out, s + 2)
      }
      print out
    }
  ' "$1"
}

check_png() {
  _file=$1
  if [ ! -f "$_file" ]; then
    echo "Error: missing PNG artifact: $_file" >&2
    return 1
  fi
  _size=$(wc -c < "$_file" | tr -d ' \t\r\n')
  if [ -z "$_size" ] || [ "$_size" -le 67 ]; then
    rm -f "$_file"
    echo "Error: invalid/truncated PNG artifact ($_file, ${_size:-0} bytes)" >&2
    return 1
  fi
  _magic=$(od -An -tx1 -N4 "$_file" | tr -d ' \t\r\n')
  if [ "$_magic" != "89504e47" ]; then
    rm -f "$_file"
    echo "Error: corrupt PNG magic header in $_file (got '${_magic}')" >&2
    return 1
  fi
  return 0
}

check_json() {
  _file=$1
  _req_key=$2
  if [ ! -s "$_file" ]; then
    rm -f "$_file"
    echo "Error: missing or empty JSON output: $_file" >&2
    return 1
  fi
  _trimmed=$(tr -d ' \t\r\n' < "$_file")
  if [ -z "$_trimmed" ] || [ "$_trimmed" = "null" ]; then
    rm -f "$_file"
    echo "Error: invalid JSON output (null/empty): $_file" >&2
    return 1
  fi
  if ! grep -qF "$_req_key" "$_file"; then
    rm -f "$_file"
    echo "Error: JSON output $_file missing required key '$_req_key'" >&2
    return 1
  fi
  return 0
}

first_err_line() {
  LC_ALL=C awk '{
    sub(/\r$/, "")
    gsub(/^[[:space:]]+|[[:space:]]+$/, "")
    if (length($0) > 0) { print; exit }
  }' "$1" 2>/dev/null || true
}

write_fatal_sarif() {
  _path=$1
  _url_esc=$2
  _rc=$3
  _err_esc=$4
  cat > "$_path" <<EOF
{
  "\$schema": "https://json.schemastore.org/sarif-2.1.0.json",
  "version": "2.1.0",
  "runs": [
    {
      "tool": {
        "driver": {
          "name": "Bloodhound",
          "version": "0.4.0",
          "informationUri": "https://github.com/Maulanahb/bloodhound",
          "rules": [
            {
              "id": "BH000",
              "name": "AuditFatalError",
              "shortDescription": { "text": "Fatal audit execution or network failure" },
              "defaultConfiguration": { "level": "error" },
              "helpUri": "https://github.com/Maulanahb/bloodhound"
            }
          ]
        }
      },
      "results": [
        {
          "ruleId": "BH000",
          "level": "error",
          "message": { "text": "[$_url_esc] Audit failed (exit $_rc): $_err_esc" },
          "locations": [
            {
              "physicalLocation": {
                "artifactLocation": { "uri": "report.json" },
                "region": { "startLine": 1 }
              }
            }
          ],
          "properties": { "targetUrl": "$_url_esc" }
        }
      ]
    }
  ]
}
EOF
}

no_shots=0
fail_on_warnings=0
emit_sarif=0
timeout_ms=30000
settle_ms=1500
while [ $# -gt 0 ]; do
  case "$1" in
    --no-screenshots) no_shots=1; shift ;;
    --fail-on-warnings) fail_on_warnings=1; shift ;;
    --sarif) emit_sarif=1; shift ;;
    --timeout)
      need_arg "$#" "${2:-}" "$1"
      timeout_ms=$2
      shift 2 ;;
    --timeout=*)
      timeout_ms=${1#*=}
      if [ -z "$timeout_ms" ]; then
        echo "Error: option '--timeout' requires a value." >&2
        usage >&2
        exit 2
      fi
      shift ;;
    --settle-ms)
      need_arg "$#" "${2:-}" "$1"
      settle_ms=$2
      shift 2 ;;
    --settle-ms=*)
      settle_ms=${1#*=}
      if [ -z "$settle_ms" ]; then
        echo "Error: option '--settle-ms' requires a value." >&2
        usage >&2
        exit 2
      fi
      shift ;;
    -h|--help)
      usage
      exit 0 ;;
    --) shift; break ;;
    -*)
      echo "Error: unknown option '$1'" >&2
      usage >&2
      exit 2 ;;
    *) break ;;
  esac
done

[ $# -ge 1 ] || { usage >&2; exit 2; }
url=$1
out_dir=${2:-./bh-audit}

if [ -z "$url" ]; then
  echo "Error: URL must not be empty." >&2
  usage >&2
  exit 2
fi
validate_int_range "--timeout" "$timeout_ms" 1 600000
validate_int_range "--settle-ms" "$settle_ms" 1 3600000

command -v blood-browser >/dev/null 2>&1 || {
  echo "blood-browser not found in PATH. Install: curl -fsSL https://raw.githubusercontent.com/context-dot-dev/blood-browser/main/install.sh | sh" >&2
  exit 1
}

script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
checks_js=$(tr '\r\n' '  ' < "$script_dir/audit-checks.js")

mkdir -p "$out_dir"
out_abs=$(CDPATH='' cd -- "$out_dir" && pwd)

tmpdir=${TMPDIR:-/tmp}
tmpdir=${tmpdir%/}
work=$(mktemp -d "$tmpdir/bb-audit.XXXXXX")
trap 'rm -rf "$work"' EXIT

outputs="screenshot,data"
[ "$no_shots" -eq 1 ] && outputs="data"

# Launch all 3 passes in parallel (single-pass screenshot + DOM checks per viewport/theme)
blood-browser render --viewport 1280x720 --outputs "$outputs" --timings --json \
  --animations freeze --clock-ms 1700000000000 --seed qa \
  --settle-ms "$settle_ms" --timeout "$timeout_ms" --script "$checks_js" "$url" \
  > "$work/dl.json" 2> "$work/dl.err" &
pid_dl=$!

blood-browser render --viewport 1280x720 --dark --outputs "$outputs" --timings --json \
  --animations freeze --clock-ms 1700000000000 --seed qa \
  --settle-ms "$settle_ms" --timeout "$timeout_ms" --script "$checks_js" "$url" \
  > "$work/dd.json" 2> "$work/dd.err" &
pid_dd=$!

blood-browser render --viewport 390x844 --outputs "$outputs" --timings --json \
  --animations freeze --clock-ms 1700000000000 --seed qa \
  --settle-ms "$settle_ms" --timeout "$timeout_ms" --script "$checks_js" "$url" \
  > "$work/ml.json" 2> "$work/ml.err" &
pid_ml=$!

# Reap all 3 passes without early abort
dl_rc=0; dd_rc=0; ml_rc=0
wait "$pid_dl" || dl_rc=$?
wait "$pid_dd" || dd_rc=$?
wait "$pid_ml" || ml_rc=$?

max_rc=0
for rc in "$dl_rc" "$dd_rc" "$ml_rc"; do
  [ "$rc" -gt "$max_rc" ] && max_rc=$rc
done

if [ "$max_rc" -ne 0 ]; then
  case "$max_rc" in
    4) error_kind="load_or_network_error" ;;
    5) error_kind="timeout" ;;
    6) error_kind="render_or_script_error" ;;
    *) error_kind="audit_error" ;;
  esac

  err_msg=""
  if [ "$dl_rc" -eq "$max_rc" ]; then err_msg=$(first_err_line "$work/dl.err"); fi
  if [ -z "$err_msg" ] && [ "$dd_rc" -eq "$max_rc" ]; then err_msg=$(first_err_line "$work/dd.err"); fi
  if [ -z "$err_msg" ] && [ "$ml_rc" -eq "$max_rc" ]; then err_msg=$(first_err_line "$work/ml.err"); fi
  if [ -z "$err_msg" ]; then err_msg=$(first_err_line "$work/dl.err"); fi
  if [ -z "$err_msg" ]; then err_msg=$(first_err_line "$work/dd.err"); fi
  if [ -z "$err_msg" ]; then err_msg=$(first_err_line "$work/ml.err"); fi
  if [ -z "$err_msg" ]; then err_msg="blood-browser exited with code $max_rc"; fi

  url_esc=$(printf '%s' "$url" | json_escape)
  err_esc=$(printf '%s' "$err_msg" | json_escape)

  cat > "$out_abs/report.json" <<EOF
{
  "ok": false,
  "url": "$url_esc",
  "exitCode": $max_rc,
  "errorKind": "$error_kind",
  "error": "$err_esc",
  "httpStatus": 0,
  "warnings": ["Audit failed (exit $max_rc): $err_esc"],
  "screenshots": []
}
EOF

  if [ "$emit_sarif" -eq 1 ]; then
    write_fatal_sarif "$out_abs/report.sarif" "$url_esc" "$max_rc" "$err_esc"
  fi

  {
    echo "=== Bloodhound Audit FAILED ==="
    echo "URL    : $url"
    echo "Exit   : $max_rc ($error_kind)"
    echo "Error  : $err_msg"
    echo "Report : $out_abs/report.json"
    if [ "$emit_sarif" -eq 1 ]; then
      echo "SARIF  : $out_abs/report.sarif"
    fi
  } >&2
  exit "$max_rc"
fi

decode_b64() {
  if base64 -d >/dev/null 2>&1 </dev/null; then
    base64 -d
  else
    base64 -D
  fi
}

for pass_json in "$work/dl.json" "$work/dd.json" "$work/ml.json"; do
  if ! check_json "$pass_json" '"data":'; then
    if [ "$emit_sarif" -eq 1 ]; then
      url_esc=$(printf '%s' "$url" | json_escape)
      write_fatal_sarif "$out_abs/report.sarif" "$url_esc" 6 "Invalid render JSON envelope from blood-browser"
    fi
    exit 6
  fi
done

shots=""
if [ "$no_shots" -eq 0 ]; then
  extract_b64_key "base64" "$work/dl.json" | decode_b64 > "$out_abs/desktop-light.png"
  extract_b64_key "base64" "$work/dd.json" | decode_b64 > "$out_abs/desktop-dark.png"
  extract_b64_key "base64" "$work/ml.json" | decode_b64 > "$out_abs/mobile-light.png"
  shots_ok=1
  check_png "$out_abs/desktop-light.png" || shots_ok=0
  check_png "$out_abs/desktop-dark.png" || shots_ok=0
  check_png "$out_abs/mobile-light.png" || shots_ok=0
  if [ "$shots_ok" -ne 1 ]; then
    if [ "$emit_sarif" -eq 1 ]; then
      url_esc=$(printf '%s' "$url" | json_escape)
      write_fatal_sarif "$out_abs/report.sarif" "$url_esc" 6 "Invalid or corrupt PNG capture"
    fi
    exit 6
  fi
  shots="desktop-light.png,desktop-dark.png,mobile-light.png"
fi

out_esc=$(printf '%s' "$out_abs" | json_escape)
merge_html="$work/merge.html"
{
  printf '<!doctype html><meta charset="utf-8">\n'
  printf '<script id="dl" type="application/json">'
  strip_json "$work/dl.json"
  printf '</script>\n<script id="dd" type="application/json">'
  strip_json "$work/dd.json"
  printf '</script>\n<script id="ml" type="application/json">'
  strip_json "$work/ml.json"
  printf '</script>\n<script id="meta" type="application/json">'
  fail_json="false"
  [ "$fail_on_warnings" -eq 1 ] && fail_json="true"
  sarif_json="false"
  [ "$emit_sarif" -eq 1 ] && sarif_json="true"
  printf '{"outAbs":"%s","shots":"%s","failOnWarnings":%s,"emitSarif":%s}' \
    "$out_esc" "$shots" "$fail_json" "$sarif_json"
  printf '</script>\n'
  cat <<'EOF'
<pre id="summary"></pre>
<script>
(() => {
  const dl = JSON.parse(document.getElementById("dl").textContent);
  const dd = JSON.parse(document.getElementById("dd").textContent);
  const ml = JSON.parse(document.getElementById("ml").textContent);
  const meta = JSON.parse(document.getElementById("meta").textContent);
  const d = dl.data.data;
  const dk = dd.data.data;
  const m = ml.data.data;
  const ms = (r) => r.timings && r.timings.total ? Math.round(r.timings.total / 100) / 10 : 0;
  const dlMs = ms(dl), ddMs = ms(dd), mlMs = ms(ml);
  const darkChanged = d.theme.effectiveBg !== dk.theme.effectiveBg
    || d.theme.effectiveFg !== dk.theme.effectiveFg
    || d.theme.rootBg !== dk.theme.rootBg
    || d.theme.bodyBg !== dk.theme.bodyBg;
  const noteGroups = new Map();
  const addNotes = (pass, list) => {
    (list || []).forEach((raw) => {
      const n = String(raw || "").trim();
      if (!n) return;
      if (!noteGroups.has(n)) noteGroups.set(n, []);
      const passes = noteGroups.get(n);
      if (passes.indexOf(pass) === -1) passes.push(pass);
    });
  };
  addNotes("desktop-light", dl.notes);
  addNotes("desktop-dark", dd.notes);
  addNotes("mobile-light", ml.notes);
  const notes = [];
  const noteWarnings = [];
  noteGroups.forEach((passes, text) => {
    if (passes.length === 3) {
      notes.push(text);
      noteWarnings.push("Render note: " + text);
    } else {
      const joined = passes.join(", ");
      notes.push(text + " [" + joined + "]");
      noteWarnings.push("Render note (" + joined + "): " + text);
    }
  });
  const warnings = [];
  if (dl.status >= 400) warnings.push("HTTP error status " + dl.status);
  (d.warnings || []).forEach((w) => warnings.push(w));
  (dk.warnings || []).forEach((w) => {
    if (w.indexOf("Low color contrast (dark):") === 0) warnings.push(w);
  });
  (m.warnings || []).forEach((w) => {
    if (w.indexOf("Horizontal overflow") === 0 || w.indexOf("mobile tap target") >= 0) warnings.push(w);
  });
  noteWarnings.forEach((w) => warnings.push(w));

  const lightContrast = d.a11y.contrast;
  const darkContrast = dk.a11y.contrast;
  const contrastTotalFail = lightContrast.failCount + darkContrast.failCount;

  const shots = meta.shots ? meta.shots.split(",").map((s) => meta.outAbs + "/" + s) : [];
  const report = {
    ok: true,
    url: dl.url,
    httpStatus: dl.status,
    renderMs: { desktopLight: dlMs, desktopDark: ddMs, mobileLight: mlMs },
    notes,
    seo: d.seo,
    headings: d.headings,
    landmarks: d.landmarks,
    a11y: {
      totalImages: d.a11y.totalImages,
      missingAltCount: d.a11y.missingAltCount,
      missingAltSamples: d.a11y.missingAltSamples,
      brokenImagesCount: d.a11y.brokenImagesCount,
      brokenImageSamples: d.a11y.brokenImageSamples,
      unlabeledButtonsCount: d.a11y.unlabeledButtonsCount,
      unlabeledButtonSamples: d.a11y.unlabeledButtonSamples,
      unlabeledInputsCount: d.a11y.unlabeledInputsCount,
      unlabeledInputSamples: d.a11y.unlabeledInputSamples,
      totalLinks: d.a11y.totalLinks,
      emptyLinksCount: d.a11y.emptyLinksCount,
      smallTapTargetsCount: m.a11y.smallTapTargetsCount,
      smallTapTargetSamples: m.a11y.smallTapTargetSamples,
      contrast: {
        light: lightContrast,
        dark: darkContrast,
        totalFailCount: contrastTotalFail
      }
    },
    theme: { respondsToDarkMode: darkChanged, light: d.theme, dark: dk.theme },
    layout: { desktop: d.layout, mobile: m.layout },
    botSignals: d.botSignals,
    warnings,
    screenshots: shots
  };

  // SARIF 2.1.0 mapping (BH000-BH017)
  const RULE_DEFS = {
    BH000: { name: "AuditFatalError", text: "Fatal audit execution or network failure", level: "error" },
    BH001: { name: "HttpErrorStatus", text: "HTTP error response status (>= 400)", level: "error" },
    BH002: { name: "AntiBotChallenge", text: "Possible anti-bot or challenge interstitial page", level: "warning" },
    BH003: { name: "TitleIssue", text: "Missing or overly long HTML title element", level: "warning" },
    BH004: { name: "MissingMetaDescription", text: "Missing meta description tag", level: "warning" },
    BH005: { name: "NoindexTrap", text: "Meta robots contains noindex directive", level: "warning" },
    BH006: { name: "MissingHtmlLang", text: "Missing lang attribute on html element", level: "warning" },
    BH007: { name: "MissingViewport", text: "Missing meta viewport tag", level: "warning" },
    BH008: { name: "HeadingHierarchy", text: "Missing/multiple h1 or skipped heading level", level: "warning" },
    BH009: { name: "MissingImageAlt", text: "Image element missing alt attribute", level: "warning" },
    BH010: { name: "BrokenImage", text: "Image failed to load (naturalWidth = 0)", level: "warning" },
    BH011: { name: "UnlabeledButton", text: "Button missing accessible name", level: "warning" },
    BH012: { name: "UnlabeledInput", text: "Form input missing accessible label", level: "warning" },
    BH013: { name: "EmptyLink", text: "Link missing text/label or valid href", level: "warning" },
    BH014: { name: "HorizontalOverflow", text: "Horizontal overflow detected at viewport width", level: "warning" },
    BH015: { name: "SmallTapTarget", text: "Mobile tap target smaller than 24x24 CSS pixels", level: "warning" },
    BH016: { name: "LowColorContrast", text: "Text color contrast below WCAG 2.1 AA threshold", level: "warning" },
    BH017: { name: "RenderNote", text: "Non-fatal page rendering or settling note", level: "note" }
  };
  const classifyWarning = (w) => {
    if (w.indexOf("HTTP error status") === 0) return "BH001";
    if (w.indexOf("Possible anti-bot") === 0) return "BH002";
    if (w.indexOf("Missing <title>") === 0 || w.indexOf("Long <title>") === 0) return "BH003";
    if (w.indexOf("Missing meta description") === 0) return "BH004";
    if (w.indexOf("SEO trap:") === 0 || w.indexOf("noindex") >= 0) return "BH005";
    if (w.indexOf("Missing <html lang>") === 0) return "BH006";
    if (w.indexOf("Missing meta viewport") === 0) return "BH007";
    if (w.indexOf("Missing <h1>") === 0 || w.indexOf("Multiple <h1>") === 0 || w.indexOf("Skipped heading levels") === 0) return "BH008";
    if (w.indexOf("missing alt") >= 0) return "BH009";
    if (w.indexOf("broken image") >= 0) return "BH010";
    if (w.indexOf("unlabeled button") >= 0) return "BH011";
    if (w.indexOf("unlabeled form input") >= 0) return "BH012";
    if (w.indexOf("empty/placeholder link") >= 0) return "BH013";
    if (w.indexOf("Horizontal overflow") === 0) return "BH014";
    if (w.indexOf("mobile tap target") >= 0) return "BH015";
    if (w.indexOf("Low color contrast") === 0) return "BH016";
    if (w.indexOf("Render note") === 0) return "BH017";
    return "BH017";
  };
  const usedRules = new Set();
  const sarifResults = warnings.map((w) => {
    const id = classifyWarning(w);
    usedRules.add(id);
    const def = RULE_DEFS[id];
    return {
      ruleId: id,
      level: def.level,
      message: { text: "[" + report.url + "] " + w },
      locations: [
        {
          physicalLocation: {
            artifactLocation: { uri: "report.json" },
            region: { startLine: 1 }
          }
        }
      ],
      properties: { targetUrl: report.url }
    };
  });
  const sarifRules = Array.from(usedRules).sort().map((id) => ({
    id,
    name: RULE_DEFS[id].name,
    shortDescription: { text: RULE_DEFS[id].text },
    defaultConfiguration: { level: RULE_DEFS[id].level },
    helpUri: "https://github.com/Maulanahb/bloodhound"
  }));
  const sarif = {
    $schema: "https://json.schemastore.org/sarif-2.1.0.json",
    version: "2.1.0",
    runs: [
      {
        tool: {
          driver: {
            name: "Bloodhound",
            version: "0.4.0",
            informationUri: "https://github.com/Maulanahb/bloodhound",
            rules: sarifRules
          }
        },
        results: sarifResults
      }
    ]
  };

  const lines = [
    "=== Bloodhound Audit (Parallel Single-Pass) ===",
    "URL      : " + report.url + " (HTTP " + report.httpStatus + ")",
    "Render   : desktop " + dlMs + "ms | dark " + ddMs + "ms | mobile " + mlMs + "ms",
    "Title    : " + d.seo.title + " (" + d.seo.titleLength + " chars) | lang='" + d.seo.lang + "' | robots='" + d.seo.robots + "'",
    "Headings : h1=" + d.headings.h1Count + " total=" + d.headings.totalHeadings + " skipped=" + d.headings.skippedLevels.length,
    "A11y     : imgs=" + d.a11y.totalImages + " (no-alt=" + d.a11y.missingAltCount + ", broken=" + d.a11y.brokenImagesCount + ") | btn=" + d.a11y.unlabeledButtonsCount + " | input=" + d.a11y.unlabeledInputsCount + " | links=" + d.a11y.emptyLinksCount + " | small-tap=" + m.a11y.smallTapTargetsCount + " | contrast-fail=" + lightContrast.failCount + "/" + darkContrast.failCount,
    "DarkMode : responds=" + darkChanged + " (light bg='" + d.theme.effectiveBg + "' fg='" + d.theme.effectiveFg + "' -> dark bg='" + dk.theme.effectiveBg + "' fg='" + dk.theme.effectiveFg + "')",
    "Overflow : desktop=+" + d.layout.overflowPx + "px | mobile=+" + m.layout.overflowPx + "px"
  ];
  if (m.layout.overflowOffenders.length) lines.push("  Mobile offenders : " + m.layout.overflowOffenders.join(", "));
  if (m.a11y.smallTapTargetSamples.length) lines.push("  Small tap targets: " + m.a11y.smallTapTargetSamples.join(", "));
  if (contrastTotalFail > 0) {
    const fmt = (arr) => arr.map((f) => f.selector + "(" + f.ratio.toFixed(2) + ":1)").join(", ");
    lines.push("  Contrast fails   : light=[" + fmt(lightContrast.failures) + "] dark=[" + fmt(darkContrast.failures) + "]");
  }
  if (!warnings.length) lines.push("Warnings : NONE (clean pass)");
  else {
    lines.push("Warnings (" + warnings.length + "):");
    warnings.forEach((w) => lines.push("  - " + w));
  }
  lines.push("Report   : " + meta.outAbs + "/report.json");
  if (meta.emitSarif) lines.push("SARIF    : " + meta.outAbs + "/report.sarif");
  if (shots.length) lines.push("Captures : " + shots.length + " PNGs in " + meta.outAbs);
  if (meta.failOnWarnings && warnings.length > 0) {
    lines.push("FAIL     : " + warnings.length + " warning(s) found (--fail-on-warnings)");
  }
  window.__REPORT = report;
  window.__SARIF = sarif;
  window.__WARNING_COUNT = warnings.length;
  document.getElementById("summary").textContent = lines.join("\n");
})();
</script>
EOF
} > "$merge_html"

eval_rc=0
blood-browser eval "file://$merge_html" --script "window.__REPORT" > "$out_abs/report.json" 2> "$work/eval.err" || eval_rc=$?
if [ "$eval_rc" -ne 0 ]; then
  rm -f "$out_abs/report.json"
  echo "Error: failed to assemble report.json (exit $eval_rc): $(first_err_line "$work/eval.err")" >&2
  if [ "$emit_sarif" -eq 1 ]; then
    url_esc=$(printf '%s' "$url" | json_escape)
    write_fatal_sarif "$out_abs/report.sarif" "$url_esc" 6 "Failed to assemble report.json"
  fi
  exit 6
fi
if ! check_json "$out_abs/report.json" '"seo":'; then
  if [ "$emit_sarif" -eq 1 ]; then
    url_esc=$(printf '%s' "$url" | json_escape)
    write_fatal_sarif "$out_abs/report.sarif" "$url_esc" 6 "Invalid report.json output"
  fi
  exit 6
fi

if [ "$emit_sarif" -eq 1 ]; then
  sarif_rc=0
  blood-browser eval "file://$merge_html" --script "window.__SARIF" > "$out_abs/report.sarif" 2> "$work/sarif.err" || sarif_rc=$?
  if [ "$sarif_rc" -ne 0 ]; then
    rm -f "$out_abs/report.sarif"
    echo "Error: failed to assemble report.sarif (exit $sarif_rc): $(first_err_line "$work/sarif.err")" >&2
    exit 6
  fi
  if ! check_json "$out_abs/report.sarif" '"runs"'; then
    exit 6
  fi
fi

blood-browser text "file://$merge_html"
printf '\n'

if [ "$fail_on_warnings" -eq 1 ]; then
  warn_count=$(blood-browser eval "file://$merge_html" --script "window.__WARNING_COUNT" 2>/dev/null | tr -d ' \t\r\n' || echo 0)
  if ! LC_ALL=C awk -v n="$warn_count" 'BEGIN { if (n ~ /^[0-9]+$/ && n+0 == 0) exit 0; exit 1 }'; then
    exit 1
  fi
fi
