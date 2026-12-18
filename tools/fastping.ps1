param(
    [ValidateSet('status', 'apply', 'remove', 'bench')]
    [string]$Action = 'status',
    [string]$Set = 'all',
    [string]$HostName = '',
    [string]$HostsFile = ''
)

# NekoBход fastping: оптимизация пинга через выбор быстрейшего IP.
#
# Для набора сервисов (Discord, GitHub, Reddit, Faceit, Radmin VPN,
# Minecraft) скрипт получает ВСЕ A-адреса через DNS-over-HTTPS (чтобы
# уже закреплённый hosts не мешал перепроверке), параллельно проверяет
# каждый адрес реальным HTTPS-запросом через curl --resolve и закрепляет
# самый быстрый рабочий адрес в hosts. Каждый набор живёт в своём блоке
# "# NekoBhod fast <Name> begin/end"; чужие строки hosts не трогаются.
#
# Одиночные адреса не закрепляются: у них нечего выбирать, а при смене
# IP провайдером устаревший пин только навредит.
#
# Действия:
#   status  — показать закреплённые блоки (FIXED ... / NOT FIXED)
#   bench   — замерить и показать лучшие адреса, ничего не записывать
#   apply   — замерить и закрепить быстрые адреса
#   remove  — снять закрепление (вернуть обычный DNS)
#
# Наборы (-Set): discord, github, reddit, faceit, radmin, minecraft,
#                games (= faceit + radmin + minecraft), all.
# Для точечного хоста: -Set custom -HostName example.com
#   (блок "# NekoBhod sdk pin <host> begin/end"; см. NekoBhod SDK).
# -HostsFile нужен только для отладки/тестов на копии hosts.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$hostsPath = if ($HostsFile) { $HostsFile } else { Join-Path $env:SystemRoot 'System32\drivers\etc\hosts' }
$isSystemHosts = [string]::IsNullOrEmpty($HostsFile)
$curl = Join-Path $env:SystemRoot 'System32\curl.exe'
$exe = Join-Path $root 'winws2.exe'
$pidFile = Join-Path $root 'nekobhod.winpid'
$logDir = Join-Path $root 'logs'

$setOrder = @('discord', 'github', 'reddit', 'faceit', 'radmin', 'minecraft')
$sets = @{
    discord = @{
        Label = 'Discord'
        Marker = 'Discord'
        Hosts = @(
            'discord.com', 'www.discord.com', 'discordapp.com', 'cdn.discordapp.com',
            'media.discordapp.net', 'images-ext-1.discordapp.net',
            'images-ext-2.discordapp.net', 'discord.gg', 'gateway.discord.gg'
        )
    }
    github = @{
        Label = 'GitHub'
        Marker = 'GitHub'
        Hosts = @(
            'github.com', 'api.github.com', 'codeload.github.com', 'ghcr.io',
            'github.githubassets.com', 'raw.githubusercontent.com',
            'objects.githubusercontent.com', 'gist.githubusercontent.com',
            'avatars.githubusercontent.com', 'camo.githubusercontent.com',
            'media.githubusercontent.com', 'release-assets.githubusercontent.com',
            'github.io', 'githubstatus.com'
        )
    }
    reddit = @{
        Label = 'Reddit'
        Marker = 'Reddit'
        Hosts = @(
            'reddit.com', 'www.reddit.com', 'old.reddit.com', 'new.reddit.com',
            'i.redd.it', 'v.redd.it', 'preview.redd.it', 'external-preview.redd.it',
            'styles.redditmedia.com', 'www.redditstatic.com', 'redditmedia.com'
        )
    }
    faceit = @{
        Label = 'Faceit'
        Marker = 'Faceit'
        Hosts = @(
            'faceit.com', 'www.faceit.com', 'api.faceit.com',
            'assets.faceit-cdn.net', 'distribution.faceit-cdn.net'
        )
    }
    radmin = @{
        Label = 'Radmin VPN'
        Marker = 'Radmin'
        Hosts = @(
            'radmin-vpn.com', 'www.radmin-vpn.com',
            'radmin.com', 'www.radmin.com'
        )
    }
    minecraft = @{
        Label = 'Minecraft'
        Marker = 'Minecraft'
        Hosts = @(
            'api.minecraftservices.com', 'launchermeta.mojang.com',
            'piston-meta.mojang.com', 'piston-data.mojang.com',
            'resources.download.minecraft.net', 'libraries.minecraft.net',
            'sessionserver.mojang.com', 'www.minecraft.net', 'assets.mojang.com',
            'launchercontent.mojang.com', 'files.minecraftforge.net',
            'www.minecraftforge.net', 'maven.fabricmc.net',
            'mc.hypixel.net',
            ([pscustomobject]@{ Name = 'play.cubecraft.net'; Port = 25565; Mode = 'tcp' }),
            'play.hivemc.com'
        )
    }
}

