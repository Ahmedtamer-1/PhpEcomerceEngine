<#
.SYNOPSIS
    Start LUMEEGY locally: MySQL first, then Apache, each verified before the next.

.DESCRIPTION
    Both run as Windows services (MySQL80, Apache2.4), so this script starts and
    checks them rather than owning their processes. It leaves them running when
    it finishes, because the same Apache also serves other sites on :8080.
    Stopping is a separate, explicit -Stop.

    Starting or stopping a service needs admin rights. When the terminal isn't
    elevated, each start or stop asks once through UAC; run the terminal as
    administrator to skip the prompts.

.EXAMPLE
    lumeegy                 # start db, then web, verify, open the browser
    lumeegy -Check          # preflight only, starts nothing
    lumeegy -Only db        # just MySQL
    lumeegy -Status         # what's running and what the database holds
    lumeegy -Logs           # start, then follow the site's Apache error log
    lumeegy -Stop           # stop Apache then MySQL
    lumeegy -Install        # (re)write the global 'lumeegy' command
#>
[CmdletBinding()]
param(
    [string[]]$Only,
    [switch]$List,
    [switch]$Check,
    [switch]$Status,
    [switch]$Stop,
    [switch]$Force,
    [switch]$NoDeps,
    [switch]$NoBrowser,
    [switch]$Logs,
    [switch]$Admin,
    [switch]$Install
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

# ── Editable settings ────────────────────────────────────────────────
# Kept together so a tuned value survives if this script is regenerated.
$Settings = @{
    MySqlService  = 'MySQL80'
    ApacheService = 'Apache2.4'
    DbPort        = 3306
    Php           = 'C:\Apache24\php\php.exe'      # PHP CLI, used for the real DB login check
    HttpdConf     = 'C:\Apache24\conf\httpd.conf'
    ApacheLogDir  = 'C:\Apache24\logs'
    SiteErrorLog  = 'lumeegy-error.log'
    StartTimeout  = 45                              # seconds per service
    ShimDir       = Join-Path $env:USERPROFILE 'bin' # already on the user PATH
    CommandName   = 'lumeegy'
}
# ─────────────────────────────────────────────────────────────────────

$Root    = $PSScriptRoot
$EnvFile = Join-Path $Root '.env'

# ── Output helpers ───────────────────────────────────────────────────
function Section([string]$t) { Write-Host ''; Write-Host $t; Write-Host ('-' * $t.Length) }
function Ok([string]$m)   { Write-Host '  [ok] '   -ForegroundColor Green  -NoNewline; Write-Host $m }
function Warn([string]$m) { Write-Host '  [warn] ' -ForegroundColor Yellow -NoNewline; Write-Host $m }
function Info([string]$m) { Write-Host "  $m" }
function Fail([string]$m, [string]$fix) {
    Write-Host '  [fail] ' -ForegroundColor Red -NoNewline; Write-Host $m
    if ($fix) { Write-Host "         $fix" -ForegroundColor DarkGray }
    throw [System.OperationCanceledException]::new($m)
}

# ── Service model ────────────────────────────────────────────────────
# web hard-depends on db: Apache would start without MySQL, but every page
# would then fail on the first query, which isn't a useful "running" site.
$Services = [ordered]@{
    db  = @{ Name = $Settings.MySqlService;  Label = 'MySQL';  Deps = @() }
    web = @{ Name = $Settings.ApacheService; Label = 'Apache'; Deps = @('db') }
}

function Is-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Start-Service/Stop-Service need elevation. Rather than relaunching the whole
# script in a new window, elevate just the one command and keep all output here.
function Invoke-ServiceAction([string]$verb, [string[]]$names) {
    $cmd = ($names | ForEach-Object { "$verb-Service -Name '$_' -ErrorAction Stop" }) -join '; '
    if (Is-Admin) { Invoke-Expression $cmd; return }
    Info "Asking Windows for admin rights to $($verb.ToLower()) $($names -join ', ')..."
    $shell = (Get-Process -Id $PID).Path
    try {
        $p = Start-Process -FilePath $shell -Verb RunAs -WindowStyle Hidden -Wait -PassThru `
             -ArgumentList @('-NoProfile', '-Command', "try { $cmd; exit 0 } catch { exit 1 }")
    } catch {
        Fail "The admin prompt was declined." 'Accept the UAC prompt, or run this terminal as administrator.'
    }
    if ($p.ExitCode -ne 0) { Fail "$verb-Service failed for $($names -join ', ')." 'Check the service in services.msc or the Event Viewer.' }
}

# ── Reading config ───────────────────────────────────────────────────
# Same rules as config/config.php: skip comments, split on the first '=',
# trim spaces and quotes.
function Read-DotEnv([string]$path) {
    $map = @{}
    foreach ($line in Get-Content -LiteralPath $path) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#') -or -not $t.Contains('=')) { continue }
        $k, $v = $t.Split('=', 2)
        $map[$k.Trim()] = $v.Trim(" `t`"'".ToCharArray())
    }
    $map
}

# The vhost in httpd.conf whose DocumentRoot is this folder, and its port.
function Get-SiteVhostPort {
    $want = ($Root -replace '\\', '/').TrimEnd('/')
    $text = Get-Content -LiteralPath $Settings.HttpdConf -Raw
    $vhosts = [regex]::Matches($text, '(?s)<VirtualHost\s+[^:>]*:(\d+)>(.*?)</VirtualHost>')
    foreach ($m in $vhosts) {
        $dr = [regex]::Match($m.Groups[2].Value, 'DocumentRoot\s+"?([^"\r\n]+)"?')
        if ($dr.Success -and $dr.Groups[1].Value.TrimEnd('/') -ieq $want) { return [int]$m.Groups[1].Value }
    }
    return $null
}

# ── Probes ───────────────────────────────────────────────────────────
# Connect for real: a refused connection throws, which means free.
function Test-Port([int]$port) {
    $c = [Net.Sockets.TcpClient]::new()
    try { return $c.ConnectAsync('127.0.0.1', $port).Wait(500) -and $c.Connected }
    catch { return $false }
    finally { $c.Dispose() }
}

function Get-PortOwner([int]$port) {
    $conn = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $conn) { return $null }
    $proc = Get-Process -Id $conn.OwningProcess -ErrorAction SilentlyContinue
    [pscustomobject]@{ Pid = $conn.OwningProcess; Name = $(if ($proc) { $proc.ProcessName } else { '?' }) }
}

Add-Type -AssemblyName System.Net.Http
$Http = [Net.Http.HttpClient]::new([Net.Http.HttpClientHandler]@{ AllowAutoRedirect = $false })
$Http.Timeout = [TimeSpan]::FromSeconds(5)

function Get-Http([string]$url) {
    try {
        $r = $Http.GetAsync($url).GetAwaiter().GetResult()
        [pscustomobject]@{ Code = [int]$r.StatusCode; Headers = $r.Headers }
    } catch { $null }
}

# A real login with the site's own credentials, plus what the database holds.
# Constant SQL only; nothing here comes from a request.
$DbCheckPhp = @'
<?php
$env = [];
foreach (file($argv[1], FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) as $line) {
    if (strpos(trim($line), '#') === 0 || strpos($line, '=') === false) continue;
    [$k, $v] = explode('=', $line, 2);
    $env[trim($k)] = trim($v, " \t\n\r\0\x0B\"'");
}
try {
    $pdo = new PDO('mysql:host=' . ($env['DB_HOST'] ?? 'localhost') . ';dbname=' . ($env['DB_NAME'] ?? '') . ';charset=utf8mb4',
        $env['DB_USER'] ?? '', $env['DB_PASS'] ?? '',
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_TIMEOUT => 3]);
} catch (Throwable $e) { fwrite(STDERR, $e->getMessage()); exit(2); }
$out = ['version' => $pdo->query('SELECT VERSION()')->fetchColumn()];
foreach ([
    'users'    => 'SELECT COUNT(*) FROM users',
    'admins'   => "SELECT COUNT(*) FROM users WHERE role = 'admin'",
    'products' => 'SELECT COUNT(*) FROM products',
    'orders'   => 'SELECT COUNT(*) FROM orders',
] as $k => $sql) {
    try { $out[$k] = (int)$pdo->query($sql)->fetchColumn(); } catch (Throwable $e) { $out[$k] = null; }
}
echo json_encode($out);
'@

function Invoke-DbCheck {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) 'lumeegy-dbcheck.php'
    Set-Content -LiteralPath $tmp -Value $DbCheckPhp -Encoding ascii
    $out = & $Settings.Php $tmp $EnvFile 2>&1
    $code = $LASTEXITCODE
    Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
    [pscustomobject]@{ Ok = ($code -eq 0); Text = ($out | Out-String).Trim() }
}

function Show-LogTail([string]$file, [int]$n = 25) {
    $path = Join-Path $Settings.ApacheLogDir $file
    if (Test-Path -LiteralPath $path) {
        Info "Last $n lines of $path`:"
        Get-Content -LiteralPath $path -Tail $n | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
    }
}

# ── Scope ────────────────────────────────────────────────────────────
function Resolve-Scope {
    if (-not $Only) { return @($Services.Keys) }
    $wanted = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ })
    foreach ($w in $wanted) {
        if (-not $Services.Contains($w)) { Fail "Unknown service '$w'." "Known services: $($Services.Keys -join ', ')" }
    }
    if (-not $NoDeps) {
        foreach ($w in @($wanted)) { $wanted += $Services[$w].Deps }
    }
    # Keep start order (db before web).
    @($Services.Keys | Where-Object { $wanted -contains $_ })
}

