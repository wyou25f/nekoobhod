param(
    [switch]$Fix,
    [string]$Domain = '',
    [switch]$Quiet
)

# NekoBход: проверка покрытия сайтов списками обхода.
#
# Отвечает на вопрос «почему этот сайт не обходится»: входит ли домен
# (или его родитель) в активные hostlist/ipset из config\nekobhod.conf,
# не исключён ли он в hostlist-exclude.txt / ipset-exclude.txt.
#
#   -Fix       добавить недостающие домены в lists\hostlist-auto.txt
#              и убрать из hostlist-exclude критичные домены YouTube,
#              Modrinth и CurseForge;
#   -Domain X  проверить один конкретный домен (можно с -Fix);
#   -Quiet     только итог и найденные проблемы.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$listsDir = Join-Path $root 'lists'
$conf = Join-Path $root 'config\nekobhod.conf'
$autoFile = Join-Path $listsDir 'hostlist-auto.txt'
$excludeHost = Join-Path $listsDir 'hostlist-exclude.txt'
$utf8 = New-Object Text.UTF8Encoding($false)

if (-not (Test-Path -LiteralPath $conf)) {
    Write-Host ('  Не найден ' + $conf)
    exit 2
}

# Домены, которые нельзя выкидывать из обхода: они должны идти через desync.
$criticalBases = @(
    'youtube.com', 'youtu.be', 'googlevideo.com', 'ytimg.com', 'ggpht.com',
    'googleusercontent.com', 'youtube-nocookie.com', 'modrinth.com',
    'curseforge.com', 'forgecdn.net'
)

# Популярные сервисы и их домены. Поддомены покрываются родителем.
$catalog = @(
    @{ Name = 'YouTube'; Domains = @('youtube.com', 'youtu.be', 'googlevideo.com', 'ytimg.com', 'ggpht.com', 'youtubei.googleapis.com', 'youtube-nocookie.com', 'gstatic.com', 'googleusercontent.com') },
    @{ Name = 'Discord'; Domains = @('discord.com', 'discordapp.com', 'discordapp.net', 'discord.gg', 'discord.media', 'discordcdn.com', 'discordactivities.com', 'discordsays.com') },
    @{ Name = 'Twitch'; Domains = @('twitch.tv', 'ttvnw.net', 'jtvnw.net', 'twitchcdn.net') },
    @{ Name = 'Telegram Web'; Domains = @('telegram.org', 'web.telegram.org', 't.me', 'telegram.me') },
    @{ Name = 'Google'; Domains = @('google.com', 'google.ru', 'googleapis.com', 'gstatic.com', 'fonts.googleapis.com', 'accounts.google.com', 'play.google.com') },
    @{ Name = 'Cloudflare'; Domains = @('cloudflare.com', 'cloudflare-dns.com', 'workers.dev', 'pages.dev', '1.1.1.1') },
    @{ Name = 'GitHub'; Domains = @('github.com', 'githubusercontent.com', 'githubassets.com', 'github.io', 'github.dev', 'github.blog') },
    @{ Name = 'Wikipedia'; Domains = @('wikipedia.org', 'wikimedia.org', 'w.wiki') },
    @{ Name = 'X / Twitter'; Domains = @('x.com', 'twitter.com', 'twimg.com', 't.co') },
    @{ Name = 'Reddit'; Domains = @('reddit.com', 'redd.it', 'redditmedia.com', 'redditstatic.com') },
    @{ Name = 'Instagram'; Domains = @('instagram.com', 'cdninstagram.com') },
    @{ Name = 'Spotify'; Domains = @('spotify.com', 'scdn.co', 'spotifycdn.com') },
    @{ Name = 'Steam'; Domains = @('steampowered.com', 'steamstatic.com', 'steamcontent.com', 'steamcommunity.com', 'valve.net', 'steamgames.com') },
    @{ Name = 'Epic Games'; Domains = @('epicgames.com', 'epicgames.dev', 'unrealengine.com') },
    @{ Name = 'Minecraft'; Domains = @('minecraft.net', 'mojang.com', 'minecraftservices.com', 'hypixel.net', 'cubecraft.net', 'hivemc.com', 'minecraftforge.net', 'fabricmc.net') },
    @{ Name = 'Modrinth'; Domains = @('modrinth.com') },
    @{ Name = 'CurseForge'; Domains = @('curseforge.com', 'forgecdn.net') },
    @{ Name = 'Geode / Geometry Dash'; Domains = @('geode-sdk.org', 'boomlings.com', 'geometrydash.com') },
    @{ Name = 'Faceit'; Domains = @('faceit.com') },
    @{ Name = 'Radmin VPN'; Domains = @('radmin-vpn.com', 'radmin.com') },
    @{ Name = 'Нейросети'; Domains = @('deepseek.com', 'qwen.ai', 'huggingface.co', 'hf.co', 'chatgpt.com', 'openai.com', 'claude.ai', 'anthropic.com', 'gemini.google.com') },
    @{ Name = 'TikTok'; Domains = @('tiktok.com', 'tiktokcdn.com', 'tiktokv.com', 'ttwstatic.com', 'byteoversea.com', 'bytedance.com') },
    @{ Name = 'AWS / CloudFront'; Domains = @('amazon.com', 'amazonaws.com', 'cloudfront.net', 'aws.amazon.com') },
    @{ Name = 'VirusTotal / Ficbook'; Domains = @('virustotal.com', 'ficbook.net') }
)

