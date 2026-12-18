# LUMEEGY: build the ZAP automation plan and (optionally) run it without the ZAP window.
# LOCAL TEST COPY ONLY (http://localhost:8090).
#
# Run from the repo root:
#   .\docs\security\zap\run-zap-plan.ps1                     # demo profile: write the plan for the ZAP window
#   .\docs\security\zap\run-zap-plan.ps1 -Profile full       # longer durations (the real rescan)
#   .\docs\security\zap\run-zap-plan.ps1 -Profile full -Headless   # run it now, no window, report at the end
#
# The filled plan (with the local test admin from the seed file) goes to docs/local/zap-plan-<profile>.yaml,
# which is git-ignored. Load that file in ZAP: Automation tab -> Load Plan -> Run.

param(
    [ValidateSet('demo', 'full')] [string] $Profile = 'demo',
    [switch] $Headless,
    [switch] $Visible,   # AJAX Spider in a visible Edge window (for the live demo)
    [string] $ZapDir = 'C:\Program Files\ZAP\Zed Attack Proxy'
)
$ErrorActionPreference = 'Stop'

$root = (Get-Location).Path
$seedFile = Join-Path $root 'database\seed-security-test.sql'
$template = Join-Path $root 'docs\security\zap\lumeegy-scan.template.yaml'
if (-not (Test-Path $seedFile) -or -not (Test-Path $template)) { throw 'Run this from the repository root.' }

# Durations in minutes. demo = fits a live presentation; full = a proper rescan.
$d = @{
    demo = @{ spider = 1; ajax = 2; rule = 1; scan = 4;  pwait = 2; report = 'zap-demo' }
    full = @{ spider = 5; ajax = 10; rule = 3; scan = 30; pwait = 5; report = 'zap-after' }
}[$Profile]

# Test admin from the seed header: "--   admin       admin@lumeegy.test      <password>"
$m = Select-String -Path $seedFile -Pattern '^--\s+admin\s+(\S+)\s+(\S+)' | Select-Object -First 1
if (-not $m) { throw 'Could not find the admin test account in the seed file.' }
$adminEmail = $m.Matches[0].Groups[1].Value
$adminPass  = $m.Matches[0].Groups[2].Value

# The site must be up: a 500 usually means MySQL80 is stopped.
try { $code = (Invoke-WebRequest 'http://localhost:8090/admin/login.php' -SkipHttpErrorCheck -TimeoutSec 10).StatusCode }
catch { $code = 0 }
if ($code -ne 200) {
    throw "http://localhost:8090/admin/login.php answered $code. Start the services (admin shell): Start-Service Apache2.4, MySQL80"
}

$reportDir = Join-Path $root 'docs\security\evidence\zap'
# .Replace() is literal, so a password with $ or \ goes in unchanged.
$plan = (Get-Content $template -Raw).
    Replace('__ADMIN_EMAIL__', $adminEmail).
    Replace('__ADMIN_PASSWORD__', $adminPass).
    Replace('__SPIDER_MIN__', "$($d.spider)").
    Replace('__AJAX_MIN__', "$($d.ajax)").
    Replace('__RULE_MIN__', "$($d.rule)").
    Replace('__SCAN_MIN__', "$($d.scan)").
    Replace('__PWAIT_MIN__', "$($d.pwait)").
    Replace('__REPORT_DIR__', $reportDir.Replace('\', '/')).
    Replace('__REPORT_NAME__', $d.report).
    Replace('__PROFILE__', $Profile).
    Replace('__AJAX_BROWSER__', $(if ($Visible) { 'edge' } else { 'edge-headless' }))

$outDir = Join-Path $root 'docs\local'
New-Item -ItemType Directory -Force $outDir | Out-Null
$out = Join-Path $outDir "zap-plan-$Profile.yaml"
Set-Content -Path $out -Value $plan -Encoding utf8NoBOM
Write-Host "Plan written: $out"
Write-Host "Report will be: $reportDir\$($d.report).html"

if (-not $Headless) {
    Write-Host ''
    Write-Host 'In ZAP: Automation tab -> Load Plan -> pick the file above -> Run.'
    exit 0
}

# Headless: a separate ZAP home and port, so it doesn't clash with a ZAP window that is already open.
$home2 = Join-Path $env:TEMP 'zap-headless-home'
New-Item -ItemType Directory -Force $home2 | Out-Null
Write-Host "Running ZAP headless (home $home2, port 8095). This takes about $($d.spider + $d.ajax + $d.scan + 3) minutes."
Push-Location $ZapDir
try {
    & .\zap.bat -cmd -dir $home2 -port 8095 -addonupdate -autorun $out
} finally { Pop-Location }
Write-Host "Exit code: $LASTEXITCODE. Report: $reportDir\$($d.report).html"