# ── Preflight ────────────────────────────────────────────────────────
function Invoke-Preflight([string[]]$scope) {
    Section 'Checking the environment'

    foreach ($tag in $scope) {
        $svc = Get-Service -Name $Services[$tag].Name -ErrorAction SilentlyContinue
        if (-not $svc) { Fail "$($Services[$tag].Label) service '$($Services[$tag].Name)' is not installed." 'Fix the service name in the settings block at the top of run.ps1.' }
        Ok "$($Services[$tag].Label) service '$($svc.Name)' is installed ($($svc.Status.ToString().ToLower()))"
    }

    if (-not (Test-Path -LiteralPath $EnvFile)) { Fail '.env is missing.' "Copy .env.example to .env in $Root and fill in DB_* and SITE_URL." }
    $envMap = Read-DotEnv $EnvFile
    foreach ($k in 'DB_NAME', 'DB_USER', 'SITE_URL') {
        if (-not $envMap[$k]) { Fail ".env has no $k." "Set $k in $EnvFile." }
    }
    Ok ".env: database '$($envMap.DB_NAME)' as '$($envMap.DB_USER)', ENV=$($envMap['ENV'])"

    $script:SiteUrl = $envMap.SITE_URL.TrimEnd('/')
    $sitePort = ([Uri]$script:SiteUrl).Port

    if (-not (Test-Path -LiteralPath $Settings.Php)) { Fail "PHP CLI not found at $($Settings.Php)." 'Fix the Php path in the settings block.' }
    $phpVer = (& $Settings.Php -r 'echo PHP_VERSION, extension_loaded("pdo_mysql") ? "" : " (no pdo_mysql)";')
    if ($phpVer -match 'no pdo_mysql') { Fail "PHP $phpVer" 'Enable extension=pdo_mysql in C:\Apache24\php\php.ini.' }
    Ok "PHP: $($Settings.Php) ($phpVer, pdo_mysql on)"

    if ($scope -contains 'web') {
        $httpd = Join-Path (Split-Path (Split-Path $Settings.HttpdConf)) 'bin\httpd.exe'
        $syntax = & $httpd -t 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { Fail 'Apache config has an error.' ($syntax.Trim() -replace "`r?`n", ' | ') }
        Ok 'Apache config: Syntax OK'

        $vport = Get-SiteVhostPort
        if (-not $vport) { Fail "No <VirtualHost> in httpd.conf serves $Root." 'Add the vhost from docs/security/local-setup.md section 2.' }
        if ($vport -ne $sitePort) { Fail "SITE_URL uses port $sitePort but the Apache vhost listens on $vport." "Set SITE_URL=http://localhost:$vport in .env." }
        Ok "Apache vhost on :$vport serves this folder, and SITE_URL matches"
        $script:WebPort = $vport
    }

    # Ports: a running service owns its own port, so only check stopped ones.
    $ports = @{}
    if ($scope -contains 'db')  { $ports['db'] = $Settings.DbPort }
    if ($scope -contains 'web') { $ports['web'] = $script:WebPort }
    foreach ($tag in $ports.Keys) {
        $svc = Get-Service -Name $Services[$tag].Name
        if ($svc.Status -eq 'Running') { continue }
        $owner = Get-PortOwner $ports[$tag]
        if (-not $owner) { Ok "Port $($ports[$tag]) is free for $($Services[$tag].Label)"; continue }
        if (-not $Force) {
            Fail "Port $($ports[$tag]) is held by $($owner.Name) (PID $($owner.Pid))." 'Close it, or rerun with -Force to stop that one process.'
        }
        # Only the PID holding this port, never a name match: a name match
        # could take down another project's server to free one port.
        Warn "Stopping $($owner.Name) (PID $($owner.Pid)) to free port $($ports[$tag])"
        Stop-Process -Id $owner.Pid -Force
    }
}

