param(
    [switch]$Quiet,
    [switch]$NoRestart,
    [switch]$Reset,
    [switch]$Status,
    [string]$Only = '',
    [string]$HostsFile = ''
)

# Автофикс NekoBход: сам находит, что именно сломано, и чинит.
#
# 1. Проверяет реальный TLS/HTTPS до Modrinth, CurseForge, Discord, X, GitHub,
#    Twitch, Steam, Wikipedia, Instagram, Facebook и WhatsApp — напрямую и по
#    каждому адресу CDN.
# 2. Если текущий адрес медленный или не отвечает — через DNS-over-HTTPS
#    находит рабочие адреса, замеряет каждый и закрепляет самый быстрый в hosts.
# 3. Если TCP соединяется, а TLS не проходит ни по одному адресу — значит
#    desync ломает именно этот домен: он попадает в lists\hostlist-exclude.txt.
#    Исключение: Modrinth и CurseForge не исключаются — они должны идти через обход.
# 4. Если не отвечает даже TCP — это блокировка на уровне IP, пишет в журнал.
# 5. Превью YouTube (i*.ytimg.com, s.ytimg.com, yt3/yt4.ggpht.com, img.youtube.com):
#    DNS отдаёт пул адресов Google, часть которых провайдер режет ещё до TLS.
#    Автофикс параллельно проверяет адреса через curl (как браузер), выбирает
#    рабочий и закрепляет его в hosts; при необходимости перепроверяет позже.
#
# Ничего не спрашивает: по умолчанию чинит сам. Всё обратимо через -Reset.

$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

$root = Split-Path -Parent $PSScriptRoot
$hostsPath = if ($HostsFile) { $HostsFile } else { Join-Path $env:SystemRoot 'System32\drivers\etc\hosts' }
$excludeFile = Join-Path $root 'lists\hostlist-exclude.txt'
$stateFile = Join-Path $root 'config\autofix.state'
$logFile = Join-Path $root 'logs\autofix.log'
$bat = Join-Path $root 'nekobhod.bat'
$noRestart = $NoRestart
$nkb = Join-Path $root 'tools\nkb.exe'
$coverage = Join-Path $root 'tools\coverage.ps1'

$baseline = @()
# Эти домены должны идти через обход: автофикс никогда не исключает их сам.
$protected = @(
    'google.com', 'googleapis.com', 'gstatic.com', 'googleusercontent.com', 'youtube-nocookie.com',
    'modrinth.com', 'curseforge.com', 'forgecdn.net',
    'discord.com', 'discordapp.com', 'discordapp.net', 'discord.gg', 'discord.media', 'discordcdn.com', 'discordactivities.com', 'discordsays.com',
    'x.com', 'twitter.com', 'twimg.com', 't.co',
    'twitch.tv', 'ttvnw.net', 'jtvnw.net', 'twitchcdn.net',
    'github.com', 'githubusercontent.com', 'githubassets.com', 'github.io', 'github.dev', 'github.blog',
    'steampowered.com', 'steamstatic.com', 'steamcontent.com', 'steamcommunity.com', 'valve.net', 'steamgames.com',
    'reddit.com', 'redd.it', 'redditmedia.com', 'redditstatic.com',
    'cloudflare.com', 'cloudflare-dns.com',
    'wikipedia.org', 'wikimedia.org',
    'youtube.com', 'youtu.be', 'googlevideo.com', 'ytimg.com', 'ggpht.com', 'yt.be',
    'telegram.org', 't.me', 'telegram.me', 'telegram-cdn.org', 'cdn-telegram.org', 'telesco.pe',
    'instagram.com', 'cdninstagram.com', 'facebook.com', 'facebook.net', 'fbcdn.net', 'whatsapp.com', 'whatsapp.net', 'meta.com',
    'spotify.com', 'scdn.co', 'spotifycdn.com',
    'tiktok.com', 'tiktokcdn.com', 'tiktokv.com', 'ttwstatic.com', 'byteoversea.com', 'bytedance.com',
    'openai.com', 'chatgpt.com', 'anthropic.com', 'claude.ai', 'huggingface.co', 'hf.co', 'deepseek.com', 'qwen.ai'
)

function Test-ProtectedDomain([string]$name) {
    $d = $name.ToLowerInvariant().TrimEnd('.')
    foreach ($p in $protected) {
        if ($d -eq $p -or $d.EndsWith('.' + $p)) { return $true }
    }
    return $false
}

