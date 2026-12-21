param([switch]$Elevated)

# NekoBход autotune: tests DPI bypass strategies against Discord/X/Cloudflare/YouTube,
# picks the first one that actually connects, and writes config\nekobhod.conf.
# ASCII output only; Russian wording is printed by nekobhod.bat.
# Note: tcp_seq=-10000 is intentionally not used in candidates: on Rostelecom it
# helps Google/YouTube but breaks Cloudflare-fronted services (Discord, X, etc.).

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root 'winws2.exe'
$curl = Join-Path $env:SystemRoot 'System32\curl.exe'
$logs = Join-Path $root 'logs'
$template = Join-Path $root 'config\nekobhod.template.conf'
$conf = Join-Path $root 'config\nekobhod.conf'
$state = Join-Path $root 'config\autotune.state'
$summary = Join-Path $logs 'autotune.log'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host '  Autotune needs administrator rights. Confirm the UAC prompt...'
    $before = Get-Date
    try {
        $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Elevated' -f $PSCommandPath
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argLine -Wait
    } catch {
        Write-Host '  UAC was cancelled.'
        exit 5
    }
    if ((Test-Path $state) -and ((Get-Item $state).LastWriteTime -gt $before)) { exit 0 }
    exit 1
}

New-Item -ItemType Directory -Path $logs -Force | Out-Null
if (-not (Test-Path $exe)) { Write-Host "  ERROR: winws2.exe not found in $root"; exit 2 }
if (-not (Test-Path $template)) { Write-Host "  ERROR: $template not found"; exit 2 }
if (-not (Test-Path $curl)) { Write-Host '  ERROR: curl.exe not found'; exit 2 }