# ── Start + verify ───────────────────────────────────────────────────
$StartedByUs = [System.Collections.Generic.List[string]]::new()

function Start-Db {
    Section "Starting MySQL on port $($Settings.DbPort)"
    $svc = Get-Service -Name $Settings.MySqlService
    if ($svc.Status -eq 'Running') {
        Ok 'Already running, attaching to it'
    } else {
        Invoke-ServiceAction 'Start' @($Settings.MySqlService)
        $StartedByUs.Add('db')
    }

    # Ready means a real login works, not just that the port opened: MySQL
    # opens 3306 a moment before it accepts logins after a cold start.
    $deadline = (Get-Date).AddSeconds($Settings.StartTimeout)
    $check = $null
    do {
        if ((Get-Service -Name $Settings.MySqlService).Status -eq 'Stopped') {
            Fail 'MySQL stopped while starting.' 'See the Windows Event Viewer (Application log, source MySQL80).'
        }
        if (Test-Port $Settings.DbPort) {
            $check = Invoke-DbCheck
            if ($check.Ok) { break }
            # Wrong credentials or a missing database won't fix themselves by waiting.
            if ($check.Text -match '\[(1044|1045|1049)\]') { break }
        }
        Start-Sleep -Milliseconds 700
    } while ((Get-Date) -lt $deadline)

    if (-not $check -or -not $check.Ok) {
        $why = if ($check) { $check.Text } else { "nothing listening on $($Settings.DbPort)" }
        Fail "MySQL did not accept the site's login within $($Settings.StartTimeout)s: $why" 'Check DB_USER/DB_PASS/DB_NAME in .env, or run docs/local/local-test-setup.sql as root.'
    }

    $d = $check.Text | ConvertFrom-Json
    Ok "MySQL $($d.version) ready, site login works"
    if ($null -eq $d.users) {
        Warn 'The tables are missing (schema not loaded).'
        Info '  Load database/schema.sql, then database/seed-security-test.sql (see docs/security/local-setup.md).'
    } else {
        Info "Data: $($d.users) users ($($d.admins) admin), $($d.products) products, $($d.orders) orders"
        if ($d.admins -eq 0) { Warn 'No admin account: the admin panel has nobody who can log in. Re-run the seed, or promote a user.' }
    }
}

