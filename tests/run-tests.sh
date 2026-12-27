#!/bin/sh
# Offline regression test suite for Bloodhound.
# Serves fixtures locally via python3 on an ephemeral port (zero internet dependency).
set -eu

repo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
scripts_dir="$repo_dir/skills/bloodhound/scripts"
fixtures_dir="$repo_dir/tests/fixtures"

command -v blood-browser >/dev/null 2>&1 || { echo "FAIL: blood-browser not found in PATH" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "FAIL: python3 not found in PATH" >&2; exit 1; }

tmpdir=${TMPDIR:-/tmp}
tmpdir=${tmpdir%/}
work=$(mktemp -d "$tmpdir/bh-tests.XXXXXX")
server_pid=""
cleanup() {
  if [ -n "$server_pid" ]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf "$work" /tmp/bh-pwn
}
trap cleanup EXIT

rm -f /tmp/bh-pwn

# Derive independently failing cases without changing the checked-in fixtures.
cp -R "$fixtures_dir" "$work/fixtures"
fixtures_dir="$work/fixtures"
python3 - "$fixtures_dir" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1])
clean = (root / "clean-dark.html").read_text(encoding="utf-8")

def variant(name, element, style):
    page = clean.replace("</main>", element + "</main>").replace("</style>", style + "</style>")
    (root / (name + ".html")).write_text(page, encoding="utf-8")

variant("mobile", '<p id="price">Price</p>',
        "@media (max-width: 480px) { #price { color: #eee; background: #fff; } }")
variant("dark", '<div id="wide"></div>',
        "@media (prefers-color-scheme: dark) { #wide { width: 1800px; height: 42px; } }")
(root / "language.html").write_text(clean.replace('<html lang="en">', '<html>'), encoding="utf-8")
(root / "date.html").write_text(clean.replace("Clean Dark Mode Fixture", "2026-01-01T00:00:00Z"), encoding="utf-8")
PY

# Start local static fixture server on ephemeral port
python3 - "$fixtures_dir" "$work/port.txt" <<'PY' &
import http.server, functools, os, sys

root, port_file = sys.argv[1], sys.argv[2]

class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass

handler = functools.partial(QuietHandler, directory=root)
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
[ -s "$work/port.txt" ] || { echo "FAIL: fixture server failed to start" >&2; exit 1; }
port=$(tr -d ' \t\r\n' < "$work/port.txt")
base_url="http://127.0.0.1:${port}"

# Grab a guaranteed-closed high ephemeral port for unreachable-host testing
dead_port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); p=s.getsockname()[1]; s.close(); print(p)')

passed=0
failed=0

pass_msg() {
  passed=$((passed + 1))
  echo "PASS: $1"
}

fail_msg() {
  failed=$((failed + 1))
  echo "FAIL: $1 — $2" >&2
}

expect_exit() {
  _label=$1
  _want=$2
  shift 2
  _out="$work/cmd.out"
  _err="$work/cmd.err"
  _rc=0
  "$@" > "$_out" 2> "$_err" || _rc=$?
  if [ "$_rc" -ne "$_want" ]; then
    fail_msg "$_label" "expected exit $_want, got $_rc (stderr: $(tr '\n' ' ' < "$_err"))"
    return 1
  fi
  if grep -qi 'parameter not set' "$_err"; then
    fail_msg "$_label" "hit unbound parameter error: $(cat "$_err")"
    return 1
  fi
  return 0
}

check_png_file() {
  _p=$1
  [ -f "$_p" ] || return 1
  _sz=$(wc -c < "$_p" | tr -d ' \t\r\n')
  [ "$_sz" -gt 67 ] || return 1
  _mg=$(od -An -tx1 -N4 "$_p" | tr -d ' \t\r\n')
  [ "$_mg" = "89504e47" ]
}

# S1: doctor.sh
s1_rc=0
sh "$scripts_dir/doctor.sh" > "$work/s1.out" 2> "$work/s1.err" || s1_rc=$?
if [ "$s1_rc" -eq 0 ] && grep -q 'MCP    : OK' "$work/s1.out" && \
   python3 -c 'import re,sys; txt=open(sys.argv[1]).read(); m=re.search(r"system font files:\s*(\d+)", txt); assert m and int(m.group(1)) > 0, txt' "$work/s1.out"; then
  pass_msg "S1 doctor.sh (MCP OK, fonts > 0)"
