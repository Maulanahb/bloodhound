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
  [string]$TimeoutMs = "30000",
  [string]$SettleMs = "1500"
)

$ErrorActionPreference = "Stop"

function Test-IntRange {
  param([string]$Name, [string]$Value, [int]$Min, [int]$Max)
  $parsed = 0
  if ($Value -notmatch '^[0-9]+$' -or -not [int]::TryParse($Value, [ref]$parsed) -or $parsed -lt $Min -or $parsed -gt $Max) {
    [Console]::Error.WriteLine("Error: invalid $Name '$Value' (expected integer ${Min}..${Max}).")
    exit 2
  }
  return $parsed
}

function Test-PngArtifact {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    [Console]::Error.WriteLine("Error: missing PNG artifact: $Path")
    return $false
  }
  $bytes = [IO.File]::ReadAllBytes($Path)
  if ($bytes.Length -le 67) {
    Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    [Console]::Error.WriteLine("Error: invalid/truncated PNG artifact ($Path, $($bytes.Length) bytes)")
    return $false
  }
  if ($bytes[0] -ne 0x89 -or $bytes[1] -ne 0x50 -or $bytes[2] -ne 0x4E -or $bytes[3] -ne 0x47) {
    Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    [Console]::Error.WriteLine("Error: corrupt PNG magic header in $Path")
    return $false
  }
  return $true
}

function Test-JsonArtifact {
  param([string]$Path, [string]$RequiredKey)
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    [Console]::Error.WriteLine("Error: missing JSON output: $Path")
    return $false
  }
  $raw = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
  $trimmed = $raw.Trim()
  if (-not $trimmed -or $trimmed -eq "null") {
    Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    [Console]::Error.WriteLine("Error: invalid JSON output (null/empty): $Path")
    return $false
  }
  try {
    $obj = $trimmed | ConvertFrom-Json
  } catch {
    Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    [Console]::Error.WriteLine("Error: malformed JSON output in ${Path}: $($_.Exception.Message)")
    return $false
  }
  if ($null -eq $obj -or -not ($obj.PSObject.Properties.Name -contains $RequiredKey)) {
    Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    [Console]::Error.WriteLine("Error: JSON output $Path missing required key '$RequiredKey'")
    return $false
  }
  return $true
}

if ([string]::IsNullOrWhiteSpace($Url)) {
  [Console]::Error.WriteLine("Error: -Url must not be empty.")
  exit 2
}
$timeoutVal = Test-IntRange "-TimeoutMs" $TimeoutMs 1 600000
$settleVal  = Test-IntRange "-SettleMs" $SettleMs 1 3600000

