param(
    [switch]$Verify,
    [switch]$ResetAuto,
    [switch]$Auto,
    [switch]$DryRun
)

# NekoBhod: автообновление списков доменов и IP.
#
# Что делает:
#   * тянет официальные источники (Cloudflare, Telegram, Google, CloudFront,
#     Fastly) и списки доменов FlowSeal (общий + Google/YouTube);
#   * проверяет каждую строку: только домены и подсети, без |, <, >, кавычек;
#   * пишет данные в файлы lists\... между маркерами "NekoBhod auto";
#   * хранит SHA-256 каждого блока в config\lists-update.state;
#   * -Verify сверяет файлы с сохранёнными хэшами;
#   * -ResetAuto очищает выученный lists\hostlist-auto.txt.
#
# Ручные правки в файлах списков сохраняются: обновляется только блок
# между маркерами ">>> NekoBhod auto: <имя>" и "<<< NekoBhod auto: <имя>".

$ErrorActionPreference = 'Stop'

$root     = Split-Path -Parent $PSScriptRoot
$listsDir = Join-Path $root 'lists'
$logsDir  = Join-Path $root 'logs'
$stateFile = Join-Path $root 'config\lists-update.state'
$autoFile  = Join-Path $listsDir 'hostlist-auto.txt'
$logFile   = Join-Path $logsDir 'lists.log'
$curl      = Join-Path $env:SystemRoot 'System32\curl.exe'
$utf8      = New-Object Text.UTF8Encoding($false)
$script:fetchTimeout = 25
$script:curlMaxTime  = 40

$StartPrefix = '# >>> NekoBhod auto: '
$EndPrefix   = '# <<< NekoBhod auto: '