else
  fail_msg "S1 doctor.sh" "rc=$s1_rc out=$(tr '\n' ' ' < "$work/s1.out") err=$(tr '\n' ' ' < "$work/s1.err")"
fi

# S2: Missing option values -> exit 2, no 'parameter not set'
s2_ok=1
expect_exit "S2 install.sh --target" 2 sh "$repo_dir/install.sh" --target || s2_ok=0
expect_exit "S2 audit.sh --timeout" 2 sh "$scripts_dir/audit.sh" --timeout || s2_ok=0
expect_exit "S2 audit.sh --settle-ms" 2 sh "$scripts_dir/audit.sh" --settle-ms || s2_ok=0
expect_exit "S2 diff.sh --threshold" 2 sh "$scripts_dir/diff.sh" --threshold || s2_ok=0
expect_exit "S2 diff.sh --viewport" 2 sh "$scripts_dir/diff.sh" --viewport || s2_ok=0
expect_exit "S2 diff.sh --fail-over" 2 sh "$scripts_dir/diff.sh" --fail-over || s2_ok=0
expect_exit "S2 diff.sh --ignore" 2 sh "$scripts_dir/diff.sh" --ignore || s2_ok=0
[ "$s2_ok" -eq 1 ] && pass_msg "S2 missing option values exit 2"

# S3: Unknown flags -> exit 2
s3_ok=1
expect_exit "S3 install.sh --bad" 2 sh "$repo_dir/install.sh" --bad || s3_ok=0
expect_exit "S3 audit.sh --bad URL" 2 sh "$scripts_dir/audit.sh" --bad "$base_url/clean-dark.html" || s3_ok=0
expect_exit "S3 diff.sh --bad A B" 2 sh "$scripts_dir/diff.sh" --bad "$base_url/diff-a.html" "$base_url/diff-b.html" || s3_ok=0
[ "$s3_ok" -eq 1 ] && pass_msg "S3 unknown flags exit 2"

# S4: Invalid numeric/viewport args -> exit 2, no corrupt artifacts
s4_ok=1
s4_dir="$work/s4"
mkdir -p "$s4_dir"
expect_exit "S4 diff --threshold abc" 2 sh "$scripts_dir/diff.sh" --threshold abc "$base_url/diff-a.html" "$base_url/diff-b.html" "$s4_dir/d1" || s4_ok=0
expect_exit "S4 diff --threshold 999" 2 sh "$scripts_dir/diff.sh" --threshold 999 "$base_url/diff-a.html" "$base_url/diff-b.html" "$s4_dir/d2" || s4_ok=0
expect_exit "S4 diff --fail-over abc" 2 sh "$scripts_dir/diff.sh" --fail-over abc "$base_url/diff-a.html" "$base_url/diff-b.html" "$s4_dir/d3" || s4_ok=0
expect_exit "S4 diff --fail-over 150" 2 sh "$scripts_dir/diff.sh" --fail-over 150 "$base_url/diff-a.html" "$base_url/diff-b.html" "$s4_dir/d4" || s4_ok=0
expect_exit "S4 diff --viewport 800,600" 2 sh "$scripts_dir/diff.sh" --viewport 800,600 "$base_url/diff-a.html" "$base_url/diff-b.html" "$s4_dir/d5" || s4_ok=0
expect_exit "S4 audit --timeout 0" 2 sh "$scripts_dir/audit.sh" --timeout 0 "$base_url/clean-dark.html" "$s4_dir/a1" || s4_ok=0
expect_exit "S4 audit --settle-ms abc" 2 sh "$scripts_dir/audit.sh" --settle-ms abc "$base_url/clean-dark.html" "$s4_dir/a2" || s4_ok=0
if [ -n "$(find "$s4_dir" -type f 2>/dev/null)" ]; then
  fail_msg "S4 invalid args" "unexpected files created: $(find "$s4_dir" -type f)"
  s4_ok=0
