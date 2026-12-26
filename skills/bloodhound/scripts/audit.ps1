<#
.SYNOPSIS
  Zero-dependency parallel single-pass visual, SEO, accessibility, dark-mode,
  and responsive overflow audit powered by Blood Browser.
.EXAMPLE
  .\audit.ps1 -Url "https://example.com" -OutDir ".\bh-audit"
  .\audit.ps1 -Url "http://localhost:3000" -NoScreenshots
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true, Position = 0)]
  [string]$Url,

  [Parameter(Position = 1)]
  [string]$OutDir = ".\bh-audit",

  [switch]$NoScreenshots,
  [int]$TimeoutMs = 30000,
  [int]$SettleMs = 1500
)

$ErrorActionPreference = "Stop"

$bbCmd = Get-Command blood-browser -ErrorAction SilentlyContinue
if (-not $bbCmd) {
  Write-Error "blood-browser not found in PATH. Install it first: https://github.com/context-dot-dev/blood-browser"
  exit 1
}

# Bypass cmd.exe wrapper when possible so raw JS passes cleanly (CSP-safe, no 8KB cmd limit).
$bbExe = $bbCmd.Source
$bbPrefix = @()
if ($bbExe -match '\.(cmd|bat)$') {
  $shimText = Get-Content -LiteralPath $bbExe -Raw
  if ($shimText -match 'wsl\.exe\s+-d\s+(\S+)\s+--(?:exec)?\s+(\S+)') {
    $bbExe = "wsl.exe"
    $bbPrefix = @("-d", $Matches[1], "--exec", $Matches[2])
  } else {
    $npmLauncher = Join-Path (Split-Path -Parent $bbExe) "node_modules\@context-dot-dev\blood-browser\launcher.cjs"
    if ((Test-Path -LiteralPath $npmLauncher) -and (Get-Command node -ErrorAction SilentlyContinue)) {
      $bbExe = "node"
      $bbPrefix = @($npmLauncher)
    }
  }
}

$checksFile = Join-Path $PSScriptRoot "audit-checks.js"
if (-not (Test-Path -LiteralPath $checksFile)) {
  Write-Error "Missing audit-checks.js at $checksFile"
  exit 1
}
$scriptExpr = ((Get-Content -LiteralPath $checksFile) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith("//") }) -join " "

New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$resolvedOut = (Resolve-Path -LiteralPath $OutDir).Path

function Format-Win32Args {
  param([string[]]$ArgList)
  $quoted = foreach ($a in $ArgList) {
    if ($a -eq '') { '""' }
    elseif ($a -notmatch '[\s"]') { $a }
    else {
      $escaped = $a -replace '(\\*)"', '$1$1\"'
      $escaped = $escaped -replace '(\\+)$', '$1$1'
      '"' + $escaped + '"'
    }
  }
  return ($quoted -join ' ')
}

function Start-BBAsync {
  param([string[]]$BBArgs)
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $bbExe
  $psi.Arguments = Format-Win32Args (@($bbPrefix) + @($BBArgs))
  $psi.WorkingDirectory = $resolvedOut
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
  $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
  $p = [System.Diagnostics.Process]::Start($psi)
  return [pscustomobject]@{
    Process = $p
    StdOut  = $p.StandardOutput.ReadToEndAsync()
    StdErr  = $p.StandardError.ReadToEndAsync()
  }
}

function Complete-BBJson {
  param($Handle, [string]$Label)
  $Handle.Process.WaitForExit()
  $code = $Handle.Process.ExitCode
  $out = $Handle.StdOut.Result
  $err = $Handle.StdErr.Result
  if ($code -ne 0) {
    throw "blood-browser ($Label) exited with code ${code}: $($err.Trim())"
  }
  return $out | ConvertFrom-Json
}

$outputs = if ($NoScreenshots) { "data" } else { "screenshot,data" }
$commonFlags = @("--outputs", $outputs, "--timings", "--json", "--animations", "freeze", "--clock-ms", "1700000000000", "--seed", "qa", "--settle-ms", "$SettleMs", "--timeout", "$TimeoutMs", "--script", $scriptExpr)

# Launch all 3 passes in parallel (single-pass screenshot + DOM data per viewport/theme)
$hDesktopLight = Start-BBAsync (@("render", "--viewport", "1280x720") + $commonFlags + @($Url))
$hDesktopDark  = Start-BBAsync (@("render", "--viewport", "1280x720", "--dark") + $commonFlags + @($Url))
$hMobileLight  = Start-BBAsync (@("render", "--viewport", "390x844") + $commonFlags + @($Url))

$dlRes = Complete-BBJson $hDesktopLight "desktop-light"
$ddRes = Complete-BBJson $hDesktopDark  "desktop-dark"
$mlRes = Complete-BBJson $hMobileLight  "mobile-light"

$screenshots = @()
if (-not $NoScreenshots) {
  $shotPairs = @(
    @($dlRes, "desktop-light.png"),
    @($ddRes, "desktop-dark.png"),
    @($mlRes, "mobile-light.png")
  )
  foreach ($pair in $shotPairs) {
    $b64 = $pair[0].data.screenshot.base64
    if ($b64) {
      $dest = Join-Path $resolvedOut $pair[1]
      [IO.File]::WriteAllBytes($dest, [Convert]::FromBase64String($b64))
      $screenshots += $dest
    }
  }
}

