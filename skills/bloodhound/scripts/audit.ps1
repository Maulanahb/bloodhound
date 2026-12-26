<#
.SYNOPSIS
  Zero-dependency parallel single-pass visual, SEO, accessibility, WCAG contrast,
  dark-mode, and responsive overflow audit powered by Blood Browser.
.EXAMPLE
  .\audit.ps1 -Url "https://example.com" -OutDir ".\bh-audit"
  .\audit.ps1 -Url "http://localhost:3000" -NoScreenshots -FailOnWarnings -Sarif
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true, Position = 0)]
  [string]$Url,

  [Parameter(Position = 1)]
  [string]$OutDir = ".\bh-audit",

  [switch]$NoScreenshots,
  [switch]$FailOnWarnings,
  [switch]$Sarif,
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

function Test-PngBytes {
  param([byte[]]$Bytes, [string]$Path)
  if ($null -eq $Bytes -or $Bytes.Length -le 67) {
    $len = if ($null -eq $Bytes) { 0 } else { $Bytes.Length }
    [Console]::Error.WriteLine("Error: invalid/truncated PNG artifact ($Path, $len bytes)")
    return $false
  }
  if ($Bytes[0] -ne 0x89 -or $Bytes[1] -ne 0x50 -or $Bytes[2] -ne 0x4E -or $Bytes[3] -ne 0x47) {
    [Console]::Error.WriteLine("Error: corrupt PNG magic header in $Path")
    return $false
  }
  return $true
}

$auditVersion = "0.5.0"
$ruleDefs = [ordered]@{
  BH000 = @{ name = "AuditFatalError";        text = "Fatal audit execution or network failure";        level = "error" }
}

function Write-SarifFile {
  param([string]$Path, [string]$TargetUrl, [object[]]$Entries, [Text.Encoding]$Encoding)
  $usedIds = [System.Collections.Generic.List[string]]::new()
  $results = [System.Collections.Generic.List[object]]::new()
  foreach ($entry in $Entries) {
    $rid = [string]$entry.RuleId
    if (-not $usedIds.Contains($rid)) { $usedIds.Add($rid) }
    $def = $ruleDefs[$rid]
    $results.Add([ordered]@{
      ruleId    = $rid
      level     = $def.level
      message   = [ordered]@{ text = "[$TargetUrl] $($entry.Message)" }
      locations = @(
        [ordered]@{
          physicalLocation = [ordered]@{
            artifactLocation = [ordered]@{ uri = "report.json" }
            region           = [ordered]@{ startLine = 1 }
          }
        }
      )
      properties = [ordered]@{ targetUrl = $TargetUrl }
    })
  }
  $usedIds.Sort([System.StringComparer]::Ordinal)
  $rules = [System.Collections.Generic.List[object]]::new()
  foreach ($id in $usedIds) {
    $def = $ruleDefs[$id]
    $rules.Add([ordered]@{
      id                   = $id
      name                 = $def.name
      shortDescription     = [ordered]@{ text = $def.text }
      defaultConfiguration = [ordered]@{ level = $def.level }
      helpUri              = "https://github.com/Maulanahb/bloodhound"
    })
  }
  $sarifObj = [ordered]@{
    '$schema' = "https://json.schemastore.org/sarif-2.1.0.json"
    version   = "2.1.0"
    runs      = @(
      [ordered]@{
        tool    = [ordered]@{
          driver = [ordered]@{
            name           = "Bloodhound"
            version        = $auditVersion
            informationUri = "https://github.com/Maulanahb/bloodhound"
            rules          = $rules.ToArray()
          }
        }
        results = $results.ToArray()
      }
    )
  }
  [IO.File]::WriteAllText($Path, ($sarifObj | ConvertTo-Json -Depth 10), $Encoding)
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
$isWsl = $false
if ($bbExe -match '\.(cmd|bat)$') {
  $shimText = Get-Content -LiteralPath $bbExe -Raw
  if ($shimText -match 'wsl\.exe\s+-d\s+(\S+)\s+--(?:exec)?\s+(\S+)') {
    $isWsl = $true
    $bbExe = "wsl.exe"
    $bbPrefix = @("-d", $Matches[1], "--exec", $Matches[2])
  } else {
    $npmLauncher = Join-Path (Split-Path -Parent $bbExe) "node_modules\@context-dot-dev\blood-browser\launcher.cjs"
    if ((Test-Path -LiteralPath $npmLauncher) -and (Get-Command node -ErrorAction SilentlyContinue)) {
      $bbExe = "node"
      $bbPrefix = @($npmLauncher)
    } elseif ($shimText -match '(?m)^[ \t]*("([^"]+)"|(\S+\.exe))[ \t]+(.+?)[ \t]+%\*[ \t]*\r?$') {
      $candExe = if ($Matches[2]) { $Matches[2] } else { $Matches[3] }
      $tail = $Matches[4]
      if (Test-Path -LiteralPath $candExe -PathType Leaf) {
        $tokens = [System.Collections.Generic.List[string]]::new()
        foreach ($m in [regex]::Matches($tail, '"([^"]*)"|(\S+)')) {
          $tokens.Add($(if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }))
        }
        $bbExe = $candExe
        $bbPrefix = @($tokens)
      }
    }
  }
}