function Say([string]$text) { Write-Host $text }

function Test-Admin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Get-OwnPids {
    $ids = New-Object System.Collections.Generic.List[int]
    if (Test-Path -LiteralPath $pidFile) {
        $raw = (Get-Content -LiteralPath $pidFile -First 1 -ErrorAction SilentlyContinue)
        if ($raw) { $raw = ([string]$raw).Trim() }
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

function Test-HostFormat([string]$name) {
    if (-not $name) { return $false }
    $n = $name.Trim().TrimEnd('.')
    if ($n.Length -eq 0 -or $n.Length -gt 253) { return $false }
    return ($n -match '^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$')
}

function Normalize-Host([string]$name) {
    return $name.Trim().TrimEnd('.').ToLowerInvariant()
}

# "example.com" -> HTTPS :443; "example.com:25565" -> чистый TCP-порт
# (пинг игрового сервера без HTTP).
function Parse-HostSpec([string]$spec) {
    if (-not $spec) { return $null }
    $s = $spec.Trim()
    $port = 443
    $mode = 'https'
    if ($s -match '^([^:]+):(\d{1,5})$') {
        $s = $Matches[1]
        $port = [int]$Matches[2]
        $mode = 'tcp'
        if ($port -lt 1 -or $port -gt 65535) { return $null }
    }
    if (-not (Test-HostFormat $s)) { return $null }
    return [pscustomobject]@{ Name = (Normalize-Host $s); Port = $port; Mode = $mode }
}

function Get-EntrySpec($entry) {
    if ($entry -is [string]) { return (Parse-HostSpec $entry) }
    $name = [string]$entry.Name
    if (-not (Test-HostFormat $name)) { return $null }
    $port = 443
    $mode = 'https'
    if ($entry.PSObject.Properties['Port']) { $port = [int]$entry.Port }
    if ($entry.PSObject.Properties['Mode']) { $mode = [string]$entry.Mode }
    return [pscustomobject]@{ Name = (Normalize-Host $name); Port = $port; Mode = $mode }
}

# Параллельный TCP-connect к кандидатам (для игровых серверов без HTTPS).
function Measure-TcpIps([string]$name, [string[]]$ips, [int]$port = 25565, [int]$timeoutMs = 2600) {
    $items = New-Object System.Collections.Generic.List[object]
    $out = New-Object System.Collections.Generic.List[object]
    $deadline = (Get-Date).AddMilliseconds($timeoutMs)
    foreach ($ip in $ips) {
        $client = $null
        $iar = $null
        $sw = $null
        try {
            $client = New-Object Net.Sockets.TcpClient
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $iar = $client.BeginConnect($ip, $port, $null, $null)
        } catch {
            $client = $null
            $iar = $null
        }
        $items.Add([pscustomobject]@{ Ip = $ip; Client = $client; Iar = $iar; Sw = $sw })
    }
    foreach ($it in $items) {
        $ok = $false
        $ms = -1
        if ($it.Client -and $it.Iar) {
            try {
                $remain = [int][Math]::Max(10, ($deadline - (Get-Date)).TotalMilliseconds)
                if ($it.Iar.AsyncWaitHandle.WaitOne($remain)) {
                    try {
                        $it.Client.EndConnect($it.Iar)
                        $ok = $true
                    } catch { $ok = $false }
                }
            } catch { $ok = $false }
            try {
                $it.Sw.Stop()
                $ms = [int]$it.Sw.ElapsedMilliseconds
            } catch { }
            try { $it.Client.Close() } catch { }
        }
        $out.Add([pscustomobject]@{ Ip = $it.Ip; Ok = $ok; Code = 0; TcpMs = $ms; TtfbMs = $ms })
    }
    return $out.ToArray()
}

function Get-MarkerLabel([string]$key) {
    if ($key -eq 'custom') { return '' }
    if ($sets.ContainsKey($key)) { return $sets[$key].Marker }
    return ''
}

function Get-CustomBegin([string]$name) { return ('# NekoBhod sdk pin ' + $name + ' begin') }
function Get-CustomEnd([string]$name) { return ('# NekoBhod sdk pin ' + $name + ' end') }
function Get-SetBegin([string]$key) { return ('# NekoBhod fast ' + (Get-MarkerLabel $key) + ' begin') }
function Get-SetEnd([string]$key) { return ('# NekoBhod fast ' + (Get-MarkerLabel $key) + ' end') }

function Get-HostsLines {
    if (-not (Test-Path -LiteralPath $hostsPath)) { return @() }
    try { return @([IO.File]::ReadAllLines($hostsPath)) } catch { return @() }
}

function Get-BlockEntries([string]$begin, [string]$end) {
    $map = @{}
    $inside = $false
    foreach ($line in (Get-HostsLines)) {
        $t = $line.Trim()
        if ($t -eq $begin) { $inside = $true; continue }
        if ($t -eq $end) { $inside = $false; continue }
        if ($inside -and $t -match '^\s*(\d{1,3}(?:\.\d{1,3}){3})\s+([^\s#]+)') {
            $map[$Matches[2].ToLowerInvariant()] = $Matches[1]
        }
    }
    return $map
}

function Remove-ExactBlock([string[]]$lines, [string]$begin, [string]$end) {
    $out = New-Object System.Collections.Generic.List[string]
    $inside = $false
    foreach ($line in $lines) {
        $t = $line.Trim()
        if ($inside) {
            if ($t -eq $end) { $inside = $false }
            continue
        }
        if ($t -eq $begin) { $inside = $true; continue }
        $out.Add($line)
    }
    return $out.ToArray()
}

function Remove-AllPinBlocks([string[]]$lines) {
    $out = New-Object System.Collections.Generic.List[string]
    $inside = $false
    $removed = 0
    foreach ($line in $lines) {
        $t = $line.Trim()
        if ($inside) {
            if ($t -match '^# NekoBhod (?:fast \S.*|sdk pin \S.*) end$') { $inside = $false }
            continue
        }
        if ($t -match '^# NekoBhod (?:fast \S.*|sdk pin \S.*) begin$') { $inside = $true; $removed++; continue }
        $out.Add($line)
    }
    return [pscustomobject]@{ Lines = $out.ToArray(); Removed = $removed }
}

function Get-HostsEncoding {
    if ($isSystemHosts) { return [Text.Encoding]::Default }
    return (New-Object Text.UTF8Encoding($false))
}

function Save-HostsLines([string[]]$lines) {
    $trimmed = New-Object System.Collections.Generic.List[string]
    foreach ($l in $lines) { $trimmed.Add($l) }
    while ($trimmed.Count -gt 0 -and $trimmed[$trimmed.Count - 1].Trim() -eq '') {
        $trimmed.RemoveAt($trimmed.Count - 1)
    }
    $text = (($trimmed.ToArray()) -join "`r`n")
    if ($trimmed.Count -gt 0) { $text += "`r`n" }
    $dir = Split-Path -Parent $hostsPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    [IO.File]::WriteAllText($hostsPath, $text, (Get-HostsEncoding))
}

function Backup-SystemHosts {
    if (-not $isSystemHosts) { return }
    try {
        if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        $bak = Join-Path $logDir 'hosts.bak'
        if (-not (Test-Path -LiteralPath $bak)) {
            if (Test-Path -LiteralPath $hostsPath) { Copy-Item -LiteralPath $hostsPath -Destination $bak -Force }
        }
    } catch { }
}

function Flush-Dns {
    try { & (Join-Path $env:SystemRoot 'System32\ipconfig.exe') /flushdns 2>$null | Out-Null } catch { }
}

function Write-PinsBlock([string]$key, [string]$customHost, [object[]]$pins) {
    # pins: массив [pscustomobject]@{ Name = 'host'; Ip = '1.2.3.4' } в нужном порядке.
    $begin = if ($key -eq 'custom') { Get-CustomBegin $customHost } else { Get-SetBegin $key }
    $end = if ($key -eq 'custom') { Get-CustomEnd $customHost } else { Get-SetEnd $key }
    Backup-SystemHosts
    $lines = @(Get-HostsLines)
    $rest = @(Remove-ExactBlock $lines $begin $end)
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($l in $rest) { $list.Add($l) }
    while ($list.Count -gt 0 -and $list[$list.Count - 1].Trim() -eq '') {
        $list.RemoveAt($list.Count - 1)
    }
    if ($list.Count -gt 0) { $list.Add('') }
    $list.Add($begin)
    foreach ($p in $pins) { $list.Add(($p.Ip + ' ' + $p.Name)) }
    $list.Add($end)
    Save-HostsLines ($list.ToArray())
    Flush-Dns
}

function Get-DohIps([string]$name) {
    $ips = New-Object System.Collections.Generic.List[string]
    $urls = @(
        ('https://1.1.1.1/dns-query?name=' + [uri]::EscapeDataString($name) + '&type=A'),
        ('https://dns.google/resolve?name=' + [uri]::EscapeDataString($name) + '&type=A')
    )
    foreach ($url in $urls) {
        try {
            $req = [Net.HttpWebRequest]::Create($url)
            $req.Accept = 'application/dns-json'
            $req.Proxy = $null
            $req.Timeout = 3500
            $req.ReadWriteTimeout = 3500
            $req.UserAgent = 'NekoBhod/2.8'
            $resp = $req.GetResponse()
            $sr = New-Object IO.StreamReader($resp.GetResponseStream())
            $raw = $sr.ReadToEnd()
            $sr.Close()
            $resp.Close()
            if (-not $raw) { continue }
            $json = $raw | ConvertFrom-Json
            foreach ($ans in @($json.Answer)) {
                if ($ans.type -eq 1 -and ([string]$ans.data) -match '^\d{1,3}(?:\.\d{1,3}){3}$') {
                    $ip = [string]$ans.data
                    if (-not $ips.Contains($ip)) { $ips.Add($ip) }
                }
            }
            if ($ips.Count -gt 0) { break }
        } catch { }
    }
    return @($ips)
}

function Get-Candidates([string]$name) {
    $ips = @(Get-DohIps $name)
    if ($ips.Count -eq 0) {
        try {
            $addrs = [Net.Dns]::GetHostAddresses($name)
            foreach ($a in @($addrs)) {
                if ($a.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) {
                    $ip = $a.IPAddressToString
                    if ($ips -notcontains $ip) { $ips += $ip }
                }
            }
        } catch { }
    }
    return @($ips | Sort-Object -Unique)
}

function Parse-Double([string]$s) {
    if (-not $s) { return -1.0 }
    $v = 0.0
    if ([double]::TryParse($s.Replace(',', '.'), [Globalization.NumberStyles]::Float,
            [Globalization.CultureInfo]::InvariantCulture, [ref]$v)) {
        return $v
    }
    return -1.0
}

# Параллельно проверяет все IP одного хоста. Возвращает массив объектов
# @{ Ip; Ok; Code; TcpMs; TtfbMs } (по одному на IP, в порядке входа).
function Measure-Ips([string]$name, [string[]]$ips, [string]$path = '/') {
    $out = New-Object System.Collections.Generic.List[object]
    if (-not $ips -or $ips.Count -eq 0) { return @() }
    $procs = New-Object System.Collections.Generic.List[object]
    $deadline = (Get-Date).AddMilliseconds(6500)
    foreach ($ip in $ips) {
        $p = $null
        try {
            $psi = New-Object Diagnostics.ProcessStartInfo
            $psi.FileName = $curl
            $psi.Arguments = '--ssl-no-revoke --noproxy "*" --ipv4 -s -o NUL ' +
                '-w "%{http_code} %{time_connect} %{time_starttransfer}" ' +
                '--resolve "' + $name + ':443:' + $ip + '" ' +
                '--connect-timeout 3 --max-time 5 "https://' + $name + $path + '"'
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
            $p = [Diagnostics.Process]::Start($psi)
        } catch { $p = $null }
        $procs.Add([pscustomobject]@{ Ip = $ip; Proc = $p })
    }
    foreach ($entry in $procs) {
        $p = $entry.Proc
        if (-not $p) { continue }
        try {
            $remain = [int][Math]::Max(50, ($deadline - (Get-Date)).TotalMilliseconds)
            if (-not $p.WaitForExit($remain)) {
                try { $p.Kill() } catch { }
                try { [void]$p.WaitForExit(400) } catch { }
            }
        } catch { }
    }
    foreach ($entry in $procs) {
        $ip = $entry.Ip
        $p = $entry.Proc
        $res = [pscustomobject]@{ Ip = $ip; Ok = $false; Code = 0; TcpMs = -1; TtfbMs = -1 }
        if ($p) {
            try {
                $stdout = $p.StandardOutput.ReadToEnd()
                [void]$p.StandardError.ReadToEnd()
                $m = [regex]::Match([string]$stdout, '^\s*(\d{3})\s+([0-9.,]+)\s+([0-9.,]+)')
                if ($m.Success) {
                    $code = [int]$m.Groups[1].Value
                    $tcp = Parse-Double $m.Groups[2].Value
                    $ttfb = Parse-Double $m.Groups[3].Value
                    if ($tcp -ge 0 -and $ttfb -ge 0) {
                        $res.Code = $code
                        $res.TcpMs = [int][Math]::Round($tcp * 1000)
                        $res.TtfbMs = [int][Math]::Round($ttfb * 1000)
                        if ($code -ge 100 -and $code -lt 500) { $res.Ok = $true }
                    }
                }
            } catch { } finally { try { $p.Dispose() } catch { } }
        }
        $out.Add($res)
    }
    return $out.ToArray()
}

# Выбирает лучший IP для хоста (кэширует пулы одинаковых адресов).
function Select-BestIp([string]$name, [hashtable]$poolCache, [string]$mode = 'https', [int]$port = 443) {
    $cands = @(Get-Candidates $name)
    if ($cands.Count -eq 0) {
        return [pscustomobject]@{ Status = 'none'; Ip = ''; Code = 0; TcpMs = -1; TtfbMs = -1 }
    }
    if ($cands.Count -eq 1) {
        return [pscustomobject]@{ Status = 'single'; Ip = $cands[0]; Code = 0; TcpMs = -1; TtfbMs = -1 }
    }
    $key = ($mode + ':' + $port + ':' + ($cands -join ','))
    if ($poolCache.ContainsKey($key)) {
        $cached = $poolCache[$key]
        if ($cands -contains $cached) {
            if ($mode -eq 'tcp') {
                $verify = @(Measure-TcpIps $name @($cached) $port)
            } else {
                $verify = @(Measure-Ips $name @($cached))
            }
            if ($verify.Count -gt 0 -and $verify[0].Ok) {
                $v = $verify[0]
                return [pscustomobject]@{ Status = 'pinned'; Ip = $cached; Code = $v.Code; TcpMs = $v.TcpMs; TtfbMs = $v.TtfbMs }
            }
        }
    }
    if ($mode -eq 'tcp') {
        $res = @(Measure-TcpIps $name $cands $port)
    } else {
        $res = @(Measure-Ips $name $cands)
    }
    $alive = @($res | Where-Object { $_.Ok } | Sort-Object TtfbMs, TcpMs)
    if ($alive.Count -eq 0) {
        return [pscustomobject]@{ Status = 'none'; Ip = ''; Code = 0; TcpMs = -1; TtfbMs = -1 }
    }
    $best = $alive[0]
    $poolCache[$key] = $best.Ip
    return [pscustomobject]@{ Status = 'pinned'; Ip = $best.Ip; Code = $best.Code; TcpMs = $best.TcpMs; TtfbMs = $best.TtfbMs }
}

function Resolve-SetKeys([string]$name) {
    $n = ([string]$name).Trim().ToLowerInvariant()
    if (-not $n) { $n = 'all' }
    if ($n -eq 'all') { return @($setOrder) }
    if ($n -eq 'games') { return @('faceit', 'radmin', 'minecraft') }
    if ($sets.ContainsKey($n)) { return @($n) }
    return $null
}

function Get-LabelFor([string]$key) {
    if ($key -eq 'custom') { return 'Хост' }
    return $sets[$key].Label
}

# Закрепление/замер для одного набора. Если $write=$false — только замер.
function Invoke-SetProcess([string]$key, $customSpec, [bool]$write, [hashtable]$poolCache) {
    $label = Get-LabelFor $key
    $customHost = if ($customSpec) { $customSpec.Name } else { '' }
    $entries = if ($key -eq 'custom') { @($customSpec) } else { @($sets[$key].Hosts) }
    $mode = if ($write) { 'Оптимизация пинга' } else { 'Замер кандидатов (без записи)' }
    Say ''
    Say ('  {0}: {1}' -f $mode, $label)
    if ($key -eq 'custom') {
        $suffix = if ($customSpec.Mode -eq 'tcp') { ' (TCP ' + $customSpec.Port + ')' } else { ' (HTTPS 443)' }
        Say ('  Хост: ' + $customHost + $suffix)
    }
    $pins = New-Object System.Collections.Generic.List[object]
    $found = 0
    foreach ($entry in $entries) {
        $spec = if ($key -eq 'custom') { $entry } else { Get-EntrySpec $entry }
        if (-not $spec) { continue }
        $name = $spec.Name
        $disp = if ($spec.Mode -eq 'tcp' -and $spec.Port -ne 443) { $name + ':' + $spec.Port } else { $name }
        $r = Select-BestIp $name $poolCache $spec.Mode $spec.Port
        if ($r.Status -eq 'pinned') {
            $found++
            $pins.Add([pscustomobject]@{ Name = $name; Ip = $r.Ip })
            if ($spec.Mode -eq 'tcp') {
                Say ('  {0,-34} -> {1,-15} {2,4} мс (TCP {3} мс, порт {4})' -f $disp, $r.Ip, $r.TtfbMs, $r.TcpMs, $spec.Port)
            } else {
                Say ('  {0,-34} -> {1,-15} {2,4} мс (TCP {3} мс, HTTP {4})' -f $disp, $r.Ip, $r.TtfbMs, $r.TcpMs, $r.Code)
            }
        } elseif ($r.Status -eq 'single') {
            Say ('  {0,-34} -> один адрес DNS ({1}), закреплять нечего' -f $disp, $r.Ip)
        } else {
            Say ('  {0,-34} -> нет рабочего адреса' -f $disp)
        }
    }
    if ($write) {
        if ($pins.Count -gt 0) {
            Write-PinsBlock $key $customHost ($pins.ToArray())
            Say ('  Закреплено адресов: {0} (блок hosts обновлён).' -f $pins.Count)
        } else {
            Say '  Не найдено рабочих адресов для закрепления — hosts не изменён.'
        }
    } else {
        Say ('  Быстрых адресов найдено: {0} (hosts не изменялся).' -f $found)
    }
    return $pins.Count
}

# ------------------------------------------------------------------ проверки

if ($Action -eq 'apply' -or $Action -eq 'remove') {
    if ($isSystemHosts -and -not (Test-Admin)) {
        Write-Host 'ERROR: administrator rights are required'
        exit 5
    }
}

if ($Action -eq 'apply' -and $isSystemHosts -and -not (Test-OwnEngine)) {
    Write-Host 'ERROR: NekoBход не запущен. Сначала включите обход пунктом [1].'
    exit 3
}

if ($Action -eq 'status') {
    $setKeys = @(Resolve-SetKeys $Set)
    if ($Set.Trim().ToLowerInvariant() -eq 'custom') {
        $spec = Parse-HostSpec $HostName
        if (-not $spec) {
            Write-Host 'ERROR: укажите хост: -Set custom -HostName example.com[:25565]'
            exit 2
        }
        $ch = $spec.Name
        $map = Get-BlockEntries (Get-CustomBegin $ch) (Get-CustomEnd $ch)
        if ($map.Count -gt 0) {
            $first = $map.GetEnumerator() | Sort-Object Value | Select-Object -First 1
            Write-Host ('FIXED {0} hosts, first {1} {2}' -f $map.Count, $first.Value, $first.Key)
            exit 0
        }
        Write-Host 'NOT FIXED'
        exit 1
    }
    if (-not $setKeys) {
        Write-Host ('ERROR: неизвестный набор: ' + $Set)
        exit 2
    }
    $singleLine = ($setKeys.Count -eq 1) -or ($Set.Trim().ToLowerInvariant() -eq 'games')
    $total = 0
    $allMap = @{}
    if ($singleLine) {
        foreach ($k in $setKeys) {
            $map = Get-BlockEntries (Get-SetBegin $k) (Get-SetEnd $k)
            foreach ($e in $map.GetEnumerator()) { $allMap[$e.Key] = $e.Value }
        }
        $total = $allMap.Count
        if ($total -gt 0) {
            $first = $allMap.GetEnumerator() | Sort-Object Value | Select-Object -First 1
            Write-Host ('FIXED {0} hosts, first {1} {2}' -f $total, $first.Value, $first.Key)
            exit 0
        }
        Write-Host 'NOT FIXED'
        exit 1
    }
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($k in $setOrder) {
        $map = Get-BlockEntries (Get-SetBegin $k) (Get-SetEnd $k)
        if ($map.Count -gt 0) {
            $total += $map.Count
            $first = $map.GetEnumerator() | Sort-Object Value | Select-Object -First 1
            $lines.Add(('FIXED {0,-9} {1} hosts, first {2} {3}' -f $sets[$k].Label, $map.Count, $first.Value, $first.Key))
        }
    }
    # точечные SDK-пины
    $custom = @{}
    $insideName = ''
    foreach ($l in (Get-HostsLines)) {
        $t = $l.Trim()
        $m = [regex]::Match($t, '^# NekoBhod sdk pin (.+) begin$')
        if ($m.Success) { $insideName = $m.Groups[1].Value; continue }
        if ($insideName) {
            if ($t -eq ('# NekoBhod sdk pin ' + $insideName + ' end')) { $insideName = ''; continue }
            if ($t -match '^\s*(\d{1,3}(?:\.\d{1,3}){3})\s+([^\s#]+)') {
                $hn = $Matches[2].ToLowerInvariant()
                if (-not $custom.ContainsKey($hn)) { $custom[$hn] = $Matches[1] }
            }
        }
    }
    foreach ($e in $custom.GetEnumerator()) {
        $total++
        $lines.Add(('FIXED host      {0} -> {1}' -f $e.Key, $e.Value))
    }
    if ($total -gt 0) {
        $lines | ForEach-Object { Write-Host $_ }
        exit 0
    }
    Write-Host 'NOT FIXED'
    exit 1
}

if (-not (Test-Path -LiteralPath $curl)) {
    Write-Host 'ERROR: не найден curl.exe (нужен Windows 10/11 или обновлённый Win7).'
    exit 3
}

if ($Action -eq 'remove') {
    $keys = @(Resolve-SetKeys $Set)
    $isCustom = ($Set.Trim().ToLowerInvariant() -eq 'custom')
    if ($isCustom) {
        $spec = Parse-HostSpec $HostName
        if (-not $spec) {
            Write-Host 'ERROR: укажите хост: -Set custom -HostName example.com[:25565]'
            exit 2
        }
        $ch = $spec.Name
        $lines = @(Get-HostsLines)
        $rest = @(Remove-ExactBlock $lines (Get-CustomBegin $ch) (Get-CustomEnd $ch))
        Save-HostsLines $rest
        Flush-Dns
        Write-Host ('REMOVED pin ' + $ch)
        exit 0
    }
    if (-not $keys -and $Set.Trim().ToLowerInvariant() -ne 'all') {
        Write-Host ('ERROR: неизвестный набор: ' + $Set)
        exit 2
    }
    $lines = @(Get-HostsLines)
    if ($Set.Trim().ToLowerInvariant() -eq 'all') {
        $r = Remove-AllPinBlocks $lines
        Save-HostsLines $r.Lines
        Flush-Dns
        Write-Host ('REMOVED {0} blocks' -f $r.Removed)
        exit 0
    }
    $removed = 0
    foreach ($k in $keys) {
        $before = $lines.Count
        $lines = @(Remove-ExactBlock $lines (Get-SetBegin $k) (Get-SetEnd $k))
        if ($lines.Count -ne $before) { $removed++ }
    }
    Save-HostsLines $lines
    Flush-Dns
    Write-Host ('REMOVED {0} blocks' -f $removed)
    exit 0
}

# apply / bench
$isCustom = ($Set.Trim().ToLowerInvariant() -eq 'custom')
$customSpec = $null
if ($isCustom) {
    $customSpec = Parse-HostSpec $HostName
    if (-not $customSpec) {
        Write-Host 'ERROR: укажите хост: -Set custom -HostName example.com[:25565]'
        exit 2
    }
    $keys = @('custom')
} else {
    $keys = @(Resolve-SetKeys $Set)
    if ($keys.Count -eq 0 -or -not $keys[0]) {
        Write-Host ('ERROR: неизвестный набор: ' + $Set)
        exit 2
    }
}

if ($Action -eq 'bench' -and $isSystemHosts -and -not (Test-OwnEngine)) {
    Say ''
    Say '  Внимание: обход не запущен — замер идёт без NekoBход и может быть неточным.'
}

$poolCache = @{}
$totalPins = 0
if ($Action -eq 'apply') {
    Say ''
    Say '  Замер адресов и закрепление самого быстрого в hosts'
    Say '  (HTTPS через curl --resolve и TCP для игровых портов; DNS-over-HTTPS)'
}
foreach ($k in $keys) {
    $count = Invoke-SetProcess $k $customSpec ($Action -eq 'apply') $poolCache
    $totalPins += $count
}
Say ''
if ($Action -eq 'apply') {
    if ($totalPins -gt 0) {
        Say ('  FIXED {0} hosts' -f $totalPins)
        Say '  Готово. Чтобы вернуть обычный DNS: unpin{} в SDK или fastping.ps1 -Action remove.'
        exit 0
    }
    Say '  Не удалось закрепить ни одного адреса.'
    exit 1
} else {
    if ($totalPins -gt 0) { exit 0 }
    exit 1
}