# Проверяет, входит ли домен в активные списки обхода и не исключён ли он.
# Возвращает $true, только если домен реально обходится (есть смысл исключать).
function Test-BypassCovered([string]$name) {
    if (-not (Test-Path -LiteralPath $coverage)) { return $true }
    try {
        $out = @(& powershell -NoProfile -ExecutionPolicy Bypass -File $coverage -Domain $name -Quiet 2>$null)
        $rc = $LASTEXITCODE
        if ($rc -eq 0) { return $true }
        $text = ($out -join "`n")
        if ($text -match 'ИСКЛЮЧ') { return $true }
        return $false
    } catch { return $true }
}

$ytThumbPath = '/vi/dQw4w9WgXcQ/hqdefault.jpg'
$ytProbePaths = @{
    'i.ytimg.com'               = $ytThumbPath
    'i1.ytimg.com'              = $ytThumbPath
    'i2.ytimg.com'              = $ytThumbPath
    'i3.ytimg.com'              = $ytThumbPath
    'i4.ytimg.com'              = $ytThumbPath
    'i9.ytimg.com'              = $ytThumbPath
    'img.youtube.com'           = $ytThumbPath
    's.ytimg.com'               = '/yts/img/favicon-vfl8qSV2F.ico'
    'yt3.ggpht.com'             = '/favicon.ico'
    'yt4.ggpht.com'             = '/favicon.ico'
    'yt3.googleusercontent.com' = '/favicon.ico'
}
# Резервные адреса Google Edge: проверяются, только если DNS-пул не дал рабочего.
$ytFallbackIps = @('142.251.147.6', '142.251.154.13', '142.250.197.46', '142.250.150.91')
# Резервные адреса WhatsApp Edge: router DNS отдаёт NXDOMAIN, а публичные DoH
# в этом регионе часто возвращают 157.240.x/31.13.x, которые провайдер режет.
# Эти адреса проверяются тем же TLS-замером и закрепляются только если отвечают.
$waFallbackIps = @('57.145.23.32', '57.145.5.32')
# Резервные адреса Wikimedia: основной адрес www.wikipedia.org у части
# провайдеров периодически теряет пакеты; альтернативные Edge-адреса
# проверяются тем же TLS-замером и закрепляются только если отвечают.
$wikiFallbackIps = @('208.80.153.224', '103.102.166.224', '185.15.58.224')

$targets = @(
    @{ Name = 'YouTube';    Hosts = @('i.ytimg.com', 'i1.ytimg.com', 'i2.ytimg.com', 'i3.ytimg.com', 'i4.ytimg.com', 'i9.ytimg.com', 'img.youtube.com', 's.ytimg.com', 'yt3.ggpht.com', 'yt4.ggpht.com', 'yt3.googleusercontent.com'); Probe = $true },
    @{ Name = 'YouTube сайт'; Hosts = @('www.youtube.com', 'youtube.com', 'm.youtube.com', 'youtu.be') },
    @{ Name = 'Google';     Hosts = @('www.google.com', 'google.com') },
    @{ Name = 'Cloudflare'; Hosts = @('www.cloudflare.com', 'cloudflare.com') },
    @{ Name = 'Modrinth';   Hosts = @('modrinth.com', 'api.modrinth.com', 'cdn.modrinth.com', 'cdn-raw.modrinth.com', 'launcher-files.modrinth.com') },
    @{ Name = 'CurseForge'; Hosts = @('www.curseforge.com', 'api.curseforge.com', 'edge.forgecdn.net', 'mediafilez.forgecdn.net') },
    @{ Name = 'Discord';    Hosts = @('discord.com', 'cdn.discordapp.com', 'media.discordapp.net', 'gateway.discord.gg') },
    @{ Name = 'X';          Hosts = @('x.com', 'www.x.com') },
    @{ Name = 'GitHub';     Hosts = @('github.com', 'raw.githubusercontent.com', 'objects.githubusercontent.com', 'codeload.github.com') },
    @{ Name = 'Twitch';     Hosts = @('www.twitch.tv', 'clips.twitch.tv', 'static-cdn.jtvnw.net') },
    @{ Name = 'Steam';      Hosts = @('store.steampowered.com', 'api.steampowered.com', 'steamcommunity.com') },
    @{ Name = 'Wikipedia';  Hosts = @('www.wikipedia.org', 'wikipedia.org', 'en.wikipedia.org', 'ru.wikipedia.org') },
    @{ Name = 'Instagram';  Hosts = @('www.instagram.com', 'instagram.com', 'static.cdninstagram.com', 'scontent.cdninstagram.com') },
    @{ Name = 'Facebook';   Hosts = @('www.facebook.com', 'facebook.com', 'static.xx.fbcdn.net', 'scontent.xx.fbcdn.net') },
    @{ Name = 'WhatsApp';   Hosts = @('web.whatsapp.com', 'www.whatsapp.com', 'static.whatsapp.net', 'scontent.whatsapp.net', 'mmg.whatsapp.net') }
)

