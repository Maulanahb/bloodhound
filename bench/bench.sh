#!/bin/sh
# Reproducible benchmark comparing:
#   1. Legacy 5-pass sequential audit (2x render --outputs data + 3x screenshot)
#   2. Bloodhound 3-pass parallel single-pass audit (3x concurrent render --outputs screenshot,data)
# Zero external dependencies unless --latency-ms > 0 (or no URL is given), which
# starts a local python3 HTTP server so benchmarks run 100% offline.
# Usage: bench/bench.sh [--runs N] [--latency-ms MS] [URL]
set -eu

usage() {
  echo "Usage: bench/bench.sh [--runs N] [--latency-ms MS] [URL]"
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

runs=5
latency_ms=0
while [ $# -gt 0 ]; do
  case "$1" in
    --runs)
      need_arg "$#" "${2:-}" "$1"
      runs=$2
      shift 2 ;;
    --runs=*)
      runs=${1#*=}
      if [ -z "$runs" ]; then
        echo "Error: option '--runs' requires a value." >&2
        usage >&2
        exit 2
      fi
      shift ;;
    --latency-ms)
      need_arg "$#" "${2:-}" "$1"
      latency_ms=$2
      shift 2 ;;
    --latency-ms=*)
      latency_ms=${1#*=}
      if [ -z "$latency_ms" ]; then
        echo "Error: option '--latency-ms' requires a value." >&2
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

validate_int_range "--runs" "$runs" 1 100
validate_int_range "--latency-ms" "$latency_ms" 0 10000

command -v blood-browser >/dev/null 2>&1 || {
  echo "Error: blood-browser not found in PATH." >&2
  exit 1
}

repo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
checks_js=$(tr '\r\n' '  ' < "$repo_dir/skills/bloodhound/scripts/audit-checks.js")

tmpdir=${TMPDIR:-/tmp}
tmpdir=${tmpdir%/}
work=$(mktemp -d "$tmpdir/bb-bench.XXXXXX")
server_pid=""
cleanup() {
  if [ -n "$server_pid" ]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

target_url=${1:-}
if [ -z "$target_url" ] || [ "$latency_ms" -gt 0 ]; then
  if [ -n "$target_url" ] && [ "$latency_ms" -gt 0 ]; then
    echo "Error: --latency-ms starts a local delayed server and cannot be combined with a custom URL." >&2
    exit 2
  fi
  command -v python3 >/dev/null 2>&1 || {
    echo "Error: python3 is required when no URL is supplied or when --latency-ms > 0." >&2
    exit 1
  }
  cat > "$work/index.html" <<'EOF'
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Bloodhound Benchmark Page</title>
  <meta name="description" content="Local deterministic benchmark fixture.">
  <style>
    html { background: #ffffff; }
    body { background: transparent; color: #111827; font-family: sans-serif; margin: 0; padding: 24px; }
    @media (prefers-color-scheme: dark) {
      html { background: #0f172a; }
      body { color: #f8fafc; }
    }
    .grid { display: flex; gap: 16px; flex-wrap: wrap; }
    .card { border: 1px solid #cbd5e1; padding: 16px; width: 220px; }
    a, button { display: inline-block; padding: 10px 14px; }
  </style>
</head>
<body>
  <header><nav><a href="/">Home</a></nav></header>
  <main>
    <h1>Benchmark Fixture</h1>
    <p>Deterministic local page for measuring sequential vs parallel Bloodhound audits.</p>
    <div class="grid">
      <div class="card"><h2>Card One</h2><p>Alpha content block.</p></div>
      <div class="card"><h2>Card Two</h2><p>Beta content block.</p></div>
      <div class="card"><h2>Card Three</h2><p>Gamma content block.</p></div>
    </div>
    <label for="q">Query</label><input id="q" type="text">
    <button type="button">Submit</button>
  </main>
  <footer><p>Fixture footer</p></footer>
</body>
</html>
EOF
  python3 - "$work" "$latency_ms" "$work/port.txt" <<'PY' &
import http.server, functools, os, sys, time

root, latency_ms, port_file = sys.argv[1], int(sys.argv[2]), sys.argv[3]
delay_s = latency_ms / 1000.0

class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if delay_s > 0:
            time.sleep(delay_s)
        super().do_GET()
    def log_message(self, fmt, *args):
        pass

handler = functools.partial(Handler, directory=root)
httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
port = httpd.server_address[1]
with open(port_file + ".tmp", "w", encoding="utf-8") as f:
    f.write(str(port))
os.replace(port_file + ".tmp", port_file)
httpd.serve_forever()
PY
  server_pid=$!
  i=0
  while [ ! -s "$work/port.txt" ] && [ "$i" -lt 50 ]; do
    sleep 0.1
    i=$((i + 1))
  done
  [ -s "$work/port.txt" ] || { echo "Error: local benchmark server failed to start." >&2; exit 1; }
  port=$(tr -d ' \t\r\n' < "$work/port.txt")
  target_url="http://127.0.0.1:${port}/index.html"
fi

now_ms() {
  _t=$(date +%s%3N 2>/dev/null || true)
  case "$_t" in
    [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9])
      printf '%s\n' "$_t" ;;
    [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9])
      printf '%s\n' "${_t%??????}" ;;
    *)
      if command -v python3 >/dev/null 2>&1; then
        python3 -c 'import time; print(int(time.time() * 1000))'
      else
        echo "$(( $(date +%s) * 1000 ))"
      fi ;;
  esac
}

median_of() {
  sort -n "$1" | awk '{ a[NR] = $1 } END {
    if (NR == 0) { print 0; exit }
    if (NR % 2 == 1) print a[(NR + 1) / 2]
    else printf "%.1f\n", (a[NR / 2] + a[NR / 2 + 1]) / 2
  }'
}

run_legacy_once() {
  blood-browser render --viewport 1280x720 --outputs data --timings --json \
    --animations freeze --clock-ms 1700000000000 --seed qa \
    --script "$checks_js" "$target_url" > "$work/leg-dl.json"
  blood-browser render --viewport 390x844 --outputs data --timings --json \
    --animations freeze --clock-ms 1700000000000 --seed qa \
    --script "$checks_js" "$target_url" > "$work/leg-ml.json"
  blood-browser screenshot --viewport 1280x720 \
    --animations freeze --clock-ms 1700000000000 --seed qa \
    -o "$work/leg-1.png" "$target_url" >/dev/null
  blood-browser screenshot --viewport 1280x720 --dark \
    --animations freeze --clock-ms 1700000000000 --seed qa \
    -o "$work/leg-2.png" "$target_url" >/dev/null
  blood-browser screenshot --viewport 390x844 \
    --animations freeze --clock-ms 1700000000000 --seed qa \
    -o "$work/leg-3.png" "$target_url" >/dev/null
}

run_parallel_once() {
  blood-browser render --viewport 1280x720 --outputs screenshot,data --timings --json \
    --animations freeze --clock-ms 1700000000000 --seed qa \
    --script "$checks_js" "$target_url" > "$work/par-dl.json" &
  _p1=$!
  blood-browser render --viewport 1280x720 --dark --outputs screenshot,data --timings --json \
    --animations freeze --clock-ms 1700000000000 --seed qa \
    --script "$checks_js" "$target_url" > "$work/par-dd.json" &
  _p2=$!
  blood-browser render --viewport 390x844 --outputs screenshot,data --timings --json \
    --animations freeze --clock-ms 1700000000000 --seed qa \
    --script "$checks_js" "$target_url" > "$work/par-ml.json" &
  _p3=$!
  wait "$_p1"
  wait "$_p2"
  wait "$_p3"
}

echo "=== Bloodhound Audit Benchmark ==="
echo "Target     : $target_url"
echo "Runs       : $runs"
echo "Latency ms : $latency_ms"

: > "$work/legacy.ms"
: > "$work/parallel.ms"

i=1
while [ "$i" -le "$runs" ]; do
  t0=$(now_ms)
  run_legacy_once
  t1=$(now_ms)
  leg_dt=$((t1 - t0))
  printf '%s\n' "$leg_dt" >> "$work/legacy.ms"

  t2=$(now_ms)
  run_parallel_once
  t3=$(now_ms)
  par_dt=$((t3 - t2))
  printf '%s\n' "$par_dt" >> "$work/parallel.ms"

  echo "Run $i/$runs    : legacy=${leg_dt}ms | parallel=${par_dt}ms"
  i=$((i + 1))
done

leg_med=$(median_of "$work/legacy.ms")
par_med=$(median_of "$work/parallel.ms")
speedup=$(LC_ALL=C awk -v l="$leg_med" -v p="$par_med" 'BEGIN { if (p > 0) printf "%.2fx", l / p; else print "n/a" }')

echo "----------------------------------"
echo "Legacy 5-pass median   : ${leg_med}ms"
echo "Parallel 3-pass median : ${par_med}ms"
echo "Speedup                : ${speedup}"
