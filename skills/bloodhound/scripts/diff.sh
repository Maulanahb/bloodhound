#!/bin/sh
# Zero-dependency pixel visual regression diff powered by Blood Browser's 2D Canvas.
# Compares two URLs, two PNGs, or a baseline PNG against a live URL.
# Usage: diff.sh [--viewport WxH] [--dark] [--full-page] [--threshold N] [--fail-over PCT] LEFT RIGHT [OUT_DIR]
set -eu

viewport="1280x720"
dark=0
full_page=0
threshold=10
settle_ms=1500
timeout_ms=30000
fail_over=""

while [ $# -gt 0 ]; do
  case "$1" in
    --viewport) viewport="$2"; shift 2 ;;
    --dark) dark=1; shift ;;
    --full-page) full_page=1; shift ;;
    --threshold) threshold="$2"; shift 2 ;;
    --settle-ms) settle_ms="$2"; shift 2 ;;
    --timeout) timeout_ms="$2"; shift 2 ;;
    --fail-over) fail_over="$2"; shift 2 ;;
    -h|--help)
      echo "Usage: diff.sh [--viewport WxH] [--dark] [--full-page] [--threshold N] [--fail-over PCT] LEFT RIGHT [OUT_DIR]"
      exit 0 ;;
    *) break ;;
  esac
done

[ $# -ge 2 ] || { echo "Usage: diff.sh [OPTIONS] LEFT RIGHT [OUT_DIR]" >&2; exit 2; }
left=$1
right=$2
out_dir=${3:-./bh-diff}

command -v blood-browser >/dev/null 2>&1 || { echo "blood-browser not found in PATH." >&2; exit 1; }

mkdir -p "$out_dir"
out_abs=$(CDPATH= cd -- "$out_dir" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/bb-diff.XXXXXX")
trap 'rm -rf "$work"' EXIT

capture_side() {
  target=$1
  dest=$2
  if [ -f "$target" ]; then
    cp "$target" "$dest"
  else
    set -- screenshot --viewport "$viewport" --animations freeze \
      --clock-ms 1700000000000 --seed qa --settle-ms "$settle_ms" --timeout "$timeout_ms"
    [ "$dark" -eq 1 ] && set -- "$@" --dark
    [ "$full_page" -eq 1 ] && set -- "$@" --full-page
    blood-browser "$@" -o "$dest" "$target"
  fi
}

capture_side "$left" "$out_abs/left.png" &
pid_l=$!
capture_side "$right" "$out_abs/right.png" &
pid_r=$!
wait "$pid_l"
wait "$pid_r"

encode_b64() {
  base64 < "$1" | tr -d '\r\n'
}
decode_b64() {
  if base64 -d >/dev/null 2>&1 </dev/null; then base64 -d; else base64 -D; fi
}

harness="$work/diff.html"
{
  printf '<!doctype html><meta charset="utf-8">\n<img id="a" src="data:image/png;base64,'
  encode_b64 "$out_abs/left.png"
  printf '">\n<img id="b" src="data:image/png;base64,'
  encode_b64 "$out_abs/right.png"
  printf '">\n<script id="cfg" type="application/json">{"thr":%s,"failOver":"%s","outAbs":"%s"}</script>\n' \
    "$threshold" "$fail_over" "$(printf '%s' "$out_abs" | sed 's/\\/\\\\/g; s/"/\\"/g')"
  cat <<'EOF'
<pre id="summary"></pre>
<script>
window.__DIFF_READY = false;
function runDiff() {
  if (window.__DIFF_READY) return;
  const cfg = JSON.parse(document.getElementById("cfg").textContent);
  const a = document.getElementById("a");
  const b = document.getElementById("b");
  const w = Math.max(a.naturalWidth, b.naturalWidth);
  const h = Math.max(a.naturalHeight, b.naturalHeight);
  const ca = document.createElement("canvas"); ca.width = w; ca.height = h;
  const cb = document.createElement("canvas"); cb.width = w; cb.height = h;
  const cd = document.createElement("canvas"); cd.width = w; cd.height = h;
  const xa = ca.getContext("2d"); xa.drawImage(a, 0, 0);
  const xb = cb.getContext("2d"); xb.drawImage(b, 0, 0);
  const xd = cd.getContext("2d");
  const da = xa.getImageData(0, 0, w, h).data;
  const db = xb.getImageData(0, 0, w, h).data;
  const out = xd.createImageData(w, h);
  const dd = out.data;
  const thr = cfg.thr;
  let changed = 0, minX = w, minY = h, maxX = -1, maxY = -1;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      const diff = Math.max(
        Math.abs(da[i] - db[i]),
        Math.abs(da[i+1] - db[i+1]),
        Math.abs(da[i+2] - db[i+2]),
        Math.abs(da[i+3] - db[i+3])
      );
      if (diff > thr) {
        changed++;
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
        dd[i] = 255; dd[i+1] = 0; dd[i+2] = 170; dd[i+3] = 255;
      } else {
        dd[i] = Math.round(da[i] * 0.35);
        dd[i+1] = Math.round(da[i+1] * 0.35);
        dd[i+2] = Math.round(da[i+2] * 0.35);
        dd[i+3] = 255;
      }
    }
  }
  xd.putImageData(out, 0, 0);
  const total = w * h;
  const pct = total > 0 ? Math.round((changed / total) * 10000) / 100 : 0;
  const box = changed > 0 ? { x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1 } : null;
  const exceeded = cfg.failOver !== "" && pct > parseFloat(cfg.failOver);
  window.__DIFF_REPORT = {
    width: w, height: h,
    leftSize: a.naturalWidth + "x" + a.naturalHeight,
    rightSize: b.naturalWidth + "x" + b.naturalHeight,
    sizeMismatch: (a.naturalWidth !== b.naturalWidth || a.naturalHeight !== b.naturalHeight),
    threshold: thr, totalPixels: total, changedPixels: changed, diffPercent: pct,
    changedBox: box, exceeded
  };
  window.__DIFF_B64 = cd.toDataURL("image/png").replace(/^data:image\/png;base64,/, "");
  const lines = [
    "=== Bloodhound Visual Diff ===",
    "Sizes    : left=" + window.__DIFF_REPORT.leftSize + " | right=" + window.__DIFF_REPORT.rightSize,
    "Changed  : " + changed + " / " + total + " px (" + pct + "%, threshold=" + thr + ")"
  ];
  if (box) lines.push("Region   : x=" + box.x + " y=" + box.y + " " + box.width + "x" + box.height);
  if (window.__DIFF_REPORT.sizeMismatch) lines.push("Notice   : Image dimensions differ");
  lines.push("Diff PNG : " + cfg.outAbs + "/diff.png");
  lines.push("Report   : " + cfg.outAbs + "/diff-report.json");
  if (exceeded) lines.push("FAIL     : diffPercent (" + pct + "%) exceeds --fail-over (" + cfg.failOver + "%)");
  document.getElementById("summary").textContent = lines.join("\n");
  window.__DIFF_READY = true;
}
if (document.readyState === "complete") runDiff();
else window.addEventListener("load", runDiff);
</script>
EOF
} > "$harness"