fi
[ "$s4_ok" -eq 1 ] && pass_msg "S4 invalid numeric/viewport args exit 2 with no corrupt artifacts"

# S5: Unreachable host -> exit 4, structured ok=false report.json
s5_dir="$work/s5"
s5_rc=0
sh "$scripts_dir/audit.sh" --timeout 5000 "http://127.0.0.1:${dead_port}/" "$s5_dir" > "$work/s5.out" 2> "$work/s5.err" || s5_rc=$?
if [ "$s5_rc" -eq 4 ] && python3 - "$s5_dir/report.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
assert r.get("ok") is False, r
assert r.get("exitCode") == 4, r
assert isinstance(r.get("error"), str) and len(r["error"].strip()) > 0, r
assert r.get("errorKind") == "load_or_network_error", r
assert r.get("screenshots") == [], r
PY
then
  pass_msg "S5 unreachable host exits 4 with structured error report.json"
else
  fail_msg "S5 unreachable host" "rc=$s5_rc err=$(tr '\n' ' ' < "$work/s5.err") report=$(cat "$s5_dir/report.json" 2>/dev/null || echo missing)"
fi

# S6: Clean dark-mode fixture (html changes bg while body stays transparent)
s6_dir="$work/s6"
s6_rc=0
sh "$scripts_dir/audit.sh" "$base_url/clean-dark.html" "$s6_dir" > "$work/s6.out" 2> "$work/s6.err" || s6_rc=$?
if [ "$s6_rc" -eq 0 ] && \
   check_png_file "$s6_dir/desktop-light.png" && \
   check_png_file "$s6_dir/desktop-dark.png" && \
   check_png_file "$s6_dir/mobile-light.png" && \
   python3 - "$s6_dir/report.json" "$work/s6.out" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
summary = open(sys.argv[2], encoding="utf-8").read()
assert r.get("ok") is True, r
assert r.get("warnings") == [], r.get("warnings")
assert r["a11y"]["emptyLinksCount"] == 0, r["a11y"]
assert r["theme"]["respondsToDarkMode"] is True, r["theme"]
assert r["theme"]["light"]["bgSource"] == "html", r["theme"]["light"]
assert r["theme"]["dark"]["bgSource"] == "html", r["theme"]["dark"]
assert r["theme"]["light"]["effectiveBg"] != r["theme"]["dark"]["effectiveBg"], r["theme"]
assert r["a11y"]["contrast"]["totalFailCount"] == 0, r["a11y"]["contrast"]
assert "DarkMode : responds=true" in summary, summary
assert "contrast-fail=0/0" in summary, summary
assert "transparent" not in summary.split("DarkMode :")[1].split("\n")[0], summary
assert "rgba(0, 0, 0, 0)" not in summary.split("DarkMode :")[1].split("\n")[0], summary
PY
then
  pass_msg "S6 clean dark-mode fixture (effective bg, clean contrast/warnings, 3 valid PNGs)"
else
  fail_msg "S6 clean dark-mode fixture" "rc=$s6_rc out=$(cat "$work/s6.out") err=$(cat "$work/s6.err")"
fi

# S7: Buggy fixture with --settle-ms 200 (all detectors + deduplicated note)
s7_dir="$work/s7"
s7_rc=0
sh "$scripts_dir/audit.sh" --settle-ms 200 "$base_url/buggy.html" "$s7_dir" > "$work/s7.out" 2> "$work/s7.err" || s7_rc=$?
if [ "$s7_rc" -eq 0 ] && python3 - "$s7_dir/report.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
w = r.get("warnings", [])
joined = "\n".join(w)
assert "noindex" in joined, w
assert "h1->h3" in joined, w
assert r["a11y"]["missingAltCount"] >= 1, r["a11y"]
assert r["a11y"]["emptyLinksCount"] == 1, r["a11y"]
assert r["a11y"]["brokenImagesCount"] >= 1, r["a11y"]
assert r["a11y"]["unlabeledInputsCount"] >= 1, r["a11y"]
assert any("(placeholder-only)" in s for s in r["a11y"]["unlabeledInputSamples"]), r["a11y"]
assert r["a11y"]["unlabeledButtonsCount"] >= 1, r["a11y"]
assert len(r["a11y"]["unlabeledButtonSamples"]) >= 1, r["a11y"]
assert r["layout"]["desktop"]["overflowPx"] > 0, r["layout"]["desktop"]
assert r["layout"]["mobile"]["overflowPx"] > 0, r["layout"]["mobile"]
assert r["a11y"]["smallTapTargetsCount"] >= 1, r["a11y"]
settle_hits = [item for item in w if "page did not settle" in item.lower()]
assert len(settle_hits) == 1, f"expected deduplicated settle note once, got: {settle_hits} (notes={r.get('notes')})"
PY
then
  pass_msg "S7 buggy fixture (all detectors + deduplicated settle note)"