function Write-Log([string]$text) {
    $line = ('[{0}] {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $text)
    $dir = Split-Path -Parent $logFile
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::AppendAllText($logFile, ($line + "`r`n"), (New-Object Text.UTF8Encoding($false)))
    if (-not $Quiet) { Write-Host ('  ' + $text) }
}

function Test-Admin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Test-Engine {
    $pidFile = Join-Path $root 'nekobhod.winpid'
    $any = @(Get-Process -Name winws2 -ErrorAction SilentlyContinue)
    if (Test-Path $pidFile) {
        $saved = ''
        try { $saved = (Get-Content -LiteralPath $pidFile -Raw).Trim() } catch { }
        $num = 0
        if ($saved -and [int]::TryParse($saved, [ref]$num)) {
            if ($any | Where-Object { $_.Id -eq $num }) { return $true }
        }
    }
    return ($any.Count -gt 0)
}

function Get-DohIps([string]$name) {
    $list = New-Object Collections.Generic.List[string]
    $queries = @(
        ('https://1.1.1.1/dns-query?name=' + [uri]::EscapeDataString($name) + '&type=A'),
        ('https://dns.google/resolve?name=' + [uri]::EscapeDataString($name) + '&type=A')
    )
    foreach ($url in $queries) {
        try {
            $req = [Net.HttpWebRequest]::Create($url)
            $req.Accept = 'application/dns-json'
            $req.Proxy = $null
            $req.Timeout = 6000
            $req.ReadWriteTimeout = 6000
            $req.UserAgent = 'NekoBhod/2.1'
            $resp = $req.GetResponse()
            $sr = New-Object IO.StreamReader($resp.GetResponseStream())
            $raw = $sr.ReadToEnd()
            $sr.Close()
            $resp.Close()
            if (-not $raw) { continue }
            $json = $raw | ConvertFrom-Json
            foreach ($ans in @($json.Answer)) {
                if ($ans -and $ans.type -eq 1 -and $ans.data -match '^\d{1,3}(\.\d{1,3}){3}$') {
                    if (-not $list.Contains($ans.data)) { $list.Add($ans.data) }
                }
            }
        } catch { }
        # Опросить оба DoH-сервера: они могут вернуть разные адреса CDN.
    }
    return $list
}

function Get-SystemIps([string]$name) {
    $list = New-Object Collections.Generic.List[string]
    try {
        foreach ($a in [Net.Dns]::GetHostAddresses($name)) {
            if ($a.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) {
                $s = $a.IPAddressToString
                if (-not $list.Contains($s)) { $list.Add($s) }
            }
        }
    } catch { }
    return $list
}

function Resolve-SystemIp([string]$name) {
    try {
        $addrs = [Net.Dns]::GetHostAddresses($name)
        foreach ($a in $addrs) {
            if ($a.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) { return $a.IPAddressToString }
        }
        if ($addrs.Count -gt 0) { return $addrs[0].IPAddressToString }
    } catch { }
    return ''
}

# Замер: TCP + TLS + первый байт ответа. Работает через WinDivert так же,
# как браузер, поэтому показывает реальную картину с включённым обходом.
function Measure-Host([string]$hostName, [string]$ip, [int]$timeoutMs = 6000) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $tcp = New-Object Net.Sockets.TcpClient
    $ssl = $null
    $connect = -1
    $tls = -1
    $ttfb = -1
    $code = '000'
    try {
        $ar = $tcp.BeginConnect($ip, 443, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($timeoutMs)) { throw 'connect timeout' }
        $tcp.EndConnect($ar)
        $connect = [int]$sw.ElapsedMilliseconds
        $tcp.ReceiveTimeout = $timeoutMs
        $tcp.SendTimeout = $timeoutMs
        $cb = [Net.Security.RemoteCertificateValidationCallback] { param($s, $cert, $chain, $errors) $true }
        $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, $cb)
        $ssl.ReadTimeout = $timeoutMs
        $ssl.WriteTimeout = $timeoutMs
        $ssl.AuthenticateAsClient($hostName)
        $tls = [int]$sw.ElapsedMilliseconds - $connect
        $req = "HEAD / HTTP/1.1`r`nHost: $hostName`r`nUser-Agent: Mozilla/5.0`r`nAccept: */*`r`nConnection: close`r`n`r`n"
        $bytes = [Text.Encoding]::ASCII.GetBytes($req)
        $ssl.Write($bytes, 0, $bytes.Length)
        $ssl.Flush()
        $buf = New-Object byte[] 512
        $read = $ssl.Read($buf, 0, $buf.Length)
        $ttfb = [int]$sw.ElapsedMilliseconds - $connect - $tls
        if ($read -le 0) { throw 'empty response' }
        $line = [Text.Encoding]::ASCII.GetString($buf, 0, $read)
        if ($line -match '^HTTP/\d(?:\.\d)?\s+(\d{3})') { $code = $Matches[1] }
    } catch {
        if ($connect -lt 0) { $connect = [int]$sw.ElapsedMilliseconds }
        $code = '000'
    } finally {
        if ($ssl) { try { $ssl.Dispose() } catch { } }
        try { $tcp.Close() } catch { }
    }
    $ok = ($code -ne '000' -and $tls -ge 0 -and $ttfb -ge 0)
    $total = -1
    if ($ok) { $total = $connect + $tls + $ttfb }
    return [pscustomobject]@{
        Ok      = $ok
        Connect = $connect
        Tls     = $tls
        Ttfb    = $ttfb
        Code    = $code
        Ip      = $ip
        Total   = $total
    }
}