function Start-Web {
    Section "Starting Apache on port $($script:WebPort)"
    $svc = Get-Service -Name $Settings.ApacheService
    if ($svc.Status -eq 'Running') {
        Ok 'Already running, attaching to it'
    } else {
        Invoke-ServiceAction 'Start' @($Settings.ApacheService)
        $StartedByUs.Add('web')
    }

    $base = "http://localhost:$($script:WebPort)"
    $deadline = (Get-Date).AddSeconds($Settings.StartTimeout)
    $front = $null
    do {
        if ((Get-Service -Name $Settings.ApacheService).Status -eq 'Stopped') {
            Show-LogTail 'error.log'
            Fail 'Apache stopped while starting.' 'See the log lines above.'
        }
        $front = Get-Http "$base/"
        if ($front -and $front.Code -eq 200) { break }
        Start-Sleep -Milliseconds 700
    } while ((Get-Date) -lt $deadline)

    if (-not $front -or $front.Code -ne 200) {
        Show-LogTail $Settings.SiteErrorLog
        $got = if ($front) { "HTTP $($front.Code)" } else { 'no answer' }
        Fail "The storefront did not answer 200 within $($Settings.StartTimeout)s ($got)." 'See the log lines above; ENV=development in .env shows PHP errors on the page.'
    }
    Ok "Storefront ready - $base/"

    $adm = Get-Http "$base/admin/login.php"
    if ($adm -and $adm.Code -eq 200) { Ok "Admin ready - $base/admin/login.php" }
    else { Fail "Admin login page answered $(if ($adm) { $adm.Code } else { 'nothing' })." "Check $($Settings.ApacheLogDir)\$($Settings.SiteErrorLog)." }

    # Silent degradations: the site works without these, so say so explicitly.
    $cfg = Get-Http "$base/config/config.php"
    if ($cfg -and $cfg.Code -eq 403) { Ok '.htaccess rules active (config/ is blocked)' }
    else { Warn ".htaccess is not applied (config/ answered $(if ($cfg) { $cfg.Code } else { 'nothing' })). Check AllowOverride All and mod_rewrite." }
    if ($front.Headers.Contains('X-Content-Type-Options')) { Ok 'Security headers present (mod_headers on)' }
    else { Warn 'Security headers missing: enable mod_headers in httpd.conf.' }
}

