param([switch]$Elevated)

# NekoBход speedtest.
#
# A DPI bypass cannot make light travel faster: a fresh HTTPS connection needs
# at least one RTT for TCP, one for TLS and one for the HTTP answer. What it can
# do is avoid extra stalls caused by the fake/split strategy. So this tool
# measures two things per candidate:
#   * handshake - DNS + TCP + TLS on a fresh connection (detects DPI stalls)
#   * warm      - time to first byte on an already open connection, which is
#                 what a browser feels when it loads a page or an API call
# and keeps the candidate with the lowest handshake time.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root 'winws2.exe'
$curl = Join-Path $env:SystemRoot 'System32\curl.exe'
$logs = Join-Path $root 'logs'
$conf = Join-Path $root 'config\nekobhod.conf'
$bak = Join-Path $root 'config\nekobhod.conf.bak'
$state = Join-Path $root 'config\speedtest.state'
$reportPath = Join-Path $logs 'speedtest.log'
$probeConf = Join-Path $logs 'speedtest.conf'
$probeOut = Join-Path $logs 'speedtest.out.log'
$probeErr = Join-Path $logs 'speedtest.err.log'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host '  Speedtest needs administrator rights. Confirm the UAC prompt...'
    try {
        $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Elevated' -f $PSCommandPath
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argLine -Wait
    } catch {
        Write-Host '  UAC was cancelled.'
        exit 5
    }
    if (Test-Path $reportPath) { Get-Content -LiteralPath $reportPath -Tail 30 }
    exit 0
}

New-Item -ItemType Directory -Path $logs -Force | Out-Null
if (-not (Test-Path $exe)) { Write-Host "  ERROR: winws2.exe not found in $root"; exit 2 }
if (-not (Test-Path $conf)) { Write-Host "  ERROR: $conf not found"; exit 2 }
if (-not (Test-Path $curl)) { Write-Host '  ERROR: curl.exe not found'; exit 2 }

function Get-OwnPidList {
    $ids = New-Object System.Collections.Generic.List[int]
    $pidFile = Join-Path $root 'nekobhod.winpid'
    if (Test-Path $pidFile) {
        $raw = (Get-Content -LiteralPath $pidFile -First 1 -ErrorAction SilentlyContinue)
        if ($raw) { $raw = $raw.Trim() }
        if ($raw -match '^\d+$') {
            $p = Get-Process -Id ([int]$raw) -ErrorAction SilentlyContinue
            if ($p -and $p.ProcessName -ieq 'winws2') { $ids.Add([int]$raw) }
        }
    }
    foreach ($p in (Get-CimInstance Win32_Process -Filter "Name='winws2.exe'" -ErrorAction SilentlyContinue)) {
        if ($p.ExecutablePath -and $p.ExecutablePath -ieq $exe -and -not $ids.Contains([int]$p.ProcessId)) {
            $ids.Add([int]$p.ProcessId)
        }
    }
    return $ids
}
function Stop-OwnEngines {
    foreach ($id in Get-OwnPidList) { & taskkill.exe /PID $id /T /F 2>$null | Out-Null }
    Start-Sleep -Milliseconds 700
}

# Anything named winws2.exe that is not ours must be closed by the user.
$ownIds = @(Get-OwnPidList)
$foreign = @()
foreach ($p in (Get-CimInstance Win32_Process -Filter "Name='winws2.exe'" -ErrorAction SilentlyContinue)) {
    if ($ownIds -contains [int]$p.ProcessId) { continue }
    if (-not $p.ExecutablePath -or $p.ExecutablePath -ine $exe) { $foreign += $p.ProcessId }
}
if ($foreign.Count -gt 0 -and (Test-Path (Join-Path $root 'nekobhod.winpid'))) {
    # A live pid file means the engine was started from this folder; do not
    # mistake it for a foreign one just because the path is unreadable.
    $raw = (Get-Content -LiteralPath (Join-Path $root 'nekobhod.winpid') -First 1 -ErrorAction SilentlyContinue)
    if ($raw) { $raw = $raw.Trim() }
    if ($raw -match '^\d+$' -and (Get-Process -Id ([int]$raw) -ErrorAction SilentlyContinue)) {
        $foreign = @($foreign | Where-Object { $_ -ne [int]$raw })
    }
}
if ($foreign.Count -gt 0) {
    Write-Host '  Another winws2.exe is running outside this folder. Close it and retry.'
    foreach ($id in $foreign) { Write-Host "  PID $id" }
    exit 3
}
Stop-OwnEngines