# Параллельная проверка IP через curl (настоящий TLS браузера) с запасным
# последовательным вариантом, если nkb.exe или curl.exe недоступны.
function Invoke-Probe([string]$hostName, [string[]]$ips, [int]$timeoutMs = 3500) {
    $list = @($ips | Where-Object { $_ } | Select-Object -Unique)
    if ($list.Count -eq 0) { return $null }
    if (Test-Path -LiteralPath $nkb) {
        $path = '/'
        if ($ytProbePaths.ContainsKey($hostName)) { $path = $ytProbePaths[$hostName] }
        $nkbArgs = @('probe', $hostName, $path, [string]$timeoutMs) + $list
        $probeOut = @()
        $probeRc = 3
        try {
            $probeOut = @(& $nkb @nkbArgs 2>$null)
            $probeRc = $LASTEXITCODE
        } catch { $probeRc = 3 }
        if ($probeRc -eq 0) {
            foreach ($line in $probeOut) {
                if ("$line" -match '^BEST\s+(\S+)\s+(\d+)') {
                    return [pscustomobject]@{ Ip = $Matches[1]; Ms = [int]$Matches[2] }
                }
            }
            return $null
        }
        if ($probeRc -eq 1) { return $null }
    }
    $best = $null
    foreach ($ip in $list) {
        $m = Measure-Host $hostName $ip ([Math]::Min($timeoutMs, 4000))
        if ($m.Ok -and (-not $best -or $m.Total -lt $best.Ms)) {
            $best = [pscustomobject]@{ Ip = $ip; Ms = $m.Total }
        }
    }
    return $best
}

function Test-Tcp([string]$ip, [int]$port = 443, [int]$timeoutMs = 2500) {
    $client = New-Object Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect($ip, $port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($timeoutMs)) { return $false }
        $client.EndConnect($async)
        return $true
    } catch { return $false } finally { $client.Close() }
}

function Get-BaseDomain([string]$name) {
    $parts = $name.Trim('.').Split('.')
    if ($parts.Count -le 2) { return $name.ToLower() }
    return (($parts[$parts.Count - 2]) + '.' + ($parts[$parts.Count - 1])).ToLower()
}

function Get-PinnedIp([string]$name) {
    if (-not (Test-Path $hostsPath)) { return '' }
    foreach ($line in [IO.File]::ReadAllLines($hostsPath)) {
        if ($line -match '^\s*(\d{1,3}(?:\.\d{1,3}){3})\s+([^\s#]+)') {
            if ($Matches[2] -ieq $name) { return $Matches[1] }
        }
    }
    return ''
}

