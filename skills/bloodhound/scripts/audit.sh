#!/bin/sh
# Zero-dependency parallel single-pass visual, SEO, accessibility, WCAG contrast,
# dark-mode, and responsive overflow audit powered by Blood Browser.
# Injection-safe: untrusted page JSON is never shell-interpolated.
# Usage: audit.sh [--no-screenshots] [--fail-on-warnings] [--sarif] [--settle-ms MS] [--timeout MS] URL [OUT_DIR]
set -eu
version="0.5.0"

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
    gsub(/\\/, "\\\\\\\\")
    gsub(/"/, "\\\"")
    gsub(/\t/, "\\t")
    gsub(/\r/, "")
    gsub(/</, "\\u003c")
    if (!first) printf "\\n"
    printf "%s", $0
    first=0
  }'
}

# Zero-regex POSIX file:// URI percent-encoder (safe on Linux/macOS for spaces, #, %, UTF-8)
file_uri() {
  printf 'file://'
  printf '%s' "$1" | LC_ALL=C od -An -tx1 -v | LC_ALL=C awk '
    BEGIN {
      keep = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/"
      for (i = 0; i < 256; i++) map[sprintf("%02x", i)] = sprintf("%%%02X", i)
      for (i = 32; i < 127; i++) {
        c = sprintf("%c", i)
        if (index(keep, c) > 0) map[sprintf("%02x", i)] = c
      }
    }
    {
      for (i = 1; i <= NF; i++) printf "%s", map[tolower($i)]
    }
  '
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

# Zero-regex awk strip of "base64":"..." + escape "<" for safe <script> embedding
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
      while ((s = index(out, "<")) > 0) {
        printf "%s\\u003c", substr(out, 1, s - 1)
        out = substr(out, s + 1)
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
          "version": "$version",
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

fail_audit() {
  max_rc=$1
  err_msg=$2
  case "$max_rc" in
    4) error_kind="load_or_network_error" ;;
    5) error_kind="timeout" ;;
    6) error_kind="render_or_script_error" ;;
    *) error_kind="audit_error" ;;
  esac

  url_esc=$(printf '%s' "$url" | json_escape)
  err_esc=$(printf '%s' "$err_msg" | json_escape)
  rm -f "$out_abs/desktop-light.png" "$out_abs/desktop-dark.png" "$out_abs/mobile-light.png"

  cat > "$out_abs/report.json" <<EOF
{
  "ok": false,
  "schemaVersion": "1.0",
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
}

if [ "$max_rc" -ne 0 ]; then
  err_msg=""
  if [ "$dl_rc" -eq "$max_rc" ]; then err_msg=$(first_err_line "$work/dl.err"); fi
  if [ -z "$err_msg" ] && [ "$dd_rc" -eq "$max_rc" ]; then err_msg=$(first_err_line "$work/dd.err"); fi
  if [ -z "$err_msg" ] && [ "$ml_rc" -eq "$max_rc" ]; then err_msg=$(first_err_line "$work/ml.err"); fi
  if [ -z "$err_msg" ]; then err_msg=$(first_err_line "$work/dl.err"); fi
  if [ -z "$err_msg" ]; then err_msg=$(first_err_line "$work/dd.err"); fi
  if [ -z "$err_msg" ]; then err_msg=$(first_err_line "$work/ml.err"); fi
  if [ -z "$err_msg" ]; then err_msg="blood-browser exited with code $max_rc"; fi

  fail_audit "$max_rc" "$err_msg"
fi

decode_b64() {
  if base64 -d >/dev/null 2>&1 </dev/null; then
    base64 -d
  else
    base64 -D
  fi
}

out_esc=$(printf '%s' "$out_abs" | json_escape)
for pass in dl dd ml; do
  check_json "$work/$pass.json" '"data":' || fail_audit 6 "Invalid $pass render envelope"
done

shots=""
if [ "$no_shots" -eq 0 ]; then
  save_capture() {
    extract_b64_key "base64" "$work/$1.json" | decode_b64 > "$work/$2.png" ||
      fail_audit 6 "Cannot decode $2 screenshot"
    check_png "$work/$2.png" || fail_audit 6 "Invalid $2 screenshot"
  }
  save_capture dl desktop-light
  save_capture dd desktop-dark
  save_capture ml mobile-light
  shots="\"$out_esc/desktop-light.png\",\"$out_esc/desktop-dark.png\",\"$out_esc/mobile-light.png\""
fi

merge_html="$work/merge.html"
fail_json=false
sarif_json=false
[ "$fail_on_warnings" -eq 0 ] || fail_json=true
[ "$emit_sarif" -eq 0 ] || sarif_json=true
[ -r "$script_dir/audit-report.js" ] || fail_audit 6 "Missing audit-report.js"
{
  printf '<!doctype html><meta charset="utf-8">\n'
  for pass in dl dd ml; do
    printf '<script id="%s" type="application/json">' "$pass"
    strip_json "$work/$pass.json"
    printf '</script>\n'
  done
  printf '<script id="meta" type="application/json">'
  printf '{"outAbs":"%s","reportPath":"%s/report.json","sarifPath":"%s/report.sarif",' "$out_esc" "$out_esc" "$out_esc"
  printf '"screenshots":[%s],"failOnWarnings":%s,"emitSarif":%s,"version":"%s"}' "$shots" "$fail_json" "$sarif_json" "$version"
  printf '</script>\n<pre id="summary"></pre>\n<script>\n'
  cat "$script_dir/audit-report.js"
  printf '\n</script>\n'
} > "$merge_html"

merge_uri=$(file_uri "$merge_html")

stage_result() {
  blood-browser eval "$merge_uri" --script "window.__AUDIT.$1" \
    > "$work/$2" 2> "$work/eval.err" || fail_audit 6 "Failed to assemble $2"
  check_json "$work/$2" "$3" || fail_audit 6 "Invalid $2 output"
}

stage_result report report.json '"findings":'
if [ "$emit_sarif" -eq 1 ]; then
  stage_result sarif report.sarif '"runs":'
fi
warn_count=0
if [ "$fail_on_warnings" -eq 1 ]; then
  warn_count=$(blood-browser eval "$merge_uri" --script "window.__AUDIT.warningCount") ||
    fail_audit 6 "Cannot read warning count"
  case "$warn_count" in
    ''|*[!0-9]*) fail_audit 6 "Invalid warning count" ;;
  esac
fi
blood-browser text "$merge_uri" > "$work/summary.txt" || fail_audit 6 "Failed to render summary"

if [ "$no_shots" -eq 0 ]; then
  cp "$work/desktop-light.png" "$out_abs/desktop-light.png"
  cp "$work/desktop-dark.png" "$out_abs/desktop-dark.png"
  cp "$work/mobile-light.png" "$out_abs/mobile-light.png"
fi
cp "$work/report.json" "$out_abs/report.json"
if [ "$emit_sarif" -eq 1 ]; then
  cp "$work/report.sarif" "$out_abs/report.sarif"
fi
cat "$work/summary.txt"
printf '\n'

if [ "$fail_on_warnings" -eq 1 ] && [ "$warn_count" -ne 0 ]; then
  exit 1
fi