function To-Ms([string]$s) {
    $d = 0.0
    [void][double]::TryParse($s, [Globalization.NumberStyles]::Float,
        [Globalization.CultureInfo]::InvariantCulture, [ref]$d)
    return [int]($d * 1000)
}

function Measure-Cold([string]$url) {
    $raw = & $curl -4 --ssl-no-revoke --noproxy '*' -s -o NUL `
        -w '%{http_code} %{time_namelookup} %{time_connect} %{time_appconnect} %{time_starttransfer} %{time_total}' `
        --connect-timeout 5 --max-time 10 $url 2>$null
    $p = ("$raw".Trim() -split '\s+')
    if ($p.Count -lt 6 -or $p[0] -notmatch '^[1-5][0-9][0-9]$') {
        return @{ ok = $false; app = 0; ttfb = 0; total = 0 }
    }
    return @{
        ok    = $true
        app   = (To-Ms $p[3])   # time_appconnect: DNS + TCP + TLS
        ttfb  = (To-Ms $p[4])
        total = (To-Ms $p[5])
    }
}

function Measure-Warm([string]$url) {
    # Two transfers in one process: curl reuses the connection for the second.
    # PowerShell joins curl's stdout lines with spaces, so use a marker that is
    # also safe when everything ends up on one line.
    $raw = & $curl -4 --ssl-no-revoke --noproxy '*' -s -o NUL -o NUL `
        -w 'W %{http_code} %{time_starttransfer} %{time_total}@@' `
        --connect-timeout 5 --max-time 10 $url $url 2>$null
    $chunks = @(("$raw" -split '@@') | Where-Object { $_.Trim() })
    if ($chunks.Count -lt 2) { return @{ ok = $false; ttfb = 0 } }
    $p = ($chunks[$chunks.Count - 1].Trim() -split '\s+')
    if ($p.Count -lt 4 -or $p[1] -notmatch '^[1-5][0-9][0-9]$') {
        return @{ ok = $false; ttfb = 0 }
    }
    return @{ ok = $true; ttfb = (To-Ms $p[2]) }
}

$urls = @(
    @{ n = 'YouTube';   u = 'https://www.youtube.com/generate_204' },
    @{ n = 'Twitch';    u = 'https://www.twitch.tv' },
    @{ n = 'Discord';   u = 'https://discord.com/api/v10/gateway' },
    @{ n = 'X';         u = 'https://x.com' },
    @{ n = 'GitHub';    u = 'https://github.com' },
    @{ n = 'Steam';     u = 'https://store.steampowered.com' },
    @{ n = 'Modrinth';  u = 'https://modrinth.com' },
    @{ n = 'CurseForge'; u = 'https://www.curseforge.com' },
    @{ n = 'Wikipedia'; u = 'https://www.wikipedia.org' },
    @{ n = 'Reddit';    u = 'https://www.reddit.com' },
    @{ n = 'Google';    u = 'https://www.google.com/generate_204' },
    @{ n = 'Cloudflare'; u = 'https://1.1.1.1/cdn-cgi/trace' }
)

function Replace-Repeats([string]$text, [int]$n) {
    # Меняем повторы только у TLS-стратегии с google-sni (общие блоки и YouTube),
    # не трогая MTProto, QUIC и STUN.
    [regex]::Replace($text, '(fake:blob=fake_default_tls:tcp_md5:repeats=)\d+(:tls_mod=rnd,dupsid,sni=www\.google\.com)', ('${1}' + $n + '${2}'))
}

function Replace-Split([string]$text, [string]$mode) {
    if ($mode -eq 'keep') { return $text }
    $out = New-Object System.Collections.Generic.List[string]
    $inYoutube = $false
    foreach ($line in ($text -split '\r?\n')) {
        if ($line -match '--filter-tcp=.*hostlist-youtube\.txt') { $inYoutube = $true }
        elseif ($line -match '^--new\s*$') { $inYoutube = $false }

        if (-not $inYoutube) {
            if ($mode -eq 'ordered') {
                $line = $line -replace 'multidisorder:pos=1,midsld', 'multisplit:pos=1'
            } elseif ($mode -eq 'nosplit') {
                if ($line -match '--lua-desync=multidisorder:pos=1,midsld') { continue }
            } elseif ($mode -eq 'pos1') {
                $line = $line -replace 'multidisorder:pos=1,midsld', 'multidisorder:pos=1'
            }
        }
        $out.Add($line)
    }
    return ($out -join "`r`n")
}