# Перезаписывает только свой блок в hosts. Чужие строки и порядок не трогает.
function Set-HostsPins([hashtable]$pins) {
    $text = ''
    if (Test-Path $hostsPath) { $text = [IO.File]::ReadAllText($hostsPath) }
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = New-Object Collections.Generic.List[string]
    $inside = $false
    foreach ($line in ($text -split "`r?`n")) {
        $t = $line.Trim()
        if ($t -eq '# NekoBhod autofix begin') { $inside = $true; continue }
        if ($t -eq '# NekoBhod autofix end') { $inside = $false; continue }
        if ($inside) { continue }
        if ($line -match '#\s*NekoBhod autofix\s*$') { continue }
        $lines.Add($line)
    }
    while ($lines.Count -gt 0 -and $lines[$lines.Count - 1].Trim() -eq '') { $lines.RemoveAt($lines.Count - 1) }

    $entries = @()
    foreach ($k in ($pins.Keys | Sort-Object)) {
        $ip = $pins[$k]
        if ($ip) { $entries += ($ip + ' ' + $k + ' # NekoBhod autofix') }
    }
    if ($entries.Count -gt 0) {
        $lines.Add('')
        $lines.Add('# NekoBhod autofix begin')
        foreach ($e in $entries) { $lines.Add($e) }
        $lines.Add('# NekoBhod autofix end')
    }
    $body = ($lines -join $nl)
    if (-not $body.EndsWith($nl)) { $body += $nl }
    [IO.File]::WriteAllText($hostsPath, $body, [Text.Encoding]::Default)
}

function Read-Exclude {
    $all = @{}
    $extra = @{}
    $manual = New-Object System.Collections.Generic.List[string]
    if (Test-Path $excludeFile) {
        $section = 'manual'
        foreach ($line in [IO.File]::ReadAllLines($excludeFile)) {
            $t = $line.Trim()
            if ($t -match '^#\s*---\s*added by autofix') { $section = 'extra'; continue }
            if ($t -match '^#\s*---\s*baseline') { $section = 'base'; continue }
            if ($t -match '^#\s*---') { $section = 'manual'; continue }
            if (-not $t -or $t.StartsWith('#')) { continue }
            $d = $t.ToLower()
            $all[$d] = $true
            if ($section -eq 'extra') { $extra[$d] = $true }
            elseif ($section -ne 'base') { if (-not $manual.Contains($d)) { $manual.Add($d) } }
        }
    }
    foreach ($d in $baseline) { $all[$d] = $true }
    return [pscustomobject]@{ All = $all; Extra = $extra; Manual = $manual }
}

function Save-Exclude([hashtable]$extra) {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('# NekoBhod: domains excluded from desync by autofix (comments are ignored).')
    $lines.Add('# Empty by default: Modrinth and CurseForge are bypassed, not excluded.')
    $lines.Add('# --- added by autofix ---')
    foreach ($k in ($extra.Keys | Sort-Object)) { $lines.Add($k) }
    # Ручные исключения и исключения из NekoBhod SDK не теряем при перезаписи.
    $manual = @($exclude.Manual | Where-Object { $_ -and -not $extra.ContainsKey($_) } | Select-Object -Unique)
    if ($manual.Count -gt 0) {
        $lines.Add('# --- NekoBhod SDK / manual ---')
        foreach ($m in $manual) { $lines.Add($m) }
    }
    [IO.File]::WriteAllLines($excludeFile, $lines, (New-Object Text.UTF8Encoding($false)))
}

function Add-ExcludeDomain([string]$domain) {
    $d = $domain.ToLower()
    if ($exclude.All.ContainsKey($d)) { return $false }
    $exclude.All[$d] = $true
    $exclude.Extra[$d] = $true
    return $true
}

function Restart-Engine {
    if ($noRestart) { return $false }
    if (-not (Test-Path $bat)) { return $false }
    try {
        if (Test-Admin) {
            Start-Process -FilePath $bat -ArgumentList '--restart', '--elevated' -WindowStyle Hidden
        } else {
            Start-Process -FilePath $bat -ArgumentList '--restart' -Verb RunAs -WindowStyle Hidden
        }
        return $true
    } catch { return $false }
}