blood-browser eval "file://$harness" --wait-function "window.__DIFF_READY === true" --timeout "$timeout_ms" \
  --script "({b64: window.__DIFF_B64})" > "$work/b64.json"
sed -n 's/.*"b64":"\([^"]*\)".*/\1/p' "$work/b64.json" | decode_b64 > "$out_abs/diff.png"

blood-browser eval "file://$harness" --wait-function "window.__DIFF_READY === true" --timeout "$timeout_ms" \
  --script "window.__DIFF_REPORT" > "$out_abs/diff-report.json"

sum_html="$work/summary.html"
{
  printf '<!doctype html><meta charset="utf-8"><script id="r" type="application/json">'
  cat "$out_abs/diff-report.json"
  printf '</script><script id="c" type="application/json">{"failOver":"%s","outAbs":"%s"}</script><pre id="s"></pre>' \
    "$fail_over" "$(printf '%s' "$out_abs" | sed 's/\\/\\\\/g; s/"/\\"/g')"
  cat <<'EOF'
<script>
(() => {
  const r = JSON.parse(document.getElementById("r").textContent);
  const c = JSON.parse(document.getElementById("c").textContent);
  const lines = [
    "=== Bloodhound Visual Diff ===",
    "Sizes    : left=" + r.leftSize + " | right=" + r.rightSize,
    "Changed  : " + r.changedPixels + " / " + r.totalPixels + " px (" + r.diffPercent + "%, threshold=" + r.threshold + ")"
  ];
  if (r.changedBox) lines.push("Region   : x=" + r.changedBox.x + " y=" + r.changedBox.y + " " + r.changedBox.width + "x" + r.changedBox.height);
  if (r.sizeMismatch) lines.push("Notice   : Image dimensions differ");
  lines.push("Diff PNG : " + c.outAbs + "/diff.png");
  lines.push("Report   : " + c.outAbs + "/diff-report.json");
  if (r.exceeded) lines.push("FAIL     : diffPercent (" + r.diffPercent + "%) exceeds --fail-over (" + c.failOver + "%)");
  document.getElementById("s").textContent = lines.join("\n");
})();
</script>
EOF
} > "$sum_html"
blood-browser text "file://$sum_html"
printf '\n'

if grep -q '"exceeded":true' "$out_abs/diff-report.json"; then
  exit 1
fi