function Show-Status {
    Section 'Status'
    foreach ($tag in $Services.Keys) {
        $s = Get-Service -Name $Services[$tag].Name -ErrorAction SilentlyContinue
        Info ('{0,-8} {1,-11} {2}' -f $Services[$tag].Label, $(if ($s) { $s.Name } else { '-' }), $(if ($s) { $s.Status } else { 'not installed' }))
    }
    if ((Get-Service -Name $Settings.MySqlService -ErrorAction SilentlyContinue).Status -eq 'Running' -and (Test-Path $EnvFile)) {
        $c = Invoke-DbCheck
        if ($c.Ok) { $d = $c.Text | ConvertFrom-Json; Info "Data     $($d.users) users ($($d.admins) admin), $($d.products) products, $($d.orders) orders" }
        else { Warn "Site login to MySQL fails: $($c.Text)" }
    }
}

function Install-Shim {
    New-Item -ItemType Directory -Force -Path $Settings.ShimDir | Out-Null
    $script = Join-Path $Root 'run.ps1'
    $shell = if (Get-Command pwsh -ErrorAction SilentlyContinue) { 'pwsh' } else { 'powershell' }

    # .cmd works in cmd, PowerShell and Win+R; the extensionless file is for Git Bash.
    $cmdPath = Join-Path $Settings.ShimDir "$($Settings.CommandName).cmd"
    Set-Content -LiteralPath $cmdPath -Encoding ascii -Value @(
        '@echo off',
        "$shell -NoProfile -ExecutionPolicy Bypass -File `"$script`" %*"
    )
    $shPath = Join-Path $Settings.ShimDir $Settings.CommandName
    $sh = "#!/bin/sh`nexec $shell -NoProfile -ExecutionPolicy Bypass -File `"$($script -replace '\\','/')`" `"`$@`"`n"
    [IO.File]::WriteAllText($shPath, $sh)

    $userPath = [Environment]::GetEnvironmentVariable('PATH', 'User')
    $onPath = ($userPath -split ';' | ForEach-Object { $_.TrimEnd('\') }) -contains $Settings.ShimDir.TrimEnd('\')
    if (-not $onPath) {
        [Environment]::SetEnvironmentVariable('PATH', ($userPath.TrimEnd(';') + ';' + $Settings.ShimDir), 'User')
        Ok "Added $($Settings.ShimDir) to your user PATH (open a new terminal to pick it up)"
    }
    Ok "Installed '$($Settings.CommandName)': $cmdPath"
    Info "Run '$($Settings.CommandName)' from any folder, or '$($Settings.CommandName) -Check' to test without starting anything."
}

# ── Main ─────────────────────────────────────────────────────────────
Write-Host 'LUMEEGY - PHP 8 storefront on Apache + MySQL (Windows services)'
$failed = $false
try {
    if ($Install) { Section 'Installing the global command'; Install-Shim; return }

    if ($List) {
        Section 'Services'
        Info 'db    MySQL80     port 3306   readiness: site login from .env'
        Info 'web   Apache2.4   vhost port  readiness: / and /admin/login.php answer 200   needs: db'
        Info ''
        Info 'Apache also serves other sites on :8080, so services are left running on exit.'
        return
    }

    if ($Status) { Show-Status; return }

    if ($Stop) {
        Section 'Stopping'
        Warn "Apache '$($Settings.ApacheService)' also serves your other sites on :8080."
        $names = @($Settings.ApacheService, $Settings.MySqlService) |
                 Where-Object { (Get-Service -Name $_ -ErrorAction SilentlyContinue).Status -eq 'Running' }
        if ($names) { Invoke-ServiceAction 'Stop' $names; Ok "Stopped $($names -join ', ')" } else { Ok 'Nothing was running' }
        return
    }

    $scope = Resolve-Scope
    Invoke-Preflight $scope
    if ($Check) {
        Write-Host ''
        Write-Host "All checks passed for: $($scope -join ', '). Nothing was started." -ForegroundColor Green
        return
    }

    if ($scope -contains 'db')  { Start-Db }
    if ($scope -contains 'web') { Start-Web }

    Section 'Running'
    if ($scope -contains 'web') {
        Info "Store      $($script:SiteUrl)/"
        Info "Admin      $($script:SiteUrl)/admin/login.php"
        Info "Accounts   test logins are listed at the top of database\seed-security-test.sql"
        Info "Logs       $($Settings.ApacheLogDir)\$($Settings.SiteErrorLog)"
    }
    if ($scope -contains 'db') { Info "MySQL      localhost:$($Settings.DbPort)" }
    Info ''
    Info "Services stay running. '$($Settings.CommandName) -Stop' stops them."

    if ($scope -contains 'web' -and -not $NoBrowser) {
        Start-Process "$($script:SiteUrl)/$(if ($Admin) { 'admin/login.php' })"
    }

    if ($Logs -and $scope -contains 'web') {
        Write-Host ''
        Info 'Following the site error log (Ctrl-C stops following; the site keeps running).'
        Get-Content -LiteralPath (Join-Path $Settings.ApacheLogDir $Settings.SiteErrorLog) -Tail 0 -Wait |
            ForEach-Object { Write-Host '[web] ' -ForegroundColor Cyan -NoNewline; Write-Host $_ }
    }
}
catch [System.OperationCanceledException] {
    $failed = $true
}
catch {
    $failed = $true
    Write-Host "  [fail] $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    # A half-started stack is worse than none: if a later step failed, stop
    # what this run started, and leave anything that was already running.
    if ($failed -and $StartedByUs.Count -gt 0) {
        $names = @($StartedByUs | Sort-Object -Descending | ForEach-Object { $Services[$_].Name })
        Write-Host ''
        Info "Stopping what this run started: $($names -join ', ')"
        try { Invoke-ServiceAction 'Stop' $names } catch { }
    }
    if ($Http) { $Http.Dispose() }
}
if ($failed) { exit 1 }
