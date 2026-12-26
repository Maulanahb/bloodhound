<#
.SYNOPSIS
  Zero-dependency pixel visual regression diff powered by Blood Browser's 2D Canvas.
  Compares two URLs, two PNGs, or a baseline PNG against a live URL.
.EXAMPLE
  .\diff.ps1 -Left "https://example.com" -Right "http://localhost:3000" -OutDir ".\bh-diff"
  .\diff.ps1 -Left ".\before.png" -Right ".\after.png" -OutDir ".\bh-diff" -Threshold 12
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
  [int]$Threshold = 10,
  [int]$SettleMs = 1500,
  [int]$TimeoutMs = 30000,
  [double]$FailOverPercent = -1
)

$ErrorActionPreference = "Stop"

$bbCmd = Get-Command blood-browser -ErrorAction SilentlyContinue
if (-not $bbCmd) {
  Write-Error "blood-browser not found in PATH."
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
  $argsList = @("screenshot", "--viewport", $Viewport, "--animations", "freeze", "--clock-ms", "1700000000000", "--seed", "qa", "--settle-ms", "$SettleMs", "--timeout", "$TimeoutMs")
  if ($Dark) { $argsList += "--dark" }
  if ($FullPage) { $argsList += "--full-page" }
  $argsList += @("-o", $OutName, $TargetUrl)
  return $argsList
}

$hLeft = $null
$hRight = $null

if (Test-Path -LiteralPath $Left -PathType Leaf) {
  Copy-Item -LiteralPath $Left -Destination $leftPng -Force
} else {
  $hLeft = Start-BBAsync -BBArgs (Build-ShotArgs $Left "left.png") -WorkDir $resolvedOut
}

if (Test-Path -LiteralPath $Right -PathType Leaf) {
  Copy-Item -LiteralPath $Right -Destination $rightPng -Force
} else {
  $hRight = Start-BBAsync -BBArgs (Build-ShotArgs $Right "right.png") -WorkDir $resolvedOut
}

foreach ($item in @(@($hLeft, "left"), @($hRight, "right"))) {
  if ($item[0]) {
    $item[0].Process.WaitForExit()
    if ($item[0].Process.ExitCode -ne 0) {
      throw "blood-browser screenshot ($($item[1])) failed: $($item[0].StdErr.Result.Trim())"
    }
  }
}

$b64Left  = [Convert]::ToBase64String([IO.File]::ReadAllBytes($leftPng))
$b64Right = [Convert]::ToBase64String([IO.File]::ReadAllBytes($rightPng))

$diffHtmlPath = Join-Path $resolvedOut ".diff-harness.html"
$diffHtml = @"
<!doctype html><meta charset="utf-8">
<img id="a" src="data:image/png;base64,$b64Left">
<img id="b" src="data:image/png;base64,$b64Right">
<script>
window.__DIFF_READY = false;
window.__DIFF = null;
function runDiff() {
  const a = document.getElementById("a");
  const b = document.getElementById("b");
  const w = Math.max(a.naturalWidth, b.naturalWidth);
  const h = Math.max(a.naturalHeight, b.naturalHeight);
  const ca = document.createElement("canvas"); ca.width = w; ca.height = h;
  const cb = document.createElement("canvas"); cb.width = w; cb.height = h;
  const cd = document.createElement("canvas"); cd.width = w; cd.height = h;
  const xa = ca.getContext("2d"); xa.drawImage(a, 0, 0);
  const xb = cb.getContext("2d"); xb.drawImage(b, 0, 0);
  const xd = cd.getContext("2d");
  const da = xa.getImageData(0, 0, w, h).data;
  const db = xb.getImageData(0, 0, w, h).data;
  const out = xd.createImageData(w, h);
  const dd = out.data;
  const thr = $Threshold;
  let changed = 0, minX = w, minY = h, maxX = -1, maxY = -1;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 4;
      const diff = Math.max(
        Math.abs(da[i] - db[i]),
        Math.abs(da[i+1] - db[i+1]),
        Math.abs(da[i+2] - db[i+2]),
        Math.abs(da[i+3] - db[i+3])
      );
      if (diff > thr) {
        changed++;
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
        dd[i] = 255; dd[i+1] = 0; dd[i+2] = 170; dd[i+3] = 255;
      } else {
        dd[i] = Math.round(da[i] * 0.35);
        dd[i+1] = Math.round(da[i+1] * 0.35);
        dd[i+2] = Math.round(da[i+2] * 0.35);
        dd[i+3] = 255;
      }
    }
  }
  xd.putImageData(out, 0, 0);
  const total = w * h;
  const pct = total > 0 ? Math.round((changed / total) * 10000) / 100 : 0;
  window.__DIFF = {
    width: w,
    height: h,
    leftSize: a.naturalWidth + "x" + a.naturalHeight,
    rightSize: b.naturalWidth + "x" + b.naturalHeight,
    sizeMismatch: (a.naturalWidth !== b.naturalWidth || a.naturalHeight !== b.naturalHeight),
    threshold: thr,
    totalPixels: total,
    changedPixels: changed,
    diffPercent: pct,
    changedBox: changed > 0 ? { x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1 } : null,
    diffPngDataUrl: cd.toDataURL("image/png")
  };
  window.__DIFF_READY = true;
}
if (document.readyState === "complete") runDiff();
else window.addEventListener("load", runDiff);
</script>
"@