$baseText = Get-Content -LiteralPath $conf -Raw -Encoding UTF8
$rawCandidates = @(
    @{ name = 'current'; text = $baseText },
    @{ name = 'repeats=1'; text = (Replace-Repeats $baseText 1) },
    @{ name = 'repeats=2'; text = (Replace-Repeats $baseText 2) },
    @{ name = 'repeats=3'; text = (Replace-Repeats $baseText 3) },
    @{ name = 'multisplit'; text = (Replace-Split (Replace-Repeats $baseText 2) 'ordered') },
    @{ name = 'no split'; text = (Replace-Split (Replace-Repeats $baseText 2) 'nosplit') },
    @{ name = 'disorder pos=1'; text = (Replace-Split (Replace-Repeats $baseText 2) 'pos1') }
)

$candidates = @()
$seen = @{}
foreach ($c in $rawCandidates) {
    $h = $c.text.GetHashCode()
    if ($seen.ContainsKey($h)) { continue }
    $seen[$h] = $true
    $candidates += $c
}

$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
$report = New-Object System.Collections.Generic.List[string]
$report.Add("NekoBход speedtest $stamp")
$report.Add("Sites: $($urls.Count)")

Write-Host ''
Write-Host '  Подбор стратегии: рукопожатие + тёплый ответ, 1-3 минуты...'
Write-Host ''
Write-Host ('    {0,-16} {1,10} {2,8} {3,8}   {4}' -f 'вариант', 'рукопожатие', 'тёплый', 'итог', 'доступность')
Write-Host ('    {0,-16} {1,10} {2,8} {3,8}   {4}' -f '---------', '---------', '----', '----', '------------')

