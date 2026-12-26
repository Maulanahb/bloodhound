#!/bin/sh
# Zero-dependency parallel single-pass visual, SEO, accessibility, dark-mode,
# and responsive overflow audit powered by Blood Browser.
# Injection-safe: untrusted page JSON is never shell-interpolated.
# Usage: audit.sh [--no-screenshots] [--settle-ms MS] [--timeout MS] URL [OUT_DIR]
set -eu

no_shots=0
timeout_ms=30000
settle_ms=1500
while [ $# -gt 0 ]; do
  case "$1" in
    --no-screenshots) no_shots=1; shift ;;
    --timeout) timeout_ms="$2"; shift 2 ;;
    --settle-ms) settle_ms="$2"; shift 2 ;;
    -h|--help)
      echo "Usage: audit.sh [--no-screenshots] [--settle-ms MS] [--timeout MS] URL [OUT_DIR]"
      exit 0 ;;
    *) break ;;
  esac
done

[ $# -ge 1 ] || { echo "Usage: audit.sh [--no-screenshots] [--settle-ms MS] [--timeout MS] URL [OUT_DIR]" >&2; exit 2; }
url=$1
out_dir=${2:-./bh-audit}

command -v blood-browser >/dev/null 2>&1 || {
  echo "blood-browser not found in PATH. Install: curl -fsSL https://raw.githubusercontent.com/context-dot-dev/blood-browser/main/install.sh | sh" >&2
  exit 1
}

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
checks_js=$(tr '\r\n' '  ' < "$script_dir/audit-checks.js")

mkdir -p "$out_dir"
out_abs=$(CDPATH= cd -- "$out_dir" && pwd)

work=$(mktemp -d "${TMPDIR:-/tmp}/bb-audit.XXXXXX")
trap 'rm -rf "$work"' EXIT

outputs="screenshot,data"
[ "$no_shots" -eq 1 ] && outputs="data"

# Launch all 3 passes in parallel (single-pass screenshot + DOM checks per viewport/theme)
blood-browser render --viewport 1280x720 --outputs "$outputs" --timings --json \
  --animations freeze --clock-ms 1700000000000 --seed qa \
  --settle-ms "$settle_ms" --timeout "$timeout_ms" --script "$checks_js" "$url" > "$work/dl.json" &
pid_dl=$!

blood-browser render --viewport 1280x720 --dark --outputs "$outputs" --timings --json \
  --animations freeze --clock-ms 1700000000000 --seed qa \
  --settle-ms "$settle_ms" --timeout "$timeout_ms" --script "$checks_js" "$url" > "$work/dd.json" &
pid_dd=$!

blood-browser render --viewport 390x844 --outputs "$outputs" --timings --json \
  --animations freeze --clock-ms 1700000000000 --seed qa \
  --settle-ms "$settle_ms" --timeout "$timeout_ms" --script "$checks_js" "$url" > "$work/ml.json" &
pid_ml=$!

wait "$pid_dl"
wait "$pid_dd"
wait "$pid_ml"

decode_b64() {
  if base64 -d >/dev/null 2>&1 </dev/null; then
    base64 -d
  else
    base64 -D
  fi
}

shots=""
if [ "$no_shots" -eq 0 ]; then
  sed -n 's/.*"base64":"\([^"]*\)".*/\1/p' "$work/dl.json" | decode_b64 > "$out_abs/desktop-light.png"
  sed -n 's/.*"base64":"\([^"]*\)".*/\1/p' "$work/dd.json" | decode_b64 > "$out_abs/desktop-dark.png"
  sed -n 's/.*"base64":"\([^"]*\)".*/\1/p' "$work/ml.json" | decode_b64 > "$out_abs/mobile-light.png"
  shots="desktop-light.png,desktop-dark.png,mobile-light.png"
fi

# Strip base64 payloads & safely embed JSON inside <script type="application/json"> (zero shell expansion!)
strip_json() {
  sed 's/"base64":"[^"]*"/"base64":""/g; s/<\/script/<\\\/script/gi' "$1"
}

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
  printf '{"outAbs":"%s","shots":"%s"}' "$(printf '%s' "$out_abs" | sed 's/\\/\\\\/g; s/"/\\"/g')" "$shots"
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
  const darkChanged = d.theme.bodyBg !== dk.theme.bodyBg || d.theme.rootBg !== dk.theme.rootBg || d.theme.bodyColor !== dk.theme.bodyColor;
  const notes = [];
  (dl.notes || []).forEach(n => notes.push("desktop-light: " + n));
  (dd.notes || []).forEach(n => notes.push("desktop-dark: " + n));
  (ml.notes || []).forEach(n => notes.push("mobile-light: " + n));
  const warnings = [];
  if (dl.status >= 400) warnings.push("HTTP error status " + dl.status);
  (d.warnings || []).forEach(w => warnings.push(w));
  (m.warnings || []).forEach(w => {
    if (w.indexOf("Horizontal overflow") === 0 || w.indexOf("mobile tap target") >= 0) warnings.push(w);
  });
  notes.forEach(n => warnings.push("Render note (" + n + ")"));
  const shots = meta.shots ? meta.shots.split(",").map(s => meta.outAbs + "/" + s) : [];
  const report = {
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
      unlabeledInputsCount: d.a11y.unlabeledInputsCount,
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
    "DarkMode : responds=" + darkChanged + " (light-bg='" + d.theme.bodyBg + "' vs dark-bg='" + dk.theme.bodyBg + "')",
    "Overflow : desktop=+" + d.layout.overflowPx + "px | mobile=+" + m.layout.overflowPx + "px"
  ];
  if (m.layout.overflowOffenders.length) lines.push("  Mobile offenders : " + m.layout.overflowOffenders.join(", "));
  if (m.a11y.smallTapTargetSamples.length) lines.push("  Small tap targets: " + m.a11y.smallTapTargetSamples.join(", "));
  if (!warnings.length) lines.push("Warnings : NONE (clean pass)");
  else {
    lines.push("Warnings (" + warnings.length + "):");
    warnings.forEach(w => lines.push("  - " + w));
  }
  lines.push("Report   : " + meta.outAbs + "/report.json");
  if (shots.length) lines.push("Captures : " + shots.length + " PNGs in " + meta.outAbs);
  window.__REPORT = report;
  document.getElementById("summary").textContent = lines.join("\n");
})();
</script>
EOF
} > "$merge_html"

blood-browser eval "file://$merge_html" --script "window.__REPORT" > "$out_abs/report.json"
blood-browser text "file://$merge_html"
printf '\n'
