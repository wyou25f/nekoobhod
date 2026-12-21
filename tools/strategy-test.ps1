param(
    [switch]$Elevated,
    [switch]$FirstRun,
    [switch]$Status
)

# NekoBход: перебор стратегий обхода по цифрам.
# Запускает движок с каждым вариантом desync и меряет нативный TLS-TTFB
# до ключевых сервисов (TCP + TLS + первый байт, без curl.exe).
# Побеждает вариант, который открывает больше сайтов с меньшей задержкой.
# Выбранная стратегия записывается в config\nekobhod.conf из шаблона.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root 'winws2.exe'
$template = Join-Path $root 'config\nekobhod.template.conf'
$conf = Join-Path $root 'config\nekobhod.conf'
$logs = Join-Path $root 'logs'
$state = Join-Path $root 'config\strategy.state'
$compatState = Join-Path $root 'config\autotune.state'
$summary = Join-Path $logs 'strategy.log'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if ($Status) {
    Write-Host ''
    Write-Host '  Текущая стратегия обхода'
    Write-Host ''
    if (Test-Path $state) {
        Get-Content -LiteralPath $state -Encoding UTF8 | ForEach-Object { '    ' + $_ }
    } elseif (Test-Path $compatState) {
        Get-Content -LiteralPath $compatState -Encoding UTF8 | ForEach-Object { '    ' + $_ }
    } else {
        Write-Host '    Ещё не перебирали: используется стратегия из config\nekobhod.conf.'
    }
    Write-Host ''
    if (Test-Path $conf) {
        Write-Host '  Реально в конфиге:'
        $lines = [IO.File]::ReadAllLines($conf, [Text.Encoding]::UTF8)
        $seen = @{}
        foreach ($l in $lines) {
            if ($l -match '^--lua-desync=') {
                if (-not $seen.ContainsKey($l)) {
                    $seen[$l] = $true
                    Write-Host ('    ' + $l)
                }
            }
        }
    }
    Write-Host ''
    exit 0
}

if (-not $isAdmin) {
    if ($FirstRun) {
        Write-Host '  Autotune needs administrator rights. Current config is kept.'
        exit 0
    }
    Write-Host '  Для перебора стратегий нужны права администратора. Подтвердите UAC...'
    $before = Get-Date
    try {
        $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Elevated' -f $PSCommandPath
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argLine -Wait
    } catch {
        Write-Host '  UAC отменён.'
        exit 5
    }
    if ((Test-Path $state) -and ((Get-Item $state).LastWriteTime -gt $before)) { exit 0 }
    exit 1
}

New-Item -ItemType Directory -Path $logs -Force | Out-Null
if (-not (Test-Path $exe)) { Write-Host "  ОШИБКА: winws2.exe не найден в $root"; exit 2 }
if (-not (Test-Path $template)) { Write-Host "  ОШИБКА: нет $template"; exit 2 }

try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

function Find-OwnEngines {
    @(Get-CimInstance Win32_Process -Filter "Name='winws2.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ExecutablePath -and $_.ExecutablePath -ieq $exe })
}

function Stop-OwnEngines {
    foreach ($p in Find-OwnEngines) {
        & taskkill.exe /PID $p.ProcessId /T /F 2>$null | Out-Null
    }
    Start-Sleep -Milliseconds 800
}

function Resolve-IPv4([string]$name) {
    try {
        foreach ($a in [Net.Dns]::GetHostAddresses($name)) {
            if ($a.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) { return $a.IPAddressToString }
        }
    } catch { }
    return $name
}

function Measure-Tls([string]$name) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $tcp = New-Object Net.Sockets.TcpClient
    $ip = Resolve-IPv4 $name
    try {
        $iar = $tcp.BeginConnect($ip, 443, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne(2500)) { return -1 }
        $tcp.EndConnect($iar)
        $tcp.NoDelay = $true
        $tcp.ReceiveTimeout = 5000
        $cb = [Net.Security.RemoteCertificateValidationCallback] { param($s, $c, $ch, $e) $true }
        $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, $cb)
        $ssl.ReadTimeout = 5000
        $ssl.AuthenticateAsClient($name)
        $req = "HEAD / HTTP/1.1`r`nHost: $name`r`nUser-Agent: NekoBhod`r`nConnection: close`r`n`r`n"
        $buf = [Text.Encoding]::ASCII.GetBytes($req)
        $ssl.Write($buf, 0, $buf.Length)
        $ssl.Flush()
        $one = New-Object byte[] 1
        $n = $ssl.Read($one, 0, 1)
        $sw.Stop()
        if ($n -le 0) { return -1 }
        return [int]$sw.ElapsedMilliseconds
    } catch {
        return -1
    } finally {
        try { $tcp.Close() } catch { }
    }
}

