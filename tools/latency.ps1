param(
    [ValidateSet('key', 'games')]
    [string]$Set = 'key'
)

# Где именно теряется время: DNS -> TCP -> TLS -> ответ сервера.
# TCP — это физический минимум (RTT до сервера), всё остальное — работа
# сервера и CDN. Скрипт ничего не меняет, только меряет, чтобы было видно,
# поможет ли обход, смена IP или тут вообще виноват сервер.
#
# Каждая цель меряется 3 раза, в таблице — медиана. «Итог» = TCP + TLS + TTFB
# (без DNS): это время до первого байта после того, как адрес уже известен.
# Если IPv6 не отвечает, используется IPv4; поддержаны оба семейства.

$ErrorActionPreference = 'Stop'
$curl = Join-Path $env:SystemRoot 'System32\curl.exe'

if (-not (Test-Path -LiteralPath $curl)) {
    Write-Host '  Не найден curl.exe — нужен Windows 10/11 или обновлённый Win7.'
    exit 2
}

$targets = if ($Set -eq 'games') {
    @(
        @{ n = 'Steam store'; u = 'https://store.steampowered.com/' },
        @{ n = 'Steam API'; u = 'https://api.steampowered.com/' },
        @{ n = 'Steam Community'; u = 'https://steamcommunity.com/' },
        @{ n = 'CS2'; u = 'https://counter-strike.net/' },
        @{ n = 'Epic Games'; u = 'https://launcher.epicgames.com/' },
        @{ n = 'Epic API'; u = 'https://api.epicgames.dev/' },
        @{ n = 'Riot auth'; u = 'https://auth.riotgames.com/' },
        @{ n = 'Minecraft'; u = 'https://api.minecraftservices.com/' },
        @{ n = 'MC launcher'; u = 'https://launchermeta.mojang.com/mc/game/version_manifest_v2.json' },
        @{ n = 'Minecraft.net'; u = 'https://www.minecraft.net/' },
        @{ n = 'Hypixel'; u = 'https://hypixel.net/' },
        @{ n = 'CubeCraft'; u = 'https://www.cubecraft.net/' },
        @{ n = 'Faceit'; u = 'https://www.faceit.com/' },
        @{ n = 'Radmin VPN'; u = 'https://www.radmin-vpn.com/' },
        @{ n = 'Roblox'; u = 'https://www.roblox.com/' },
        @{ n = 'Battle.net'; u = 'https://eu.actual.battle.net/' }
    )
} else {
    @(
        @{ n = 'YouTube'; u = 'https://www.youtube.com/' },
        @{ n = 'Discord'; u = 'https://discord.com/' },
        @{ n = 'Twitch'; u = 'https://www.twitch.tv/' },
        @{ n = 'Google'; u = 'https://www.google.com/' },
        @{ n = 'Cloudflare'; u = 'https://1.1.1.1/' },
        @{ n = 'X (Twitter)'; u = 'https://x.com/' },
        @{ n = 'GitHub'; u = 'https://github.com/' },
        @{ n = 'GitHub Pages'; u = 'https://pages.github.com/' },
        @{ n = 'Reddit'; u = 'https://www.reddit.com/' },
        @{ n = 'Steam'; u = 'https://store.steampowered.com/' },
        @{ n = 'Telegram Web'; u = 'https://web.telegram.org/' }
    )
}

function Get-Median([double[]]$values) {
    $ok = @($values | Where-Object { $_ -ge 0 } | Sort-Object)
    if ($ok.Count -eq 0) { return -1 }
    return [int][math]::Round($ok[[int][math]::Floor($ok.Count / 2)])
}

function Get-IpFamily([string]$ip) {
    if (-not $ip) { return '-' }
    if ($ip -match ':') { return 'IPv6' }
    if ($ip -match '^\d{1,3}(\.\d{1,3}){3}$') { return 'IPv4' }
    return '-'
}

$fmt = '%{http_code}|%{time_namelookup}|%{time_connect}|%{time_appconnect}|%{time_starttransfer}|%{time_total}|%{remote_ip}'
$ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'