function Find-OwnEngines {
    @(Get-CimInstance Win32_Process -Filter "Name='winws2.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ExecutablePath -and $_.ExecutablePath -ieq $exe })
}

$foreign = @(Get-CimInstance Win32_Process -Filter "Name='winws2.exe'" -ErrorAction SilentlyContinue |
    Where-Object { -not $_.ExecutablePath -or $_.ExecutablePath -ine $exe })
if ($foreign.Count -gt 0) {
    Write-Host '  Another winws2.exe is running outside this folder. Close it and retry.'
    $foreign | ForEach-Object { Write-Host ("  PID {0}: {1}" -f $_.ProcessId, $_.ExecutablePath) }
    exit 3
}

function Stop-OwnEngines {
    foreach ($p in Find-OwnEngines) {
        & taskkill.exe /PID $p.ProcessId /T /F 2>$null | Out-Null
    }
    Start-Sleep -Milliseconds 700
}

function Test-Url([string]$url) {
    $code = & $curl -4 --ssl-no-revoke --noproxy '*' -s -o NUL -w '%{http_code}' --connect-timeout 4 --max-time 7 $url 2>$null
    if ($code -match '^[1-5][0-9][0-9]$') { return [string]$code }
    return '000'
}

function Format-Code([string]$code) {
    if ($code -eq '000') { return 'FAIL' }
    return "OK $code"
}

$provider = 'unknown'
try {
    $org = (& $curl --ssl-no-revoke --noproxy '*' -s --max-time 6 'https://ipinfo.io/org' 2>$null) -join ''
    if ($org -and $org.Trim()) { $provider = $org.Trim() }
} catch { }

$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
$report = New-Object System.Collections.Generic.List[string]
$report.Add("NekoBход autotune $stamp")
$report.Add("Provider: $provider")

Write-Host ''
Write-Host "  Provider: $provider"
Write-Host '  Direct access before tuning (engine stopped):'
Stop-OwnEngines
$direct = [ordered]@{}
foreach ($t in @(
    @{ n = 'Discord'; u = 'https://discord.com/api/v10/gateway' },
    @{ n = 'X/Twitter'; u = 'https://x.com' },
    @{ n = 'Cloudflare'; u = 'https://www.cloudflare.com/' },
    @{ n = 'YouTube'; u = 'https://www.youtube.com/generate_204' })) {
    $direct[$t.n] = Test-Url $t.u
    Write-Host ("    {0,-10} {1}" -f $t.n, (Format-Code $direct[$t.n]))
    $report.Add(("direct {0}: {1}" -f $t.n, (Format-Code $direct[$t.n])))
}

$fake = '--lua-desync=fake:blob=fake_default_tls:tcp_md5:repeats=6'
$fakeGoog = '--lua-desync=fake:blob=fake_default_tls:tcp_md5:repeats=2:tls_mod=rnd,dupsid,sni=www.google.com'
$fakeGoog6 = '--lua-desync=fake:blob=fake_default_tls:tcp_md5:repeats=6:tls_mod=rnd,dupsid,sni=www.google.com'
$fakeTtl = '--lua-desync=fake:blob=fake_default_tls:tcp_md5:repeats=6:ip_autottl=-2,3-20:ip6_autottl=-2,3-20'

$candidates = @(
    @{ Name = 'fake google-sni + multidisorder 1,midsld'; Lines = @($fakeGoog, '--lua-desync=multidisorder:pos=1,midsld') },
    @{ Name = 'fake google-sni r6 + multidisorder 1,midsld'; Lines = @($fakeGoog6, '--lua-desync=multidisorder:pos=1,midsld') },
    @{ Name = 'fake google-sni + multisplit 1'; Lines = @($fakeGoog, '--lua-desync=multisplit:pos=1') },
    @{ Name = 'fake google-sni r6 + multisplit 1'; Lines = @($fakeGoog6, '--lua-desync=multisplit:pos=1') },
    @{ Name = 'fake + multidisorder 1,midsld'; Lines = @($fake, '--lua-desync=multidisorder:pos=1,midsld') },
    @{ Name = 'fake autottl + multidisorder 1,midsld'; Lines = @($fakeTtl, '--lua-desync=multidisorder:pos=1,midsld') },
    @{ Name = 'fake autottl + fakedsplit'; Lines = @($fakeTtl, '--lua-desync=fakedsplit:ip_autottl=-2,3-20:ip6_autottl=-2,3-20:tcp_md5') },
    @{ Name = 'multidisorder 1,midsld only'; Lines = @('--lua-desync=multidisorder:pos=1,midsld') },
    @{ Name = 'multisplit 1 only'; Lines = @('--lua-desync=multisplit:pos=1') }
)

$head = @(
    '--comment=autotune probe',
    '--wf-tcp-out=443',
    '--lua-init=@lua/zapret-lib.lua',
    '--lua-init=@lua/zapret-antidpi.lua',
    '--lua-init="fake_default_tls = tls_mod(fake_default_tls,''rnd,rndsni'')"',
    '--filter-tcp=443 --filter-l7=tls',
    '--out-range=-d10',
    '--payload=tls_client_hello'
)

$probeConf = Join-Path $logs 'autotune-probe.conf'
$best = $null
$bestScore = -1000

Write-Host ''
Write-Host '  Testing strategies (about 1-3 minutes)...'
foreach ($c in $candidates) {
    Stop-OwnEngines
    $lines = @($head) + @($c.Lines)
    [IO.File]::WriteAllLines($probeConf, $lines, (New-Object Text.UTF8Encoding($false)))
    $outLog = Join-Path $logs 'autotune-probe.out.log'
    $errLog = Join-Path $logs 'autotune-probe.err.log'
    Remove-Item $outLog, $errLog -Force -ErrorAction SilentlyContinue

    $proc = $null
    $started = $false
    try {
        $proc = Start-Process -FilePath $exe -ArgumentList '@logs/autotune-probe.conf' -WorkingDirectory $root `
            -WindowStyle Hidden -PassThru -RedirectStandardOutput $outLog -RedirectStandardError $errLog
        for ($i = 0; $i -lt 24; $i++) {
            Start-Sleep -Milliseconds 250
            if ($proc.HasExited) { break }
            if ((Test-Path $outLog) -and (Select-String -LiteralPath $outLog -Pattern 'capture is started' -Quiet -ErrorAction SilentlyContinue)) { $started = $true; break }
        }
        if (-not $proc.HasExited) { $started = $true }
    } catch {
        Write-Host ("    {0,-48} ENGINE ERROR" -f $c.Name)
        $report.Add(("candidate {0}: engine error {1}" -f $c.Name, $_.Exception.Message))
        continue
    }

    if (-not $started) {
        Write-Host ("    {0,-48} START FAILED" -f $c.Name)
        $report.Add(("candidate {0}: start failed" -f $c.Name))
        if (Test-Path $errLog) { $report.Add(('  stderr: ' + ((Get-Content -LiteralPath $errLog -Raw -ErrorAction SilentlyContinue) -replace "`r?`n", ' '))) }
        Stop-OwnEngines
        continue
    }

    $d = Test-Url 'https://discord.com/api/v10/gateway'
    $x = Test-Url 'https://x.com'
    $cf = Test-Url 'https://www.cloudflare.com/'
    $y = Test-Url 'https://www.youtube.com/generate_204'
    $score = 0
    if ($d -ne '000') { $score += 10 }
    if ($x -ne '000') { $score += 10 }
    if ($cf -ne '000') { $score += 10 }
    if ($y -eq '000') { $score -= 5 } else { $score += 10 }
    Write-Host ("    {0,-48} Discord {1,-8} X {2,-8} Cloudflare {3,-8} YouTube {4}" -f $c.Name, (Format-Code $d), (Format-Code $x), (Format-Code $cf), (Format-Code $y))
    $report.Add(("candidate {0}: Discord={1} X={2} Cloudflare={3} YouTube={4} score={5}" -f $c.Name, (Format-Code $d), (Format-Code $x), (Format-Code $cf), (Format-Code $y), $score))

    Stop-OwnEngines
    if ($score -gt $bestScore) { $bestScore = $score; $best = $c }
    if ($score -ge 40 -and $y -ne '000') { break }
}

Stop-OwnEngines
Remove-Item $probeConf, (Join-Path $logs 'autotune-probe.out.log'), (Join-Path $logs 'autotune-probe.err.log') -Force -ErrorAction SilentlyContinue

Write-Host ''
if ($null -eq $best -or $bestScore -lt 10) {
    Write-Host '  No strategy made Discord/X reachable. Config left unchanged.'
    $report.Add('RESULT: no working strategy; config unchanged')
    [IO.File]::WriteAllLines($summary, $report, (New-Object Text.UTF8Encoding($false)))
    exit 1
}

if (-not (Test-Path $template)) { Write-Host "  ERROR: template missing"; exit 2 }
$tpl = Get-Content -LiteralPath $template -Raw -Encoding UTF8
$newConf = ($tpl -replace "`r?`n", "`r`n").Replace('@TLS_STRATEGY@', ($best.Lines -join "`r`n"))
if (Test-Path $conf) { Copy-Item -LiteralPath $conf -Destination "$conf.bak" -Force }
[IO.File]::WriteAllText($conf, $newConf, (New-Object Text.UTF8Encoding($false)))

$stateLines = @(
    "provider=$provider",
    "candidate=$($best.Name)",
    "score=$bestScore",
    "date=$stamp",
    'strategy:'
) + $best.Lines
[IO.File]::WriteAllLines($state, $stateLines, (New-Object Text.UTF8Encoding($false)))
$report.Add(("RESULT: {0} (score {1}); config written" -f $best.Name, $bestScore))
[IO.File]::WriteAllLines($summary, $report, (New-Object Text.UTF8Encoding($false)))

Write-Host ("  Selected: {0} (score {1})." -f $best.Name, $bestScore)
Write-Host '  Config updated: config\nekobhod.conf'
exit 0