else
  fail_msg "S7 buggy fixture" "rc=$s7_rc report=$(cat "$s7_dir/report.json" 2>/dev/null || echo missing) err=$(cat "$work/s7.err")"
fi

# S8: Anti-bot fixture
s8_dir="$work/s8"
s8_rc=0
sh "$scripts_dir/audit.sh" "$base_url/antibot.html" "$s8_dir" > "$work/s8.out" 2> "$work/s8.err" || s8_rc=$?
if [ "$s8_rc" -eq 0 ] && python3 - "$s8_dir/report.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
bs = r.get("botSignals", [])
assert "cloudflare-challenge" in bs, bs
assert "turnstile-or-cf-dom" in bs, bs
PY
then
  pass_msg "S8 anti-bot fixture detection"
else
  fail_msg "S8 anti-bot fixture" "rc=$s8_rc report=$(cat "$s8_dir/report.json" 2>/dev/null || echo missing)"
fi

# S9: Shell-injection fixture
s9_dir="$work/s9"
s9_rc=0
sh "$scripts_dir/audit.sh" "$base_url/injection.html" "$s9_dir" > "$work/s9.out" 2> "$work/s9.err" || s9_rc=$?
if [ "$s9_rc" -eq 0 ] && [ ! -e /tmp/bh-pwn ] && python3 - "$s9_dir/report.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
title = r["seo"]["title"]
assert "$(touch /tmp/bh-pwn)" in title, repr(title)
assert "`id`" in title, repr(title)
assert "$HOME" in title, repr(title)
assert "</script>" in title.lower(), repr(title)
PY
then
  pass_msg "S9 shell-injection fixture safe and literal title preserved"
else
  fail_msg "S9 shell-injection fixture" "rc=$s9_rc pwn=$(ls -la /tmp/bh-pwn 2>/dev/null || echo absent) report=$(cat "$s9_dir/report.json" 2>/dev/null || echo missing)"
fi

# S10: --no-screenshots
s10_dir="$work/s10"
s10_rc=0
sh "$scripts_dir/audit.sh" --no-screenshots "$base_url/clean-dark.html" "$s10_dir" > "$work/s10.out" 2> "$work/s10.err" || s10_rc=$?
if [ "$s10_rc" -eq 0 ] && [ -z "$(find "$s10_dir" -name '*.png')" ] && python3 - "$s10_dir/report.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
assert r.get("ok") is True, r
assert r.get("screenshots") == [], r
PY
then
  pass_msg "S10 --no-screenshots writes no PNGs"
else
  fail_msg "S10 --no-screenshots" "rc=$s10_rc pngs=$(find "$s10_dir" -name '*.png' 2>/dev/null)"
fi

# S11: diff.sh identical pages -> exit 0, changedPixels == 0, valid diff.png
s11_dir="$work/s11"
s11_rc=0
sh "$scripts_dir/diff.sh" "$base_url/diff-a.html" "$base_url/diff-a.html" "$s11_dir" > "$work/s11.out" 2> "$work/s11.err" || s11_rc=$?
if [ "$s11_rc" -eq 0 ] && check_png_file "$s11_dir/diff.png" && python3 - "$s11_dir/diff-report.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
assert r.get("changedPixels") == 0, r
assert r.get("exceeded") is False, r
assert r.get("totalPixels", 0) > 0, r
assert r.get("comparedPixels") == r.get("totalPixels"), r
PY
then
  pass_msg "S11 diff.sh identical pages exit 0 (changedPixels=0)"