$checksFile = Join-Path $PSScriptRoot "audit-checks.js"
if (-not (Test-Path -LiteralPath $checksFile)) {
  [Console]::Error.WriteLine("Missing audit-checks.js at $checksFile")
  exit 1
}
$scriptExpr = ((Get-Content -Encoding UTF8 -LiteralPath $checksFile) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith("//") }) -join " "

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
$sarifPath = Join-Path $resolvedOut "report.sarif"
$utf8NoBom = New-Object Text.UTF8Encoding($false)

function Write-AuditFailure {
  param([int]$Code, [string]$Detail)
  $kind = switch ($Code) {
    4 { "load_or_network_error" }
    5 { "timeout" }
    6 { "render_or_script_error" }
    default { "audit_error" }
  }
  $message = "Audit failed (exit ${Code}): $Detail"
  $failure = [ordered]@{
    ok = $false
    schemaVersion = "1.0"
    url = $Url
    exitCode = $Code
    errorKind = $kind
    error = $Detail
    httpStatus = 0
    warnings = @($message)
    screenshots = @()
  }
  foreach ($name in "desktop-light.png", "desktop-dark.png", "mobile-light.png") {
    Remove-Item -LiteralPath (Join-Path $resolvedOut $name) -Force -ErrorAction SilentlyContinue
  }
  [IO.File]::WriteAllText($reportPath, ($failure | ConvertTo-Json -Depth 6), $utf8NoBom)
  if ($Sarif) {
    Write-SarifFile -Path $sarifPath -TargetUrl $Url -Entries @(@{RuleId="BH000"; Message=$message}) -Encoding $utf8NoBom
  }
  [Console]::Error.WriteLine($message)
}

