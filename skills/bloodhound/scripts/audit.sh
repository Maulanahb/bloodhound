#!/bin/sh
# Zero-dependency parallel single-pass visual, SEO, accessibility, dark-mode,
# and responsive overflow audit powered by Blood Browser.
# Injection-safe: untrusted page JSON is never shell-interpolated.
# Usage: audit.sh [--no-screenshots] [--settle-ms MS] [--timeout MS] URL [OUT_DIR]
set -eu

usage() {
  echo "Usage: audit.sh [--no-screenshots] [--settle-ms MS] [--timeout MS] URL [OUT_DIR]"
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

no_shots=0
timeout_ms=30000
settle_ms=1500
while [ $# -gt 0 ]; do
  case "$1" in
    --no-screenshots) no_shots=1; shift ;;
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

work=$(mktemp -d "${TMPDIR:-/tmp}/bb-audit.XXXXXX")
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

  {
    echo "=== Bloodhound Audit FAILED ==="
    echo "URL    : $url"
    echo "Exit   : $max_rc ($error_kind)"
    echo "Error  : $err_msg"
    echo "Report : $out_abs/report.json"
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
    exit 6
  fi
done

shots=""
if [ "$no_shots" -eq 0 ]; then
  sed -n 's/.*"base64":"\([^"]*\)".*/\1/p' "$work/dl.json" | decode_b64 > "$out_abs/desktop-light.png"
  sed -n 's/.*"base64":"\([^"]*\)".*/\1/p' "$work/dd.json" | decode_b64 > "$out_abs/desktop-dark.png"
  sed -n 's/.*"base64":"\([^"]*\)".*/\1/p' "$work/ml.json" | decode_b64 > "$out_abs/mobile-light.png"
  shots_ok=1
  check_png "$out_abs/desktop-light.png" || shots_ok=0
  check_png "$out_abs/desktop-dark.png" || shots_ok=0
  check_png "$out_abs/mobile-light.png" || shots_ok=0
  if [ "$shots_ok" -ne 1 ]; then
    exit 6
  fi
  shots="desktop-light.png,desktop-dark.png,mobile-light.png"
fi

# Strip base64 payloads & safely escape closing tags inside <script type="application/json"> (zero shell expansion!)
strip_json() {
  sed 's/"base64":"[^"]*"/"base64":""/g; s/<\//<\\\//g' "$1"
}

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
  printf '{"outAbs":"%s","shots":"%s"}' "$out_esc" "$shots"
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
  (m.warnings || []).forEach((w) => {
    if (w.indexOf("Horizontal overflow") === 0 || w.indexOf("mobile tap target") >= 0) warnings.push(w);
  });
  noteWarnings.forEach((w) => warnings.push(w));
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
      smallTapTargetSamples: m.a11y.smallTapTargetSamples
    },
    theme: { respondsToDarkMode: darkChanged, light: d.theme, dark: dk.theme },
    layout: { desktop: d.layout, mobile: m.layout },
    botSignals: d.botSignals,
    warnings,
    screenshots: shots
  };
  const lines = [
    "=== Bloodhound Audit (Parallel Single-Pass) ===",
    "URL      : " + report.url + " (HTTP " + report.httpStatus + ")",
    "Render   : desktop " + dlMs + "ms | dark " + ddMs + "ms | mobile " + mlMs + "ms",
    "Title    : " + d.seo.title + " (" + d.seo.titleLength + " chars) | lang='" + d.seo.lang + "' | robots='" + d.seo.robots + "'",
    "Headings : h1=" + d.headings.h1Count + " total=" + d.headings.totalHeadings + " skipped=" + d.headings.skippedLevels.length,
    "A11y     : imgs=" + d.a11y.totalImages + " (no-alt=" + d.a11y.missingAltCount + ", broken=" + d.a11y.brokenImagesCount + ") | btn=" + d.a11y.unlabeledButtonsCount + " | input=" + d.a11y.unlabeledInputsCount + " | links=" + d.a11y.emptyLinksCount + " | small-tap=" + m.a11y.smallTapTargetsCount,
    "DarkMode : responds=" + darkChanged + " (light bg='" + d.theme.effectiveBg + "' fg='" + d.theme.effectiveFg + "' -> dark bg='" + dk.theme.effectiveBg + "' fg='" + dk.theme.effectiveFg + "')",
    "Overflow : desktop=+" + d.layout.overflowPx + "px | mobile=+" + m.layout.overflowPx + "px"
  ];
  if (m.layout.overflowOffenders.length) lines.push("  Mobile offenders : " + m.layout.overflowOffenders.join(", "));
  if (m.a11y.smallTapTargetSamples.length) lines.push("  Small tap targets: " + m.a11y.smallTapTargetSamples.join(", "));
  if (!warnings.length) lines.push("Warnings : NONE (clean pass)");
  else {
    lines.push("Warnings (" + warnings.length + "):");
    warnings.forEach((w) => lines.push("  - " + w));
  }
  lines.push("Report   : " + meta.outAbs + "/report.json");
  if (shots.length) lines.push("Captures : " + shots.length + " PNGs in " + meta.outAbs);
  window.__REPORT = report;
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
  exit 6
fi
if ! check_json "$out_abs/report.json" '"seo":'; then
  exit 6
fi

blood-browser text "file://$merge_html"
printf '\n'