function Invoke-CurlProbe([string]$url, [string]$familyFlag) {
    $cargs = @('--ssl-no-revoke', '--noproxy', '*', '-s', '-o', 'NUL', '-A', $ua,
        '--connect-timeout', '6', '--max-time', '15', '-w', $fmt)
    if ($familyFlag) { $cargs = @($familyFlag) + $cargs }
    $cargs += $url
    $raw = ''
    try { $raw = (& $curl @cargs 2>$null) -join '' } catch { $raw = '' }
    $p = $raw -split '\|'
    if ($p.Count -lt 7) { return $null }
    $code = $p[0].Trim()
    if ($code -notmatch '^[1-5]\d\d$') { return $null }
    $dns = [double]$p[1]
    $conn = [double]$p[2]
    $app = [double]$p[3]
    $st = [double]$p[4]
    $tot = [double]$p[5]
    $ip = $p[6].Trim()
    $tcp = [math]::Max(0.0, $conn - $dns)
    $tls = if ($app -gt 0) { [math]::Max(0.0, $app - $conn) } else { 0.0 }
    $ttfb = if ($app -gt 0) { [math]::Max(0.0, $st - $app) } else { [math]::Max(0.0, $st - $conn) }
    return [pscustomobject]@{
        Dns  = [int][math]::Round($dns * 1000)
        Tcp  = [int][math]::Round($tcp * 1000)
        Tls  = [int][math]::Round($tls * 1000)
        Ttfb = [int][math]::Round($ttfb * 1000)
        Total = [int][math]::Round(($tcp + $tls + $ttfb) * 1000)
        Code = $code
        Ip   = $ip
    }
}

# Одна попытка: сначала как выбирает curl (может быть IPv6), при неудаче
# явно IPv4, затем IPv6. Так видно семейство и не теряется IPv6-only.
function Measure-Target([string]$url) {
    $attempts = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt 3; $i++) {
        $m = Invoke-CurlProbe $url ''
        if (-not $m) { $m = Invoke-CurlProbe $url '-4' }
        if (-not $m) { $m = Invoke-CurlProbe $url '-6' }
        if ($m) { $attempts.Add($m) }
        if ($i -lt 2) { Start-Sleep -Milliseconds 120 }
    }
    return $attempts
}

Write-Host ''
if ($Set -eq 'games') {
    Write-Host '  Замер пинга до игровых сервисов'
} else {
    Write-Host '  Замер пинга до ключевых сервисов'
}
Write-Host '  3 попытки на сервис, в таблице медиана. DNS показан отдельно и не входит в «Итог».'
Write-Host '  Итог = TCP (RTT) + TLS + TTFB — время до первого байта после поиска адреса.'
Write-Host ''

$rows = @()
foreach ($t in $targets) {
    $samples = @(Measure-Target $t.u)
    if ($samples.Count -eq 0) {
        $rows += [pscustomobject]@{ Name = $t.n; Family = '-'; Dns = -1; Tcp = -1; Tls = -1; Ttfb = -1; Total = -1; Code = '000'; Ip = ''; Ok = $false; Attempts = 0 }
        continue
    }
    $dns = Get-Median ([double[]]@($samples | ForEach-Object { $_.Dns }))
    $tcp = Get-Median ([double[]]@($samples | ForEach-Object { $_.Tcp }))
    $tls = Get-Median ([double[]]@($samples | ForEach-Object { $_.Tls }))
    $ttfb = Get-Median ([double[]]@($samples | ForEach-Object { $_.Ttfb }))
    # Итог считаем из медиан этапов: он не зависит от DNS.
    $total = [math]::Max(0, $tcp + $tls + $ttfb)
    $last = $samples[$samples.Count - 1]
    $rows += [pscustomobject]@{
        Name = $t.n; Family = (Get-IpFamily $last.Ip); Dns = $dns; Tcp = $tcp; Tls = $tls; Ttfb = $ttfb
        Total = $total; Code = $last.Code; Ip = $last.Ip; Ok = $true; Attempts = $samples.Count
    }
}

Write-Host ('  {0,-16} {1,-4} {2,5} {3,5} {4,5} {5,6} {6,6}  {7}' -f 'Сервис', 'Сеть', 'DNS', 'TCP', 'TLS', 'TTFB', 'Итог', 'Оценка')
Write-Host ('  {0,-16} {1,-4} {2,5} {3,5} {4,5} {5,6} {6,6}  {7}' -f '----------------', '----', '-----', '-----', '-----', '------', '------', '----------------')