function Write-Log([string]$text, [switch]$Quiet) {
    if (-not (Test-Path $logsDir)) {
        try { New-Item -ItemType Directory -Path $logsDir -Force | Out-Null } catch { }
    }
    $line = ('[{0}] {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $text)
    try { [IO.File]::AppendAllText($logFile, $line + "`r`n", $utf8) } catch { }
    if (-not $Quiet) { Write-Host ('  ' + $text) }
}

function Fetch-Text([string]$url) {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
        $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec $script:fetchTimeout -Headers @{ 'User-Agent' = 'NekoBhod/2.4 (lists)' }
        if ($r -and $r.Content) { return [string]$r.Content }
    } catch { }
    if (Test-Path $curl) {
        $tmp = [IO.Path]::GetTempFileName()
        try {
            & $curl -sL --ssl-no-revoke --retry 2 --connect-timeout 5 --max-time $script:curlMaxTime -A 'NekoBhod/2.4' -o $tmp $url 2>$null
            if ((Test-Path $tmp) -and ((Get-Item $tmp).Length -gt 0)) {
                return [IO.File]::ReadAllText($tmp, [Text.Encoding]::UTF8)
            }
        } catch { } finally {
            if (Test-Path $tmp) { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
        }
    }
    return $null
}

function Test-Domain([string]$s) {
    if (-not $s) { return $false }
    $v = $s.Trim()
    if ($v.Length -lt 3 -or $v.Length -gt 260) { return $false }
    if ($v.IndexOfAny([char[]]'|<>/\:;,*?"$%&+`') -ge 0) { return $false }
    if ($v -match '\s') { return $false }
    $d = $v
    while ($d.Length -gt 0 -and ($d[0] -eq '^' -or $d[0] -eq '!')) { $d = $d.Substring(1) }
    if (-not $d -or $d.StartsWith('.') -or $d.EndsWith('.')) { return $false }
    if ($d -notmatch '^[A-Za-z0-9]([A-Za-z0-9_-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9_-]{0,61}[A-Za-z0-9])?)+$') { return $false }
    $tld = $d.Substring($d.LastIndexOf('.') + 1)
    if ($tld -notmatch '^[A-Za-z]{2,63}$' -and $tld -notmatch '^xn--[A-Za-z0-9-]{2,59}$') { return $false }
    return $true
}

function Convert-Cidr([string]$s) {
    $t = $s.Trim()
    if (-not $t) { return $null }
    # ':' и '/' — часть CIDR, остальной мусор недопустим
    if ($t -match '[|<>,?"$%&+`]') { return $null }
    if ($t -match '\s') { return $null }
    $parts = $t.Split('/')
    if ($parts.Count -gt 2) { return $null }
    $ip = $null
    if (-not [Net.IPAddress]::TryParse($parts[0], [ref]$ip)) { return $null }
    $bytes = $ip.GetAddressBytes()
    $fam = if ($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) { 4 } else { 6 }
    $max = if ($fam -eq 4) { 32 } else { 128 }
    $pfx = $max
    if ($parts.Count -eq 2) {
        if ($parts[1] -notmatch '^\d{1,3}$') { return $null }
        $pfx = [int]$parts[1]
        if ($pfx -lt 0 -or $pfx -gt $max) { return $null }
    }
    $hex = ([BitConverter]::ToString($bytes) -replace '-', '').ToLowerInvariant()
    $key = ('{0}-{1}-{2:D3}' -f $fam, $hex, $pfx)
    $text = ('{0}/{1}' -f $ip.ToString(), $pfx)
    return [pscustomobject]@{ Key = $key; Text = $text; Family = $fam; Prefix = $pfx }
}

function Get-Lines([string]$text) {
    if ($null -eq $text) { return @() }
    return @($text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
}

function Get-DomainLines([string[]]$source) {
    $seen = @{}
    $out = New-Object System.Collections.ArrayList
    foreach ($line in $source) {
        $t = $line.Trim()
        if (-not $t -or $t.StartsWith('#')) { continue }
        if (-not (Test-Domain $t)) { continue }
        $p = ''
        $d = $t
        while ($d.Length -gt 0 -and ($d[0] -eq '^' -or $d[0] -eq '!')) { $p += $d[0]; $d = $d.Substring(1) }
        $n = $p + $d.ToLowerInvariant()
        if (-not $seen.ContainsKey($n)) { $seen[$n] = $true; [void]$out.Add($n) }
    }
    $arr = $out.ToArray()
    if ($arr.Length -gt 1) { [Array]::Sort($arr, [System.StringComparer]::Ordinal) }
    return @($arr)
}

function Get-CidrLines([string[]]$source, [int]$family) {
    $seen = @{}
    $out = New-Object System.Collections.ArrayList
    foreach ($line in $source) {
        $o = Convert-Cidr $line
        if ($o -and $o.Family -eq $family) {
            if (-not $seen.ContainsKey($o.Text)) { $seen[$o.Text] = $true; [void]$out.Add($o) }
        }
    }
    return @($out | Sort-Object Key | ForEach-Object { $_.Text })
}

function Get-SectionData([string[]]$lines, [string]$name) {
    $start = $StartPrefix + $name
    $end   = $EndPrefix + $name
    $inside = $false
    $out = New-Object System.Collections.ArrayList
    foreach ($l in $lines) {
        if ($l.StartsWith($start)) { $inside = $true; continue }
        if ($l.StartsWith($end)) { $inside = $false; continue }
        if ($inside) {
            $t = $l.Trim()
            if ($t -and -not $t.StartsWith('#')) { [void]$out.Add($t) }
        }
    }
    return @($out)
}

function Set-Section([string]$path, [string]$name, [string[]]$data, [string]$url) {
    $lines = @()
    if (Test-Path $path) { $lines = [IO.File]::ReadAllLines($path) }
    $start = $StartPrefix + $name
    $end   = $EndPrefix + $name
    $block = New-Object System.Collections.ArrayList
    [void]$block.Add(('{0} (source: {1}; updated: {2})' -f $start, $url, (Get-Date).ToString('yyyy-MM-dd HH:mm')))
    foreach ($d in $data) { [void]$block.Add($d) }
    [void]$block.Add($end)

    $out = New-Object System.Collections.ArrayList
    $inside = $false
    $done = $false
    foreach ($l in $lines) {
        if ($l.StartsWith($start)) {
            $inside = $true
            foreach ($b in $block) { [void]$out.Add($b) }
            $done = $true
            continue
        }
        if ($l.StartsWith($end) -and $inside) { $inside = $false; continue }
        if (-not $inside) { [void]$out.Add($l) }
    }
    if (-not $done) {
        if ($out.Count -gt 0 -and $out[$out.Count - 1].Trim().Length -gt 0) { [void]$out.Add('') }
        foreach ($b in $block) { [void]$out.Add($b) }
    }
    $text = ($out -join "`n")
    if (-not $text.EndsWith("`n")) { $text += "`n" }
    [IO.File]::WriteAllText($path, $text, $utf8)
}

function Get-Sha([string]$text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $utf8.GetBytes($text)
        return (([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant())
    } finally { $sha.Dispose() }
}

function Read-State {
    $map = @{}
    if (Test-Path $stateFile) {
        foreach ($line in [IO.File]::ReadAllLines($stateFile, [Text.Encoding]::UTF8)) {
            if (-not $line.Trim()) { continue }
            $p = $line.Split("`t")
            if ($p.Count -ge 5) {
                $map[$p[0]] = [pscustomobject]@{ Hash = $p[1]; Count = $p[2]; Time = $p[3]; Url = $p[4] }
            }
        }
    }
    return $map
}

function Save-State([hashtable]$map) {
    $lines = New-Object System.Collections.ArrayList
    foreach ($k in ($map.Keys | Sort-Object)) {
        $r = $map[$k]
        [void]$lines.Add(('{0}{1}{2}{1}{3}{1}{4}{1}{5}' -f $k, "`t", $r.Hash, $r.Count, $r.Time, $r.Url))
    }
    [IO.File]::WriteAllText($stateFile, (($lines -join "`r`n") + "`r`n"), $utf8)
}

# ---------------------------------------------------------------- параметры

$cloudFrontUrl = 'https://ip-ranges.amazonaws.com/ip-ranges.json'
$googleUrl     = 'https://www.gstatic.com/ipranges/goog.json'
$telegramUrl   = 'https://core.telegram.org/resources/cidr.txt'
$fastlyUrl     = 'https://api.fastly.com/public-ip-list'
$flowsealUrl   = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/main/lists/list-general.txt'
$flowsealGoogleUrl = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/main/lists/list-google.txt'

$specs = @(
    @{ Name = 'cloudflare-v4'; Url = 'https://www.cloudflare.com/ips-v4'; Target = 'ipset-nekobhod.txt'; Type = 'ipset'; Family = 4; Min = 5 },
    @{ Name = 'cloudflare-v6'; Url = 'https://www.cloudflare.com/ips-v6'; Target = 'ipset-nekobhod.txt'; Type = 'ipset'; Family = 6; Min = 3 },
    @{ Name = 'google-v4'; Url = $googleUrl; Target = 'ipset-nekobhod.txt'; Type = 'google'; Family = 4; Min = 20 },
    @{ Name = 'google-v6'; Url = $googleUrl; Target = 'ipset-nekobhod.txt'; Type = 'google'; Family = 6; Min = 5 },
    @{ Name = 'telegram-v4'; Url = $telegramUrl; Target = 'ipset-telegram.txt'; Type = 'ipset'; Family = 4; Min = 5 },
    @{ Name = 'telegram-v6'; Url = $telegramUrl; Target = 'ipset-telegram.txt'; Type = 'ipset'; Family = 6; Min = 2 },
    @{ Name = 'cloudfront-v4'; Url = $cloudFrontUrl; Target = 'ipset-cloud.txt'; Type = 'aws-cloudfront'; Family = 4; Min = 20 },
    @{ Name = 'cloudfront-v6'; Url = $cloudFrontUrl; Target = 'ipset-cloud.txt'; Type = 'aws-cloudfront'; Family = 6; Min = 2 },
    @{ Name = 'fastly-v4'; Url = $fastlyUrl; Target = 'ipset-cloud.txt'; Type = 'fastly'; Family = 4; Min = 10 },
    @{ Name = 'fastly-v6'; Url = $fastlyUrl; Target = 'ipset-cloud.txt'; Type = 'fastly'; Family = 6; Min = 1 },
    @{ Name = 'flowseal-general'; Url = $flowsealUrl; Target = 'hostlist-nekobhod.txt'; Type = 'domain'; Family = 0; Min = 20 },
    @{ Name = 'flowseal-google'; Url = $flowsealGoogleUrl; Target = 'hostlist-youtube.txt'; Type = 'domain'; Family = 0; Min = 12 }
)

# ---------------------------------------------------------------- ResetAuto

if ($ResetAuto) {
    if (-not (Test-Path $autoFile)) {
        Write-Host ''
        Write-Log 'hostlist-auto.txt не найден — выученных доменов нет.'
        exit 0
    }
    $keep = @(
        '# NekoBhod: домены, которые движок выучил сам (--hostlist-auto).',
        '# После 3 неудачных подключений домен попадает сюда и со следующего',
        '# запроса идёт через обход. Список читается и пополняется на лету,',
        '# перезапуск не нужен. Очистить: [L] -> [3] в меню.',
        '#',
        '# Пример: если сайт не открылся трижды, ниже появится строка вида',
        '# example.com',
        '#',
        '# Строки, добавленные движком, начинаются с этого места.'
    )
    $before = @([IO.File]::ReadAllLines($autoFile) | Where-Object { $_.Trim() -and -not $_.Trim().StartsWith('#') }).Count
    if ($DryRun) {
        Write-Host ''
        Write-Log ('DryRun: будет удалено выученных доменов: ' + $before)
        exit 0
    }
    [IO.File]::WriteAllText($autoFile, (($keep -join "`n") + "`n"), $utf8)
    Write-Host ''
    Write-Log ('Выученные домены очищены: удалено ' + $before + '. Движок подхватит файл сам.')
    exit 0
}

# ---------------------------------------------------------------- -Auto

if ($Auto) {
    if (Test-Path $stateFile) {
        $age = (Get-Date) - (Get-Item $stateFile).LastWriteTime
        if ($age.TotalDays -lt 7) { exit 0 }
    }
    $script:fetchTimeout = 8
    $script:curlMaxTime = 12
    # Быстрая проверка связи: если интернета нет, не тратим время на 9 запросов.
    $probe = Fetch-Text 'https://www.cloudflare.com/ips-v4'
    if (-not $probe) {
        Write-Log 'Автообновление списков пропущено: нет связи.' -Quiet
        exit 3
    }
    $script:autoProbe = $probe
}

# ---------------------------------------------------------------- -Verify

if ($Verify) {
    Write-Host ''
    Write-Host '  Проверка списков NekoBhod'
    Write-Host '  --------------------------'
    $state = Read-State
    $bad = 0
    foreach ($spec in $specs) {
        $path = Join-Path $listsDir $spec.Target
        if (-not (Test-Path $path)) {
            Write-Host ('  {0,-20} ФАЙЛ НЕ НАЙДЕН: {1}' -f $spec.Name, $spec.Target)
            $bad++
            continue
        }
        $lines = [IO.File]::ReadAllLines($path)
        $data = Get-SectionData $lines $spec.Name
        if ($data.Count -eq 0) {
            Write-Host ('  {0,-20} НЕТ БЛОКА (запустите обновление)' -f $spec.Name)
            continue
        }
        $hash = Get-Sha ($data -join "`n")
        $invalid = 0
        foreach ($d in $data) {
            if ($spec.Type -eq 'domain') {
                if (-not (Test-Domain $d)) { $invalid++ }
            } else {
                if (-not (Convert-Cidr $d)) { $invalid++ }
            }
        }
        $rec = $state[$spec.Name]
        if (-not $rec) {
            Write-Host ('  {0,-20} OK  {1,4} строк, хэш не сохранён (обновите списки)' -f $spec.Name, $data.Count)
        } elseif ($rec.Hash -ne $hash) {
            Write-Host ('  {0,-20} ИЗМЕНЁН ВРУЧНУЮ/ПОВРЕЖДЁН (запустите обновление)' -f $spec.Name)
            $bad++
        } elseif ($invalid -gt 0) {
            Write-Host ('  {0,-20} ОШИБКА: недопустимых строк {1}' -f $spec.Name, $invalid)
            $bad++
        } else {
            Write-Host ('  {0,-20} OK  {1,4} строк  (обновлён {2})' -f $spec.Name, $data.Count, $rec.Time)
        }
    }

    $autoCount = 0
    $autoBad = 0
    if (Test-Path $autoFile) {
        foreach ($l in [IO.File]::ReadAllLines($autoFile)) {
            $t = $l.Trim()
            if (-not $t -or $t.StartsWith('#')) { continue }
            if (Test-Domain $t) { $autoCount++ } else { $autoBad++ }
        }
        $line = '  hostlist-auto        OK  {0,4} выученных доменов' -f $autoCount
        if ($autoBad -gt 0) { $line = '  hostlist-auto        ОШИБКА: недопустимых строк ' + $autoBad; $bad++ }
        Write-Host $line
    }

    Write-Host ''
    if ($bad -gt 0) {
        Write-Log ('Проверка списков: ошибок ' + $bad + '.')
    } else {
        Write-Log 'Проверка списков: всё в порядке.'
    }
    if ($bad -gt 0) { exit 4 }
    exit 0
}

# ---------------------------------------------------------------- обновление

Write-Host ''
Write-Host '  Обновление списков NekoBhod'
Write-Host '  ---------------------------'

$cache = @{}
if ($script:autoProbe) { $cache['https://www.cloudflare.com/ips-v4'] = $script:autoProbe }

function Get-Source([string]$url) {
    if ($cache.ContainsKey($url)) { return $cache[$url] }
    $t = Fetch-Text $url
    $cache[$url] = $t
    return $t
}

$state = Read-State
$newState = @{}
foreach ($k in $state.Keys) { $newState[$k] = $state[$k] }

$changed = 0
$failed = 0
$unchanged = 0

foreach ($spec in $specs) {
    $targetPath = Join-Path $listsDir $spec.Target
    if (-not (Test-Path $targetPath)) {
        Write-Host ('  {0,-20} ПРОПУСК: нет {1}' -f $spec.Name, $spec.Target)
        $failed++
        continue
    }

    $text = Get-Source $spec.Url
    if ($null -eq $text) {
        Write-Host ('  {0,-20} НЕТ СВЯЗИ' -f $spec.Name)
        $failed++
        continue
    }

    $raw = @()
    switch ($spec.Type) {
        'domain' {
            $raw = Get-Lines $text
            $data = Get-DomainLines $raw
        }
        'google' {
            try { $obj = $text | ConvertFrom-Json } catch { $obj = $null }
            $raw = @()
            if ($obj -and $obj.prefixes) {
                if ($spec.Family -eq 4) { $raw = @($obj.prefixes | ForEach-Object { $_.ipv4Prefix } | Where-Object { $_ }) }
                else { $raw = @($obj.prefixes | ForEach-Object { $_.ipv6Prefix } | Where-Object { $_ }) }
            }
            $data = Get-CidrLines $raw $spec.Family
        }
        'aws-cloudfront' {
            try { $obj = $text | ConvertFrom-Json } catch { $obj = $null }
            $raw = @()
            if ($obj) {
                if ($spec.Family -eq 4) {
                    $raw = @($obj.prefixes | Where-Object { $_.service -eq 'CLOUDFRONT' } | ForEach-Object { $_.ip_prefix } | Where-Object { $_ })
                } else {
                    $raw = @($obj.ipv6_prefixes | Where-Object { $_.service -eq 'CLOUDFRONT' } | ForEach-Object { $_.ipv6_prefix } | Where-Object { $_ })
                }
            }
            $data = Get-CidrLines $raw $spec.Family
        }
        'fastly' {
            try { $obj = $text | ConvertFrom-Json } catch { $obj = $null }
            $raw = @()
            if ($obj) {
                if ($spec.Family -eq 4) { $raw = @($obj.addresses) } else { $raw = @($obj.ipv6_addresses) }
            }
            $data = Get-CidrLines $raw $spec.Family
        }
        default {
            $raw = Get-Lines $text
            $data = Get-CidrLines $raw $spec.Family
        }
    }

    if ($data.Count -lt $spec.Min) {
        Write-Host ('  {0,-20} ОТКЛОНЕНО: только {1} корректных строк (нужно {2})' -f $spec.Name, $data.Count, $spec.Min)
        Write-Log ('Отклонён источник ' + $spec.Name + ': ' + $data.Count + ' строк, ожидалось >= ' + $spec.Min)
        $failed++
        continue
    }

    $current = Get-SectionData ([IO.File]::ReadAllLines($targetPath)) $spec.Name
    $same = ($current.Count -eq $data.Count) -and (($current -join "`n") -eq ($data -join "`n"))
    if ($same) {
        Write-Host ('  {0,-20} без изменений ({1})' -f $spec.Name, $data.Count)
        $unchanged++
    } elseif ($DryRun) {
        Write-Host ('  {0,-20} DryRun: будет записано {1} строк' -f $spec.Name, $data.Count)
    } else {
        try {
            Set-Section $targetPath $spec.Name $data $spec.Url
            Write-Host ('  {0,-20} обновлён ({1})' -f $spec.Name, $data.Count)
            $changed++
        } catch {
            Write-Host ('  {0,-20} ОШИБКА ЗАПИСИ: {1}' -f $spec.Name, $_.Exception.Message)
            $failed++
            continue
        }
    }

    $newState[$spec.Name] = [pscustomobject]@{
        Hash  = (Get-Sha ($data -join "`n"))
        Count = [string]$data.Count
        Time  = (Get-Date).ToString('yyyy-MM-dd HH:mm')
        Url   = $spec.Url
    }
}

if (-not $DryRun) {
    try { Save-State $newState } catch { Write-Log ('Не удалось сохранить состояние: ' + $_.Exception.Message) }
}

Write-Host ''
Write-Log ('Списки: обновлено ' + $changed + ', без изменений ' + $unchanged + ', ошибок ' + $failed + '.')

if ($failed -gt 0) { exit 3 }
exit 0
