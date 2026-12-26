#!/bin/sh
# Universal zero-dependency installer for Bloodhound (Linux/macOS/WSL).
# Usage: ./install.sh [--target all|antigravity|claude|codex|cursor|opencode|agents] [--project] [--uninstall]
set -eu

usage() {
  echo "Usage: ./install.sh [--target all|antigravity|claude|codex|cursor|opencode|agents] [--project] [--uninstall]"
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

target=all
project=0
uninstall=0
while [ $# -gt 0 ]; do
  case "$1" in
    --target)
      need_arg "$#" "${2:-}" "$1"
      target=$2
      shift 2 ;;
    --target=*)
      target=${1#*=}
      if [ -z "$target" ]; then
        echo "Error: option '--target' requires a value." >&2
        usage >&2
        exit 2
      fi
      shift ;;
    --project) project=1; shift ;;
    --uninstall) uninstall=1; shift ;;
    -h|--help)
      usage
      exit 0 ;;
    --) shift; break ;;
    -*)
      echo "Error: unknown option '$1'" >&2
      usage >&2
      exit 2 ;;
    *)
      echo "Error: unexpected argument '$1'" >&2
      usage >&2
      exit 2 ;;
  esac
done

if [ $# -gt 0 ]; then
  echo "Error: unexpected argument '$1'" >&2
  usage >&2
  exit 2
fi

repo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
src="$repo_dir/skills/bloodhound"
[ "$uninstall" -eq 1 ] || [ -f "$src/SKILL.md" ] || { echo "Missing $src/SKILL.md" >&2; exit 1; }

apply_target() {
  label=$1
  dest=$2
  root_check=$3
  if [ "$project" -eq 0 ] && [ "$target" = "all" ] && [ "$label" != "agents" ] && [ ! -d "$root_check" ]; then
    return 0
  fi
  if [ "$uninstall" -eq 1 ]; then
    if [ -d "$dest" ]; then
      rm -rf "$dest"
      echo "Removed [$label]: $dest"
    fi
  else
    mkdir -p "$(dirname "$dest")"
    rm -rf "$dest"
    cp -R "$src" "$dest"
    chmod +x "$dest/scripts/"*.sh 2>/dev/null || true
    echo "Installed [$label]: $dest"
  fi
}

if [ "$project" -eq 1 ]; then
  apply_target project-agents "$PWD/.agents/skills/bloodhound" "$PWD"
  apply_target project-claude "$PWD/.claude/skills/bloodhound" "$PWD"
  exit 0
fi

case "$target" in
  all)
    apply_target antigravity "$HOME/.gemini/config/skills/bloodhound" "$HOME/.gemini/config"
    apply_target claude      "$HOME/.claude/skills/bloodhound"        "$HOME/.claude"
    apply_target codex       "$HOME/.codex/skills/bloodhound"         "$HOME/.codex"
    apply_target cursor      "$HOME/.cursor/skills/bloodhound"        "$HOME/.cursor"
    apply_target opencode    "$HOME/.config/opencode/skills/bloodhound" "$HOME/.config/opencode"
    apply_target agents      "$HOME/.agents/skills/bloodhound"        "$HOME/.agents"
    ;;
  antigravity) apply_target antigravity "$HOME/.gemini/config/skills/bloodhound" "$HOME/.gemini/config" ;;
  claude)      apply_target claude      "$HOME/.claude/skills/bloodhound"        "$HOME/.claude" ;;
  codex)       apply_target codex       "$HOME/.codex/skills/bloodhound"         "$HOME/.codex" ;;
  cursor)      apply_target cursor      "$HOME/.cursor/skills/bloodhound"        "$HOME/.cursor" ;;
  opencode)    apply_target opencode    "$HOME/.config/opencode/skills/bloodhound" "$HOME/.config/opencode" ;;
  agents)      apply_target agents      "$HOME/.agents/skills/bloodhound"        "$HOME/.agents" ;;
  *) echo "Invalid target: $target" >&2; usage >&2; exit 2 ;;
esac
