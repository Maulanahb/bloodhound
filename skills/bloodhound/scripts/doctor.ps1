<#
.SYNOPSIS
  Host, WSL2 vs Win32 mode, font, TLS root, and MCP readiness diagnostics for Blood Browser.
#>
$ErrorActionPreference = "Stop"

$bbCmd = Get-Command blood-browser -ErrorAction SilentlyContinue
if (-not $bbCmd) {
  Write-Host "FAIL   : blood-browser not found in PATH"
  Write-Host "Install: https://github.com/context-dot-dev/blood-browser"
  exit 1
}

$src = $bbCmd.Source
$mode = "native"
$bbExe = $src
$bbPrefix = @()
if ($src -match '\.(cmd|bat)$') {
  $text = Get-Content -LiteralPath $src -Raw
  if ($text -match 'wsl\.exe\s+-d\s+(\S+)\s+--(?:exec)?\s+(\S+)') {
    $mode = "wsl2 ($($Matches[1]) -> $($Matches[2]))"
    $bbExe = "wsl.exe"
    $bbPrefix = @("-d", $Matches[1], "--exec", $Matches[2])
  } else {
    $mode = "cmd-wrapper ($src)"
  }
}

Write-Host "=== Bloodhound Doctor (Windows) ==="
Write-Host "Binary : $src"
Write-Host "Mode   : $mode"

$docOut = & $bbExe @($bbPrefix + @("doctor")) 2>&1
$docText = ($docOut | ForEach-Object { "$_" }) -join "`n"
Write-Host $docText

if ($docText -match 'system font files:\s*0\b') {
  Write-Host "WARN   : 0 system fonts found! Install fonts in WSL/Linux: sudo apt-get install -y fonts-liberation fonts-noto-color-emoji"
}
if ($mode -eq "native") {
  Write-Host "NOTE   : Native Win32 CLI does not support mcp, serve, run, or agent. Use WSL2 Ubuntu for full features."
}

$smoke = & $bbExe @($bbPrefix + @("text", "--html", "<h1>Blood Browser OK</h1>")) 2>&1
Write-Host "Smoke  : $($smoke -join '')"

# Live MCP stdio initialize probe (no-BOM UTF-8 LF line)
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $bbExe
$psi.Arguments = (($bbPrefix + @("mcp")) -join ' ')
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.StandardOutputEncoding = [Text.Encoding]::UTF8
$prevInEnc = [Console]::InputEncoding
try {
  [Console]::InputEncoding = New-Object Text.UTF8Encoding($false)
  $p = [System.Diagnostics.Process]::Start($psi)
} finally {
  [Console]::InputEncoding = $prevInEnc
}
$payload = [Text.Encoding]::UTF8.GetBytes('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"doctor","version":"1.0"}}}' + "`n")
$p.StandardInput.BaseStream.Write($payload, 0, $payload.Length)
$p.StandardInput.BaseStream.Flush()
$readTask = $p.StandardOutput.ReadLineAsync()
$line = if ($readTask.Wait(5000)) { $readTask.Result } else { $null }
try { $p.StandardInput.Close() } catch {}
if (-not $p.HasExited) { $p.Kill() }
if ($line -and $line -match '"blood-browser"') {
  Write-Host "MCP    : OK ($($line.Substring(0, [Math]::Min(120, $line.Length)))...)"
} else {
  Write-Host "MCP    : UNAVAILABLE (expected on native Win32; use WSL2 Ubuntu)"
}