else
  fail_msg "S11 diff.sh identical" "rc=$s11_rc err=$(cat "$work/s11.err") report=$(cat "$s11_dir/diff-report.json" 2>/dev/null || echo missing)"
fi

# S12: diff.sh --fail-over 1.0 different pages -> exit 1, changedPixels > 0, exceeded=true
s12_dir="$work/s12"
s12_rc=0
sh "$scripts_dir/diff.sh" --fail-over 1.0 "$base_url/diff-a.html" "$base_url/diff-b.html" "$s12_dir" > "$work/s12.out" 2> "$work/s12.err" || s12_rc=$?
if [ "$s12_rc" -eq 1 ] && check_png_file "$s12_dir/diff.png" && python3 - "$s12_dir/diff-report.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
assert r.get("changedPixels", 0) > 0, r
assert r.get("exceeded") is True, r
assert r.get("diffPercent", 0) > 1.0, r
PY
then
  pass_msg "S12 diff.sh --fail-over 1.0 different pages exit 1 (exceeded=true)"
else
  fail_msg "S12 diff.sh different" "rc=$s12_rc err=$(cat "$work/s12.err") report=$(cat "$s12_dir/diff-report.json" 2>/dev/null || echo missing)"
fi

# S13: install.sh --project + --project --uninstall + bench/bench.sh --runs 1 smoke check
s13_dir="$work/s13"
mkdir -p "$s13_dir"
s13_rc=0
(
  cd "$s13_dir" || exit 1
  sh "$repo_dir/install.sh" --project >/dev/null
  for target in .agents .claude; do
    installed="$s13_dir/$target/skills/bloodhound"
    [ -s "$installed/scripts/audit-report.js" ] || exit 1
    [ -f "$installed/SKILL.md" ] && [ -s "$installed/scripts/diff-pixels.js" ] || exit 1
  done
  sh "$repo_dir/install.sh" --project --uninstall >/dev/null
  [ ! -e "$s13_dir/.agents/skills/bloodhound" ] || exit 1
  [ ! -e "$s13_dir/.claude/skills/bloodhound" ] || exit 1
  sh "$repo_dir/bench/bench.sh" --runs 1 "$base_url/clean-dark.html" > "$work/s13-bench.out"
) || s13_rc=$?
if [ "$s13_rc" -eq 0 ] && grep -q 'Speedup' "$work/s13-bench.out"; then
  pass_msg "S13 install.sh --project/--uninstall + bench.sh --runs 1 smoke"
else
  fail_msg "S13 install/bench smoke" "rc=$s13_rc bench=$(cat "$work/s13-bench.out" 2>/dev/null || echo missing)"
fi

# S14: WCAG contrast fixture (light + dark failures, oklch parsing, false-positive immunity)
s14_dir="$work/s14"
s14_rc=0
sh "$scripts_dir/audit.sh" "$base_url/contrast.html" "$s14_dir" > "$work/s14.out" 2> "$work/s14.err" || s14_rc=$?
if [ "$s14_rc" -eq 0 ] && python3 - "$s14_dir/report.json" "$work/s14.out" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
summary = open(sys.argv[2], encoding="utf-8").read()
c = r["a11y"]["contrast"]
lc, dc = c["light"], c["dark"]
assert lc["failCount"] >= 2, lc
assert dc["failCount"] >= 1, dc
assert c["totalFailCount"] == lc["failCount"] + dc["failCount"], c
lsels = [f["selector"] for f in lc["failures"]]
dsels = [f["selector"] for f in dc["failures"]]
assert any("light-low" in s for s in lsels), lsels
assert any("light-oklch" in s for s in lsels), lsels
assert any("dark-low" in s for s in dsels), dsels
for mode in (lc, dc):
    assert mode["checkedCount"] > 150, mode
    assert any("late-low" in f["selector"] for f in mode["failures"]), mode