function Get-MergeUri {
  param([string]$Path)
  if ($isWsl -and $Path -match '^([A-Za-z]):\\(.*)$') {
    $drive = $Matches[1].ToLowerInvariant()
    $segments = $Matches[2].Split('\') | ForEach-Object { [Uri]::EscapeDataString($_) }
    return "file:///mnt/$drive/" + ($segments -join '/')
  }
  return ([Uri]::new($Path)).AbsoluteUri
}

if ($maxRc -ne 0) {
  $reason = $passes | Where-Object { $_.ExitCode -eq $maxRc -and $_.StdErr } |
    ForEach-Object { $_.StdErr.Trim() -split "\r?\n" } | Select-Object -First 1
  if (!$reason) { $reason = "blood-browser exited with code $maxRc" }
  Write-AuditFailure $maxRc $reason
  exit $maxRc
}

$mergePath = Join-Path $resolvedOut (".audit-merge-" + [guid]::NewGuid().ToString("N") + ".html")
try {
  $screenshots = @()
  $pendingShots = @()
  $blocks = @()
  $ids = @("dl", "dd", "ml")
  for ($i = 0; $i -lt $passes.Count; $i++) {
    $pass = $passes[$i]
    $raw = $pass.StdOut
    $envelope = $raw | ConvertFrom-Json
    if ($null -eq $envelope.data.data -or $envelope.data.data.observations -isnot [array]) {
      throw "Invalid render envelope for $($pass.Label)"
    }
    if (!$NoScreenshots) {
      $path = Join-Path $resolvedOut ($pass.Label + ".png")
      $encoded = $envelope.data.screenshot.base64
      if (!$encoded) { throw "Missing screenshot for $($pass.Label)" }
      $pngBytes = [Convert]::FromBase64String($encoded)
      if (!(Test-PngBytes $pngBytes $path)) { throw "Invalid screenshot for $($pass.Label)" }
      $pendingShots += @{ Path = $path; Bytes = $pngBytes }
      $screenshots += $path
      $raw = $raw.Replace($encoded, "")
    }
    # Preserve date-like text and singleton arrays in the original render JSON.
    $blocks += '<script id="' + $ids[$i] + '" type="application/json">' + $raw.Replace('<', '\u003c') + '</script>'
  }
  $meta = @{
    outAbs = $resolvedOut
    reportPath = $reportPath
    sarifPath = $sarifPath
    screenshots = $screenshots
    failOnWarnings = [bool]$FailOnWarnings
    emitSarif = [bool]$Sarif
    version = $auditVersion
  } | ConvertTo-Json -Compress -Depth 4
  $blocks += '<script id="meta" type="application/json">' + $meta.Replace('<', '\u003c') + '</script>'
  $scriptText = [IO.File]::ReadAllText((Join-Path $PSScriptRoot "audit-report.js"))
  $html = '<!doctype html><meta charset="utf-8"><pre id="summary"></pre>' +
    ($blocks -join "") + '<script>' + $scriptText + '</script>'
  [IO.File]::WriteAllText($mergePath, $html, $utf8NoBom)

  $expr = "({reportJson:JSON.stringify(window.__AUDIT.report),sarifJson:JSON.stringify(window.__AUDIT.sarif),summary:window.__AUDIT.summary,warningCount:window.__AUDIT.warningCount})"
  $job = Start-BBAsync @("eval", "--script", $expr, (Get-MergeUri $mergePath))
  $result = Complete-BBPass $job "merge"
  if ($result.ExitCode -ne 0) { throw "Report evaluation failed. $($result.StdErr)" }
  $bundle = $result.StdOut | ConvertFrom-Json
  $report = $bundle.reportJson | ConvertFrom-Json
  if ($report.ok -ne $true -or $report.findings -isnot [array] -or $report.warnings -isnot [array] -or
      $null -eq $bundle.warningCount -or $bundle.warningCount -ne $report.warnings.Count -or
      $bundle.warningCount -ne $report.findings.Count -or !$bundle.summary) {
    throw "Invalid audit report or warning count"
  }
  if ($Sarif) {
    $scan = $bundle.sarifJson | ConvertFrom-Json
    if ($scan.version -ne "2.1.0" -or $scan.runs[0].results -isnot [array] -or
        $scan.runs[0].results.Count -ne $bundle.warningCount) { throw "Invalid SARIF results" }
  }
  foreach ($shot in $pendingShots) {
    [IO.File]::WriteAllBytes($shot.Path, $shot.Bytes)
  }
  if ($Sarif) {
    [IO.File]::WriteAllText($sarifPath, $bundle.sarifJson, $utf8NoBom)
  }
  [IO.File]::WriteAllText($reportPath, $bundle.reportJson, $utf8NoBom)
  Write-Host $bundle.summary
} catch {
  Write-AuditFailure 6 $_.Exception.Message
  exit 6
} finally {
  Remove-Item -LiteralPath $mergePath -Force -ErrorAction SilentlyContinue
}
if ($FailOnWarnings -and $bundle.warningCount -gt 0) { exit 1 }
exit 0
