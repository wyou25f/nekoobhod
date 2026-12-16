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

function Measure-Tls([string]$name) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $tcp = New-Object Net.Sockets.TcpClient
    try {
        $iar = $tcp.BeginConnect($name, 443, $null, $null)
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

function Measure-Targets {
    $result = [ordered]@{}
    $fails = 0
    foreach ($t in $targets) {
        # Три подряд недоступных сервиса — стратегия заведомо мертва, не тратим время.
        if ($fails -ge 3) { $result[$t.Name] = -1; continue }
        $warm = Measure-Tls $t.Host   # прогрев: DNS + TCP + TLS
        if ($warm -lt 0) { $result[$t.Name] = -1; $fails++; continue }
        $samples = @($warm)
        for ($i = 0; $i -lt 2; $i++) { $samples += (Measure-Tls $t.Host) }
        $result[$t.Name] = Median $samples
        if ($result[$t.Name] -lt 0) { $fails++ } else { $fails = 0 }
    }
    return $result
}

function Score([System.Collections.Specialized.OrderedDictionary]$m) {
    $ok = @($m.Keys | Where-Object { $m[$_] -ge 0 })
    $sum = 0
    foreach ($k in $ok) { $sum += $m[$k] }
    $avg = if ($ok.Count -gt 0) { [int][math]::Round($sum / $ok.Count) } else { 9999 }
    return [pscustomobject]@{ Ok = $ok.Count; Avg = $avg; Score = ($ok.Count * 1000 - $avg) }
}

$targets = @(
    @{ Name = 'Discord';   Host = 'discord.com' },
    @{ Name = 'YouTube';   Host = 'www.youtube.com' },
    @{ Name = 'Modrinth';  Host = 'modrinth.com' },
    @{ Name = 'X';         Host = 'x.com' },
    @{ Name = 'Twitch';    Host = 'www.twitch.tv' },
    @{ Name = 'GitHub';    Host = 'github.com' },
    @{ Name = 'Steam';     Host = 'store.steampowered.com' }
)
$fakeSeq = '--lua-desync=fake:blob=fake_default_tls:tcp_md5:tcp_seq=-10000:repeats=2:tls_mod=rnd,dupsid,sni=www.google.com'
$fakePlain = '--lua-desync=fake:blob=fake_default_tls:repeats=2:tls_mod=rnd,dupsid,sni=www.google.com'
$fakeAuto1 = '--lua-desync=fake:blob=zero4:tcp_seq=-10000:tcp_ack=-66000:repeats=11'
$fakeAuto2 = '--lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_seq=-10000:tcp_ack=-66000:repeats=11'
$fakeTtl = '--lua-desync=fake:blob=fake_default_tls:tcp_md5:repeats=6:ip_autottl=-2,3-20:ip6_autottl=-2,3-20'

$candidates = @(
    @{ Name = 'Текущая: fake+seq и multidisorder'; Lines = @($fakeSeq, '--lua-desync=multidisorder:pos=1,midsld') },
    @{ Name = 'FAKE TLS AUTO: zero4 + 11 повторов'; Lines = @($fakeAuto1, $fakeAuto2, '--lua-desync=multidisorder:pos=1,midsld') },
    @{ Name = 'fake+seq и multidisorder midsld'; Lines = @('--lua-desync=fake:blob=fake_default_tls:tcp_md5:tcp_seq=-10000:repeats=2:tls_mod=rnd,dupsid,sni=www.google.com', '--lua-desync=multidisorder:pos=midsld') },
    @{ Name = 'fake без seq и multidisorder'; Lines = @($fakePlain, '--lua-desync=multidisorder:pos=1,midsld') },
    @{ Name = 'fake autottl и fakedsplit'; Lines = @($fakeTtl, '--lua-desync=fakedsplit:ip_autottl=-2,3-20:ip6_autottl=-2,3-20:tcp_md5') },
    @{ Name = 'Только multidisorder 1,midsld'; Lines = @('--lua-desync=multidisorder:pos=1,midsld') }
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
Write-Host '  Меряю нативный TCP + TLS + первый байт до 7 сервисов.'
Write-Host ''

Stop-OwnEngines
Write-Host '  Прямое соединение без обхода (для сравнения):'
$direct = Measure-Targets
$directScore = Score $direct
foreach ($k in $direct.Keys) {
    $v = if ($direct[$k] -ge 0) { "$($direct[$k]) мс" } else { 'нет' }
    Write-Host ('    {0,-10} {1}' -f $k, $v)
}
$report.Add(('direct: ok={0} avg={1}' -f $directScore.Ok, $directScore.Avg))

$best = $null
$bestScore = $null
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
    foreach ($k in $m.Keys) {
        $v = if ($m[$k] -ge 0) { "$($m[$k]) мс" } else { 'нет' }
        Write-Host ('      {0,-10} {1}' -f $k, $v)
    }
    Write-Host ('      итог: {0}/7 сервисов, средний TTFB {1} мс' -f $s.Ok, $s.Avg)
    $report.Add(('candidate {0}: ok={1} avg={2} score={3} :: {4}' -f $c.Name, $s.Ok, $s.Avg, $s.Score, (($c.Lines) -join ' ')))

    Stop-OwnEngines
    if ($null -eq $bestScore -or $s.Score -gt $bestScore.Score) {
        $best = $c
        $bestScore = $s
    }
}

Stop-OwnEngines
Remove-Item $probeConf, $probeOut, $probeErr -Force -ErrorAction SilentlyContinue

Write-Host ''
if ($null -eq $best -or $bestScore.Ok -lt 4) {
    Write-Host '  Ни одна стратегия не открыла хотя бы 4 сервиса.'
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
    ('services=' + $bestScore.Ok + '/7'),
    ('avg_ttfb=' + $bestScore.Avg),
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

$report.Add(('RESULT: {0}; ok={1}/7 avg={2} ms; config written' -f $best.Name, $bestScore.Ok, $bestScore.Avg))
[IO.File]::WriteAllLines($summary, $report, (New-Object Text.UTF8Encoding($true)))

Write-Host ('  Выбрано: {0}' -f $best.Name)
Write-Host ('  Открывается {0}/7 сервисов, средний TTFB {1} мс (напрямую было {2} мс).' -f $bestScore.Ok, $bestScore.Avg, $directScore.Avg)
Write-Host '  Конфиг обновлён: config\nekobhod.conf'
Write-Host '  Журнал: logs\strategy.log'
exit 0