function Median([int[]]$values) {
    $ok = @($values | Where-Object { $_ -ge 0 } | Sort-Object)
    if ($ok.Count -eq 0) { return -1 }
    $mid = [int][math]::Floor($ok.Count / 2)
    if ($ok.Count % 2 -eq 1) { return [int]$ok[$mid] }
    return [int][math]::Round(($ok[$mid - 1] + $ok[$mid]) / 2)
}

function Measure-Tcp([string]$hostName) {
    # Чистый TCP RTT (медиана из 2 подключений к 443) — физика маршрута.
    $ip = Resolve-IPv4 $hostName
    $samples = @()
    for ($i = 0; $i -lt 2; $i++) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $c = New-Object Net.Sockets.TcpClient
        try {
            $iar = $c.BeginConnect($ip, 443, $null, $null)
            if ($iar.AsyncWaitHandle.WaitOne(2000)) {
                $c.EndConnect($iar)
                $sw.Stop()
                $samples += [int]$sw.ElapsedMilliseconds
            }
        } catch { } finally { try { $c.Close() } catch { } }
    }
    if ($samples.Count -eq 0) { return -1 }
    return (Median ([int[]]$samples))
}

function Measure-Targets {
    $ttfbMap = [ordered]@{}
    $tcpMap = [ordered]@{}
    $jitterMap = [ordered]@{}
    $fails = 0
    foreach ($t in $targets) {
        # Четыре подряд недоступных сервиса — стратегия заведомо мертва, не тратим время.
        if ($fails -ge 4) { $ttfbMap[$t.Name] = -1; $tcpMap[$t.Name] = -1; $jitterMap[$t.Name] = -1; continue }
        $warm = Measure-Tls $t.Host   # прогрев: DNS + TCP + TLS
        if ($warm -lt 0) { $warm = Measure-Tls $t.Host }
        if ($warm -lt 0) {
            $ttfbMap[$t.Name] = -1; $tcpMap[$t.Name] = -1; $jitterMap[$t.Name] = 0
            $fails++; continue
        }
        $samples = @($warm)
        for ($i = 0; $i -lt 2; $i++) {
            $v = Measure-Tls $t.Host
            if ($v -ge 0) { $samples += $v }
        }
        $med = Median ([int[]]$samples)
        $ttfbMap[$t.Name] = $med
        $tcpMap[$t.Name] = Measure-Tcp $t.Host
        $okS = @($samples | Where-Object { $_ -ge 0 } | Sort-Object)
        $jitterMap[$t.Name] = if ($okS.Count -ge 2) { [int]($okS[$okS.Count - 1] - $okS[0]) } else { 0 }
        if ($med -lt 0) { $fails++ } else { $fails = 0 }
    }
    return @{ Ttfb = $ttfbMap; Tcp = $tcpMap; Jitter = $jitterMap }
}

