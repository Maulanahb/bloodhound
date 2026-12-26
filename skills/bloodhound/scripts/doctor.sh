#!/bin/sh
# Host, font, TLS root, and MCP readiness diagnostics for Blood Browser (zero dependencies).
set -eu

if ! command -v blood-browser >/dev/null 2>&1; then
  echo "FAIL   : blood-browser not found in PATH" >&2
  echo "Install: curl -fsSL https://raw.githubusercontent.com/context-dot-dev/blood-browser/main/install.sh | sh" >&2
  exit 1
fi

echo "=== Bloodhound Doctor ==="
echo "Binary : $(command -v blood-browser)"
doc_out=$(blood-browser doctor)
printf '%s\n' "$doc_out"

if printf '%s\n' "$doc_out" | grep -q 'system font files: 0$'; then
  echo "WARN   : 0 system fonts found! Install fonts: sudo apt-get install -y fonts-liberation fonts-noto-color-emoji"
fi

echo "Smoke  : $(blood-browser text --html '<h1>Blood Browser OK</h1>')"

mcp_line=$(printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"doctor","version":"1.0"}}}\n' \
  | blood-browser mcp 2>/dev/null | head -n 1 || true)
if printf '%s' "$mcp_line" | grep -q '"blood-browser"'; then
  echo "MCP    : OK"
else
  echo "MCP    : UNAVAILABLE"
  exit 1
fi