$slowest = $null
$fastest = $null
foreach ($r in $rows) {
    if (-not $r.Ok) {
        Write-Host ('  {0,-16} {1,-4} {2,5} {3,5} {4,5} {5,6} {6,6}  {7}' -f $r.Name, '-', '-', '-', '-', '-', '-', 'BLOCK (нет связи)')
        continue
    }
    $verdict = 'норм'
    if ($r.Tcp -gt 250) { $verdict = 'далёкий маршрут' }
    elseif ($r.Tls -gt 250 -and $r.Tcp -le 150) { $verdict = 'TLS тормозит (DPI?)' }
    elseif ($r.Tls -gt 250) { $verdict = 'TLS далеко' }
    elseif ($r.Ttfb -gt 800) { $verdict = 'сервер тормозит' }
    elseif ($r.Total -gt 1200) { $verdict = 'медленно' }
    elseif ($r.Total -le 350) { $verdict = 'быстро' }
    Write-Host ('  {0,-16} {1,-4} {2,5} {3,5} {4,5} {5,6} {6,6}  {7}' -f $r.Name, $r.Family, $r.Dns, $r.Tcp, $r.Tls, $r.Ttfb, $r.Total, $verdict)
    if (-not $slowest -or $r.Total -gt $slowest.Total) { $slowest = $r }
    if (-not $fastest -or $r.Total -lt $fastest.Total) { $fastest = $r }
}

Write-Host ''
$blocked = @($rows | Where-Object { -not $_.Ok })
$tcpOk = @($rows | Where-Object { $_.Ok -and $_.Tcp -ge 0 })
if ($tcpOk.Count -gt 0) {
    $minTcp = ($tcpOk | Measure-Object -Property Tcp -Minimum).Minimum
    $maxTcp = ($tcpOk | Measure-Object -Property Tcp -Maximum).Maximum
    Write-Host ('  TCP (RTT) от {0} до {1} мс — это физика канала, ниже не прыгнуть.' -f $minTcp, $maxTcp)
    $families = @($tcpOk | ForEach-Object { $_.Family } | Select-Object -Unique)
    Write-Host ('  Использовано семейство адресов: ' + ($families -join ', '))
}
if ($blocked.Count -gt 0) {
    Write-Host ('  Не подключаются: ' + (($blocked | ForEach-Object { $_.Name }) -join ', '))
    if ($Set -eq 'key') {
        Write-Host '  Если это Telegram Web — так и должно быть, он блокируется по IP.'
        Write-Host '  Для остальных проверьте, запущен ли обход ([1]), и покрытие сайта ([C]).'
    } else {
        Write-Host '  Игровые сервисы обычно не блокируются: проверьте обход [1], покрытие [G] и DNS.'
    }
}
if ($slowest -and $fastest) {
    Write-Host ('  Быстрее всех: {0} ({1} мс). Дольше всех: {2} ({3} мс, без DNS).' -f $fastest.Name, $fastest.Total, $slowest.Name, $slowest.Total)
    if ($slowest.Tcp -gt 250) {
        Write-Host '  Основная доля — маршрут: до сервера далеко по сети. Повторные запросы (keep-alive) быстрее.'
    } elseif ($slowest.Tls -gt 250) {
        Write-Host '  Основная доля — TLS-рукопожатие, а TCP невелик: возможен DPI-тормоз или далёкий CDN.'
        Write-Host '  Проверьте покрытие [C] и перебор стратегий [S] -> [2]; для Cloudflare помогает [D]/[G] -> [5].'
    } elseif ($slowest.Ttfb -gt 800) {
        Write-Host '  Основная доля — ответ сервера (TTFB). Это не сеть и не DPI:'
        Write-Host '  обход и смена IP тут не помогут, сервер сам так отвечает.'
    } else {
        Write-Host '  Всё в пределах нормы для вашего канала.'
    }
    $dpiSuspect = @($tcpOk | Where-Object { $_.Tls -gt 250 -and $_.Tcp -le 150 })
    if ($dpiSuspect.Count -gt 0) {
        Write-Host ('  Подозрение на DPI-задержку TLS: ' + (($dpiSuspect | ForEach-Object { $_.Name }) -join ', ') + ' — попробуйте [S] -> [2] или [F].')
    }
}
Write-Host ''
exit 0