function Score($m) {
    $ttfb = $m.Ttfb; $tcp = $m.Tcp; $jit = $m.Jitter
    $ok = @($ttfb.Keys | Where-Object { $ttfb[$_] -ge 0 })
    if ($ok.Count -eq 0) {
        return [pscustomobject]@{ Ok = 0; Avg = 9999; TcpAvg = 9999; Jitter = 9999; Score = -99999 }
    }
    $sum = 0; $tcpSum = 0; $tcpCount = 0; $jitSum = 0
    foreach ($k in $ok) {
        $sum += $ttfb[$k]
        if ($tcp[$k] -ge 0) { $tcpSum += $tcp[$k]; $tcpCount++ }
        if ($jit[$k] -ge 0) { $jitSum += $jit[$k] }
    }
    $avg = [int][math]::Round($sum / $ok.Count)
    $tcpAvg = if ($tcpCount -gt 0) { [int][math]::Round($tcpSum / $tcpCount) } else { 999 }
    $jitAvg = [int][math]::Round($jitSum / $ok.Count)
    $overhead = [math]::Max(0, $avg - $tcpAvg)
    # Доступность важнее всего (1000 за сервис), затем средний TTFB,
    # небольшие штрафы за TLS/TTFB-надбавку сверх TCP и за разброс замеров.
    $score = ($ok.Count * 1000) - $avg - [int]($overhead * 0.25) - [int]($jitAvg * 0.5)
    return [pscustomobject]@{ Ok = $ok.Count; Avg = $avg; TcpAvg = $tcpAvg; Jitter = $jitAvg; Score = [int]$score }
}

$targets = @(
    @{ Name = 'Discord';   Host = 'discord.com' },
    @{ Name = 'YouTube';   Host = 'www.youtube.com' },
    @{ Name = 'Modrinth';  Host = 'modrinth.com' },
    @{ Name = 'X';         Host = 'x.com' },
    @{ Name = 'Twitch';    Host = 'www.twitch.tv' },
    @{ Name = 'GitHub';    Host = 'github.com' },
    @{ Name = 'Steam';     Host = 'store.steampowered.com' },
    @{ Name = 'Reddit';    Host = 'www.reddit.com' },
    @{ Name = 'Cloudflare'; Host = 'www.cloudflare.com' },
    @{ Name = 'Google';    Host = 'www.google.com' },
    @{ Name = 'Wikipedia'; Host = 'www.wikipedia.org' }
)
$targetCount = $targets.Count
$minOk = [int][math]::Max(4, [math]::Ceiling($targetCount / 2))
$fakeGoog2 = '--lua-desync=fake:blob=fake_default_tls:tcp_md5:repeats=2:tls_mod=rnd,dupsid,sni=www.google.com'
$fakeGoog6 = '--lua-desync=fake:blob=fake_default_tls:tcp_md5:repeats=6:tls_mod=rnd,dupsid,sni=www.google.com'
$fakeTtl = '--lua-desync=fake:blob=fake_default_tls:tcp_md5:repeats=6:ip_autottl=-2,3-20:ip6_autottl=-2,3-20'
$fake = '--lua-desync=fake:blob=fake_default_tls:tcp_md5:repeats=6'

$candidates = @(
    @{ Name = 'Текущая: fake google-sni и multidisorder'; Lines = @($fakeGoog2, '--lua-desync=multidisorder:pos=1,midsld') },
    @{ Name = 'fake google-sni r6 и multidisorder'; Lines = @($fakeGoog6, '--lua-desync=multidisorder:pos=1,midsld') },
    @{ Name = 'fake google-sni и multisplit'; Lines = @($fakeGoog2, '--lua-desync=multisplit:pos=1') },
    @{ Name = 'fake без sni и multidisorder'; Lines = @($fake, '--lua-desync=multidisorder:pos=1,midsld') },
    @{ Name = 'fake autottl и fakedsplit'; Lines = @($fakeTtl, '--lua-desync=fakedsplit:ip_autottl=-2,3-20:ip6_autottl=-2,3-20:tcp_md5') },
    @{ Name = 'Только multidisorder 1,midsld'; Lines = @('--lua-desync=multidisorder:pos=1,midsld') },
    @{ Name = 'Только multisplit 1'; Lines = @('--lua-desync=multisplit:pos=1') }
)

$probeHead = @(
    '--comment=NekoBhod strategy probe',
    '--wf-tcp-out=443',
    '--lua-init=@lua/zapret-lib.lua',
    '--lua-init=@lua/zapret-antidpi.lua',
    '--lua-init="fake_default_tls = tls_mod(fake_default_tls,''rnd,rndsni'')"',
    '--blob=zero4:0x00000000',
    '--template=i',
    '--ipset-exclude=lists/ipset-exclude.txt',
    '--new',
    '--template=h',
    '--hostlist-exclude=lists/hostlist-exclude.txt',
    '--import=i',
    '--new',
    '--filter-tcp=443 --filter-l7=tls',
    '--import=h',
    '--out-range=-d10',
    '--payload=tls_client_hello'
)

