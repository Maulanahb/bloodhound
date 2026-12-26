<#
.SYNOPSIS
  Offline PowerShell regression test suite for Bloodhound (PS 5.1 & pwsh 7+).
  Uses a self-contained mock blood-browser.cmd shim so no external binary or
  network access is required.
#>
$ErrorActionPreference = "Stop"

$repoDir = Split-Path -Parent $PSScriptRoot
$scriptsDir = Join-Path $repoDir "skills\bloodhound\scripts"
$installPs1 = Join-Path $repoDir "install.ps1"

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("bh-ps-tests-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$binDir = Join-Path $tmp "bin"
New-Item -ItemType Directory -Path $binDir -Force | Out-Null
$origPath = $env:PATH
$origLocation = (Get-Location).Path
$passed = 0
$failed = 0

function Pass-Test([string]$Name) {
  $script:passed++
  Write-Host "PASS: $Name"
}
function Fail-Test([string]$Name, [string]$Detail) {
  $script:failed++
  Write-Host "FAIL: $Name - $Detail"
}

try {
  # 1. AST syntax check on all .ps1 files
  $psFiles = @($installPs1) + @(Get-ChildItem -Path $scriptsDir -Filter "*.ps1" | ForEach-Object { $_.FullName }) + @($PSCommandPath)
  $astOk = $true
  foreach ($f in $psFiles) {
    $tokens = $null; $errs = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$tokens, [ref]$errs)
    if ($errs.Count -gt 0) {
      Fail-Test "AST $f" (($errs | ForEach-Object { $_.Message }) -join "; ")
      $astOk = $false
    }
  }
  if ($astOk) { Pass-Test "AST syntax check ($($psFiles.Count) PowerShell files)" }

  # Create a valid minimal 4x4 PNG (89 50 4E 47 header, > 67 bytes)
  $validPngBytes = [Convert]::FromBase64String(
    "iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAGElEQVR4nGP4z8DAwMDAwMDAwMDAMAgAACXEAQEjM4jPAAAAAElFTkSuQmCC"
  )
  # Ensure > 67 bytes by padding with a valid PNG tEXt chunk or repeating 8x8 PNG
  if ($validPngBytes.Length -le 67) {
    $validPngBytes = [Convert]::FromBase64String(
      "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAGXRFWHRTb2Z0d2FyZQBCbG9vZGhvdW5kTW9ja0AAABRJREFUeNpj/M/AwMDAwMDAwEDFAAAlxAEB+a8aSwAAAABJRU5ErkJggg=="
    )
  }
  $pngB64 = [Convert]::ToBase64String($validPngBytes)

  # Write mock blood-browser handler in PowerShell (invoked via blood-browser.cmd)
  $mockPs1 = Join-Path $binDir "mock-bb.ps1"
  $mockSrc = @'
$Rest = @($args)
$ErrorActionPreference = "Stop"
$utf8NoBom = New-Object Text.UTF8Encoding($false)
$pngB64 = "__PNG_B64__"
$pngBytes = [Convert]::FromBase64String($pngB64)

if (-not $Rest -or $Rest.Count -eq 0) { exit 2 }
$cmd = $Rest[0]

if ($cmd -eq "doctor") {
  Write-Output "blood-browser 0.1.1-mock"
  Write-Output "system font files: 16"
  Write-Output "trusted roots: 144"
  exit 0
}
if ($cmd -eq "text") {
  Write-Output "Blood Browser OK"
  exit 0
}
if ($cmd -eq "mcp") {
  $line = [Console]::In.ReadLine()
  if ($line -and $line -match '"initialize"') {
    Write-Output '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2024-11-05","capabilities":{"tools":{}},"serverInfo":{"name":"blood-browser","version":"0.1.1-mock"}}}'
    exit 0
  }
  exit 1
}
if ($cmd -eq "screenshot") {
  $outPath = $null
  $target = $Rest[$Rest.Count - 1]
  for ($i = 0; $i -lt $Rest.Count; $i++) {
    if ($Rest[$i] -eq "-o" -and ($i + 1) -lt $Rest.Count) { $outPath = $Rest[$i + 1] }
  }
  if ($target -match "dead\.invalid") {
    [Console]::Error.WriteLine("blood-browser: page 1: connect_failed: connection refused")
    exit 4
  }
  if ($outPath) {
    $resolved = if ([IO.Path]::IsPathRooted($outPath)) { $outPath } else { Join-Path (Get-Location).Path $outPath }
    [IO.File]::WriteAllBytes($resolved, $pngBytes)
  }
  exit 0
}
if ($cmd -eq "render") {
  $isDark = $Rest -contains "--dark"
  $target = $Rest[$Rest.Count - 1]
  $isMobile = $false
  for ($i = 0; $i -lt $Rest.Count; $i++) {
    if ($Rest[$i] -eq "--viewport" -and ($i + 1) -lt $Rest.Count -and $Rest[$i + 1] -like "390x*") { $isMobile = $true }
  }
  if ($target -match "dead\.invalid") {
    [Console]::Error.WriteLine("blood-browser: page 1: connect_failed: could not connect to host")
    exit 4
  }
  if (($isMobile -and $target -match "badmobile") -or ($isDark -and $target -match "baddark")) {
    [Console]::Out.Write('{"data":{}}')
    exit 0
  }
  $isBuggy = $target -match "buggy"
  $warnings = @()
  $notes = @()
  $contrastFails = @()
  if ($isBuggy) {
    $notes = @("page did not settle")
    if (-not $isDark -and -not $isMobile) {
      $warnings = @(
        "SEO trap: meta robots contains noindex (noindex)",
        "Low color contrast (light): 1 text element(s) below WCAG AA (lowest 2.10:1 on p#low)"
      )
      $contrastFails = @([ordered]@{ selector = "p#low"; text = "Low"; ratio = 2.1; required = 4.5; isLarge = $false; fg = "rgb(170, 170, 170)"; bg = "rgb(255, 255, 255)" })
    } elseif ($isDark) {
      $warnings = @("Low color contrast (dark): 1 text element(s) below WCAG AA (lowest 1.80:1 on p#dlow)")
      $contrastFails = @([ordered]@{ selector = "p#dlow"; text = "DarkLow"; ratio = 1.8; required = 4.5; isLarge = $false; fg = "rgb(30, 41, 59)"; bg = "rgb(15, 23, 42)" })
    }
  }
  $effBg = if ($isDark) { "rgb(15, 23, 42)" } else { "rgb(255, 255, 255)" }
  $effFg = if ($isDark) { "rgb(248, 250, 252)" } else { "rgb(17, 24, 39)" }
  $hasShots = ($Rest -contains "screenshot,data")
  $dataObj = [ordered]@{
    data = [ordered]@{
      seo = [ordered]@{ title = "Mock Page"; titleLength = 9; description = "Mock"; descriptionLength = 4; robots = $(if ($isBuggy) { "noindex" } else { "" }); canonical = ""; lang = "en"; viewportMeta = "width=device-width"; ogTitle = ""; ogImage = ""; jsonLdCount = 0 }
      headings = [ordered]@{ h1Count = 1; h1Text = "Mock"; totalHeadings = 1; skippedLevels = @() }
      landmarks = [ordered]@{ hasMain = $true; hasNav = $true; hasHeader = $true; hasFooter = $true }
      a11y = [ordered]@{
        totalImages = 0; missingAltCount = 0; missingAltSamples = @()
        brokenImagesCount = 0; brokenImageSamples = @()
        unlabeledButtonsCount = 0; unlabeledButtonSamples = @()
        unlabeledInputsCount = 0; unlabeledInputSamples = @()
        totalLinks = 1; emptyLinksCount = 0
        smallTapTargetsCount = 0; smallTapTargetSamples = @()
        contrast = [ordered]@{
          pageRatio = 15.0; checkedCount = 5; skippedCount = 1
          failCount = $contrastFails.Count
          lowestRatio = $(if ($contrastFails.Count -gt 0) { $contrastFails[0].ratio } else { 15.0 })
          failures = $contrastFails
        }
      }
      layout = [ordered]@{ innerWidth = $(if ($isMobile) { 390 } else { 1280 }); scrollWidth = $(if ($isMobile) { 390 } else { 1280 }); overflowPx = 0; overflowOffenders = @() }
      theme = [ordered]@{ prefersDark = $isDark; rootBg = $effBg; bodyBg = "rgba(0, 0, 0, 0)"; bodyColor = $effFg; effectiveBg = $effBg; effectiveFg = $effFg; bgSource = "html"; colorScheme = "light dark" }
      botSignals = @()
      observations = @($warnings | ForEach-Object {
        @{ruleId="BH016";kind="contrast-light";message=$_;evidence=@{count=1;samples=@()}}
      })
      warnings = $warnings
    }
  }
  if ($hasShots) {
    $shotB64 = if ($isMobile -and $target -match "badpng") { "bad" } else { $pngB64 }
    $dataObj["screenshot"] = [ordered]@{ content_type = "image/png"; width = 8; height = 8; base64 = $shotB64 }
  }
  $envObj = [ordered]@{
    url = $target
    status = 200
    title = "Mock Page"
    data = $dataObj
    notes = $notes
    timings = [ordered]@{ total = 20000 }
  }
  [Console]::Out.Write(($envObj | ConvertTo-Json -Depth 12 -Compress))
  exit 0
}
if ($cmd -eq "eval") {
  $harnessArg = $Rest[$Rest.Count - 1]
  $harnessPath = ([Uri]$harnessArg).LocalPath
  $html = [IO.File]::ReadAllText($harnessPath, [Text.Encoding]::UTF8)
  if ($html -match '<script id="meta" type="application/json">(.*?)</script>') {
    # Test the process boundary only. Native parity tests execute the actual JS.
    $meta = $Matches[1] | ConvertFrom-Json
    $blocks = foreach ($id in "dl","dd","ml") {
      if ($html -notmatch ('<script id="' + $id + '" type="application/json">(.*?)</script>')) { exit 6 }
      if ($Matches[1].Contains("<") -or $Matches[1].Contains($pngB64)) { exit 6 }
      $Matches[1] | ConvertFrom-Json
    }
    $target = $blocks[0].url
    if ($target -match "nullbundle") { Write-Output "null"; exit 0 }
    $ids = @()
    $warnings = @()
    $passes = @("desktop-light","desktop-dark","mobile-light")
    if ($target -match "buggy") {
      $ids = @("BH005","BH016","BH016","BH017")
      $warnings = @("noindex","light","dark","page did not settle")
    } elseif ($target -match "mobile|dark|language") {
      $ids = @("BH006")
      if ($target -match "mobile") { $ids = @("BH016"); $passes = @("mobile-light") }
      if ($target -match "dark") { $ids = @("BH014"); $passes = @("desktop-dark") }
      $warnings = @("one issue")
    }
    $findings = @($ids | ForEach-Object { @{ruleId=$_;passes=$passes} })
    $report = @{
      ok=$true; schemaVersion="1.0"; findings=$findings; warnings=$warnings
      screenshots=$meta.screenshots; seo=@{title="2026-01-01T00:00:00Z"}
      coverage=@{passes=@($blocks | ForEach-Object { @{httpStatus=$_.status} })}
      a11y=@{contrast=@{totalFailCount=2}}
    }
    $sarif = @{version="2.1.0"; runs=@(@{tool=@{driver=@{version=$meta.version}};results=$findings})}
    $bundle = @{
      reportJson=($report | ConvertTo-Json -Depth 10 -Compress)
      sarifJson=($sarif | ConvertTo-Json -Depth 10 -Compress)
      summary="Mock summary"; warningCount=$warnings.Count
    }
    if ($target -match "nocount") { $bundle.Remove("warningCount") }
    [Console]::Out.Write(($bundle | ConvertTo-Json -Compress))
    exit 0
  }
  if ($html -notmatch '<script id="cfg" type="application/json">(.*?)</script>') { exit 6 }
  $cfg = $Matches[1] | ConvertFrom-Json
  $regions = @($cfg.ignore)
  $w = 100; $h = 100; $total = $w * $h
  $mode = if (Test-Path -LiteralPath (Join-Path $env:BH_MOCK_STATE "diff-mode.txt")) {
    [IO.File]::ReadAllText((Join-Path $env:BH_MOCK_STATE "diff-mode.txt")).Trim()
  } else { "same" }
  $ignored = 0
  $changed = 0
  $box = $null
  # Simulated changed box in "diff" mode is x=10,y=10,w=20,h=20 (400 px)
  for ($y = 0; $y -lt $h; $y++) {
    for ($x = 0; $x -lt $w; $x++) {
      $isIgnored = $false
      foreach ($r in $regions) {
        if ($x -ge $r.x -and $x -lt ($r.x + $r.width) -and $y -ge $r.y -and $y -lt ($r.y + $r.height)) {
          $isIgnored = $true; break
        }
      }
      if ($isIgnored) {
        $ignored++
      } elseif ($mode -eq "diff" -and $x -ge 10 -and $x -lt 30 -and $y -ge 10 -and $y -lt 30) {
        $changed++
      }
    }
  }
  if ($changed -gt 0) { $box = [ordered]@{ x = 10; y = 10; width = 20; height = 20 } }
  $compared = $total - $ignored
  $pct = if ($compared -gt 0) { $changed * 100 / $compared } else { 0 }
  $out = [ordered]@{
    width = $w; height = $h; leftSize = "${w}x${h}"; rightSize = "${w}x${h}"; sizeMismatch = $false
    threshold = 10; totalPixels = $total; ignoredRegions = @($regions); ignoredPixels = $ignored
    comparedPixels = $compared; changedPixels = $changed; diffPercent = $pct; changedBox = $box
    exceeded = $cfg.failOver -ne "" -and $pct -gt [double]$cfg.failOver
    _b64 = $pngB64
  }
  [Console]::Out.Write(($out | ConvertTo-Json -Depth 8 -Compress))
  exit 0
}
exit 2
'@
  $mockSrc = $mockSrc.Replace("__PNG_B64__", $pngB64)
  [IO.File]::WriteAllText($mockPs1, $mockSrc, (New-Object Text.UTF8Encoding($false)))

  # Use the current PowerShell host executable (powershell.exe or pwsh)
  $psHostExe = (Get-Process -Id $PID).Path
  $mockCmd = Join-Path $binDir "blood-browser.cmd"
  $cmdBody = "@echo off`r`n`"$psHostExe`" -NoProfile -ExecutionPolicy Bypass -File `"$mockPs1`" %*`r`nexit /b %ERRORLEVEL%`r`n"
  [IO.File]::WriteAllText($mockCmd, $cmdBody, [Text.Encoding]::ASCII)

  $env:BH_MOCK_STATE = $tmp
  $env:PATH = "$binDir;$origPath"

  # 2. doctor.ps1
  $docOut = & (Join-Path $scriptsDir "doctor.ps1") *>&1
  $docRc = $LASTEXITCODE
  if ($docRc -eq 0 -and (($docOut -join "`n") -match "MCP\s*:\s*OK")) {
    Pass-Test "doctor.ps1 (mock MCP OK)"
  } else {
    Fail-Test "doctor.ps1" "rc=$docRc out=$($docOut -join ' ')"
  }

  # 3. install.ps1 -Project & -Uninstall
  $projDir = Join-Path $tmp "proj"
  New-Item -ItemType Directory -Path $projDir -Force | Out-Null
  Set-Location -LiteralPath $projDir
  & $installPs1 -Project | Out-Null
  $installed = $true
  foreach ($target in ".agents", ".claude") {
    $skill = Join-Path $projDir "$target\skills\bloodhound"
    if (-not (Test-Path -LiteralPath (Join-Path $skill "SKILL.md")) -or
        -not (Test-Path -LiteralPath (Join-Path $skill "scripts\audit-report.js")) -or
        -not (Test-Path -LiteralPath (Join-Path $skill "scripts\diff-pixels.js"))) {
      $installed = $false
    }
  }
  & $installPs1 -Project -Uninstall | Out-Null
  $removed = (-not (Test-Path -LiteralPath (Join-Path $projDir ".agents\skills\bloodhound"))) -and (-not (Test-Path -LiteralPath (Join-Path $projDir ".claude\skills\bloodhound")))
  Set-Location -LiteralPath $origLocation
  if ($installed -and $removed) {
    Pass-Test "install.ps1 -Project / -Uninstall"
  } else {
    Fail-Test "install.ps1" "installed=$installed removed=$removed"
  }

  # 4. Invalid CLI arg cases -> exit 2
  $badCases = @(
    @{ Name = "audit -TimeoutMs 0"; Script = "audit.ps1"; Args = @{ Url = "https://example.com"; TimeoutMs = "0"; OutDir = (Join-Path $tmp "b1") } },
    @{ Name = "audit -SettleMs abc"; Script = "audit.ps1"; Args = @{ Url = "https://example.com"; SettleMs = "abc"; OutDir = (Join-Path $tmp "b2") } },
    @{ Name = "diff -Threshold 999"; Script = "diff.ps1"; Args = @{ Left = "a"; Right = "b"; Threshold = "999"; OutDir = (Join-Path $tmp "b3") } },
    @{ Name = "diff -Viewport 800,600"; Script = "diff.ps1"; Args = @{ Left = "a"; Right = "b"; Viewport = "800,600"; OutDir = (Join-Path $tmp "b4") } },
    @{ Name = "diff -FailOverPercent 150"; Script = "diff.ps1"; Args = @{ Left = "a"; Right = "b"; FailOverPercent = "150"; OutDir = (Join-Path $tmp "b5") } },
    @{ Name = "diff -Ignore bad"; Script = "diff.ps1"; Args = @{ Left = "a"; Right = "b"; Ignore = @("bad"); OutDir = (Join-Path $tmp "b6") } },
    @{ Name = "diff -Ignore 0,0,0,10"; Script = "diff.ps1"; Args = @{ Left = "a"; Right = "b"; Ignore = @("0,0,0,10"); OutDir = (Join-Path $tmp "b7") } }
  )
  $badOk = $true
  foreach ($c in $badCases) {
    $a = $c.Args
    & (Join-Path $scriptsDir $c.Script) @a 2>$null
    $rc = $LASTEXITCODE
    if ($rc -ne 2) {
      Fail-Test $c.Name "expected exit 2, got $rc"
      $badOk = $false
    }
  }
  if ($badOk) { Pass-Test "Invalid CLI args exit 2 ($($badCases.Count) cases)" }

  # 5. Unreachable host -> exit 4, ok:false report.json, BH000 report.sarif
  $deadDir = Join-Path $tmp "dead"
  & (Join-Path $scriptsDir "audit.ps1") -Url "http://dead.invalid/" -Sarif -OutDir $deadDir 2>$null
  $deadRc = $LASTEXITCODE
  $deadRep = Get-Content -LiteralPath (Join-Path $deadDir "report.json") -Raw | ConvertFrom-Json
  $deadSarif = Get-Content -LiteralPath (Join-Path $deadDir "report.sarif") -Raw | ConvertFrom-Json
  if ($deadRc -eq 4 -and $deadRep.ok -eq $false -and $deadRep.exitCode -eq 4 -and
      $deadSarif.version -eq "2.1.0" -and $deadSarif.runs[0].results[0].ruleId -eq "BH000") {
    Pass-Test "audit.ps1 unreachable host (exit 4, ok=false, BH000 SARIF)"
  } else {
    Fail-Test "audit.ps1 unreachable host" "rc=$deadRc ok=$($deadRep.ok) rule=$($deadSarif.runs[0].results[0].ruleId)"
  }

  # 6. Clean audit -FailOnWarnings -Sarif -> exit 0
  $cleanDir = Join-Path $tmp "clean"
  & (Join-Path $scriptsDir "audit.ps1") -Url "https://clean.example/" -FailOnWarnings -Sarif -OutDir $cleanDir | Out-Null
  $cleanRc = $LASTEXITCODE
  $cleanRep = Get-Content -LiteralPath (Join-Path $cleanDir "report.json") -Raw | ConvertFrom-Json
  $cleanSarif = Get-Content -LiteralPath (Join-Path $cleanDir "report.sarif") -Raw | ConvertFrom-Json
  if ($cleanRc -eq 0 -and $cleanRep.ok -eq $true -and $cleanRep.warnings.Count -eq 0 -and
      $cleanSarif.runs[0].tool.driver.version -eq "0.5.0" -and $cleanRep.screenshots.Count -eq 3) {
    Pass-Test "audit.ps1 clean (-FailOnWarnings -Sarif -> exit 0)"
  } else {
    Fail-Test "audit.ps1 clean" "rc=$cleanRc warnings=$($cleanRep.warnings.Count) ver=$($cleanSarif.runs[0].tool.driver.version)"
  }

  # 7. Buggy audit -FailOnWarnings -Sarif -> exit 1, dedup notes, contrast, SARIF BH016
  $buggyDir = Join-Path $tmp "buggy"
  & (Join-Path $scriptsDir "audit.ps1") -Url "https://buggy.example/" -FailOnWarnings -Sarif -OutDir $buggyDir | Out-Null
  $buggyRc = $LASTEXITCODE
  $buggyRep = Get-Content -LiteralPath (Join-Path $buggyDir "report.json") -Raw | ConvertFrom-Json
  $buggySarif = Get-Content -LiteralPath (Join-Path $buggyDir "report.sarif") -Raw | ConvertFrom-Json
  $settleHits = @($buggyRep.warnings | Where-Object { $_ -match "page did not settle" }).Count
  $ruleIds = @($buggySarif.runs[0].results | ForEach-Object { $_.ruleId })
  if ($buggyRc -eq 1 -and $settleHits -eq 1 -and $buggyRep.a11y.contrast.totalFailCount -eq 2 -and
      ($ruleIds -contains "BH016") -and ($ruleIds -contains "BH005") -and ($ruleIds -contains "BH017")) {
    Pass-Test "audit.ps1 buggy (-FailOnWarnings -Sarif -> exit 1, dedup notes, BH016)"
  } else {
    Fail-Test "audit.ps1 buggy" "rc=$buggyRc settle=$settleHits contrast=$($buggyRep.a11y.contrast.totalFailCount) rules=$($ruleIds -join ',')"
  }

  # 8. audit.ps1 -NoScreenshots
  $nsDir = Join-Path $tmp "noshots"
  & (Join-Path $scriptsDir "audit.ps1") -Url "https://clean.example/" -NoScreenshots -OutDir $nsDir | Out-Null
  $nsRc = $LASTEXITCODE
  $nsPngs = @(Get-ChildItem -Path $nsDir -Filter "*.png" -ErrorAction SilentlyContinue)
  if ($nsRc -eq 0 -and $nsPngs.Count -eq 0) {
    Pass-Test "audit.ps1 -NoScreenshots writes no PNGs"
  } else {
    Fail-Test "audit.ps1 -NoScreenshots" "rc=$nsRc pngs=$($nsPngs.Count)"
  }

  # Audit transport must preserve singleton arrays, literal titles and fatal artifacts.
  $contractDir = Join-Path $tmp "audit #1 50%"
  $audit = Join-Path $scriptsDir "audit.ps1"
  foreach ($case in "mobile","dark","language","baddark","badmobile","nullbundle","nocount") {
    & $audit -Url "https://$case.example/" -OutDir $contractDir -FailOnWarnings -NoScreenshots -Sarif 2>$null | Out-Null
    $rc = $LASTEXITCODE
    $raw = [IO.File]::ReadAllText((Join-Path $contractDir "report.json"))
    $rep = $raw | ConvertFrom-Json
    $sar = [IO.File]::ReadAllText((Join-Path $contractDir "report.sarif")) | ConvertFrom-Json
    $expected = @{mobile="BH016"; dark="BH014"; language="BH006"}[$case]
    if ($expected) {
      $ok = $rc -eq 1 -and $rep.findings -is [array] -and $rep.findings.Count -eq 1 -and
        $rep.findings[0].passes -is [array] -and $rep.findings[0].ruleId -eq $expected -and
        $raw.Contains("2026-01-01T00:00:00Z") -and $sar.runs[0].results[0].ruleId -eq $expected
    } else {
      $ok = $rc -eq 6 -and $rep.ok -eq $false -and $rep.exitCode -eq 6 -and $sar.runs[0].results[0].ruleId -eq "BH000"
    }
    if ($ok -and !(Get-ChildItem -LiteralPath $contractDir -Filter ".audit-merge*" -Force)) {
      Pass-Test "audit contract $case"
    } else {
      Fail-Test "audit contract $case" "rc=$rc"
    }
  }

  # Partial/corrupt PNG on later pass or merge failure must leave zero PNGs behind.
  $pngFaultDir = Join-Path $tmp "png-fault"
  & $audit -Url "https://badpng.example/" -OutDir $pngFaultDir -Sarif 2>$null | Out-Null
  $pngFaultRc = $LASTEXITCODE
  $pngFaultRep = [IO.File]::ReadAllText((Join-Path $pngFaultDir "report.json")) | ConvertFrom-Json
  $pngFaultSar = [IO.File]::ReadAllText((Join-Path $pngFaultDir "report.sarif")) | ConvertFrom-Json
  $pngLeft = @(Get-ChildItem -LiteralPath $pngFaultDir -Filter "*.png" -ErrorAction SilentlyContinue)
  # Also ensure stale PNGs from an earlier success are cleared on fatal exit 6.
  & $audit -Url "https://clean.example/" -OutDir $pngFaultDir -Sarif 2>$null | Out-Null
  & $audit -Url "https://nullbundle.example/" -OutDir $pngFaultDir -Sarif 2>$null | Out-Null
  $staleFaultRc = $LASTEXITCODE
  $stalePngLeft = @(Get-ChildItem -LiteralPath $pngFaultDir -Filter "*.png" -ErrorAction SilentlyContinue)
  if ($pngFaultRc -eq 6 -and $pngFaultRep.ok -eq $false -and $pngFaultSar.runs[0].results[0].ruleId -eq "BH000" -and
      $pngLeft.Count -eq 0 -and $staleFaultRc -eq 6 -and $stalePngLeft.Count -eq 0) {
    Pass-Test "audit contract badpng/nullbundle leaves no partial or stale PNGs"
  } else {
    Fail-Test "audit contract badpng/nullbundle" "rc=$pngFaultRc pngLeft=$($pngLeft.Count) staleRc=$staleFaultRc stalePngLeft=$($stalePngLeft.Count)"
  }

  # 9. diff.ps1 identical, different (-FailOverPercent 1.0), and -Ignore masking (-FailOverPercent 0)
  [IO.File]::WriteAllText((Join-Path $tmp "diff-mode.txt"), "same")
  $d1 = Join-Path $tmp "d1"
  & (Join-Path $scriptsDir "diff.ps1") -Left "https://a.example/" -Right "https://b.example/" -OutDir $d1 | Out-Null
  $d1Rc = $LASTEXITCODE
  $d1Rep = Get-Content -LiteralPath (Join-Path $d1 "diff-report.json") -Raw | ConvertFrom-Json

  [IO.File]::WriteAllText((Join-Path $tmp "diff-mode.txt"), "diff")
  $d2 = Join-Path $tmp "d2"
  & (Join-Path $scriptsDir "diff.ps1") -Left "https://a.example/" -Right "https://b.example/" -FailOverPercent "1.0" -OutDir $d2 | Out-Null
  $d2Rc = $LASTEXITCODE
  $d2Rep = Get-Content -LiteralPath (Join-Path $d2 "diff-report.json") -Raw | ConvertFrom-Json

  $d3 = Join-Path $tmp "d3"
  & (Join-Path $scriptsDir "diff.ps1") -Left "https://a.example/" -Right "https://b.example/" -Ignore "10,10,20,20" -FailOverPercent "0" -OutDir $d3 | Out-Null
  $d3Rc = $LASTEXITCODE
  $d3Rep = Get-Content -LiteralPath (Join-Path $d3 "diff-report.json") -Raw | ConvertFrom-Json

  if ($d1Rc -eq 0 -and $d1Rep.changedPixels -eq 0 -and
      $d2Rc -eq 1 -and $d2Rep.changedPixels -eq 400 -and $d2Rep.exceeded -eq $true -and
      $d3Rc -eq 0 -and $d3Rep.changedPixels -eq 0 -and $d3Rep.ignoredPixels -eq 400 -and $d3Rep.exceeded -eq $false) {
    Pass-Test "diff.ps1 identical / different / -Ignore masking"
  } else {
    Fail-Test "diff.ps1" "d1=($d1Rc,$($d1Rep.changedPixels)) d2=($d2Rc,$($d2Rep.changedPixels),$($d2Rep.exceeded)) d3=($d3Rc,$($d3Rep.changedPixels),$($d3Rep.ignoredPixels))"
  }
} finally {
  $env:PATH = $origPath
  Remove-Item Env:BH_MOCK_STATE -ErrorAction SilentlyContinue
  Set-Location -LiteralPath $origLocation
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "=== Summary: $passed passed, $failed failed ==="
if ($failed -ne 0) { exit 1 }
exit 0
