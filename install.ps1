<#
.SYNOPSIS
  Universal zero-dependency installer for Bloodhound (Windows).
.EXAMPLE
  .\install.ps1
  .\install.ps1 -Target claude
  .\install.ps1 -Project
  .\install.ps1 -Uninstall
#>
[CmdletBinding()]
param(
  [ValidateSet("all", "antigravity", "claude", "codex", "agents", "cursor", "opencode")]
  [string]$Target = "all",
  [switch]$Project,
  [switch]$Uninstall
)

$ErrorActionPreference = "Stop"
$src = Join-Path $PSScriptRoot "skills\bloodhound"
if (-not $Uninstall -and -not (Test-Path -LiteralPath (Join-Path $src "SKILL.md"))) {
  Write-Error "Missing source skill at $src"
  exit 1
}

if ($Project) {
  $cwd = (Get-Location).Path
  $map = [ordered]@{
    "project-agents" = Join-Path $cwd ".agents\skills\bloodhound"
    "project-claude" = Join-Path $cwd ".claude\skills\bloodhound"
  }
  $targets = $map.Keys
} else {
  $homeDir = $HOME
  $map = [ordered]@{
    antigravity = Join-Path $homeDir ".gemini\config\skills\bloodhound"
    claude      = Join-Path $homeDir ".claude\skills\bloodhound"
    codex       = Join-Path $homeDir ".codex\skills\bloodhound"
    cursor      = Join-Path $homeDir ".cursor\skills\bloodhound"
    opencode    = Join-Path $homeDir ".config\opencode\skills\bloodhound"
    agents      = Join-Path $homeDir ".agents\skills\bloodhound"
  }
  $fccDir = Join-Path $homeDir ".claude-fcc"
  if (Test-Path -LiteralPath $fccDir) {
    $map["claude-fcc"] = Join-Path $fccDir "skills\bloodhound"
  }
  $targets = if ($Target -eq "all") {
    $map.Keys | Where-Object {
      $parent = Split-Path -Parent (Split-Path -Parent $map[$_])
      ($_ -eq "agents") -or (Test-Path -LiteralPath $parent)
    }
  } else {
    @($Target)
  }
}

foreach ($t in $targets) {
  $dest = $map[$t]
  if ($Uninstall) {
    if (Test-Path -LiteralPath $dest) {
      Remove-Item -LiteralPath $dest -Recurse -Force
      Write-Host "Removed [$t]: $dest"
    }
  } else {
    $parent = Split-Path -Parent $dest
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
    if (Test-Path -LiteralPath $dest) {
      Remove-Item -LiteralPath $dest -Recurse -Force
    }
    Copy-Item -LiteralPath $src -Destination $dest -Recurse -Force
    Write-Host "Installed [$t]: $dest"
  }
}