# False-positive immunity: disabled, sr-only, gradient, shadowed must NOT fail
for bad in ("disabled-btn", "sr-only", "gradient-box", "shadowed-text"):
    assert not any(bad in s for s in lsels), f"false positive {bad} in light: {lsels}"
    assert not any(bad in s for s in dsels), f"false positive {bad} in dark: {dsels}"
assert lc["skippedCount"] >= 2, lc
w = "\n".join(r["warnings"])
assert "Low color contrast (light):" in w, r["warnings"]
assert "Low color contrast (dark):" in w, r["warnings"]
assert "Contrast fails   :" in summary, summary
PY
then
  pass_msg "S14 WCAG contrast fixture (light/dark, oklch, false-positive immunity)"
else
  fail_msg "S14 WCAG contrast fixture" "rc=$s14_rc report=$(cat "$s14_dir/report.json" 2>/dev/null || echo missing) err=$(cat "$work/s14.err")"
fi

# S15: --fail-on-warnings exits 0 on clean, exits 1 on buggy (with valid report.json)
s15_clean="$work/s15-clean"
s15_buggy="$work/s15-buggy"
s15_clean_rc=0
s15_buggy_rc=0
sh "$scripts_dir/audit.sh" --no-screenshots --fail-on-warnings "$base_url/clean-dark.html" "$s15_clean" > "$work/s15c.out" 2> "$work/s15c.err" || s15_clean_rc=$?
sh "$scripts_dir/audit.sh" --no-screenshots --fail-on-warnings --settle-ms 200 "$base_url/buggy.html" "$s15_buggy" > "$work/s15b.out" 2> "$work/s15b.err" || s15_buggy_rc=$?
if [ "$s15_clean_rc" -eq 0 ] && [ "$s15_buggy_rc" -eq 1 ] && \
   grep -q 'FAIL     :' "$work/s15b.out" && \
   python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); assert r["ok"] is True and len(r["warnings"]) > 0, r' "$s15_buggy/report.json"; then
  pass_msg "S15 --fail-on-warnings exit 0 clean / exit 1 buggy"
else
  fail_msg "S15 --fail-on-warnings" "clean_rc=$s15_clean_rc buggy_rc=$s15_buggy_rc out=$(cat "$work/s15b.out")"
fi

# S16: --sarif valid SARIF 2.1.0 (BH016 on contrast, BH000 on unreachable host)
s16_ok="$work/s16-contrast"
s16_dead="$work/s16-dead"
s16_ok_rc=0
s16_dead_rc=0
sh "$scripts_dir/audit.sh" --no-screenshots --sarif "$base_url/contrast.html" "$s16_ok" > "$work/s16o.out" 2> "$work/s16o.err" || s16_ok_rc=$?
sh "$scripts_dir/audit.sh" --sarif --timeout 5000 "http://127.0.0.1:${dead_port}/" "$s16_dead" > "$work/s16d.out" 2> "$work/s16d.err" || s16_dead_rc=$?
if [ "$s16_ok_rc" -eq 0 ] && [ "$s16_dead_rc" -eq 4 ] && \
   python3 - "$s16_ok/report.sarif" "$s16_dead/report.sarif" <<'PY'
import json, sys
s1 = json.load(open(sys.argv[1], encoding="utf-8"))
s2 = json.load(open(sys.argv[2], encoding="utf-8"))
for s in (s1, s2):
    assert s.get("$schema") == "https://json.schemastore.org/sarif-2.1.0.json", s
    assert s.get("version") == "2.1.0", s
    drv = s["runs"][0]["tool"]["driver"]
    assert drv["name"] == "Bloodhound" and drv["version"] == "0.5.0", drv
    for res in s["runs"][0]["results"]:
        loc = res["locations"][0]["physicalLocation"]
        assert loc["artifactLocation"]["uri"] == "report.json", loc
        assert loc["region"]["startLine"] == 1, loc