function Show-Status {
    Write-Host ''
    Write-Host '  Автофикс NekoBход'
    Write-Host ''
    if (Test-Path $stateFile) {
        Write-Host '  Состояние:'
        Get-Content -LiteralPath $stateFile -Encoding UTF8 | ForEach-Object { '    ' + $_ }
    } else {
        Write-Host '  Состояние: автофикс ещё не запускался.'
    }
    Write-Host ''
    Write-Host '  Закреплённые адреса (hosts):'
    $pins = @()
    if (Test-Path $hostsPath) {
        $pins = @([IO.File]::ReadAllLines($hostsPath) | Where-Object { $_ -match '#\s*NekoBhod autofix\s*$' })
    }
    if ($pins.Count -eq 0) { Write-Host '    нет' }
    else { $pins | ForEach-Object { '    ' + $_ } }
    Write-Host ''
    Write-Host '  Домены, которые обход не трогает:'
    if (Test-Path $excludeFile) {
        Get-Content -LiteralPath $excludeFile -Encoding UTF8 | Where-Object { $_.Trim() -and -not $_.Trim().StartsWith('#') } | ForEach-Object { '    ' + $_.Trim() }
    } else {
        Write-Host '    файла нет'
    }
    Write-Host ''
    Write-Host '  Последние записи logs\autofix.log:'
    if (Test-Path $logFile) { Get-Content -LiteralPath $logFile -Tail 20 -Encoding UTF8 | ForEach-Object { '    ' + $_ } }
    else { Write-Host '    журнал пуст' }
    Write-Host ''
}

if ($Status) {
    Show-Status
    exit 0
}

if ($Only) {
    $targets = @($targets | Where-Object { $_.Name -like ('*' + $Only + '*') })
    if ($targets.Count -eq 0) {
        Write-Host ('  Неизвестный профиль автофикса: ' + $Only)
        exit 2
    }
}

$admin = Test-Admin
$engine = Test-Engine
$exclude = Read-Exclude
$pins = @{}
if (Test-Path $hostsPath) {
    foreach ($line in [IO.File]::ReadAllLines($hostsPath)) {
        if ($line -match '^\s*(\d{1,3}(?:\.\d{1,3}){3})\s+([^\s#]+).*#\s*NekoBhod autofix\s*$') {
            $pins[$Matches[2]] = $Matches[1]
        }
    }
}

