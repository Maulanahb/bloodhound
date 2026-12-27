<#
.SYNOPSIS
  Zero-dependency pixel visual regression diff powered by Blood Browser's 2D Canvas.
  Compares two URLs, two PNGs, or a baseline PNG against a live URL.
.EXAMPLE
  .\diff.ps1 -Left "https://example.com" -Right "http://localhost:3000" -OutDir ".\bh-diff"
  .\diff.ps1 -Left ".\before.png" -Right ".\after.png" -Ignore "0,0,200,60","400,300,120,40" -Threshold 12
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true, Position = 0)]
  [string]$Left,

  [Parameter(Mandatory = $true, Position = 1)]
  [string]$Right,

  [Parameter(Position = 2)]
  [string]$OutDir = ".\bh-diff",

  [string]$Viewport = "1280x720",
  [switch]$Dark,
  [switch]$FullPage,
  [string]$Threshold = "10",
  [string[]]$Ignore = @(),
  [string]$SettleMs = "1500",
  [string]$TimeoutMs = "30000",
  [string]$FailOverPercent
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

function Test-ViewportValue {
  param([string]$Value)
  if ($Value -notmatch '^([1-9][0-9]*)x([1-9][0-9]*)$') {
    [Console]::Error.WriteLine("Error: invalid -Viewport '$Value' (expected WxH with integers 1..16384).")
    exit 2
  }
  $w = 0
  $h = 0
  if (-not [int]::TryParse($Matches[1], [ref]$w) -or -not [int]::TryParse($Matches[2], [ref]$h) -or $w -lt 1 -or $w -gt 16384 -or $h -lt 1 -or $h -gt 16384) {
    [Console]::Error.WriteLine("Error: invalid -Viewport '$Value' (width and height must be 1..16384).")
    exit 2
  }
}

