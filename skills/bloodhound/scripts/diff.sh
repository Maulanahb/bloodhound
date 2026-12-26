#!/bin/sh
# Zero-dependency pixel visual regression diff powered by Blood Browser's 2D Canvas.
# Compares two URLs, two PNGs, or a baseline PNG against a live URL.
# Usage: diff.sh [--viewport WxH] [--dark] [--full-page] [--threshold N] [--settle-ms MS] [--timeout MS] [--fail-over PCT] LEFT RIGHT [OUT_DIR]
set -eu

usage() {
  echo "Usage: diff.sh [--viewport WxH] [--dark] [--full-page] [--threshold N] [--settle-ms MS] [--timeout MS] [--fail-over PCT] LEFT RIGHT [OUT_DIR]"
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

validate_viewport() {
  _vp=$1
  if ! printf '%s' "$_vp" | LC_ALL=C grep -Eq '^[1-9][0-9]*x[1-9][0-9]*$'; then
    echo "Error: invalid --viewport '$_vp' (expected WxH with integers 1..16384)." >&2
    exit 2
  fi
  _vw=${_vp%%x*}
  _vh=${_vp#*x}
  if ! LC_ALL=C awk -v w="$_vw" -v h="$_vh" 'BEGIN{ if (w+0 < 1 || w+0 > 16384 || h+0 < 1 || h+0 > 16384) exit 1 }'; then
    echo "Error: invalid --viewport '$_vp' (width and height must be 1..16384)." >&2
    exit 2
  fi
}

validate_fail_over() {
  _val=$1
  if ! LC_ALL=C awk -v v="$_val" 'BEGIN{ if (v !~ /^([0-9]+(\.[0-9]+)?|\.[0-9]+)$/ || v+0 < 0 || v+0 > 100) exit 1 }'; then
    echo "Error: invalid --fail-over '$_val' (expected number 0..100)." >&2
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

viewport="1280x720"
dark=0
full_page=0
threshold=10
settle_ms=1500
timeout_ms=30000
fail_over=""

while [ $# -gt 0 ]; do
  case "$1" in
    --viewport)
      need_arg "$#" "${2:-}" "$1"
      viewport=$2
      shift 2 ;;
    --viewport=*)
      viewport=${1#*=}
      if [ -z "$viewport" ]; then
        echo "Error: option '--viewport' requires a value." >&2
        usage >&2
        exit 2
      fi
      shift ;;
    --dark) dark=1; shift ;;
    --full-page) full_page=1; shift ;;
    --threshold)
      need_arg "$#" "${2:-}" "$1"
      threshold=$2
      shift 2 ;;
    --threshold=*)
      threshold=${1#*=}
      if [ -z "$threshold" ]; then
        echo "Error: option '--threshold' requires a value." >&2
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
    --fail-over)
      need_arg "$#" "${2:-}" "$1"
      fail_over=$2
      shift 2 ;;
    --fail-over=*)
      fail_over=${1#*=}
      if [ -z "$fail_over" ]; then
        echo "Error: option '--fail-over' requires a value." >&2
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

[ $# -ge 2 ] || { usage >&2; exit 2; }
left=$1
right=$2
out_dir=${3:-./bh-diff}

if [ -z "$left" ] || [ -z "$right" ]; then
  echo "Error: LEFT and RIGHT must not be empty." >&2
  usage >&2
  exit 2
fi
validate_viewport "$viewport"
validate_int_range "--threshold" "$threshold" 0 255
validate_int_range "--settle-ms" "$settle_ms" 1 3600000
validate_int_range "--timeout" "$timeout_ms" 1 600000
if [ -n "$fail_over" ]; then
  validate_fail_over "$fail_over"
fi

command -v blood-browser >/dev/null 2>&1 || { echo "blood-browser not found in PATH." >&2; exit 1; }

mkdir -p "$out_dir"
out_abs=$(CDPATH='' cd -- "$out_dir" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/bb-diff.XXXXXX")
trap 'rm -rf "$work"' EXIT

capture_side() {
  _target=$1
  _dest=$2
  _err=$3
  if [ -f "$_target" ]; then
    _src_abs=$(CDPATH='' cd -- "$(dirname -- "$_target")" && pwd)/$(basename -- "$_target")
    if [ "$_src_abs" != "$_dest" ]; then
      cp "$_target" "$_dest"
    fi
  else
    set -- screenshot --viewport "$viewport" --animations freeze \
      --clock-ms 1700000000000 --seed qa --settle-ms "$settle_ms" --timeout "$timeout_ms"
    [ "$dark" -eq 1 ] && set -- "$@" --dark
    [ "$full_page" -eq 1 ] && set -- "$@" --full-page
    blood-browser "$@" -o "$_dest" "$_target" 2> "$_err"
  fi
}

same_left=0
same_right=0
if [ -f "$left" ]; then
  _sl=$(CDPATH='' cd -- "$(dirname -- "$left")" && pwd)/$(basename -- "$left")
  [ "$_sl" = "$out_abs/left.png" ] && same_left=1
fi
if [ -f "$right" ]; then
  _sr=$(CDPATH='' cd -- "$(dirname -- "$right")" && pwd)/$(basename -- "$right")
  [ "$_sr" = "$out_abs/right.png" ] && same_right=1
fi

capture_side "$left" "$out_abs/left.png" "$work/left.err" &
pid_l=$!
capture_side "$right" "$out_abs/right.png" "$work/right.err" &
pid_r=$!

rc_l=0; rc_r=0
wait "$pid_l" || rc_l=$?
wait "$pid_r" || rc_r=$?

max_rc=0
[ "$rc_l" -gt "$max_rc" ] && max_rc=$rc_l
[ "$rc_r" -gt "$max_rc" ] && max_rc=$rc_r
if [ "$max_rc" -ne 0 ]; then
  err_msg=""
  if [ "$rc_l" -ne 0 ]; then err_msg=$(first_err_line "$work/left.err"); fi
  if [ -z "$err_msg" ] && [ "$rc_r" -ne 0 ]; then err_msg=$(first_err_line "$work/right.err"); fi
  if [ -z "$err_msg" ]; then err_msg="capture exited with code $max_rc"; fi
  [ "$same_left" -eq 0 ] && rm -f "$out_abs/left.png"
  [ "$same_right" -eq 0 ] && rm -f "$out_abs/right.png"
  echo "Error: blood-browser capture failed (exit $max_rc): $err_msg" >&2
  exit "$max_rc"
fi

png_ok=1
check_png "$out_abs/left.png" || png_ok=0
check_png "$out_abs/right.png" || png_ok=0
if [ "$png_ok" -ne 1 ]; then
  exit 6
fi

encode_b64() {
  base64 < "$1" | tr -d '\r\n'
}
decode_b64() {
  if base64 -d >/dev/null 2>&1 </dev/null; then base64 -d; else base64 -D; fi
}

out_esc=$(printf '%s' "$out_abs" | json_escape)
fail_esc=$(printf '%s' "$fail_over" | json_escape)

harness="$work/diff.html"
{
  printf '<!doctype html><meta charset="utf-8">\n<img id="a" src="data:image/png;base64,'
  encode_b64 "$out_abs/left.png"
  printf '">\n<img id="b" src="data:image/png;base64,'
  encode_b64 "$out_abs/right.png"
  printf '">\n<script id="cfg" type="application/json">{"thr":%s,"failOver":"%s","outAbs":"%s"}</script>\n' \
    "$threshold" "$fail_esc" "$out_esc"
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
  window.__DIFF_READY = true;
}
if (document.readyState === "complete") runDiff();
else window.addEventListener("load", runDiff);
</script>
EOF
} > "$harness"

# Single-pass eval: run the Canvas pixel diff loop ONCE and extract both diff.png and diff-report.json
eval_rc=0
blood-browser eval "file://$harness" --wait-function "window.__DIFF_READY === true" --timeout "$timeout_ms" \
  --script "Object.assign({}, window.__DIFF_REPORT, {_b64: window.__DIFF_B64})" \
  > "$work/diff-out.json" 2> "$work/diff.err" || eval_rc=$?
if [ "$eval_rc" -ne 0 ]; then
  echo "Error: blood-browser visual diff failed (exit $eval_rc): $(first_err_line "$work/diff.err")" >&2
  exit "$eval_rc"
fi
if ! check_json "$work/diff-out.json" '"totalPixels":'; then
  exit 6
fi
if ! grep -Eq '"_b64"[[:space:]]*:[[:space:]]*"[^"]+"' "$work/diff-out.json"; then
  rm -f "$out_abs/diff.png" "$out_abs/diff-report.json"
  echo "Error: visual diff output missing encoded PNG payload" >&2
  exit 6
fi

sed -n 's/.*"_b64"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$work/diff-out.json" | decode_b64 > "$out_abs/diff.png"
sed -e 's/,[[:space:]]*"_b64"[[:space:]]*:[[:space:]]*"[^"]*"//' \
    -e 's/"_b64"[[:space:]]*:[[:space:]]*"[^"]*"[[:space:]]*,//' \
    "$work/diff-out.json" > "$out_abs/diff-report.json"

post_ok=1
check_png "$out_abs/diff.png" || post_ok=0
check_json "$out_abs/diff-report.json" '"totalPixels":' || post_ok=0
if [ "$post_ok" -ne 1 ]; then
  exit 6
fi

sum_html="$work/summary.html"
{
  printf '<!doctype html><meta charset="utf-8"><script id="r" type="application/json">'
  sed 's/<\//<\\\//g' "$out_abs/diff-report.json"
  printf '</script><script id="c" type="application/json">{"failOver":"%s","outAbs":"%s"}</script><pre id="s"></pre>' \
    "$fail_esc" "$out_esc"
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

if grep -Eq '"exceeded"[[:space:]]*:[[:space:]]*true' "$out_abs/diff-report.json"; then
  exit 1
fi