$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
$report = New-Object System.Collections.Generic.List[string]
$report.Add("NekoBход strategy test $stamp")
$probeConf = Join-Path $logs 'strategy-probe.conf'
$probeOut = Join-Path $logs 'strategy-probe.out.log'
$probeErr = Join-Path $logs 'strategy-probe.err.log'

Write-Host ''
Write-Host '  Перебор стратегий по цифрам'
Write-Host ('  Меряю TCP RTT + нативный TLS + первый байт до {0} сервисов.' -f $targetCount)
Write-Host ''

Stop-OwnEngines
Write-Host '  Прямое соединение без обхода (для сравнения):'
$direct = Measure-Targets
$directScore = Score $direct
foreach ($k in $direct.Ttfb.Keys) {
    $v = if ($direct.Ttfb[$k] -ge 0) { "$($direct.Ttfb[$k]) мс" } else { 'нет' }
    $tv = if ($direct.Tcp[$k] -ge 0) { "TCP $($direct.Tcp[$k]) мс" } else { 'TCP нет' }
    Write-Host ('    {0,-10} {1,-8} {2}' -f $k, $v, $tv)
}
$report.Add(('direct: ok={0}/{1} avg={2} tcp={3} jitter={4}' -f $directScore.Ok, $targetCount, $directScore.Avg, $directScore.TcpAvg, $directScore.Jitter))

$best = $null
$bestScore = $null
$baseline = $null
$baselineScore = $null
$index = 0