function Get-HostEntries([string]$path) {
    $set = @{}
    if (-not (Test-Path -LiteralPath $path)) { return $set }
    foreach ($line in [IO.File]::ReadAllLines($path, $utf8)) {
        $t = $line.Trim().ToLowerInvariant()
        if (-not $t -or $t.StartsWith('#')) { continue }
        if ($t.StartsWith('.')) { $t = $t.Substring(1) }
        if ($t -match '^[a-z0-9][a-z0-9._-]*$' -or $t -match '^\d{1,3}(\.\d{1,3}){3}(/\d{1,2})?$' -or $t -match '^[0-9a-f:]+/\d{1,3}$') { $set[$t] = $true }
    }
    return $set
}

function Get-ConfTokens([string]$prefix) {
    $list = New-Object Collections.Generic.List[string]
    $rx = [regex]([regex]::Escape($prefix) + '([^\s]+)')
    foreach ($line in [IO.File]::ReadAllLines($conf, $utf8)) {
        foreach ($m in $rx.Matches($line)) {
            $val = $m.Groups[1].Value.Trim().Trim('"')
            if (-not $val) { continue }
            foreach ($part in ($val -split '[,\s]+')) {
                $p = $part.Trim().Replace('\', '/').ToLowerInvariant()
                if ($p) { if (-not $list.Contains($p)) { $list.Add($p) } }
            }
        }
    }
    return $list
}

function Get-ActiveKey([string]$rel) {
    $p = $rel.Replace('\', '/').ToLowerInvariant()
    if ($p.StartsWith('lists/')) { return $p.Substring(6) }
    return $p
}

$hostFiles = @()
foreach ($t in (Get-ConfTokens '--hostlist=')) {
    $key = Get-ActiveKey $t
    if ($key -and $key -notin @('hostlist-exclude.txt') -and (Test-Path -LiteralPath (Join-Path $listsDir $key))) { $hostFiles += $key }
}
foreach ($t in (Get-ConfTokens '--hostlist-auto=')) {
    $key = Get-ActiveKey $t
    if ($key -and (Test-Path -LiteralPath (Join-Path $listsDir $key))) { $hostFiles += $key }
}
if (Test-Path -LiteralPath (Join-Path $listsDir 'hostlist-auto.txt')) {
    if ($hostFiles -notcontains 'hostlist-auto.txt') {
        $autoRef = @(Get-ConfTokens '--hostlist-auto=' | ForEach-Object { Get-ActiveKey $_ })
        if ($autoRef.Count -gt 0) { $hostFiles += 'hostlist-auto.txt' }
    }
}
$hostFiles = @($hostFiles | Select-Object -Unique)

$inlineDomains = @()
foreach ($t in (Get-ConfTokens '--hostlist-domains=')) { $inlineDomains += $t }

$coverMaps = @{}
foreach ($f in $hostFiles) { $coverMaps[$f] = Get-HostEntries (Join-Path $listsDir $f) }

$excludeHosts = Get-HostEntries $excludeHost

$ipFiles = @()
foreach ($tok in @((Get-ConfTokens '--ipset=') + (Get-ConfTokens '--ipset-auto='))) {
    $key = Get-ActiveKey $tok
    if ($key -and $key -notin @('ipset-exclude.txt') -and (Test-Path -LiteralPath (Join-Path $listsDir $key))) { $ipFiles += $key }
}
$ipFiles = @($ipFiles | Select-Object -Unique)
$ipSets = @{}
foreach ($f in $ipFiles) { $ipSets[$f] = Get-HostEntries (Join-Path $listsDir $f) }
$excludeIps = Get-HostEntries (Join-Path $listsDir 'ipset-exclude.txt')

function Test-SuffixMatch([string]$domain, [string]$entry) {
    if (-not $entry) { return $false }
    if ($entry.StartsWith('.')) { $entry = $entry.Substring(1) }
    if ($domain -eq $entry) { return $true }
    return $domain.EndsWith('.' + $entry)
}

function Convert-IpToUInt([string]$ip) {
    try {
        $parts = $ip.Split('.')
        if ($parts.Count -ne 4) { return $null }
        [uint32]$n = 0
        foreach ($p in $parts) {
            $v = 0
            if (-not [int]::TryParse($p, [ref]$v) -or $v -lt 0 -or $v -gt 255) { return $null }
            $n = ($n * 256) + [uint32]$v
        }
        return $n
    } catch { return $null }
}

function Test-IpInCidr([string]$ip, [string]$cidr) {
    $a = Convert-IpToUInt $ip
    if ($null -eq $a) { return $false }
    if ($cidr -notmatch '/') { return ($ip -eq $cidr) }
    $bits = $cidr -split '/', 2
    if ($bits.Count -ne 2) { return $false }
    $b = Convert-IpToUInt $bits[0]
    $prefix = 0
    if ($null -eq $b -or -not [int]::TryParse($bits[1], [ref]$prefix) -or $prefix -lt 0 -or $prefix -gt 32) { return $false }
    if ($prefix -eq 0) { return $true }
    [uint64]$mask64 = ([uint64][uint32]::MaxValue) -shl (32 - $prefix)
    [uint64]$m = $mask64 -band ([uint64][uint32]::MaxValue)
    return ((([uint64]$a -band $m) -eq ([uint64]$b -band $m)))
}

function Test-CoveredHost([string]$d) {
    $lists = New-Object Collections.Generic.List[string]
    foreach ($f in $hostFiles) {
        foreach ($entry in $coverMaps[$f].Keys) {
            if (Test-SuffixMatch $d $entry) {
                if (-not $lists.Contains($f)) { $lists.Add($f) }
                break
            }
        }
    }
    foreach ($entry in $inlineDomains) {
        if (Test-SuffixMatch $d $entry) {
            if (-not $lists.Contains('hostlist-domains')) { $lists.Add('hostlist-domains') }
            break
        }
    }
    return $lists
}

function Test-ExcludedHost([string]$d) {
    foreach ($entry in $excludeHosts.Keys) {
        if (Test-SuffixMatch $d $entry) { return $entry }
    }
    return ''
}

function Test-AddressCovered([string]$addr) {
    $where = New-Object Collections.Generic.List[string]
    if ($addr -match '^\d{1,3}(\.\d{1,3}){3}$') {
        foreach ($f in $ipFiles) {
            foreach ($entry in $ipSets[$f].Keys) {
                if (Test-IpInCidr $addr $entry) { if (-not $where.Contains($f)) { $where.Add($f) }; break }
            }
        }
    }
    foreach ($h in @(Test-CoveredHost $addr)) { if ($h -and -not $where.Contains([string]$h)) { $where.Add([string]$h) } }
    return $where
}

function Test-AddressExcluded([string]$addr) {
    if ($addr -match '^\d{1,3}(\.\d{1,3}){3}$') {
        foreach ($entry in $excludeIps.Keys) {
            if (Test-IpInCidr $addr $entry) { return $entry }
        }
    }
    return (Test-ExcludedHost $addr)
}

$rows = @()
$toAdd = New-Object Collections.Generic.List[string]

function Add-CheckRow([string]$service, [string]$d) {
    $ex = Test-AddressExcluded $d
    $covered = Test-AddressCovered $d
    $status = 'нет в списках'
    if ($ex) { $status = 'ИСКЛЮЧЁН (' + $ex + ')' }
    elseif ($covered.Count -gt 0) { $status = 'ok · ' + ($covered -join ', ') }
    elseif ($d -match '^\d{1,3}(\.\d{1,3}){3}$') { $status = 'нет в ipset' }
    $script:rows += [pscustomobject]@{ Service = $service; Domain = $d; Status = $status; Excluded = $ex; Covered = ($covered.Count -gt 0) }
    if (-not $ex -and $covered.Count -eq 0 -and $d -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -and -not $toAdd.Contains($d)) { $toAdd.Add($d) }
}

$checkDomain = $Domain.Trim().TrimEnd('.').ToLowerInvariant()
if ($checkDomain) {
    if ($checkDomain -notmatch '^[a-z0-9](?:[a-z0-9._-]*[a-z0-9])?$' -and $checkDomain -notmatch '^\d{1,3}(\.\d{1,3}){3}$') {
        Write-Host ('  Некорректный домен или IP: ' + $Domain)
        exit 2
    }
    Add-CheckRow 'Проверка' $checkDomain
} else {
    foreach ($svc in $catalog) {
        foreach ($d in $svc.Domains) { Add-CheckRow $svc.Name $d }
    }
}

$total = $rows.Count
$excludedRows = @($rows | Where-Object { $_.Excluded })
$missingRows = @($rows | Where-Object { -not $_.Excluded -and -not $_.Covered })
$coveredRows = @($rows | Where-Object { $_.Covered -and -not $_.Excluded })

if (-not $Quiet) {
    Write-Host ''
    Write-Host '  Покрытие сайтов NekoBход'
    if ($checkDomain) {
        Write-Host ('  Проверяю домен: ' + $checkDomain)
    } else {
        Write-Host ('  Активные hostlist: ' + $(if ($hostFiles.Count) { $hostFiles -join ', ' } else { 'нет' }))
        if ($ipFiles.Count) { Write-Host ('  Активные ipset:    ' + ($ipFiles -join ', ')) }
    }
    Write-Host ''
    Write-Host ('  {0,-24} {1,-34} {2}' -f 'Сервис', 'Домен', 'Статус')
    Write-Host ('  {0,-24} {1,-34} {2}' -f '------------------------', '----------------------------------', '------------------------------')
    foreach ($r in $rows) {
        if ($checkDomain -or $r.Excluded -or -not $r.Covered) {
            Write-Host ('  {0,-24} {1,-34} {2}' -f $r.Service, $r.Domain, $r.Status)
        }
    }
    if (-not $checkDomain -and $missingRows.Count -eq 0 -and $excludedRows.Count -eq 0) {
        Write-Host '  Все проверенные домены на месте.'
    }
    Write-Host ''
}

if ($missingRows.Count -gt 0) {
    Write-Host ('  Нет в обходе (' + $missingRows.Count + '): ' + (($missingRows | ForEach-Object { $_.Domain }) -join ', '))
}
if ($excludedRows.Count -gt 0) {
    Write-Host ('  Исключены из desync (' + $excludedRows.Count + '): ' + (($excludedRows | ForEach-Object { $_.Domain }) -join ', '))
}

$added = 0
$removed = 0
if ($Fix) {
    if ($toAdd.Count -gt 0) {
        $lines = New-Object Collections.Generic.List[string]
        if (Test-Path -LiteralPath $autoFile) {
            foreach ($ln in [IO.File]::ReadAllLines($autoFile, $utf8)) { $lines.Add($ln) }
        } else {
            $lines.Add('# NekoBhod: домены, которые движок выучил сам (--hostlist-auto).')
        }
        $stamp = (Get-Date).ToString('yyyy-MM-dd HH:mm')
        if ($lines.Count -gt 0 -and $lines[$lines.Count - 1].Trim()) { $lines.Add('') }
        $lines.Add('# --- coverage fix ' + $stamp + ' ---')
        foreach ($d in $toAdd) { $lines.Add($d); $added++ }
        [IO.File]::WriteAllLines($autoFile, $lines, $utf8)
        Write-Host ('  Добавлено в lists\hostlist-auto.txt: ' + $added)
    }
    if (Test-Path -LiteralPath $excludeHost) {
        $out = New-Object Collections.Generic.List[string]
        foreach ($ln in [IO.File]::ReadAllLines($excludeHost, $utf8)) {
            $t = $ln.Trim().ToLowerInvariant()
            $drop = $false
            if ($t -and -not $t.StartsWith('#')) {
                foreach ($b in $criticalBases) {
                    if ((Test-SuffixMatch $b $t) -or (Test-SuffixMatch $t $b)) {
                        if ($b -eq $t -or $b.EndsWith('.' + $t)) { $drop = $true; break }
                    }
                }
            }
            if ($drop) { $removed++; Write-Host ('  Убрано из hostlist-exclude: ' + $t) }
            else { $out.Add($ln) }
        }
        if ($removed -gt 0) { [IO.File]::WriteAllLines($excludeHost, $out, $utf8) }
    }
    if ($added -gt 0 -or $removed -gt 0) {
        Write-Host '  Если обход запущен, перезапустите его ([3]), чтобы применить изменения.'
        $script:rows = @($rows | Where-Object { $true })
    } else {
        Write-Host '  Исправлять нечего.'
    }
}

if (-not $Fix -and ($missingRows.Count -gt 0 -or $excludedRows.Count -gt 0)) {
    Write-Host '  Исправить автоматически: coverage.ps1 -Fix (или [C] в меню).'
}

Write-Host ''
if ($checkDomain) {
    if ($missingRows.Count -gt 0) { exit 1 }
    if ($excludedRows.Count -gt 0) { exit 1 }
    exit 0
}
if ($Fix) {
    if ($added -gt 0 -or $removed -gt 0) { exit 0 }
    if ($missingRows.Count -gt 0) { exit 1 }
    exit 0
}
if ($missingRows.Count -gt 0 -or $excludedRows.Count -gt 0) { exit 1 }
Write-Host ('  Итог: ' + $coveredRows.Count + '/' + $total + ' доменов в активном обходе.')
Write-Host ''
exit 0