$d  = $dlRes.data.data
$dd = $ddRes.data.data
$m  = $mlRes.data.data

$dlMs = if ($dlRes.timings.total) { [math]::Round($dlRes.timings.total / 1000, 1) } else { 0 }
$ddMs = if ($ddRes.timings.total) { [math]::Round($ddRes.timings.total / 1000, 1) } else { 0 }
$mlMs = if ($mlRes.timings.total) { [math]::Round($mlRes.timings.total / 1000, 1) } else { 0 }

$darkChanged = ($d.theme.bodyBg -ne $dd.theme.bodyBg) -or ($d.theme.rootBg -ne $dd.theme.rootBg) -or ($d.theme.bodyColor -ne $dd.theme.bodyColor)

$notes = @()
foreach ($n in @($dlRes.notes)) { if ($n) { $notes += "desktop-light: $n" } }
foreach ($n in @($ddRes.notes)) { if ($n) { $notes += "desktop-dark: $n" } }
foreach ($n in @($mlRes.notes)) { if ($n) { $notes += "mobile-light: $n" } }

$warnings = [System.Collections.Generic.List[string]]::new()
if ($dlRes.status -ge 400) { $warnings.Add("HTTP error status $($dlRes.status)") }
foreach ($w in @($d.warnings)) { if ($w) { $warnings.Add([string]$w) } }
foreach ($w in @($m.warnings)) {
  if ($w -and ($w -like "Horizontal overflow*" -or $w -like "*mobile tap target*")) {
    $warnings.Add([string]$w)
  }
}
foreach ($n in $notes) { $warnings.Add("Render note ($n)") }

$report = [ordered]@{
  url         = $dlRes.url
  httpStatus  = $dlRes.status
  renderMs    = [ordered]@{ desktopLight = $dlMs; desktopDark = $ddMs; mobileLight = $mlMs }
  notes       = $notes
  seo         = $d.seo
  headings    = $d.headings
  landmarks   = $d.landmarks
  a11y        = [ordered]@{
    totalImages           = $d.a11y.totalImages
    missingAltCount       = $d.a11y.missingAltCount
    missingAltSamples     = $d.a11y.missingAltSamples
    brokenImagesCount     = $d.a11y.brokenImagesCount
    brokenImageSamples    = $d.a11y.brokenImageSamples
    unlabeledButtonsCount = $d.a11y.unlabeledButtonsCount
    unlabeledInputsCount  = $d.a11y.unlabeledInputsCount
    totalLinks            = $d.a11y.totalLinks
    emptyLinksCount       = $d.a11y.emptyLinksCount
    smallTapTargetsCount  = $m.a11y.smallTapTargetsCount
    smallTapTargetSamples = $m.a11y.smallTapTargetSamples
  }
  theme       = [ordered]@{
    respondsToDarkMode = $darkChanged
    light              = $d.theme
    dark               = $dd.theme
  }
  layout      = [ordered]@{
    desktop = $d.layout
    mobile  = $m.layout
  }
  botSignals  = $d.botSignals
  warnings    = @($warnings)
  screenshots = $screenshots
}

$reportPath = Join-Path $resolvedOut "report.json"
$report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $reportPath -Encoding UTF8

# Concise, token-light summary
Write-Host "=== Bloodhound Audit (Parallel Single-Pass) ==="
Write-Host "URL      : $($report.url) (HTTP $($report.httpStatus))"
Write-Host "Render   : desktop ${dlMs}ms | dark ${ddMs}ms | mobile ${mlMs}ms"
Write-Host "Title    : $($d.seo.title) ($($d.seo.titleLength) chars) | lang='$($d.seo.lang)' | robots='$($d.seo.robots)'"
Write-Host "Headings : h1=$($d.headings.h1Count) total=$($d.headings.totalHeadings) skipped=$($d.headings.skippedLevels.Count)"
Write-Host "A11y     : imgs=$($d.a11y.totalImages) (no-alt=$($d.a11y.missingAltCount), broken=$($d.a11y.brokenImagesCount)) | btn=$($d.a11y.unlabeledButtonsCount) | input=$($d.a11y.unlabeledInputsCount) | links=$($d.a11y.emptyLinksCount) | small-tap=$($m.a11y.smallTapTargetsCount)"
Write-Host "DarkMode : responds=$darkChanged (light-bg='$($d.theme.bodyBg)' vs dark-bg='$($dd.theme.bodyBg)')"
Write-Host "Overflow : desktop=+$($d.layout.overflowPx)px | mobile=+$($m.layout.overflowPx)px"
if ($m.layout.overflowOffenders.Count -gt 0) {
  Write-Host "  Mobile offenders : $($m.layout.overflowOffenders -join ', ')"
}
if ($m.a11y.smallTapTargetSamples.Count -gt 0) {
  Write-Host "  Small tap targets: $($m.a11y.smallTapTargetSamples -join ', ')"
}
if ($warnings.Count -eq 0) {
  Write-Host "Warnings : NONE (clean pass)"
} else {
  Write-Host "Warnings ($($warnings.Count)):"
  foreach ($w in $warnings) { Write-Host "  - $w" }
}
Write-Host "Report   : $reportPath"
if ($screenshots.Count -gt 0) {
  Write-Host "Captures : $($screenshots.Count) PNGs in $resolvedOut"
}