try {
  [IO.File]::WriteAllText($diffHtmlPath, $diffHtml, (New-Object Text.UTF8Encoding($false)))
  $harnessUrl = To-FileUrl $diffHtmlPath
  $hEval = Start-BBAsync -BBArgs @("eval", "--wait-function", "window.__DIFF_READY === true", "--timeout", "$TimeoutMs", "--script", "window.__DIFF", $harnessUrl) -WorkDir $resolvedOut
  $hEval.Process.WaitForExit()
  if ($hEval.Process.ExitCode -ne 0) {
    throw "blood-browser visual diff failed: $($hEval.StdErr.Result.Trim())"
  }
  $res = $hEval.StdOut.Result | ConvertFrom-Json
} finally {
  Remove-Item -LiteralPath $diffHtmlPath -Force -ErrorAction SilentlyContinue
}

$diffPng = Join-Path $resolvedOut "diff.png"
if ($res.diffPngDataUrl -match '^data:image/png;base64,(.+)$') {
  [IO.File]::WriteAllBytes($diffPng, [Convert]::FromBase64String($Matches[1]))
}

$report = [ordered]@{
  left          = $Left
  right         = $Right
  viewport      = $Viewport
  dark          = [bool]$Dark
  width         = $res.width
  height        = $res.height
  leftSize      = $res.leftSize
  rightSize     = $res.rightSize
  sizeMismatch  = $res.sizeMismatch
  threshold     = $res.threshold
  totalPixels   = $res.totalPixels
  changedPixels = $res.changedPixels
  diffPercent   = $res.diffPercent
  changedBox    = $res.changedBox
  files         = [ordered]@{ left = $leftPng; right = $rightPng; diff = $diffPng }
}

$reportPath = Join-Path $resolvedOut "diff-report.json"
$report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $reportPath -Encoding UTF8

Write-Host "=== Bloodhound Visual Diff ==="
Write-Host "Left     : $Left ($($res.leftSize))"
Write-Host "Right    : $Right ($($res.rightSize))"
Write-Host "Changed  : $($res.changedPixels) / $($res.totalPixels) px ($($res.diffPercent)%, threshold=$Threshold)"
if ($res.changedBox) {
  Write-Host "Region   : x=$($res.changedBox.x) y=$($res.changedBox.y) $($res.changedBox.width)x$($res.changedBox.height)"
}
if ($res.sizeMismatch) {
  Write-Host "Notice   : Image dimensions differ ($($res.leftSize) vs $($res.rightSize))"
}
Write-Host "Diff PNG : $diffPng"
Write-Host "Report   : $reportPath"

if ($FailOverPercent -ge 0 -and $res.diffPercent -gt $FailOverPercent) {
  Write-Host "FAIL     : diffPercent ($($res.diffPercent)%) exceeds FailOverPercent ($FailOverPercent%)"
  exit 1
}
