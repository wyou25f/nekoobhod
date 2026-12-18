param(
    [ValidateSet('key', 'games')]
    [string]$Set = 'key'
)

# Где именно теряется время: DNS -> TCP -> TLS -> ответ сервера.
# TCP — это физический минимум (RTT до сервера), всё остальное — работа
# сервера и CDN. Скрипт ничего не меняет, только меряет, чтобы было видно,
# поможет ли обход, смена IP или тут вообще виноват сервер.

$ErrorActionPreference = 'Stop'
$curl = Join-Path $env:SystemRoot 'System32\curl.exe'

if (-not (Test-Path $curl)) {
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

Write-Host ''
if ($Set -eq 'games') {
    Write-Host '  Замер пинга до игровых сервисов'
} else {
    Write-Host '  Замер пинга до ключевых сервисов'
}
Write-Host '  DNS -> TCP -> TLS -> ответ сервера. TCP — это RTT, остальное — сервер.'
Write-Host ''

$fmt = '%{time_namelookup}|%{time_connect}|%{time_appconnect}|%{time_starttransfer}|%{http_code}|%{remote_ip}'
$rows = @()

foreach ($t in $targets) {
    $raw = ''
    try {
        $raw = (& $curl --ssl-no-revoke --noproxy '*' -s -o NUL -A 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' `
            --connect-timeout 6 --max-time 15 -w $fmt $t.u 2>$null) -join ''
    } catch {
        $raw = ''
    }
    $parts = $raw -split '\|'
    if ($parts.Count -lt 6) {
        $rows += [pscustomobject]@{ Name = $t.n; Dns = -1; Tcp = -1; Tls = -1; Ttfb = -1; Code = '000'; Ip = '' }
        continue
    }
    $dns = [double]$parts[0]
    $tcp = [double]$parts[1]
    $tls = [double]$parts[2]
    $ttfb = [double]$parts[3]
    $code = $parts[4]
    $ip = $parts[5]
    $rows += [pscustomobject]@{
        Name = $t.n
        Dns  = [int][math]::Round($dns * 1000)
        Tcp  = [int][math]::Round($tcp * 1000)
        Tls  = [int][math]::Round(($tls - $tcp) * 1000)
        Ttfb = [int][math]::Round(($ttfb - $tls) * 1000)
        Code = $code
        Ip   = $ip
    }
}

Write-Host ('  {0,-16} {1,6} {2,6} {3,6} {4,7}  {5}' -f 'Сервис', 'DNS', 'TCP', 'TLS', 'TTFB', 'Итог')
Write-Host ('  {0,-16} {1,6} {2,6} {3,6} {4,7}  {5}' -f '----------------', '-----', '-----', '-----', '------', '----------')

$slowest = $null
foreach ($r in $rows) {
    if ($r.Tcp -lt 0 -or $r.Code -eq '000') {
        Write-Host ('  {0,-16} {1,6} {2,6} {3,6} {4,7}  BLOCK' -f $r.Name, '-', '-', '-', '-')
        continue
    }
    $total = $r.Dns + $r.Tcp + $r.Tls + $r.Ttfb
    $verdict = 'ok'
    if ($r.Ttfb -gt 300) { $verdict = 'сервер' }
    elseif ($r.Tls -gt 150) { $verdict = 'далеко' }
    elseif ($r.Tcp -gt 150) { $verdict = 'маршрут' }
    Write-Host ('  {0,-16} {1,6} {2,6} {3,6} {4,7}  {5} ({6} ms)' -f $r.Name, $r.Dns, $r.Tcp, $r.Tls, $r.Ttfb, $verdict, $total)
    if (-not $slowest -or $total -gt $slowest.Total) {
        $slowest = [pscustomobject]@{ Name = $r.Name; Total = $total; Row = $r }
    }
}

Write-Host ''
$blocked = @($rows | Where-Object { $_.Code -eq '000' })
$tcpOk = @($rows | Where-Object { $_.Tcp -ge 0 })
if ($tcpOk.Count -gt 0) {
    $minTcp = ($tcpOk | Measure-Object -Property Tcp -Minimum).Minimum
    $maxTcp = ($tcpOk | Measure-Object -Property Tcp -Maximum).Maximum
    Write-Host ('  TCP (RTT) от {0} до {1} мс — это физика канала, ниже не прыгнуть.' -f $minTcp, $maxTcp)
}
if ($blocked.Count -gt 0) {
    Write-Host ('  Не подключаются: ' + (($blocked | ForEach-Object { $_.Name }) -join ', '))
    if ($Set -eq 'key') {
        Write-Host '  Если это Telegram (web.telegram.org) — так и должно быть, он блокируется по IP.'
        Write-Host '  Для остальных проверьте, запущен ли обход: пункт [1].'
    } else {
        Write-Host '  Игровые сервисы обычно не блокируются: проверьте обход [1] и DNS.'
    }
}
if ($slowest) {
    Write-Host ('  Дольше всех открывается {0}: {1} мс.' -f $slowest.Name, $slowest.Total)
    if ($slowest.Row.Ttfb -gt 300) {
        Write-Host '  Основная доля — ответ сервера (TTFB). Это не сеть и не DPI:'
        Write-Host '  обход и смена IP тут не помогут, сервер сам так отвечает.'
    } elseif ($slowest.Row.Tls -gt 150) {
        Write-Host '  Основная доля — TLS-рукопожатие: сервер/CDN далеко.'
        if ($Set -eq 'games') {
            Write-Host '  Для Cloudflare/Faceit/Radmin помогает [G] -> [5] (быстрые IP), для CDN — ничего.'
        } else {
            Write-Host '  Для Cloudflare/GitHub/Reddit помогает [D] или [G] -> [5] (быстрые IP), для CDN — ничего.'
        }
    } elseif ($slowest.Row.Tcp -gt 150) {
        Write-Host '  Основная доля — сам маршрут: до сервера далеко по сети.'
        Write-Host '  Повторные запросы (keep-alive) будут заметно быстрее первого.'
    } else {
        Write-Host '  Всё в пределах нормы для вашего канала.'
    }
}
Write-Host ''
exit 0