if ($Reset) {
    if (-not $admin) {
        Write-Host '  Нужны права администратора: запустите через меню NekoBход.'
        exit 2
    }
    foreach ($t in $targets) {
        foreach ($h in $t.Hosts) { if ($pins.ContainsKey($h)) { $pins.Remove($h) } }
    }
    Set-HostsPins $pins
    try { & "$env:SystemRoot\System32\ipconfig.exe" /flushdns | Out-Null } catch { }
    Save-Exclude @{}
    $state = @(
        ('time=' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')),
        'mode=reset',
        'pins=0',
        'exclude=0'
    )
    [IO.File]::WriteAllLines($stateFile, $state, (New-Object Text.UTF8Encoding($false)))
    Write-Log 'Сброс: закреплённые адреса и добавленные исключения удалены (базовые оставлены).'
    if ($engine) { if (Restart-Engine) { Write-Log 'Обход перезапущен.' } }
    exit 0
}

$changedPins = 0
$changedYt = 0
$changedExclude = 0
$addedExclude = New-Object Collections.Generic.List[string]

Write-Log ('--- автофикс: обход {0}, права {1}{2} ---' -f $(if ($engine) { 'включён' } else { 'выключен' }), $(if ($admin) { 'админ' } else { 'обычные' }), $(if ($Only) { ', профиль ' + $Only } else { '' }))

if (Test-Path $hostsPath) {
    $backup = Join-Path $root 'logs\hosts.bak'
    try { if (-not (Test-Path $backup)) { Copy-Item $hostsPath $backup -Force } } catch { }
}

foreach ($target in $targets) {
    $useProbe = ($target.Probe -eq $true)
    $problem = @()
    foreach ($h in $target.Hosts) {
        $sysIp = Resolve-SystemIp $h
        if (-not $sysIp) {
            $problem += [pscustomobject]@{ Host = $h; Reason = 'DNS не отдал адрес'; Current = [pscustomobject]@{ Ok = $false; Total = -1 } }
            continue
        }
        if ($useProbe) {
            # Превью YouTube: DNS отдаёт пул Google, часть адресов которого
            # провайдер режет до TLS. Пока адрес не закреплён — закрепляем;
            # закреплённый периодически перепроверяем тем же curl, что и браузер.
            $pinNow = Get-PinnedIp $h
            if (-not $pinNow) {
                $problem += [pscustomobject]@{ Host = $h; Reason = 'адрес не закреплён'; Current = [pscustomobject]@{ Ok = $false; Total = -1 } }
                continue
            }
            $cur = Invoke-Probe $h @($pinNow) 4500
            if (-not $cur) {
                $problem += [pscustomobject]@{ Host = $h; Reason = 'нет ответа'; Current = [pscustomobject]@{ Ok = $false; Total = -1 } }
            } elseif ($cur.Ms -gt 1400) {
                $problem += [pscustomobject]@{ Host = $h; Reason = ('медленно ' + $cur.Ms + ' мс'); Current = [pscustomobject]@{ Ok = $true; Total = $cur.Ms } }
            }
            continue
        }
        $r = Measure-Host $h $sysIp 5000
        if (-not $r.Ok) {
            $problem += [pscustomobject]@{ Host = $h; Reason = 'нет TLS'; Current = $r }
        } elseif ($r.Total -gt 1400) {
            $problem += [pscustomobject]@{ Host = $h; Reason = ('медленно ' + $r.Total + ' мс'); Current = $r }
        }
    }
    if ($problem.Count -eq 0) {
        Write-Log ($target.Name + ': всё отвечает нормально')
        continue
    }

    foreach ($p in $problem) {
        $h = $p.Host
        $candidates = New-Object Collections.Generic.List[string]
        $pinned = Get-PinnedIp $h
        if ($useProbe) {
            foreach ($ip in (Get-SystemIps $h)) { if (-not $candidates.Contains($ip)) { $candidates.Add($ip) } }
            if ($pinned -and -not $candidates.Contains($pinned)) { $candidates.Add($pinned) }
            foreach ($ip in (Get-DohIps $h)) { if (-not $candidates.Contains($ip)) { $candidates.Add($ip) } }
            foreach ($ip in $ytFallbackIps) { if (-not $candidates.Contains($ip)) { $candidates.Add($ip) } }
        } else {
            $sysIp = Resolve-SystemIp $h
            if ($sysIp) { $candidates.Add($sysIp) }
            if ($pinned -and -not $candidates.Contains($pinned)) { $candidates.Add($pinned) }
            foreach ($ip in (Get-DohIps $h)) { if (-not $candidates.Contains($ip)) { $candidates.Add($ip) } }
            if ($target.Name -eq 'WhatsApp') {
                foreach ($ip in $waFallbackIps) { if (-not $candidates.Contains($ip)) { $candidates.Add($ip) } }
            }
            if ($target.Name -eq 'Wikipedia') {
                foreach ($ip in $wikiFallbackIps) { if (-not $candidates.Contains($ip)) { $candidates.Add($ip) } }
            }
        }
        if ($candidates.Count -eq 0) {
            Write-Log ($h + ': адресов нет ни у системы, ни у DoH — пропускаю')
            continue
        }
        $maxCand = 5
        if ($useProbe) { $maxCand = 14 }
        if ($candidates.Count -gt $maxCand) { $candidates = $candidates.GetRange(0, $maxCand) }

        $best = $null
        $tcpOk = $false
        if ($useProbe) {
            $bestTry = Invoke-Probe $h $candidates.ToArray() 3500
            if (-not $bestTry) {
                Start-Sleep -Milliseconds 600
                $bestTry = Invoke-Probe $h $candidates.ToArray() 4500
            }
            if ($bestTry) {
                $best = [pscustomobject]@{ Ip = $bestTry.Ip; M = [pscustomobject]@{ Total = $bestTry.Ms } }
            }
        } else {
            foreach ($ip in $candidates) {
                $m = Measure-Host $h $ip 4000
                if ($m.Ok -and (-not $best -or $m.Total -lt $best.M.Total)) {
                    $best = [pscustomobject]@{ Ip = $ip; M = $m }
                }
                if (-not $tcpOk) { $tcpOk = Test-Tcp $ip }
            }
            if (-not $best) {
                Start-Sleep -Milliseconds 700
                foreach ($ip in $candidates) {
                    $m = Measure-Host $h $ip 5000
                    if ($m.Ok -and (-not $best -or $m.Total -lt $best.M.Total)) {
                        $best = [pscustomobject]@{ Ip = $ip; M = $m }
                    }
                }
                if ($best) { Write-Log ($h + ': со второй попытки отвечает через ' + $best.Ip) }
            }
            if (-not $best) {
                Start-Sleep -Milliseconds 1200
                foreach ($ip in $candidates) {
                    $m = Measure-Host $h $ip 6000
                    if ($m.Ok -and (-not $best -or $m.Total -lt $best.M.Total)) {
                        $best = [pscustomobject]@{ Ip = $ip; M = $m }
                    }
                }
                if ($best) { Write-Log ($h + ': с третьей попытки отвечает через ' + $best.Ip) }
            }
        }

        if (-not $best) {
            if ($useProbe) {
                Write-Log ($h + ': ни один адрес не отдал превью — похоже на блокировку по IP; из обхода не исключаю')
            } elseif ($tcpOk -and $engine) {
                $base = Get-BaseDomain $h
                if ((Test-ProtectedDomain $h) -or (Test-ProtectedDomain $base)) {
                    Write-Log ($h + ': TCP есть, TLS не проходит. ' + $base + ' НЕ исключаю: он должен идти через обход. Перезапустите [3], проверьте покрытие [C] и повторите.')
                } elseif ($exclude.All.ContainsKey($base)) {
                    Write-Log ($h + ': TCP есть, TLS не проходит, но ' + $base + ' уже исключён — проверьте покрытие [C].')
                } elseif (-not (Test-BypassCovered $h)) {
                    Write-Log ($h + ': TCP есть, TLS не проходит, но ' + $base + ' не входит в активные списки обхода — исключать нечего. Добавьте покрытие: [C] или coverage.ps1 -Fix.')
                } elseif (Add-ExcludeDomain $base) {
                    $addedExclude.Add($base)
                    $changedExclude++
                    Write-Log ($h + ': TCP есть, TLS режется обходом — исключил ' + $base + ' из desync')
                } else {
                    Write-Log ($h + ': TCP есть, TLS не проходит, но ' + $base + ' уже исключён')
                }
            } elseif ($tcpOk) {
                Write-Log ($h + ': TCP соединяется, TLS не проходит (обход выключен — проверьте [1])')
            } else {
                Write-Log ($h + ': не отвечает ни по одному адресу (блокировка на уровне IP, нужен VPN)')
            }
            continue
        }

        $curTotal = $p.Current.Total
        $needPin = (-not $p.Current.Ok) -or ($curTotal -gt 700 -and $best.M.Total -lt [math]::Round($curTotal * 0.6))
        if ($needPin) {
            if ($admin) {
                try {
                    $pins[$h] = $best.Ip
                    $changedPins++
                    if ($useProbe) { $changedYt++ }
                    if ($useProbe -and $p.Current.Ok) {
                        Write-Log ('{0}: закрепил {1} ({2} мс) — превью YouTube' -f $h, $best.Ip, $best.M.Total)
                    } else {
                        Write-Log ('{0}: закрепил {1} ({2} мс вместо {3})' -f $h, $best.Ip, $best.M.Total, $(if ($curTotal -gt 0) { $curTotal } else { 'нет ответа' }))
                    }
                } catch {
                    Write-Log ($h + ': не смог записать hosts — ' + $_.Exception.Message)
                }
            } else {
                Write-Log ('{0}: лучший {1} ({2} мс), но для hosts нужны права администратора' -f $h, $best.Ip, $best.M.Total)
            }
        } else {
            if ($useProbe) {
                Write-Log ('{0}: закреплённый адрес в порядке ({1} мс)' -f $h, $curTotal)
            } else {
                Write-Log ('{0}: уже быстро ({1} мс), не трогаю' -f $h, $curTotal)
            }
        }
    }
}

if ($changedPins -gt 0) {
    try { Set-HostsPins $pins } catch { Write-Log ('hosts: ошибка записи — ' + $_.Exception.Message) }
    try { & "$env:SystemRoot\System32\ipconfig.exe" /flushdns | Out-Null } catch { }
}
if ($changedExclude -gt 0) { Save-Exclude $exclude.Extra }

$state = @(
    ('time=' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')),
    ('mode=' + $(if ($Only) { $Only } else { 'all' })),
    ('engine=' + $(if ($engine) { 'on' } else { 'off' })),
    ('pins=' + $changedPins),
    ('exclude=' + $changedExclude)
)
try { [IO.File]::WriteAllLines($stateFile, $state, (New-Object Text.UTF8Encoding($false))) } catch { }

if ($changedExclude -gt 0) {
    Write-Log ('Добавлены исключения: ' + ($addedExclude -join ', '))
}
if ($changedPins -gt 0 -or $changedExclude -gt 0) {
    Write-Log ('Итого: hosts={0}, исключений={1}' -f $changedPins, $changedExclude)
    if ($changedYt -gt 0) {
        Write-Log 'Превью YouTube: адреса закреплены в hosts — обновите вкладку YouTube (Ctrl+F5) или перезапустите браузер.'
    }
    if ($engine -and $changedExclude -gt 0) {
        if (Restart-Engine) { Write-Log 'Обход перезапущен, чтобы применить исключения.' }
        else { Write-Log 'Нужен перезапуск обхода: пункт [3].' }
    }
} else {
    Write-Log 'Итого: всё уже работает, менять нечего.'
}

Write-Host ''
exit 0