function Parse-IgnoreRegions {
  param([string[]]$RawRegions)
  $list = [System.Collections.Generic.List[object]]::new()
  foreach ($r in $RawRegions) {
    if ($r -notmatch '^([0-9]+),([0-9]+),([1-9][0-9]*),([1-9][0-9]*)$') {
      [Console]::Error.WriteLine("Error: invalid -Ignore '$r' (expected x,y,w,h with x,y in 0..16384 and w,h in 1..16384).")
      exit 2
    }
    $x = 0; $y = 0; $w = 0; $h = 0
    if (-not [int]::TryParse($Matches[1], [ref]$x) -or -not [int]::TryParse($Matches[2], [ref]$y) -or
        -not [int]::TryParse($Matches[3], [ref]$w) -or -not [int]::TryParse($Matches[4], [ref]$h) -or
        $x -lt 0 -or $x -gt 16384 -or $y -lt 0 -or $y -gt 16384 -or
        $w -lt 1 -or $w -gt 16384 -or $h -lt 1 -or $h -gt 16384) {
      [Console]::Error.WriteLine("Error: invalid -Ignore '$r' (expected x,y,w,h with x,y in 0..16384 and w,h in 1..16384).")
      exit 2
    }
    $list.Add([ordered]@{ x = $x; y = $y; width = $w; height = $h })
    if ($list.Count -gt 64) {
      [Console]::Error.WriteLine("Error: too many -Ignore regions (maximum 64).")
      exit 2
    }
  }
  return @($list)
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

if ([string]::IsNullOrWhiteSpace($Left) -or [string]::IsNullOrWhiteSpace($Right)) {
  [Console]::Error.WriteLine("Error: -Left and -Right must not be empty.")
  exit 2
}
Test-ViewportValue $Viewport
$thresholdVal  = Test-IntRange "-Threshold" $Threshold 0 255
$ignoreRegions = @(Parse-IgnoreRegions -RawRegions $Ignore)
$settleVal     = Test-IntRange "-SettleMs" $SettleMs 1 3600000
$timeoutVal    = Test-IntRange "-TimeoutMs" $TimeoutMs 1 600000

$hasFailOver = $PSBoundParameters.ContainsKey("FailOverPercent")
$failOverVal = 0.0
if ($hasFailOver) {
  $inv = [Globalization.CultureInfo]::InvariantCulture
  if ($FailOverPercent -notmatch '^([0-9]+(\.[0-9]+)?|\.[0-9]+)$' -or -not [double]::TryParse($FailOverPercent, [Globalization.NumberStyles]::Float, $inv, [ref]$failOverVal) -or $failOverVal -lt 0 -or $failOverVal -gt 100) {
    [Console]::Error.WriteLine("Error: invalid -FailOverPercent '$FailOverPercent' (expected number 0..100).")
    exit 2
  }
}

$bbCmd = Get-Command blood-browser -ErrorAction SilentlyContinue
if (-not $bbCmd) {
  [Console]::Error.WriteLine("blood-browser not found in PATH.")
  exit 1
}

$bbExe = $bbCmd.Source
$bbPrefix = @()
$isWsl = $false
if ($bbExe -match '\.(cmd|bat)$') {
  $shimText = Get-Content -LiteralPath $bbExe -Raw
  if ($shimText -match 'wsl\.exe\s+-d\s+(\S+)\s+--(?:exec)?\s+(\S+)') {
    $bbExe = "wsl.exe"
    $bbPrefix = @("-d", $Matches[1], "--exec", $Matches[2])
    $isWsl = $true
  } else {
    $npmLauncher = Join-Path (Split-Path -Parent $bbExe) "node_modules\@context-dot-dev\blood-browser\launcher.cjs"
    if ((Test-Path -LiteralPath $npmLauncher) -and (Get-Command node -ErrorAction SilentlyContinue)) {
      $bbExe = "node"
      $bbPrefix = @($npmLauncher)
    }
  }
}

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
  param([string[]]$BBArgs, [string]$WorkDir)
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $bbExe
  $psi.Arguments = Format-Win32Args (@($bbPrefix) + @($BBArgs))
  $psi.WorkingDirectory = $WorkDir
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

function To-FileUrl {
  param([string]$WinPath)
  if ($isWsl -and $WinPath -match '^([A-Za-z]):\\(.*)$') {
    $drive = $Matches[1].ToLowerInvariant()
    $rest = $Matches[2] -replace '\\', '/'
    return "file:///mnt/$drive/$rest"
  }
  return ([Uri]$WinPath).AbsoluteUri
}

New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$resolvedOut = (Resolve-Path -LiteralPath $OutDir).Path

$leftPng  = Join-Path $resolvedOut "left.png"
$rightPng = Join-Path $resolvedOut "right.png"

function Build-ShotArgs {
  param([string]$TargetUrl, [string]$OutName)
  $argsList = @("screenshot", "--viewport", $Viewport, "--animations", "freeze", "--clock-ms", "1700000000000", "--seed", "qa", "--settle-ms", "$settleVal", "--timeout", "$timeoutVal")
  if ($Dark) { $argsList += "--dark" }
  if ($FullPage) { $argsList += "--full-page" }
  $argsList += @("-o", $OutName, $TargetUrl)
  return $argsList
}

$hLeft = $null
$hRight = $null

if (Test-Path -LiteralPath $Left -PathType Leaf) {
  $srcLeft = (Resolve-Path -LiteralPath $Left).Path
  if ($srcLeft -ne $leftPng) {
    Copy-Item -LiteralPath $srcLeft -Destination $leftPng -Force
  }
} else {
  $hLeft = Start-BBAsync -BBArgs (Build-ShotArgs $Left "left.png") -WorkDir $resolvedOut
}

if (Test-Path -LiteralPath $Right -PathType Leaf) {
  $srcRight = (Resolve-Path -LiteralPath $Right).Path
  if ($srcRight -ne $rightPng) {
    Copy-Item -LiteralPath $srcRight -Destination $rightPng -Force
  }
} else {
  $hRight = Start-BBAsync -BBArgs (Build-ShotArgs $Right "right.png") -WorkDir $resolvedOut
}

$maxRc = 0
$capErr = ""
foreach ($item in @(@($hLeft, "left"), @($hRight, "right"))) {
  if ($item[0]) {
    $item[0].Process.WaitForExit()
    $rc = $item[0].Process.ExitCode
    $errText = $item[0].StdErr.Result.Trim()
    if ($rc -gt $maxRc) { $maxRc = $rc }
    if ($rc -ne 0 -and -not $capErr) {
      $capErr = "$($item[1]): $errText"
    }
  }
}
if ($maxRc -ne 0) {
  if (-not (Test-Path -LiteralPath $Left -PathType Leaf)) { Remove-Item -LiteralPath $leftPng -Force -ErrorAction SilentlyContinue }
  if (-not (Test-Path -LiteralPath $Right -PathType Leaf)) { Remove-Item -LiteralPath $rightPng -Force -ErrorAction SilentlyContinue }
  [Console]::Error.WriteLine("Error: blood-browser capture failed (exit $maxRc): $capErr")
  exit $maxRc
}

$inOk = $true
if (-not (Test-PngArtifact $leftPng))  { $inOk = $false }
if (-not (Test-PngArtifact $rightPng)) { $inOk = $false }
if (-not $inOk) { exit 6 }

$b64Left  = [Convert]::ToBase64String([IO.File]::ReadAllBytes($leftPng))
$b64Right = [Convert]::ToBase64String([IO.File]::ReadAllBytes($rightPng))
$configJson = @{
  thr = $thresholdVal
  failOver = $FailOverPercent
  ignore = $ignoreRegions
} | ConvertTo-Json -Compress -Depth 4
$diffScript = [IO.File]::ReadAllText((Join-Path $PSScriptRoot "diff-pixels.js"))
$diffHtmlPath = Join-Path $resolvedOut ".diff-harness.html"
$diffHtml = @"
<!doctype html><meta charset="utf-8">
<img id="a" src="data:image/png;base64,$b64Left">
<img id="b" src="data:image/png;base64,$b64Right">
<script id="cfg" type="application/json">$configJson</script>
<script>
$diffScript
</script>
"@

$utf8NoBom = New-Object Text.UTF8Encoding($false)
$res = $null
try {
  [IO.File]::WriteAllText($diffHtmlPath, $diffHtml, $utf8NoBom)
  $harnessUrl = To-FileUrl $diffHtmlPath
  $hEval = Start-BBAsync -BBArgs @("eval", "--wait-function", "window.__DIFF_READY === true", "--timeout", "$timeoutVal", "--script", "Object.assign({}, window.__DIFF_REPORT, {_b64: window.__DIFF_B64})", $harnessUrl) -WorkDir $resolvedOut
  $hEval.Process.WaitForExit()
  if ($hEval.Process.ExitCode -ne 0) {
    $evalRc = $hEval.Process.ExitCode
    [Console]::Error.WriteLine("Error: blood-browser visual diff failed (exit $evalRc): $($hEval.StdErr.Result.Trim())")
    exit $evalRc
  }
  $evalRaw = $hEval.StdOut.Result.Trim()
  if (-not $evalRaw -or $evalRaw -eq "null") {
    [Console]::Error.WriteLine("Error: blood-browser visual diff returned empty/null JSON")
    exit 6
  }
  $res = $evalRaw | ConvertFrom-Json
} catch {
  [Console]::Error.WriteLine("Error: failed to execute or parse visual diff: $($_.Exception.Message)")
  exit 6
} finally {
  Remove-Item -LiteralPath $diffHtmlPath -Force -ErrorAction SilentlyContinue
}

$diffPng = Join-Path $resolvedOut "diff.png"
if (-not $res._b64 -or $res.exceeded -isnot [bool]) {
  Remove-Item -LiteralPath $diffPng -Force -ErrorAction SilentlyContinue
  [Console]::Error.WriteLine("Error: visual diff output missing PNG data or threshold result")
  exit 6
}
[IO.File]::WriteAllBytes($diffPng, [Convert]::FromBase64String($res._b64))

$exceeded = $res.exceeded

$report = [ordered]@{
  left           = $Left
  right          = $Right
  viewport       = $Viewport
  dark           = [bool]$Dark
  width          = $res.width
  height         = $res.height
  leftSize       = $res.leftSize
  rightSize      = $res.rightSize
  sizeMismatch   = $res.sizeMismatch
  threshold      = $res.threshold
  totalPixels    = $res.totalPixels
  ignoredRegions = @($res.ignoredRegions)
  ignoredPixels  = $res.ignoredPixels
  comparedPixels = $res.comparedPixels
  changedPixels  = $res.changedPixels
  diffPercent    = $res.diffPercent
  changedBox     = $res.changedBox
  exceeded       = $exceeded
  files          = [ordered]@{ left = $leftPng; right = $rightPng; diff = $diffPng }
}

$reportPath = Join-Path $resolvedOut "diff-report.json"
[IO.File]::WriteAllText($reportPath, ($report | ConvertTo-Json -Depth 6), $utf8NoBom)

$postOk = $true
if (-not (Test-PngArtifact $diffPng)) { $postOk = $false }
if (-not (Test-JsonArtifact $reportPath "totalPixels")) { $postOk = $false }
if (-not $postOk) { exit 6 }

Write-Host "=== Bloodhound Visual Diff ==="
Write-Host "Left     : $Left ($($res.leftSize))"
Write-Host "Right    : $Right ($($res.rightSize))"
Write-Host "Changed  : $($res.changedPixels) / $($res.comparedPixels) px ($($res.diffPercent)%, threshold=$thresholdVal)"
if ($res.ignoredPixels -gt 0) {
  Write-Host "Ignored  : $($res.ignoredPixels) px across $(@($res.ignoredRegions).Count) region(s) (compared=$($res.comparedPixels) px)"
}
if ($res.changedBox) {
  Write-Host "Region   : x=$($res.changedBox.x) y=$($res.changedBox.y) $($res.changedBox.width)x$($res.changedBox.height)"
}
if ($res.sizeMismatch) {
  Write-Host "Notice   : Image dimensions differ ($($res.leftSize) vs $($res.rightSize))"
}
Write-Host "Diff PNG : $diffPng"
Write-Host "Report   : $reportPath"

if ($exceeded) {
  Write-Host "FAIL     : diffPercent ($($res.diffPercent)%) exceeds -FailOverPercent ($FailOverPercent%)"
  exit 1
}
exit 0
