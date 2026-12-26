#!/bin/sh
# Regenerates Bloodhound's dogfooded visual showcase PNGs in assets/ using
# Blood Browser itself (zero external image libraries required).
# Outputs:
#   assets/demo-light.png     (960x510)
#   assets/demo-dark.png      (960x510)
#   assets/demo-diff.png      (960x510, magenta regression + cyan hatched --ignore mask)
#   assets/social-preview.png (1280x640)
set -eu

command -v blood-browser >/dev/null 2>&1 || {
  echo "Error: blood-browser not found in PATH." >&2
  exit 1
}

repo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
assets_dir="$repo_dir/assets"
diff_sh="$repo_dir/skills/bloodhound/scripts/diff.sh"

mkdir -p "$assets_dir"
tmpdir=${TMPDIR:-/tmp}
tmpdir=${tmpdir%/}
work=$(mktemp -d "$tmpdir/bh-assets.XXXXXX")
trap 'rm -rf "$work"' EXIT

write_demo_html() {
  _file=$1
  _variant=$2
  if [ "$_variant" = "before" ]; then
    _clock="14:22:08 UTC"
    _status="ALL CHECKS PASSING"
    _status_bg="#dcfce7"
    _status_fg="#166534"
    _cta_bg="#2563eb"
    _cta_label="Deploy Release"
    _latency="25 ms"
    _dark_status_bg="#14532d"
    _dark_status_fg="#86efac"
  else
    _clock="14:22:47 UTC"
    _status="2 REGRESSIONS"
    _status_bg="#fee2e2"
    _status_fg="#991b1b"
    _cta_bg="#e11d48"
    _cta_label="Deploy Blocked"
    _latency="175 ms"
    _dark_status_bg="#7f1d1d"
    _dark_status_fg="#fca5a5"
  fi
  cat > "$_file" <<EOF
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>Bloodhound QA Demo</title>
  <style>
    :root {
      --bg: #f8fafc;
      --surface: #ffffff;
      --border: #e2e8f0;
      --text: #0f172a;
      --muted: #475569;
      --badge-bg: $_status_bg;
      --badge-fg: $_status_fg;
      --cta: $_cta_bg;
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #0b1120;
        --surface: #111a2e;
        --border: #233252;
        --text: #f1f5f9;
        --muted: #94a3b8;
        --badge-bg: $_dark_status_bg;
        --badge-fg: $_dark_status_fg;
      }
    }
    * { box-sizing: border-box; margin: 0; padding: 0; }
    html, body {
      width: 960px; height: 510px; overflow: hidden;
      background: var(--bg); color: var(--text);
      font-family: "Liberation Sans", sans-serif;
    }
    .nav {
      height: 68px; padding: 0 36px;
      display: flex; align-items: center; justify-content: space-between;
      background: var(--surface); border-bottom: 1px solid var(--border);
    }
    .brand { font-size: 20px; font-weight: 700; letter-spacing: -0.02em; }
    .brand span { color: #3b82f6; }
    .clock {
      width: 156px; height: 34px; line-height: 34px; text-align: center;
      font-size: 13px; font-weight: 700;
      border-radius: 8px; border: 1px solid var(--border);
      background: var(--bg); color: var(--muted);
    }
    .main { padding: 34px 36px; }
    .badge {
      display: inline-block; padding: 6px 12px; border-radius: 999px;
      font-size: 11px; font-weight: 700; letter-spacing: 0.04em;
      background: var(--badge-bg); color: var(--badge-fg);
      margin-bottom: 16px;
    }
    .hero-row {
      display: flex; align-items: flex-end; justify-content: space-between;
      margin-bottom: 28px;
    }
    h1 { font-size: 38px; line-height: 1.1; letter-spacing: -0.03em; margin-bottom: 10px; }
    .lead { font-size: 15px; color: var(--muted); max-width: 560px; line-height: 1.5; }
    .cta {
      display: inline-block; padding: 12px 24px; border-radius: 10px;
      background: var(--cta); color: #ffffff;
      font-size: 14px; font-weight: 700; text-decoration: none;
    }
    .cards { display: flex; gap: 18px; margin-bottom: 22px; }
    .card {
      flex: 1; padding: 20px; border-radius: 12px;
      background: var(--surface); border: 1px solid var(--border);
    }
    .label { font-size: 12px; font-weight: 700; color: var(--muted); text-transform: uppercase; letter-spacing: 0.04em; margin-bottom: 8px; }
    .value { font-size: 30px; font-weight: 700; letter-spacing: -0.02em; margin-bottom: 4px; }
    .sub { font-size: 13px; color: var(--muted); }
    .bar {
      padding: 16px 20px; border-radius: 12px;
      background: var(--surface); border: 1px solid var(--border);
      display: flex; justify-content: space-between; align-items: center;
      font-size: 13px; color: var(--muted);
    }
    .bar strong { color: var(--text); }
    .term {
      margin-top: 16px; padding: 13px 18px; border-radius: 10px;
      background: #0f172a; color: #a5f3fc;
      font-family: "Liberation Mono", monospace; font-size: 13px;
    }
    .term .ok { color: #4ade80; font-weight: 700; }
  </style>
</head>
<body>
  <div class="nav">
    <div class="brand">Bloodhound <span>QA</span></div>
    <div class="clock">$_clock</div>
  </div>
  <div class="main">
    <div class="badge">$_status</div>
    <div class="hero-row">
      <div>
        <h1>Zero-Chromium Web QA</h1>
        <p class="lead">Single-pass desktop light, desktop dark, mobile overflow, WCAG contrast, and 2D Canvas pixel diffs in under 30 MB of RAM.</p>
      </div>
      <div class="cta">$_cta_label</div>
    </div>
    <div class="cards">
      <div class="card">
        <div class="label">Audit Latency</div>
        <div class="value">$_latency</div>
        <div class="sub">Parallel 3-pass render</div>
      </div>
      <div class="card">
        <div class="label">WCAG Contrast</div>
        <div class="value">AA Ready</div>
        <div class="sub">Light &amp; dark + oklch()</div>
      </div>
      <div class="card">
        <div class="label">CI Reporting</div>
        <div class="value">SARIF 2.1</div>
        <div class="sub">GitHub Code Scanning</div>
      </div>
    </div>
    <div class="bar">
      <div><strong>Checks:</strong> SEO &middot; Headings &middot; Alt &middot; Labels &middot; Tap Targets &middot; Contrast</div>
      <div><strong>Deps:</strong> None (POSIX sh / PS / JS)</div>
    </div>
    <div class="term">$ audit.sh https://example.com &nbsp;<span class="ok">3 passes</span> &middot; 0 overflow &middot; AA contrast &middot; SARIF 2.1</div>
  </div>
</body>
</html>
EOF
}

write_demo_html "$work/before.html" before
write_demo_html "$work/after.html" after

blood-browser screenshot --viewport 960x510 --animations freeze --clock-ms 1700000000000 --seed demo \
  -o "$assets_dir/demo-light.png" "file://$work/before.html"
blood-browser screenshot --viewport 960x510 --dark --animations freeze --clock-ms 1700000000000 --seed demo \
  -o "$assets_dir/demo-dark.png" "file://$work/before.html"

# Ignore live clock pill at top-right (x=764, y=15, w=164, h=38) while highlighting regressions
diff_rc=0
sh "$diff_sh" --viewport 960x510 --ignore 764,15,164,38 --fail-over 0 \
  "file://$work/before.html" "file://$work/after.html" "$work/diff-out" > "$work/diff.out" || diff_rc=$?
if [ "$diff_rc" -ne 1 ]; then
  echo "Error: expected demo diff to detect regression (exit 1), got $diff_rc" >&2
  cat "$work/diff.out" >&2
  exit 1
fi
cp "$work/diff-out/diff.png" "$assets_dir/demo-diff.png"

# Build social-preview.png (1280x640) embedding real dogfooded thumbnails
light_b64=$(base64 < "$assets_dir/demo-light.png" | tr -d '\r\n')
dark_b64=$(base64 < "$assets_dir/demo-dark.png" | tr -d '\r\n')
diff_b64=$(base64 < "$assets_dir/demo-diff.png" | tr -d '\r\n')

{
  cat <<'EOF'
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>Bloodhound v0.4.0</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    html, body {
      width: 1280px; height: 640px; overflow: hidden;
      background: #090e1a; color: #f8fafc;
      font-family: "Liberation Sans", sans-serif;
    }
    .wrap {
      width: 1280px; height: 640px; padding: 52px 56px;
      background: linear-gradient(135deg, #090e1a 0%, #101c36 55%, #17122b 100%);
      display: flex; flex-direction: column; justify-content: space-between;
    }
    .top { display: flex; align-items: center; justify-content: space-between; }
    .pill {
      display: inline-block; padding: 7px 14px; border-radius: 999px;
      background: #1e293b; border: 1px solid #334155;
      color: #38bdf8; font-size: 13px; font-weight: 700; letter-spacing: 0.04em;
    }
    .ver { font-size: 14px; font-weight: 700; color: #94a3b8; }
    h1 { font-size: 62px; line-height: 1.05; letter-spacing: -0.03em; margin: 18px 0 14px; }
    h1 span { color: #ff2e9e; }
    .sub { font-size: 21px; color: #cbd5e1; max-width: 820px; line-height: 1.4; }
    .shots { display: flex; gap: 20px; margin-top: 26px; }
    .frame {
      flex: 1; border-radius: 12px; overflow: hidden;
      border: 1px solid #334155; background: #0f172a;
    }
    .frame img { display: block; width: 100%; height: auto; }
    .cap {
      padding: 10px 12px; font-size: 13px; font-weight: 700;
      color: #94a3b8; letter-spacing: 0.03em; border-top: 1px solid #1e293b;
    }
    .stats {
      display: flex; gap: 28px; padding-top: 18px;
      border-top: 1px solid #1e293b; font-size: 15px; color: #94a3b8;
    }
    .stats strong { color: #f8fafc; }
  </style>
</head>
<body>
  <div class="wrap">
    <div>
      <div class="top">
        <div class="pill">ZERO-CHROMIUM AGENT SKILL</div>
        <div class="ver">v0.4.0 &middot; MIT</div>
      </div>
      <h1><svg width="52" height="52" viewBox="0 0 100 100" style="vertical-align:-6px;margin-right:10px"><ellipse cx="50" cy="66" rx="24" ry="19" fill="#ff2e9e"/><ellipse cx="20" cy="42" rx="10" ry="14" fill="#ff2e9e" transform="rotate(-18 20 42)"/><ellipse cx="40" cy="30" rx="10" ry="15" fill="#ff2e9e" transform="rotate(-6 40 30)"/><ellipse cx="61" cy="30" rx="10" ry="15" fill="#ff2e9e" transform="rotate(6 61 30)"/><ellipse cx="81" cy="42" rx="10" ry="14" fill="#ff2e9e" transform="rotate(18 81 42)"/></svg>Blood<span>hound</span></h1>
      <p class="sub">Parallel Web QA, WCAG AA Contrast, SARIF 2.1.0 &amp; Masked Visual Diffs powered by Blood Browser.</p>
      <div class="shots">
        <div class="frame">
EOF
  printf '          <img src="data:image/png;base64,%s" alt="Light mode audit">\n' "$light_b64"
  cat <<'EOF'
          <div class="cap">DESKTOP LIGHT AUDIT</div>
        </div>
        <div class="frame">
EOF
  printf '          <img src="data:image/png;base64,%s" alt="Dark mode audit">\n' "$dark_b64"
  cat <<'EOF'
          <div class="cap">DARK MODE VERIFICATION</div>
        </div>
        <div class="frame" style="border-color:#ff2e9e">
EOF
  printf '          <img src="data:image/png;base64,%s" alt="Masked pixel diff">\n' "$diff_b64"
  cat <<'EOF'
          <div class="cap">DIFF + CYAN --IGNORE MASK</div>
        </div>
      </div>
    </div>
    <div class="stats">
      <div><strong>~26 MB</strong> Binary</div>
      <div><strong>~10 MB</strong> RAM</div>
      <div><strong>4.70&times;</strong> Parallel Speedup</div>
      <div><strong>0</strong> External Deps</div>
      <div><strong>3-OS</strong> CI (Linux / macOS / Windows)</div>
    </div>
  </div>
</body>
</html>
EOF
} > "$work/social.html"

blood-browser screenshot --viewport 1280x640 --animations freeze --clock-ms 1700000000000 --seed demo \
  -o "$assets_dir/social-preview.png" "file://$work/social.html"

echo "Generated assets in $assets_dir:"
ls -lh "$assets_dir/demo-light.png" "$assets_dir/demo-dark.png" "$assets_dir/demo-diff.png" "$assets_dir/social-preview.png"
