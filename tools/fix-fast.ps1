param(
    [ValidateSet('status', 'apply', 'remove')]
    [string]$Action = 'status'
)

# Discord живёт на Cloudflare, но DNS выдаёт несколько anycast-адресов, и часть
# из них провайдер не пропускает: SYN уходит в чёрную дыру, приложение ждёт
# 200-1000 мс на каждое новое соединение (аватарки, вложения, CDN).
# Инструмент замеряет все адреса через работающий обход, выбирает самый быстрый
# рабочий и закрепляет его в hosts. Полностью обратимо.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$curl = Join-Path $env:SystemRoot 'System32\curl.exe'
$exe = Join-Path $root 'winws2.exe'
$pidFile = Join-Path $root 'nekobhod.winpid'
$markBegin = '# NekoBhod fast Discord begin'
$markEnd = '# NekoBhod fast Discord end'

$names = @(
    'discord.com',
    'www.discord.com',
    'discordapp.com',
    'cdn.discordapp.com',
    'media.discordapp.net',
    'images-ext-1.discordapp.net',
    'images-ext-2.discordapp.net',
    'discord.gg',
    'gateway.discord.gg'
)

function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-OwnPids {
    $ids = New-Object System.Collections.Generic.List[int]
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

function Test-OwnEngine {
    if ((Get-OwnPids).Count -gt 0) { return $true }
    return (@(Get-Process -Name 'winws2' -ErrorAction SilentlyContinue).Count -gt 0)
}

function Get-HostsLines {
    return @(Get-Content -LiteralPath $hosts -ErrorAction SilentlyContinue)
}

function Get-PinnedHosts {
    $map = [ordered]@{}
    $inside = $false
    foreach ($line in (Get-HostsLines)) {
        if ($line -eq $markBegin) { $inside = $true; continue }
        if ($line -eq $markEnd) { $inside = $false; continue }
        if ($inside -and $line -match '^\s*(\d+\.\d+\.\d+\.\d+)\s+(\S+)') {
            $map[$Matches[2]] = $Matches[1]
        }
    }
    return $map
}

function Measure-Endpoint([string]$url, [string]$hostName, [string]$ip) {
    $raw = & $curl -4 --ssl-no-revoke --noproxy '*' --resolve "$($hostName):443:$ip" `
        -s -o NUL -w '%{http_code} %{time_starttransfer}' --connect-timeout 2 --max-time 6 $url 2>$null
    if ($raw -notmatch '^(\d{3}) ([0-9]+(?:\.[0-9]+)?)$') { return $null }
    $code = [int]$Matches[1]
    $ttfb = [double]::Parse($Matches[2], [Globalization.CultureInfo]::InvariantCulture)
    if ($code -lt 100 -or $code -gt 499) { return $null }
    return [pscustomobject]@{ Code = $code; Ttfb = $ttfb }
}

function Get-PinnedIp([string]$name) {
    $map = Get-PinnedHosts
    if ($map.Contains($name)) { return $map[$name] }
    return $null
}

if ($Action -eq 'status') {
    $map = Get-PinnedHosts
    if ($map.Count -gt 0) {
        $worst = $map.GetEnumerator() | Sort-Object Value | Select-Object -First 1
        Write-Host ("FIXED {0} hosts, first {1} {2}" -f $map.Count, $worst.Value, $worst.Key)
        exit 0
    }
    Write-Host 'NOT FIXED'
    exit 1
}

if ($Action -eq 'remove') {
    if (-not (Test-Admin)) { Write-Host 'ERROR: administrator rights are required'; exit 5 }
    $kept = New-Object System.Collections.Generic.List[string]
    $inside = $false
    foreach ($line in (Get-HostsLines)) {
        if ($line -eq $markBegin) { $inside = $true; continue }
        if ($line -eq $markEnd) { $inside = $false; continue }
        if (-not $inside) { $kept.Add($line) }
    }
    [IO.File]::WriteAllLines($hosts, $kept, [Text.Encoding]::ASCII)
    & ipconfig /flushdns 2>$null | Out-Null
    Write-Host 'REMOVED'
    exit 0
}

if ($Action -eq 'apply') {
    if (-not (Test-Admin)) { Write-Host 'ERROR: administrator rights are required'; exit 5 }
    if (-not (Test-OwnEngine)) {
        Write-Host 'ERROR: NekoBход is not running. Start it with [1] first.'
        exit 3
    }

    # 1. Собираем все адреса, которые DNS выдаёт для Discord-хостов.
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($name in $names) {
        try {
            $addrs = [System.Net.Dns]::GetHostAddresses($name)
        } catch {
            $addrs = @()
        }
        foreach ($addr in @($addrs)) {
            if ($addr.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
                $ip = $addr.IPAddressToString
                if (-not $candidates.Contains($ip)) { $candidates.Add($ip) }
            }
        }
    }
    if ($candidates.Count -eq 0) {
        Write-Host 'ERROR: DNS returned no Discord addresses.'
        exit 1
    }

    # 2. Замеряем каждый адрес на одном и том же запросе.
    Write-Host 'Замер адресов Cloudflare, которые DNS выдаёт для Discord...'
    $alive = New-Object System.Collections.Generic.List[object]
    foreach ($ip in $candidates) {
        $m = Measure-Endpoint 'https://discord.com/' 'discord.com' $ip
        if ($m) {
            $alive.Add([pscustomobject]@{ Ip = $ip; Ttfb = $m.Ttfb })
            Write-Host ('  {0,-16} {1,4} мс' -f $ip, [int]($m.Ttfb * 1000))
        } else {
            Write-Host ('  {0,-16}  нет ответа' -f $ip)
        }
    }
    if ($alive.Count -eq 0) {
        Write-Host 'ERROR: no working Cloudflare address found right now.'
        exit 1
    }
    $best = @($alive | Sort-Object Ttfb | Select-Object -First 3)

    # 3. Для каждого имени выбираем самый быстрый из лучших адресов.
    Write-Host ''
    $pins = [ordered]@{}
    foreach ($name in $names) {
        $choice = $null
        foreach ($cand in $best) {
            $m = Measure-Endpoint "https://$name/" $name $cand.Ip
            if ($m -and (-not $choice -or $m.Ttfb -lt $choice.Ttfb)) {
                $choice = [pscustomobject]@{ Ip = $cand.Ip; Ttfb = $m.Ttfb }
            }
        }
        if ($choice) {
            $pins[$name] = $choice.Ip
            Write-Host ('  {0,-32} -> {1,-16} {2,4} мс' -f $name, $choice.Ip, [int]($choice.Ttfb * 1000))
        } else {
            Write-Host ('  {0,-32} -> оставляю DNS' -f $name)
        }
    }

    # 4. Перезаписываем только свой блок, остальной hosts не трогаем.
    $rest = New-Object System.Collections.Generic.List[string]
    $inside = $false
    foreach ($line in (Get-HostsLines)) {
        if ($line -eq $markBegin) { $inside = $true; continue }
        if ($line -eq $markEnd) { $inside = $false; continue }
        if (-not $inside) { $rest.Add($line) }
    }
    $block = New-Object System.Collections.Generic.List[string]
    $block.Add($markBegin)
    foreach ($k in $pins.Keys) { $block.Add(('{0} {1}' -f $pins[$k], $k)) }
    $block.Add($markEnd)
    [IO.File]::WriteAllLines($hosts, ($block + $rest), [Text.Encoding]::ASCII)
    & ipconfig /flushdns 2>$null | Out-Null
    Write-Host ''
    Write-Host ("FIXED {0}" -f $pins.Count)
    exit 0
}