$bbCmd = Get-Command blood-browser -ErrorAction SilentlyContinue
if (-not $bbCmd) {
  [Console]::Error.WriteLine("blood-browser not found in PATH. Install it first: https://github.com/context-dot-dev/blood-browser")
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
  [Console]::Error.WriteLine("Missing audit-checks.js at $checksFile")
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

function Complete-BBPass {
  param($Handle, [string]$Label)
  $Handle.Process.WaitForExit()
  return [pscustomobject]@{
    Label    = $Label
    ExitCode = $Handle.Process.ExitCode
    StdOut   = $Handle.StdOut.Result
    StdErr   = $Handle.StdErr.Result
  }
}

$outputs = if ($NoScreenshots) { "data" } else { "screenshot,data" }
$commonFlags = @("--outputs", $outputs, "--timings", "--json", "--animations", "freeze", "--clock-ms", "1700000000000", "--seed", "qa", "--settle-ms", "$settleVal", "--timeout", "$timeoutVal", "--script", $scriptExpr)

# Launch all 3 passes in parallel (single-pass screenshot + DOM data per viewport/theme)
$hDesktopLight = Start-BBAsync (@("render", "--viewport", "1280x720") + $commonFlags + @($Url))
$hDesktopDark  = Start-BBAsync (@("render", "--viewport", "1280x720", "--dark") + $commonFlags + @($Url))
$hMobileLight  = Start-BBAsync (@("render", "--viewport", "390x844") + $commonFlags + @($Url))

# Reap all 3 passes without early abort
$pDL = Complete-BBPass $hDesktopLight "desktop-light"
$pDD = Complete-BBPass $hDesktopDark  "desktop-dark"
$pML = Complete-BBPass $hMobileLight  "mobile-light"
$passes = @($pDL, $pDD, $pML)

$maxRc = 0
foreach ($p in $passes) {
  if ($p.ExitCode -gt $maxRc) { $maxRc = $p.ExitCode }
}

$reportPath = Join-Path $resolvedOut "report.json"
$utf8NoBom = New-Object Text.UTF8Encoding($false)

if ($maxRc -ne 0) {
  $errorKind = switch ($maxRc) {
    4 { "load_or_network_error" }
    5 { "timeout" }
    6 { "render_or_script_error" }
    default { "audit_error" }
  }
  $errMsg = ""
  foreach ($p in ($passes | Where-Object { $_.ExitCode -eq $maxRc })) {
    $line = ($p.StdErr -split "\r?\n" | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -First 1)
    if ($line) { $errMsg = $line; break }
  }
  if (-not $errMsg) {
    foreach ($p in $passes) {
      $line = ($p.StdErr -split "\r?\n" | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -First 1)
      if ($line) { $errMsg = $line; break }
    }
  }
  if (-not $errMsg) { $errMsg = "blood-browser exited with code $maxRc" }

  $errReport = [ordered]@{
    ok          = $false
    url         = $Url
    exitCode    = $maxRc
    errorKind   = $errorKind
    error       = $errMsg
    httpStatus  = 0
    warnings    = @("Audit failed (exit $maxRc): $errMsg")
    screenshots = @()
  }
  [IO.File]::WriteAllText($reportPath, ($errReport | ConvertTo-Json -Depth 6), $utf8NoBom)

  [Console]::Error.WriteLine("=== Bloodhound Audit FAILED ===")
  [Console]::Error.WriteLine("URL    : $Url")
  [Console]::Error.WriteLine("Exit   : $maxRc ($errorKind)")
  [Console]::Error.WriteLine("Error  : $errMsg")
  [Console]::Error.WriteLine("Report : $reportPath")
  exit $maxRc
}

try {
  $dlRes = $pDL.StdOut | ConvertFrom-Json
  $ddRes = $pDD.StdOut | ConvertFrom-Json
  $mlRes = $pML.StdOut | ConvertFrom-Json
} catch {
  [Console]::Error.WriteLine("Error: failed to parse blood-browser JSON output: $($_.Exception.Message)")
  exit 6
}
if ($null -eq $dlRes -or $null -eq $ddRes -or $null -eq $mlRes -or $null -eq $dlRes.data -or $null -eq $dlRes.data.data) {
  [Console]::Error.WriteLine("Error: invalid or empty render JSON envelope from blood-browser")
  exit 6
}

$screenshots = @()
if (-not $NoScreenshots) {
  $shotPairs = @(
    @($dlRes, "desktop-light.png"),
    @($ddRes, "desktop-dark.png"),
    @($mlRes, "mobile-light.png")
  )
  $shotsOk = $true
  foreach ($pair in $shotPairs) {
    $dest = Join-Path $resolvedOut $pair[1]
    $b64 = if ($pair[0].data.screenshot) { $pair[0].data.screenshot.base64 } else { "" }
    if (-not $b64) {
      [Console]::Error.WriteLine("Error: missing screenshot base64 payload for $($pair[1])")
      $shotsOk = $false
      continue
    }
    [IO.File]::WriteAllBytes($dest, [Convert]::FromBase64String($b64))
    if (-not (Test-PngArtifact $dest)) {
      $shotsOk = $false
    } else {
      $screenshots += $dest
    }
  }
  if (-not $shotsOk) { exit 6 }
}

$d  = $dlRes.data.data
$dd = $ddRes.data.data
$m  = $mlRes.data.data

$dlMs = if ($dlRes.timings.total) { [math]::Round($dlRes.timings.total / 1000, 1) } else { 0 }
$ddMs = if ($ddRes.timings.total) { [math]::Round($ddRes.timings.total / 1000, 1) } else { 0 }
$mlMs = if ($mlRes.timings.total) { [math]::Round($mlRes.timings.total / 1000, 1) } else { 0 }

$darkChanged = ($d.theme.effectiveBg -ne $dd.theme.effectiveBg) `
  -or ($d.theme.effectiveFg -ne $dd.theme.effectiveFg) `
  -or ($d.theme.rootBg -ne $dd.theme.rootBg) `
  -or ($d.theme.bodyBg -ne $dd.theme.bodyBg)

$noteGroups = New-Object System.Collections.Specialized.OrderedDictionary ([System.StringComparer]::Ordinal)
foreach ($entry in @(
  @("desktop-light", $dlRes.notes),
  @("desktop-dark",  $ddRes.notes),
  @("mobile-light",  $mlRes.notes)
)) {
  $passName = $entry[0]
  foreach ($raw in @($entry[1])) {
    $n = if ($null -ne $raw) { ([string]$raw).Trim() } else { "" }
    if (-not $n) { continue }
    if (-not $noteGroups.Contains($n)) {
      $noteGroups.Add($n, [System.Collections.Generic.List[string]]::new())
    }
    $list = $noteGroups[$n]
    if (-not $list.Contains($passName)) { $list.Add($passName) }
  }
}
$notes = [System.Collections.Generic.List[string]]::new()
$noteWarnings = [System.Collections.Generic.List[string]]::new()
foreach ($k in $noteGroups.Keys) {
  $passList = $noteGroups[$k]
  if ($passList.Count -eq 3) {
    $notes.Add([string]$k)
    $noteWarnings.Add("Render note: $k")
  } else {
    $joined = $passList -join ", "
    $notes.Add("$k [$joined]")
    $noteWarnings.Add("Render note ($joined): $k")
  }
}

$warnings = [System.Collections.Generic.List[string]]::new()
if ($dlRes.status -ge 400) { $warnings.Add("HTTP error status $($dlRes.status)") }
foreach ($w in @($d.warnings)) { if ($w) { $warnings.Add([string]$w) } }
foreach ($w in @($m.warnings)) {
  if ($w -and ($w -like "Horizontal overflow*" -or $w -like "*mobile tap target*")) {
    $warnings.Add([string]$w)
  }
}
foreach ($nw in $noteWarnings) { $warnings.Add([string]$nw) }

$report = [ordered]@{
  ok          = $true
  url         = $dlRes.url
  httpStatus  = $dlRes.status
  renderMs    = [ordered]@{ desktopLight = $dlMs; desktopDark = $ddMs; mobileLight = $mlMs }
  notes       = @($notes)
  seo         = $d.seo
  headings    = $d.headings
  landmarks   = $d.landmarks
  a11y        = [ordered]@{
    totalImages            = $d.a11y.totalImages
    missingAltCount        = $d.a11y.missingAltCount
    missingAltSamples      = $d.a11y.missingAltSamples
    brokenImagesCount      = $d.a11y.brokenImagesCount
    brokenImageSamples     = $d.a11y.brokenImageSamples
    unlabeledButtonsCount  = $d.a11y.unlabeledButtonsCount
    unlabeledButtonSamples = $d.a11y.unlabeledButtonSamples
    unlabeledInputsCount   = $d.a11y.unlabeledInputsCount
    unlabeledInputSamples  = $d.a11y.unlabeledInputSamples
    totalLinks             = $d.a11y.totalLinks
    emptyLinksCount        = $d.a11y.emptyLinksCount
    smallTapTargetsCount   = $m.a11y.smallTapTargetsCount
    smallTapTargetSamples  = $m.a11y.smallTapTargetSamples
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
  screenshots = @($screenshots)
}

[IO.File]::WriteAllText($reportPath, ($report | ConvertTo-Json -Depth 8), $utf8NoBom)
if (-not (Test-JsonArtifact $reportPath "seo")) { exit 6 }

# Concise, token-light summary
Write-Host "=== Bloodhound Audit (Parallel Single-Pass) ==="
Write-Host "URL      : $($report.url) (HTTP $($report.httpStatus))"
Write-Host "Render   : desktop ${dlMs}ms | dark ${ddMs}ms | mobile ${mlMs}ms"
Write-Host "Title    : $($d.seo.title) ($($d.seo.titleLength) chars) | lang='$($d.seo.lang)' | robots='$($d.seo.robots)'"
Write-Host "Headings : h1=$($d.headings.h1Count) total=$($d.headings.totalHeadings) skipped=$($d.headings.skippedLevels.Count)"
Write-Host "A11y     : imgs=$($d.a11y.totalImages) (no-alt=$($d.a11y.missingAltCount), broken=$($d.a11y.brokenImagesCount)) | btn=$($d.a11y.unlabeledButtonsCount) | input=$($d.a11y.unlabeledInputsCount) | links=$($d.a11y.emptyLinksCount) | small-tap=$($m.a11y.smallTapTargetsCount)"
Write-Host "DarkMode : responds=$darkChanged (light bg='$($d.theme.effectiveBg)' fg='$($d.theme.effectiveFg)' -> dark bg='$($dd.theme.effectiveBg)' fg='$($dd.theme.effectiveFg)')"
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
exit 0