foreach ($c in $candidates) {
    $index++
    Stop-OwnEngines
    Write-Host ''
    Write-Host ('  [{0}/{1}] {2}' -f $index, $candidates.Count, $c.Name)

    [IO.File]::WriteAllLines($probeConf, (@($probeHead) + @($c.Lines)), (New-Object Text.UTF8Encoding($false)))
    Remove-Item $probeOut, $probeErr -Force -ErrorAction SilentlyContinue

    $proc = $null
    $started = $false
    try {
        $proc = Start-Process -FilePath $exe -ArgumentList '@logs/strategy-probe.conf' -WorkingDirectory $root `
            -WindowStyle Hidden -PassThru -RedirectStandardOutput $probeOut -RedirectStandardError $probeErr
        for ($i = 0; $i -lt 24; $i++) {
            Start-Sleep -Milliseconds 250
            if ($proc.HasExited) { break }
            if ((Test-Path $probeOut) -and (Select-String -LiteralPath $probeOut -Pattern 'capture is started' -Quiet -ErrorAction SilentlyContinue)) {
                $started = $true
                break
            }
        }
        if (-not $proc.HasExited) { $started = $true }
    } catch {
        Write-Host '    движок не запустился'
        $report.Add(('candidate {0}: engine error' -f $c.Name))
        continue
    }

    if (-not $started) {
        Write-Host '    движок не начал перехват'
        $report.Add(('candidate {0}: start failed' -f $c.Name))
        if (Test-Path $probeErr) {
            $errText = (Get-Content -LiteralPath $probeErr -Raw -ErrorAction SilentlyContinue) -replace "`r?`n", ' '
            if ($errText) { $report.Add('  stderr: ' + $errText) }
        }
        Stop-OwnEngines
        continue
    }

    $m = Measure-Targets
    $s = Score $m
    foreach ($k in $m.Ttfb.Keys) {
        $v = if ($m.Ttfb[$k] -ge 0) { "$($m.Ttfb[$k]) мс" } else { 'нет' }
        $tv = if ($m.Tcp[$k] -ge 0) { "TCP $($m.Tcp[$k]) мс" } else { 'TCP нет' }
        Write-Host ('      {0,-10} {1,-8} {2,-12} разброс {3} мс' -f $k, $v, $tv, $m.Jitter[$k])
    }
    Write-Host ('      итог: {0}/{1} сервисов, средний TTFB {2} мс, TCP {3} мс, разброс {4} мс, счёт {5}' -f $s.Ok, $targetCount, $s.Avg, $s.TcpAvg, $s.Jitter, $s.Score)
    $report.Add(('candidate {0}: ok={1}/{2} avg={3} tcp={4} jitter={5} score={6} :: {7}' -f $c.Name, $s.Ok, $targetCount, $s.Avg, $s.TcpAvg, $s.Jitter, $s.Score, (($c.Lines) -join ' ')))

    Stop-OwnEngines
    if ($index -eq 1) {
        $baseline = $c
        $baselineScore = $s
    }
    if ($null -eq $bestScore -or $s.Score -gt $bestScore.Score) {
        $best = $c
        $bestScore = $s
    }
}

# Один случайный всплеск задержки не должен менять стратегию: если базовая
# открывает столько же сервисов и лучший вариант выигрывает меньше 2%,
# оставляем базовую (меньше лишних перезапусков и непредсказуемости).
$keptBaseline = $false
if ($baseline -and $best -and $best.Name -ne $baseline.Name -and $baselineScore) {
    if ($baselineScore.Ok -ge $bestScore.Ok -and $bestScore.Score -le ($baselineScore.Score * 1.02)) {
        $best = $baseline
        $bestScore = $baselineScore
        $keptBaseline = $true
    }
}

Stop-OwnEngines
Remove-Item $probeConf, $probeOut, $probeErr -Force -ErrorAction SilentlyContinue

Write-Host ''
if ($null -eq $best -or $bestScore.Ok -lt $minOk) {
    Write-Host ('  Ни одна стратегия не открыла хотя бы {0} сервисов.' -f $minOk)
    Write-Host '  Конфиг не изменён. Проверьте [P] и журнал logs\strategy.log.'
    $report.Add('RESULT: no working strategy; config unchanged')
    [IO.File]::WriteAllLines($summary, $report, (New-Object Text.UTF8Encoding($true)))
    exit 1
}

$tpl = [IO.File]::ReadAllText($template)
$tpl = $tpl -replace "`r?`n", "`r`n"
$newConf = $tpl.Replace('@TLS_STRATEGY@', (($best.Lines) -join "`r`n"))

if (Test-Path $conf) { Copy-Item -LiteralPath $conf -Destination "$conf.bak" -Force }
[IO.File]::WriteAllText($conf, $newConf, (New-Object Text.UTF8Encoding($false)))

$stateLines = @(
    ('date=' + $stamp),
    ('candidate=' + $best.Name),
    ('services=' + $bestScore.Ok + '/' + $targetCount),
    ('avg_ttfb=' + $bestScore.Avg),
    ('avg_tcp=' + $bestScore.TcpAvg),
    ('jitter=' + $bestScore.Jitter),
    ('score=' + $bestScore.Score),
    ('direct_avg=' + $directScore.Avg),
    'strategy='
) + $best.Lines
[IO.File]::WriteAllLines($state, $stateLines, (New-Object Text.UTF8Encoding($false)))

$compatLines = @(
    ('date=' + $stamp),
    ('candidate=' + $best.Name),
    ('score=' + $bestScore.Score),
    'strategy:'
) + $best.Lines
[IO.File]::WriteAllLines($compatState, $compatLines, (New-Object Text.UTF8Encoding($false)))

$report.Add(('RESULT: {0}; ok={1}/{2} avg={3} ms tcp={4} ms jitter={5} ms score={6}; config written{7}' -f $best.Name, $bestScore.Ok, $targetCount, $bestScore.Avg, $bestScore.TcpAvg, $bestScore.Jitter, $bestScore.Score, $(if ($keptBaseline) { ' (baseline kept within 2%)' } else { '' })))
[IO.File]::WriteAllLines($summary, $report, (New-Object Text.UTF8Encoding($true)))

Write-Host ('  Выбрано: {0}' -f $best.Name)
Write-Host ('  Открывается {0}/{1} сервисов, средний TTFB {2} мс, TCP {3} мс (напрямую TTFB {4} мс).' -f $bestScore.Ok, $targetCount, $bestScore.Avg, $bestScore.TcpAvg, $directScore.Avg)
Write-Host '  Конфиг обновлён: config\nekobhod.conf'
Write-Host '  Журнал: logs\strategy.log'
exit 0