$results = @()
$maxFails = [int][math]::Max(3, [math]::Ceiling($urls.Count / 4))
foreach ($c in $candidates) {
    Stop-OwnEngines
    [IO.File]::WriteAllText($probeConf, $c.text, (New-Object Text.UTF8Encoding($false)))
    Remove-Item $probeOut, $probeErr -Force -ErrorAction SilentlyContinue

    $proc = $null
    $started = $false
    try {
        $proc = Start-Process -FilePath $exe -ArgumentList '@logs/speedtest.conf' -WorkingDirectory $root `
            -WindowStyle Hidden -PassThru -RedirectStandardOutput $probeOut -RedirectStandardError $probeErr
        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Milliseconds 250
            if ($proc.HasExited) { break }
            if ((Test-Path $probeOut) -and (Select-String -LiteralPath $probeOut -Pattern 'capture is started' -Quiet -ErrorAction SilentlyContinue)) {
                $started = $true; break
            }
        }
        if (-not $proc.HasExited) { $started = $true }
    } catch {
        $started = $false
    }

    if (-not $started) {
        $report.Add(("candidate {0}: START FAILED" -f $c.name))
        Write-Host ("    {0,-16} START FAILED" -f $c.name)
        Stop-OwnEngines
        continue
    }

    # Warm up Lua/JIT and the DNS cache.
    [void](Measure-Cold $urls[0].u)
    [void](Measure-Cold $urls[1].u)

    $fails = 0
    $appSum = 0
    $warmSum = 0
    $count = 0
    $details = New-Object System.Collections.Generic.List[string]

    foreach ($item in $urls) {
        # До 3 попыток на холодное соединение и 2 на тёплое: одиночный
        # таймаут не должен превращаться в ложный отказ варианта.
        $best = $null
        for ($try = 0; $try -lt 3; $try++) {
            $m = Measure-Cold $item.u
            if ($m.ok) { $best = $m; break }
            Start-Sleep -Milliseconds 120
        }
        $w = $null
        for ($wt = 0; $wt -lt 2; $wt++) {
            $w = Measure-Warm $item.u
            if ($w.ok) { break }
            Start-Sleep -Milliseconds 100
        }
        if (-not $best -or -not $w.ok) {
            $fails++
            $details.Add(('{0}=FAIL' -f $item.n))
            if ($fails -ge $maxFails) { break }
            continue
        }
        $appSum += $best.app
        $warmSum += $w.ttfb
        $count++
        $details.Add(('{0}=h{1}/w{2}/t{3}' -f $item.n, $best.app, $w.ttfb, $best.total))
    }

    Stop-OwnEngines
    if ($count -eq 0) {
        $report.Add(("candidate {0}: failed" -f $c.name))
        Write-Host ("    {0,-16} FAILED" -f $c.name)
        continue
    }

    $app = [int]($appSum / $count)
    $warm = [int]($warmSum / $count)
    # Совокупный критерий: рукопожатие (новое соединение) + тёплый ответ
    # (повторный запрос на открытом соединении). Меньше — лучше.
    $score = $app + $warm
    $results += [pscustomobject]@{
        name = $c.name; text = $c.text; fails = $fails
        app = $app; warm = $warm; score = $score; count = $count
    }
    $report.Add(("candidate {0}: handshake={1} ms warm={2} ms score={3} ms ok={4}/{5} fail={6}" -f $c.name, $app, $warm, $score, $count, $urls.Count, $fails))
    $report.Add(('  ' + ($details -join ' ')))
    Write-Host ('    {0,-16} {1,7} мс {2,5} мс {3,5} мс   ок {4}/{5}' -f $c.name, $app, $warm, $score, $count, $urls.Count)
}

Stop-OwnEngines
Remove-Item $probeConf, $probeOut, $probeErr -Force -ErrorAction SilentlyContinue

if ($results.Count -eq 0) {
    $report.Add('RESULT: no candidate started; config unchanged')
    [IO.File]::WriteAllLines($reportPath, $report, (New-Object Text.UTF8Encoding($false)))
    Write-Host ''
    Write-Host '  Ни один вариант не запустился. Конфиг не изменён.'
    exit 1
}

$baseline = $results | Where-Object { $_.name -eq 'current' } | Select-Object -First 1
$minFails = ($results | Measure-Object -Property fails -Minimum).Minimum
$best = $results | Where-Object { $_.fails -eq $minFails } | Sort-Object score | Select-Object -First 1

if ($baseline) {
    $report.Add(('baseline handshake={0} ms warm={1} ms score={2} ms fails={3}' -f $baseline.app, $baseline.warm, $baseline.score, $baseline.fails))
} else {
    $report.Add('baseline: failed')
}
$report.Add(('winner handshake={0} ms warm={1} ms score={2} ms fails={3} ({4})' -f $best.app, $best.warm, $best.score, $best.fails, $best.name))

$keep = $false
if (-not $baseline) { $keep = $false }
elseif ($best.name -eq 'current') { $keep = $true }
elseif ($baseline.fails -gt $best.fails) { $keep = $false }
elseif ($best.score -ge ($baseline.score * 0.92)) { $keep = $true }

if ($keep) {
    $why = if ($best.name -eq 'current') { 'текущая стратегия уже лучшая' } else { 'разница в пределах погрешности (меньше 8%)' }
    $report.Add("RESULT: $why; config unchanged")
    [IO.File]::WriteAllLines($state, @(
        'mode=current',
        "handshake_ms=$($baseline.app)",
        "warm_ms=$($baseline.warm)",
        "score_ms=$($baseline.score)",
        "date=$stamp"
    ), (New-Object Text.UTF8Encoding($false)))
    [IO.File]::WriteAllLines($reportPath, $report, (New-Object Text.UTF8Encoding($false)))
    Write-Host ''
    Write-Host ("  Текущая стратегия уже лучшая: рукопожатие {0} мс, тёплый ответ {1} мс, итог {2} мс." -f $baseline.app, $baseline.warm, $baseline.score)
    Write-Host '  Конфиг не изменён.'
    exit 0
}

Copy-Item -LiteralPath $conf -Destination $bak -Force
[IO.File]::WriteAllText($conf, $best.text, (New-Object Text.UTF8Encoding($false)))
[IO.File]::WriteAllLines($state, @(
    "mode=$($best.name)",
    "handshake_ms=$($best.app)",
    "warm_ms=$($best.warm)",
    "score_ms=$($best.score)",
    "base_score_ms=$($baseline.score)",
    "date=$stamp"
), (New-Object Text.UTF8Encoding($false)))
$report.Add(("RESULT: {0} selected (score {1} ms vs {2} ms baseline, handshake {3}/{4}); config updated" -f $best.name, $best.score, $baseline.score, $best.app, $baseline.app))
[IO.File]::WriteAllLines($reportPath, $report, (New-Object Text.UTF8Encoding($false)))

Write-Host ''
Write-Host ("  Выбран вариант: {0} (итог {1} мс, было {2} мс; рукопожатие {3} мс)." -f $best.name, $best.score, $baseline.score, $best.app)
Write-Host '  Конфиг обновлён: config\nekobhod.conf (копия: .bak)'
exit 0