r1_ids = {r["ruleId"] for r in s1["runs"][0]["results"]}
assert "BH016" in r1_ids, r1_ids
r2_res = s2["runs"][0]["results"]
assert len(r2_res) == 1 and r2_res[0]["ruleId"] == "BH000" and r2_res[0]["level"] == "error", r2_res
PY
then
  pass_msg "S16 --sarif emits valid SARIF 2.1.0 (BH016 contrast + BH000 fatal)"
else
  fail_msg "S16 --sarif" "ok_rc=$s16_ok_rc dead_rc=$s16_dead_rc err=$(cat "$work/s16o.err") $(cat "$work/s16d.err")"
fi

# S17: diff.sh --ignore masks changed region + rejects bad --ignore syntax
s17_dir="$work/s17"
s17_rc=0
s17_bad1=0
s17_bad2=0
# diff-a.html / diff-b.html box is margin 40px, 240x240 => x=40,y=40,w=240,h=240
sh "$scripts_dir/diff.sh" --ignore 40,40,240,240 --fail-over 0 "$base_url/diff-a.html" "$base_url/diff-b.html" "$s17_dir" > "$work/s17.out" 2> "$work/s17.err" || s17_rc=$?
sh "$scripts_dir/diff.sh" --ignore bad "$base_url/diff-a.html" "$base_url/diff-b.html" "$work/s17-bad1" >/dev/null 2>&1 || s17_bad1=$?
sh "$scripts_dir/diff.sh" --ignore 0,0,0,10 "$base_url/diff-a.html" "$base_url/diff-b.html" "$work/s17-bad2" >/dev/null 2>&1 || s17_bad2=$?
if [ "$s17_rc" -eq 0 ] && [ "$s17_bad1" -eq 2 ] && [ "$s17_bad2" -eq 2 ] && \
   check_png_file "$s17_dir/diff.png" && grep -q 'Ignored  :' "$work/s17.out" && \
   python3 - "$s17_dir/diff-report.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
assert r.get("changedPixels") == 0, r
assert r.get("ignoredPixels") == 240 * 240, r
assert r.get("comparedPixels") == r["totalPixels"] - r["ignoredPixels"], r
assert r.get("exceeded") is False, r
PY
then
  pass_msg "S17 diff.sh --ignore masks regression (0 changed, bad syntax exit 2)"
else
  fail_msg "S17 diff.sh --ignore" "rc=$s17_rc bad1=$s17_bad1 bad2=$s17_bad2 out=$(cat "$work/s17.out") err=$(cat "$work/s17.err")"
fi

# S18: mask all but a 4x4 corner of the changed box. Rounded to two decimals this is 0%.
s18_rc=0
sh "$scripts_dir/diff.sh" --ignore 40,40,236,240 --ignore 276,40,4,236 --fail-over 0 \
  "$s17_dir/left.png" "$s17_dir/right.png" "$work/s18" > "$work/s18.out" 2> "$work/s18.err" || s18_rc=$?
if [ "$s18_rc" -eq 1 ] && python3 - "$work/s18/diff-report.json" <<'PY'
import json, math, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
assert r["changedPixels"] == 16 and r["exceeded"] is True, r
assert math.isclose(r["diffPercent"], 1600 / r["comparedPixels"]), r
PY
then
  pass_msg "S18 zero tolerance detects a 4x4 change after masking"
else
  fail_msg "S18 sub-0.005% diff" "rc=$s18_rc out=$(cat "$work/s18.out") err=$(cat "$work/s18.err")"
fi

# S19: 240x240 pixels out of 1280x720 is exactly 6.25%.
if expect_exit "S19 threshold equality" 0 sh "$scripts_dir/diff.sh" --threshold 0 --fail-over 6.25 \
  "$s17_dir/left.png" "$s17_dir/right.png" "$work/s19" && \
  python3 - "$work/s19/diff-report.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
assert r["diffPercent"] == 6.25 and r["exceeded"] is False and r["threshold"] == 0, r
PY
then
  pass_msg "S19 equal percentage is allowed"
else
  fail_msg "S19 threshold equality" "expected 6.25% to pass"
fi

python3 "$repo_dir/tests/audit-contract.py" "$base_url" "$work" "$dead_port"
echo "=== Summary: $passed passed, $failed failed ==="
[ "$failed" -eq 0 ]
