param(
    [string]$Exec = '',
    [switch]$NoBanner
)

# NekoBhod SDK v2.8 — короткая консоль тонкой настройки.
#
# Формат команд:  команда{аргумент}, например writehere{privet}, del{vr}.
# Несколько команд в строке: через + или ; (вне фигурных скобок).
# Комментарии: # до конца строки. Макросы: def{имя=команды}, $1..$9, $*.
# Полное руководство: docs\sdk.md. Запуск: NekoSDK.bat или меню [N].
# Совместимо с Windows 7 SP1 + PowerShell 5.1 (без ANSI-цветов, Write-Host).

$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 } catch { }

$root = Split-Path -Parent $PSScriptRoot
$bat = Join-Path $root 'nekobhod.bat'
$fastping = Join-Path $PSScriptRoot 'fastping.ps1'
$latency = Join-Path $PSScriptRoot 'latency.ps1'
$autofix = Join-Path $PSScriptRoot 'autofix.ps1'
$updLists = Join-Path $PSScriptRoot 'update-lists.ps1'
$listsDir = Join-Path $root 'lists'
$configDir = Join-Path $root 'config'
$logsDir = Join-Path $root 'logs'
$macrosFile = Join-Path $configDir 'sdk.macros'
$logFile = Join-Path $logsDir 'sdk.log'
$hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$excludeHostFile = Join-Path $listsDir 'hostlist-exclude.txt'
$excludeIpFile = Join-Path $listsDir 'ipset-exclude.txt'
$curl = Join-Path $env:SystemRoot 'System32\curl.exe'
$script:Version = '2.8'
$script:utf8 = New-Object Text.UTF8Encoding($false)
$script:macros = @{}
$script:ShouldExit = $false
$script:LastOk = $true
$script:RunDepth = 0

$script:listNames = [ordered]@{
    nekobhod = 'hostlist-nekobhod.txt'
    games    = 'hostlist-games.txt'
    cloud    = 'hostlist-cloud.txt'
    youtube  = 'hostlist-youtube.txt'
    ai       = 'hostlist-ai.txt'
    auto     = 'hostlist-auto.txt'
}

$script:CoreVerbs = @(
    'help', 'ver', 'version', 'about', 'status', 'start', 'stop', 'restart',
    'ping', 'test', 'opt', 'apply', 'bench', 'pin', 'unpin', 'unopt', 'remove',
    'add', 'del', 'skip', 'unskip', 'skipip', 'unskipip', 'show', 'autofix',
    'lists', 'run', 'writehere', 'say', 'echo', 'print', 'clear', 'cls',
    'exit', 'quit', 'q', 'def', 'undef', 'defs', 'macros'
)

foreach ($d in @($listsDir, $configDir, $logsDir)) {
    if (-not (Test-Path -LiteralPath $d)) {
        try { New-Item -ItemType Directory -Path $d -Force | Out-Null } catch { }
    }
}

# ------------------------------------------------------------------ вывод

function Write-Ok([string]$t) { Write-Host ('  [ok] ' + $t) -ForegroundColor Green }
function Write-Info([string]$t) { Write-Host ('  ' + $t) -ForegroundColor Gray }
function Write-Warn([string]$t) { Write-Host ('  [!] ' + $t) -ForegroundColor Yellow }
function Write-Err([string]$t) { Write-Host ('  [x] ' + $t) -ForegroundColor Red }

function Write-SdkLog([string]$text) {
    try {
        $line = ('[{0}] {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $text)
        [IO.File]::AppendAllText($logFile, $line + "`r`n", $script:utf8)
    } catch { }
}

function Test-Admin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $pr = New-Object Security.Principal.WindowsPrincipal($id)
        return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

# ------------------------------------------------------------------ макросы

function Load-Macros {
    $script:macros = @{}
    if (-not (Test-Path -LiteralPath $macrosFile)) { return }
    try {
        foreach ($ln in [IO.File]::ReadAllLines($macrosFile, $script:utf8)) {
            $t = $ln.Trim()
            if (-not $t -or $t.StartsWith('#')) { continue }
            $eq = $t.IndexOf('=')
            if ($eq -lt 1) { continue }
            $name = $t.Substring(0, $eq).Trim().ToLowerInvariant()
            $body = $t.Substring($eq + 1).Trim()
            if ($name -and $body) { $script:macros[$name] = $body }
        }
    } catch { }
}

function Save-Macros {
    if (Test-Path -LiteralPath $macrosFile) {
        try { Copy-Item -LiteralPath $macrosFile -Destination ($macrosFile + '.bak') -Force -ErrorAction SilentlyContinue } catch { }
    }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('# NekoBhod SDK: пользовательские макросы (name=команды)')
    foreach ($k in ($script:macros.Keys | Sort-Object)) { $lines.Add($k + '=' + $script:macros[$k]) }
    [IO.File]::WriteAllLines($macrosFile, $lines, $script:utf8)
}

# ------------------------------------------------------------------ домены и списки

function Test-DomainName([string]$d) {
    if (-not $d) { return $false }
    if ($d.Length -lt 3 -or $d.Length -gt 253) { return $false }
    if ($d.StartsWith('.') -or $d.EndsWith('.')) { return $false }
    if ($d -notmatch '^[A-Za-z0-9](?:[A-Za-z0-9_-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9_-]{0,61}[A-Za-z0-9])?)+$') { return $false }
    $tld = $d.Substring($d.LastIndexOf('.') + 1)
    if ($tld -notmatch '^[A-Za-z]{2,63}$' -and $tld -notmatch '^xn--[A-Za-z0-9-]{2,59}$') { return $false }
    return $true
}

function Test-DomainToken([string]$t) {
    if (-not $t) { return $false }
    return ($t -match '^[a-z0-9](?:[a-z0-9_-]{0,61}[a-z0-9])?$')
}

function Get-ListFiles {
    return @(Get-ChildItem -LiteralPath $listsDir -Filter 'hostlist-*.txt' -ErrorAction SilentlyContinue | Sort-Object Name)
}

function Resolve-ListKey([string]$key) {
    $k = ([string]$key).Trim().ToLowerInvariant()
    if (-not $k) { return '' }
    if ($script:listNames.Contains($k)) {
        $p = Join-Path $listsDir $script:listNames[$k]
        if (Test-Path -LiteralPath $p) { return $p }
        return ''
    }
    $cand = Join-Path $listsDir $k
    if (Test-Path -LiteralPath $cand) { return $cand }
    if (-not $k.EndsWith('.txt')) {
        $cand2 = Join-Path $listsDir ($k + '.txt')
        if (Test-Path -LiteralPath $cand2) { return $cand2 }
    }
    return ''
}

function Read-TextInfo([string]$path) {
    $raw = [IO.File]::ReadAllText($path, $script:utf8)
    $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
    $trail = $raw.EndsWith("`n")
    $lines = @([IO.File]::ReadAllLines($path, $script:utf8))
    return [pscustomobject]@{ Raw = $raw; NewLine = $nl; Trail = $trail; Lines = $lines }
}

function Write-LinesKeepNl([string]$path, [string[]]$lines, [string]$nl, [bool]$trail) {
    $text = ($lines -join $nl)
    if ($trail -and $text.Length -gt 0) { $text += $nl }
    [IO.File]::WriteAllText($path, $text, $script:utf8)
}

function Backup-File([string]$path) {
    try {
        if (Test-Path -LiteralPath $path) { Copy-Item -LiteralPath $path -Destination ($path + '.bak') -Force -ErrorAction SilentlyContinue }
    } catch { }
}

function Get-AutoBlockMask([string[]]$lines) {
    $mask = New-Object bool[] $lines.Count
    $inside = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $t = ([string]$lines[$i]).TrimStart()
        if ($t.StartsWith('# >>> NekoBhod auto:')) { $inside = $true; $mask[$i] = $true; continue }
        if ($t.StartsWith('# <<< NekoBhod auto:')) { $inside = $false; $mask[$i] = $true; continue }
        if ($inside) { $mask[$i] = $true }
    }
    return ,$mask
}

function Split-RawArgs([string]$raw) {
    if ($null -eq $raw) { return @() }
    $s = $raw.Trim()
    if (-not $s) { return @() }
    return @($s -split '\|' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
}

function Split-Commands([string]$line) {
    $out = New-Object System.Collections.Generic.List[string]
    $sb = New-Object System.Text.StringBuilder
    $depth = 0
    $n = $line.Length
    for ($i = 0; $i -lt $n; $i++) {
        $ch = $line[$i]
        if ($ch -eq '{') { $depth++; [void]$sb.Append($ch); continue }
        if ($ch -eq '}') {
            $depth--
            if ($depth -lt 0) { throw 'лишняя закрывающая скобка }' }
            [void]$sb.Append($ch)
            continue
        }
        if ($depth -eq 0 -and $ch -eq '#') { break }
        if ($depth -eq 0 -and ($ch -eq ';' -or $ch -eq '+')) {
            $seg = $sb.ToString().Trim()
            if ($seg) { $out.Add($seg) }
            [void]$sb.Clear()
            continue
        }
        [void]$sb.Append($ch)
    }
    if ($depth -ne 0) { throw 'не закрыта фигурная скобка {' }
    $seg = $sb.ToString().Trim()
    if ($seg) { $out.Add($seg) }
    return $out.ToArray()
}

function Parse-Segment([string]$seg) {
    $s = $seg.Trim()
    $idx = $s.IndexOf('{')
    if ($idx -lt 0) {
        return @{ Verb = $s.ToLowerInvariant(); Args = $null }
    }
    $verb = $s.Substring(0, $idx).Trim().ToLowerInvariant()
    if (-not $verb) { throw 'нет имени команды перед {' }
    if ($verb -notmatch '^[a-z][a-z0-9_-]*$') { throw ('недопустимое имя команды: ' + $verb) }
    $rest = $s.Substring($idx).Trim()
    if (-not $rest.StartsWith('{')) { throw 'ожидалась скобка {' }
    $depth = 0
    for ($i = 0; $i -lt $rest.Length; $i++) {
        $c = $rest[$i]
        if ($c -eq '{') { $depth++ }
        elseif ($c -eq '}') {
            $depth--
            if ($depth -eq 0 -and $i -ne ($rest.Length - 1)) { throw 'лишний текст после }' }
        }
    }
    if ($depth -ne 0) { throw 'не закрыта фигурная скобка {' }
    $rawArgs = $rest.Substring(1, $rest.Length - 2)
    return @{ Verb = $verb; Args = $rawArgs }
}

# ------------------------------------------------------------------ правки списков

function Add-Domain([string]$spec) {
    $spec = ([string]$spec).Trim()
    if (-not $spec) { Write-Err 'укажите домен: add{example.com} или add{games:minecraft.net}'; $script:LastOk = $false; return }
    $listKey = 'nekobhod'
    $domain = $spec
    if ($spec -notmatch '^[a-z]+://') {
        $colon = $spec.IndexOf(':')
        if ($colon -gt 0) {
            $prefix = $spec.Substring(0, $colon).Trim().ToLowerInvariant()
            $maybe = $spec.Substring($colon + 1).Trim()
            if ($maybe) {
                if (-not $script:listNames.Contains($prefix)) {
                    Write-Err ('неизвестный список «' + $prefix + '». Доступно: ' + (($script:listNames.Keys | Sort-Object) -join ', '))
                    $script:LastOk = $false; return
                }
                $listKey = $prefix
                $domain = $maybe
            }
        }
    }
    $domain = $domain.Trim().TrimEnd('.').ToLowerInvariant()
    if (-not (Test-DomainName $domain)) {
        Write-Err ('«' + $domain + '» не похоже на домен (пример: add{example.com})')
        $script:LastOk = $false; return
    }
    $target = Resolve-ListKey $listKey
    if (-not $target) {
        Write-Err ('не найден файл списка для «' + $listKey + '»')
        $script:LastOk = $false; return
    }
    foreach ($f in (Get-ListFiles)) {
        $exists = $false
        foreach ($ln in [IO.File]::ReadAllLines($f.FullName, $script:utf8)) {
            $t = $ln.Trim()
            if (-not $t -or $t.StartsWith('#')) { continue }
            if ($t.TrimStart([char[]]'^!').ToLowerInvariant() -eq $domain) { $exists = $true; break }
        }
        if ($exists) {
            if ($f.FullName -ieq $target) { Write-Info ($domain + ' уже есть в ' + $f.Name); $script:LastOk = $true; return }
            Write-Info ($domain + ' уже есть в ' + $f.Name + ' — добавлять не нужно')
            $script:LastOk = $true; return
        }
    }
    try {
        Backup-File $target
        $text = [IO.File]::ReadAllText($target, $script:utf8)
        $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
        if ($text.Length -gt 0 -and -not $text.EndsWith("`n")) { $text += $nl }
        $text += ($domain + $nl)
        [IO.File]::WriteAllText($target, $text, $script:utf8)
        Write-Ok ('добавлено: ' + $domain + ' -> ' + [IO.Path]::GetFileName($target))
        Write-SdkLog ('add ' + $domain + ' -> ' + [IO.Path]::GetFileName($target))
        $script:LastOk = $true
    } catch {
        Write-Err ('не удалось записать ' + [IO.Path]::GetFileName($target) + ': ' + $_.Exception.Message)
        $script:LastOk = $false
    }
}

function Remove-Domain([string]$token) {
    $tok = ([string]$token).Trim().TrimEnd('.').ToLowerInvariant()
    if (-not $tok) { Write-Err 'укажите домен: del{example.com}'; $script:LastOk = $false; return }
    $isDomain = Test-DomainName $tok
    $isToken = (-not $isDomain) -and (Test-DomainToken $tok)
    if (-not $isDomain -and -not $isToken) {
        Write-Err ('«' + $tok + '» не похоже на домен или имя (пример: del{example.com})')
        $script:LastOk = $false; return
    }
    $removedTotal = 0
    $autoOnly = $false
    foreach ($f in (Get-ListFiles)) {
        if ($f.Name -ieq 'hostlist-exclude.txt') { continue }
        try {
            $info = Read-TextInfo $f.FullName
            $lines = $info.Lines
            $mask = @(Get-AutoBlockMask $lines)
            $kept = New-Object System.Collections.Generic.List[string]
            $removedHere = 0
            for ($i = 0; $i -lt $lines.Count; $i++) {
                $ln = [string]$lines[$i]
                $t = $ln.Trim()
                $match = $false
                if ($t -and -not $t.StartsWith('#')) {
                    $d = $t.TrimStart([char[]]'^!').ToLowerInvariant()
                    if ($isDomain) {
                        $match = ($d -eq $tok)
                    } elseif ($d -eq $tok -or $d -match ('(?:^|\.)' + [regex]::Escape($tok) + '(?:\.|$)')) {
                        $match = $true
                    }
                }
                if ($match) {
                    if ($mask[$i]) { $autoOnly = $true }
                    else { $removedHere++; continue }
                }
                $kept.Add($ln)
            }
            if ($removedHere -gt 0) {
                Backup-File $f.FullName
                Write-LinesKeepNl $f.FullName ($kept.ToArray()) $info.NewLine $info.Trail
                Write-Ok ('удалено из ' + $f.Name + ': ' + $removedHere + ' стр.')
                Write-SdkLog ('del ' + $tok + ' <- ' + $f.Name + ' (' + $removedHere + ')')
                $removedTotal += $removedHere
            }
        } catch {
            Write-Err ('ошибка при правке ' + $f.Name + ': ' + $_.Exception.Message)
            $script:LastOk = $false; return
        }
    }
    if ($removedTotal -eq 0) {
        if ($autoOnly) {
            Write-Warn ('«' + $tok + '» есть только в авто-блоке (его обновляет lists{update}); вручную не удаляю')
        } else {
            Write-Info ('«' + $tok + '» не найдено в hostlist-*.txt')
            Write-SdkLog ('del ' + $tok + ' — не найдено')
        }
    }
    $script:LastOk = $true
}

function Skip-Domain([string]$domain) {
    $d = ([string]$domain).Trim().TrimEnd('.').ToLowerInvariant()
    if (-not (Test-DomainName $d)) {
        Write-Err ('«' + $domain + '» не похоже на домен (пример: skip{example.com})')
        $script:LastOk = $false; return
    }
    if (-not (Test-Path -LiteralPath $excludeHostFile)) { Write-Err 'нет lists\hostlist-exclude.txt'; $script:LastOk = $false; return }
    try {
        $raw = [IO.File]::ReadAllText($excludeHostFile, $script:utf8)
        $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
        foreach ($l in ($raw -split "`r?`n")) {
            $t = $l.Trim()
            if ($t -and -not $t.StartsWith('#') -and $t.ToLowerInvariant() -eq $d) {
                Write-Info ($d + ' уже исключён из обхода (hostlist-exclude.txt)')
                $script:LastOk = $true; return
            }
        }
        Backup-File $excludeHostFile
        $add = ''
        if (-not ($raw -match '(?m)^#\s*---\s*NekoBhod SDK')) { $add += ('# --- NekoBhod SDK ---' + $nl) }
        $add += ($d + $nl)
        if ($raw.Length -gt 0 -and -not $raw.EndsWith("`n")) { $raw += $nl }
        [IO.File]::WriteAllText($excludeHostFile, ($raw + $add), $script:utf8)
        Write-Ok ('исключено из desync: ' + $d + ' (hostlist-exclude.txt)')
        Write-SdkLog ('skip ' + $d)
        $script:LastOk = $true
    } catch {
        Write-Err ('не удалось изменить hostlist-exclude.txt: ' + $_.Exception.Message)
        $script:LastOk = $false
    }
}

function Unskip-Domain([string]$domain) {
    $d = ([string]$domain).Trim().TrimEnd('.').ToLowerInvariant()
    if (-not (Test-DomainName $d)) {
        Write-Err ('«' + $domain + '» не похоже на домен (пример: unskip{example.com})')
        $script:LastOk = $false; return
    }
    if (-not (Test-Path -LiteralPath $excludeHostFile)) { Write-Err 'нет lists\hostlist-exclude.txt'; $script:LastOk = $false; return }
    try {
        $info = Read-TextInfo $excludeHostFile
        $kept = New-Object System.Collections.Generic.List[string]
        $removed = 0
        foreach ($ln in $info.Lines) {
            $t = $ln.Trim()
            if ($t -and -not $t.StartsWith('#') -and $t.ToLowerInvariant() -eq $d) { $removed++; continue }
            $kept.Add($ln)
        }
        if ($removed -eq 0) {
            Write-Info ('«' + $d + '» нет в hostlist-exclude.txt')
            $script:LastOk = $true; return
        }
        Backup-File $excludeHostFile
        Write-LinesKeepNl $excludeHostFile ($kept.ToArray()) $info.NewLine $info.Trail
        Write-Ok ('возвращено в обход: ' + $d + ' (удалено строк: ' + $removed + ')')
        Write-SdkLog ('unskip ' + $d)
        $script:LastOk = $true
    } catch {
        Write-Err ('не удалось изменить hostlist-exclude.txt: ' + $_.Exception.Message)
        $script:LastOk = $false
    }
}

function Test-IpOrCidr([string]$s) {
    $t = ([string]$s).Trim()
    if (-not $t -or $t -match '\s') { return $false }
    $parts = $t.Split('/')
    if ($parts.Count -gt 2) { return $false }
    $ip = $null
    if (-not [Net.IPAddress]::TryParse($parts[0], [ref]$ip)) { return $false }
    if ($parts.Count -eq 2) {
        if ($parts[1] -notmatch '^\d{1,3}$') { return $false }
        $max = if ($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) { 32 } else { 128 }
        $n = [int]$parts[1]
        if ($n -lt 0 -or $n -gt $max) { return $false }
    }
    return $true
}

function Skip-Ip([string]$spec) {
    $ip = ([string]$spec).Trim().ToLowerInvariant()
    if (-not (Test-IpOrCidr $ip)) {
        Write-Err ('«' + $spec + '» не похоже на IP или подсеть (пример: skipip{203.0.113.0/24})')
        $script:LastOk = $false; return
    }
    if (-not (Test-Path -LiteralPath $excludeIpFile)) { Write-Err 'нет lists\ipset-exclude.txt'; $script:LastOk = $false; return }
    try {
        $raw = [IO.File]::ReadAllText($excludeIpFile, $script:utf8)
        $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
        foreach ($l in ($raw -split "`r?`n")) {
            $t = $l.Trim()
            if ($t -and -not $t.StartsWith('#') -and $t.ToLowerInvariant() -eq $ip) {
                Write-Info ($ip + ' уже исключён из обхода')
                $script:LastOk = $true; return
            }
        }
        Backup-File $excludeIpFile
        if ($raw.Length -gt 0 -and -not $raw.EndsWith("`n")) { $raw += $nl }
        [IO.File]::WriteAllText($excludeIpFile, ($raw + $ip + $nl), $script:utf8)
        Write-Ok ('исключено из обхода: ' + $ip + ' (ipset-exclude.txt)')
        Write-SdkLog ('skipip ' + $ip)
        $script:LastOk = $true
    } catch {
        Write-Err ('не удалось изменить ipset-exclude.txt: ' + $_.Exception.Message)
        $script:LastOk = $false
    }
}

function Unskip-Ip([string]$spec) {
    $ip = ([string]$spec).Trim().ToLowerInvariant()
    if (-not (Test-IpOrCidr $ip)) {
        Write-Err ('«' + $spec + '» не похоже на IP или подсеть')
        $script:LastOk = $false; return
    }
    if (-not (Test-Path -LiteralPath $excludeIpFile)) { Write-Err 'нет lists\ipset-exclude.txt'; $script:LastOk = $false; return }
    try {
        $info = Read-TextInfo $excludeIpFile
        $kept = New-Object System.Collections.Generic.List[string]
        $removed = 0
        foreach ($ln in $info.Lines) {
            $t = $ln.Trim()
            if ($t -and -not $t.StartsWith('#') -and $t.ToLowerInvariant() -eq $ip) { $removed++; continue }
            $kept.Add($ln)
        }
        if ($removed -eq 0) {
            Write-Info ('«' + $ip + '» нет в ipset-exclude.txt')
            $script:LastOk = $true; return
        }
        Backup-File $excludeIpFile
        Write-LinesKeepNl $excludeIpFile ($kept.ToArray()) $info.NewLine $info.Trail
        Write-Ok ('убрано из исключений: ' + $ip + ' (строк: ' + $removed + ')')
        Write-SdkLog ('unskipip ' + $ip)
        $script:LastOk = $true
    } catch {
        Write-Err ('не удалось изменить ipset-exclude.txt: ' + $_.Exception.Message)
        $script:LastOk = $false
    }
}

function Invoke-MultiAdd([string]$raw) {
    $parts = @(Split-RawArgs $raw)
    if ($parts.Count -eq 0) { Write-Err 'пример: add{example.com} или add{games:minecraft.net}'; $script:LastOk = $false; return }
    $ok = $true
    foreach ($p in $parts) {
        Add-Domain $p
        if (-not $script:LastOk) { $ok = $false }
    }
    $script:LastOk = $ok
}

function Invoke-MultiRemove([string]$raw) {
    $parts = @(Split-RawArgs $raw)
    if ($parts.Count -eq 0) { Write-Err 'пример: del{vr} или del{example.com}'; $script:LastOk = $false; return }
    $ok = $true
    foreach ($p in $parts) {
        Remove-Domain $p
        if (-not $script:LastOk) { $ok = $false }
    }
    $script:LastOk = $ok
}

function Invoke-MultiSkip([string]$raw) {
    $parts = @(Split-RawArgs $raw)
    if ($parts.Count -eq 0) { Write-Err 'пример: skip{example.com}'; $script:LastOk = $false; return }
    $ok = $true
    foreach ($p in $parts) {
        Skip-Domain $p
        if (-not $script:LastOk) { $ok = $false }
    }
    $script:LastOk = $ok
}

function Invoke-MultiUnskip([string]$raw) {
    $parts = @(Split-RawArgs $raw)
    if ($parts.Count -eq 0) { Write-Err 'пример: unskip{example.com}'; $script:LastOk = $false; return }
    $ok = $true
    foreach ($p in $parts) {
        Unskip-Domain $p
        if (-not $script:LastOk) { $ok = $false }
    }
    $script:LastOk = $ok
}

function Invoke-MultiSkipIp([string]$raw) {
    $parts = @(Split-RawArgs $raw)
    if ($parts.Count -eq 0) { Write-Err 'пример: skipip{203.0.113.0/24}'; $script:LastOk = $false; return }
    $ok = $true
    foreach ($p in $parts) {
        Skip-Ip $p
        if (-not $script:LastOk) { $ok = $false }
    }
    $script:LastOk = $ok
}

function Invoke-MultiUnskipIp([string]$raw) {
    $parts = @(Split-RawArgs $raw)
    if ($parts.Count -eq 0) { Write-Err 'пример: unskipip{203.0.113.0/24}'; $script:LastOk = $false; return }
    $ok = $true
    foreach ($p in $parts) {
        Unskip-Ip $p
        if (-not $script:LastOk) { $ok = $false }
    }
    $script:LastOk = $ok
}

# ------------------------------------------------------------------ показ и просмотр

function Show-FileHead([string]$path, [int]$max = 80) {
    if (-not (Test-Path -LiteralPath $path)) { Write-Err ('файл не найден: ' + $path); $script:LastOk = $false; return }
    $lines = @([IO.File]::ReadAllLines($path, $script:utf8))
    Write-Host ('  ' + $path) -ForegroundColor DarkGray
    $n = [Math]::Min($lines.Count, $max)
    for ($i = 0; $i -lt $n; $i++) { Write-Host ('  ' + $lines[$i]) -ForegroundColor Gray }
    if ($lines.Count -gt $max) { Write-Info ('... показано ' + $max + ' из ' + $lines.Count + ' строк') }
    $script:LastOk = $true
}

function Show-FileTail([string]$path, [int]$max = 40) {
    if (-not (Test-Path -LiteralPath $path)) { Write-Info ('файл пуст или не найден: ' + $path); $script:LastOk = $true; return }
    $lines = @([IO.File]::ReadAllLines($path, $script:utf8))
    $start = [Math]::Max(0, $lines.Count - $max)
    Write-Host ('  ' + $path + ' (последние ' + ($lines.Count - $start) + ' из ' + $lines.Count + ')') -ForegroundColor DarkGray
    for ($i = $start; $i -lt $lines.Count; $i++) { Write-Host ('  ' + $lines[$i]) -ForegroundColor Gray }
    $script:LastOk = $true
}

function Show-HostsBlocks {
    if (-not (Test-Path -LiteralPath $hostsPath)) { Write-Err ('не найден hosts: ' + $hostsPath); $script:LastOk = $false; return }
    $lines = @([IO.File]::ReadAllLines($hostsPath))
    $inBlock = $false
    $shown = 0
    Write-Host ('  ' + $hostsPath) -ForegroundColor DarkGray
    foreach ($l in $lines) {
        $t = $l.Trim()
        if ($t -match '^# NekoBhod .+ begin$') {
            $inBlock = $true
            Write-Host ('  ' + $l) -ForegroundColor Magenta
            continue
        }
        if ($t -match '^# NekoBhod .+ end$') {
            $inBlock = $false
            Write-Host ('  ' + $l) -ForegroundColor Magenta
            continue
        }
        if ($inBlock -or $t -match '#\s*NekoBhod autofix\s*$') {
            Write-Host ('  ' + $l) -ForegroundColor Gray
            $shown++
        }
    }
    if ($shown -eq 0) { Write-Info 'NekoBhod-блоков в hosts нет (всё идёт по обычному DNS)' }
    $script:LastOk = $true
}

function Show-Macros {
    Write-Host ''
    Write-Host '  Макросы NekoBhod SDK (config\sdk.macros)' -ForegroundColor Magenta
    if ($script:macros.Count -eq 0) {
        Write-Host '    пользовательских макросов нет' -ForegroundColor Gray
    } else {
        foreach ($k in ($script:macros.Keys | Sort-Object)) {
            Write-Host ('    ' + $k.PadRight(16)) -NoNewline -ForegroundColor White
            Write-Host (' = ' + $script:macros[$k]) -ForegroundColor Gray
        }
    }
    if (-not $script:macros.ContainsKey('joy')) { Write-Host '    joy              = встроенная радость (^_^)' -ForegroundColor DarkGray }
    Write-Host ''
    $script:LastOk = $true
}

function Show-ListsSummary {
    Write-Host ''
    Write-Host '  Списки доменов и IP' -ForegroundColor Magenta
    $files = @(Get-ListFiles) + @(Get-ChildItem -LiteralPath $listsDir -Filter 'ipset-*.txt' -ErrorAction SilentlyContinue | Sort-Object Name)
    foreach ($f in $files) {
        $data = 0
        foreach ($ln in [IO.File]::ReadAllLines($f.FullName, $script:utf8)) {
            $t = $ln.Trim()
            if ($t -and -not $t.StartsWith('#')) { $data++ }
        }
        Write-Host ('    ' + $f.Name.PadRight(26)) -NoNewline -ForegroundColor White
        Write-Host (' ' + $data.ToString().PadLeft(5) + ' строк') -ForegroundColor Gray
    }
    Write-Host ''
    $script:LastOk = $true
}

function Show-Target([string]$raw) {
    $a = if ($null -eq $raw) { '' } else { $raw.Trim().ToLowerInvariant() }
    if (-not $a) {
        Write-Err 'укажите, что показать: show{hosts|conf|lists|macros|log|exclude|games|cloud|youtube|ai|nekobhod}'
        $script:LastOk = $false; return
    }
    switch ($a) {
        'hosts' { Show-HostsBlocks }
        'conf' { Show-FileHead (Join-Path $configDir 'nekobhod.conf') 120 }
        'config' { Show-FileHead (Join-Path $configDir 'nekobhod.conf') 120 }
        'lists' { Show-ListsSummary }
        'macros' { Show-Macros }
        'log' { Show-FileTail $logFile 40 }
        'exclude' {
            Write-Host ''
            Write-Host '  lists\hostlist-exclude.txt' -ForegroundColor Magenta
            Show-FileHead $excludeHostFile 60
            Write-Host ''
            Write-Host '  lists\ipset-exclude.txt' -ForegroundColor Magenta
            Show-FileHead $excludeIpFile 60
        }
        default {
            $p = Resolve-ListKey $a
            if (-not $p) {
                $cand = Join-Path $listsDir $a
                if (Test-Path -LiteralPath $cand) { $p = $cand }
            }
            if (-not $p) {
                Write-Err ('не знаю, что показать: «' + $a + '». Пример: show{hosts}, show{conf}, show{games}, show{lists}')
                $script:LastOk = $false; return
            }
            Show-FileHead $p 80
        }
    }
}

# ------------------------------------------------------------------ внешние команды

function Invoke-EngineAction([string]$action) {
    if (-not (Test-Path -LiteralPath $bat)) { Write-Err 'не найден nekobhod.bat'; $script:LastOk = $false; return }
    if (-not (Test-Admin)) {
        Write-Warn 'без прав администратора ' + $action + ' движка может не сработать'
    }
    & cmd.exe /c ('call "' + $bat + '" --' + $action + ' --no-elevate')
    $code = $LASTEXITCODE
    Write-SdkLog ($action + ' rc=' + $code)
    if ($code -eq 0) { Write-Ok ('команда --' + $action + ' выполнена'); $script:LastOk = $true }
    else { Write-Warn ('команда --' + $action + ' завершилась с кодом ' + $code); $script:LastOk = $false }
}

function Invoke-Ping([string]$raw) {
    $a = if ($null -eq $raw) { '' } else { $raw.Trim() }
    if (-not $a -or $a -ieq 'key' -or $a -ieq 'sites') {
        if (-not (Test-Path -LiteralPath $latency)) { Write-Err 'не найден tools\latency.ps1'; $script:LastOk = $false; return }
        & powershell -NoProfile -ExecutionPolicy Bypass -File $latency -Set key
        $script:LastOk = ($LASTEXITCODE -eq 0); return
    }
    if ($a -ieq 'games') {
        if (-not (Test-Path -LiteralPath $latency)) { Write-Err 'не найден tools\latency.ps1'; $script:LastOk = $false; return }
        & powershell -NoProfile -ExecutionPolicy Bypass -File $latency -Set games
        $script:LastOk = ($LASTEXITCODE -eq 0); return
    }
    if (-not (Test-Path -LiteralPath $fastping)) { Write-Err 'не найден tools\fastping.ps1'; $script:LastOk = $false; return }
    & powershell -NoProfile -ExecutionPolicy Bypass -File $fastping -Action bench -Set custom -HostName $a
    $code = $LASTEXITCODE
    if ($code -eq 0) { $script:LastOk = $true }
    else { Write-Warn ('не удалось замерить «' + $a + '» (код ' + $code + ')'); $script:LastOk = $false }
}

function ConvertTo-Ms([string]$v) {
    try { return [int][Math]::Round([double]::Parse($v, [Globalization.CultureInfo]::InvariantCulture) * 1000) } catch { return -1 }
}

function Invoke-UrlTest([string]$raw) {
    $u = if ($null -eq $raw) { '' } else { $raw.Trim().Trim('"') }
    if (-not $u) { Write-Err 'укажите URL: test{https://example.com}'; $script:LastOk = $false; return }
    if ($u -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') { $u = 'https://' + $u }
    if ($u -notmatch '^https?://') { Write-Err 'поддерживаются только http:// и https://'; $script:LastOk = $false; return }
    if (-not (Test-Path -LiteralPath $curl)) { Write-Err 'не найден curl.exe'; $script:LastOk = $false; return }
    $fmt = '%{http_code}|%{time_namelookup}|%{time_connect}|%{time_appconnect}|%{time_starttransfer}|%{time_total}|%{remote_ip}'
    $rawOut = ''
    try {
        $rawOut = (& $curl --ssl-no-revoke --noproxy '*' -s -o NUL -A 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' --connect-timeout 6 --max-time 15 -w $fmt $u 2>$null) -join ''
    } catch { $rawOut = '' }
    $p = $rawOut -split '\|'
    if ($p.Count -lt 7 -or -not $p[0]) {
        Write-Err ('нет соединения: ' + $u)
        $script:LastOk = $false; return
    }
    $code = $p[0].Trim()
    $ip = $p[6].Trim()
    $dns = ConvertTo-Ms $p[1]
    $tcp = ConvertTo-Ms $p[2]
    $app = ConvertTo-Ms $p[3]
    $st = ConvertTo-Ms $p[4]
    $tot = ConvertTo-Ms $p[5]
    $tls = if ($app -gt 0) { [Math]::Max(0, $app - $tcp) } else { 0 }
    $ttfb = if ($app -gt 0) { [Math]::Max(0, $st - $app) } else { [Math]::Max(0, $st - $tcp) }
    Write-Host ''
    Write-Host ('  ' + $u) -ForegroundColor White
    if ($code -match '^[1-5]\d\d$') {
        Write-Host ('  HTTP ' + $code + ' · ' + $ip + ' · DNS ' + $dns + ' мс · TCP ' + $tcp + ' мс · TLS ' + $tls + ' мс · TTFB ' + $ttfb + ' мс · всего ' + $tot + ' мс') -ForegroundColor Green
        $script:LastOk = $true
    } else {
        Write-Host ('  FAIL · код ' + $code + ' · всего ' + $tot + ' мс (соединение не установлено)') -ForegroundColor Red
        $script:LastOk = $false
    }
    Write-Host ''
    Write-SdkLog ('test ' + $u + ' -> ' + $code + ' ' + $tot + 'ms')
}

function Invoke-FastPingAction([string]$action, [string]$target) {
    if (-not (Test-Path -LiteralPath $fastping)) { Write-Err 'не найден tools\fastping.ps1'; $script:LastOk = $false; return }
    $t = if ($null -eq $target) { '' } else { $target.Trim() }
    if (-not $t) {
        if ($action -eq 'remove') { $t = 'all' }
        else {
            Write-Err ('укажите набор или хост: ' + $action + '{games} / ' + $action + '{play.cubecraft.net:25565}')
            $script:LastOk = $false; return
        }
    }
    $known = @('all', 'discord', 'github', 'reddit', 'faceit', 'radmin', 'minecraft', 'games')
    if ($known -contains $t.ToLowerInvariant()) {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $fastping -Action $action -Set $t
    } else {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $fastping -Action $action -Set custom -HostName $t
    }
    $code = $LASTEXITCODE
    if ($code -eq 0) {
        Write-SdkLog ($action + ' ' + $t + ' ok')
        $script:LastOk = $true
    } elseif ($code -eq 5) {
        Write-Warn 'нужны права администратора (запустите NekoBhod/NekoSDK от имени администратора)'
        $script:LastOk = $false
    } elseif ($code -eq 3) {
        Write-Warn 'сначала включите обход: start (или пункт [1] в меню)'
        $script:LastOk = $false
    } elseif ($code -eq 2) {
        Write-Warn ('непонятный аргумент: ' + $t)
        $script:LastOk = $false
    } else {
        Write-Warn ('fastping завершился с кодом ' + $code)
        $script:LastOk = $false
    }
}

function Invoke-MultiFastPing([string]$action, [string]$raw) {
    $parts = @(Split-RawArgs $raw)
    if ($parts.Count -eq 0) { Invoke-FastPingAction $action ''; return }
    $ok = $true
    foreach ($p in $parts) {
        Invoke-FastPingAction $action $p
        if (-not $script:LastOk) { $ok = $false }
    }
    $script:LastOk = $ok
}

function Invoke-UnpinCmd([string]$raw) {
    $parts = @(Split-RawArgs $raw)
    if ($parts.Count -eq 0) { Invoke-FastPingAction 'remove' ''; return }
    $ok = $true
    foreach ($p in $parts) {
        Invoke-FastPingAction 'remove' $p
        if (-not $script:LastOk) { $ok = $false }
    }
    $script:LastOk = $ok
}

function Invoke-PinCmd([string]$raw) {
    $parts = @(Split-RawArgs $raw)
    if ($parts.Count -eq 0) { Write-Err 'пример: pin{discord.com} или pin{play.cubecraft.net:25565}'; $script:LastOk = $false; return }
    if (-not (Test-Path -LiteralPath $fastping)) { Write-Err 'не найден tools\fastping.ps1'; $script:LastOk = $false; return }
    $ok = $true
    foreach ($p in $parts) {
        & powershell -NoProfile -ExecutionPolicy Bypass -File $fastping -Action apply -Set custom -HostName $p
        $code = $LASTEXITCODE
        if ($code -eq 5) { Write-Warn 'нужны права администратора (запустите NekoBhod/NekoSDK от имени администратора)'; $ok = $false }
        elseif ($code -eq 3) { Write-Warn 'сначала включите обход: start (или пункт [1] в меню)'; $ok = $false }
        elseif ($code -ne 0) { $ok = $false }
        else { Write-SdkLog ('pin ' + $p + ' ok') }
    }
    $script:LastOk = $ok
}

function Invoke-AutofixCmd([string]$raw) {
    if (-not (Test-Path -LiteralPath $autofix)) { Write-Err 'не найден tools\autofix.ps1'; $script:LastOk = $false; return }
    $a = if ($null -eq $raw) { '' } else { $raw.Trim().ToLowerInvariant() }
    switch ($a) {
        '' { & powershell -NoProfile -ExecutionPolicy Bypass -File $autofix; $script:LastOk = ($LASTEXITCODE -eq 0) }
        'all' { & powershell -NoProfile -ExecutionPolicy Bypass -File $autofix; $script:LastOk = ($LASTEXITCODE -eq 0) }
        'youtube' { & powershell -NoProfile -ExecutionPolicy Bypass -File $autofix -Only YouTube; $script:LastOk = ($LASTEXITCODE -eq 0) }
        'yt' { & powershell -NoProfile -ExecutionPolicy Bypass -File $autofix -Only YouTube; $script:LastOk = ($LASTEXITCODE -eq 0) }
        'modrinth' { & powershell -NoProfile -ExecutionPolicy Bypass -File $autofix -Only Modrinth; $script:LastOk = ($LASTEXITCODE -eq 0) }
        'status' { & powershell -NoProfile -ExecutionPolicy Bypass -File $autofix -Status; $script:LastOk = ($LASTEXITCODE -eq 0) }
        'log' { Show-FileTail (Join-Path $logsDir 'autofix.log') 40 }
        'reset' {
            if (-not (Test-Admin)) { Write-Warn 'сброс автофикса меняет hosts — нужны права администратора' }
            & powershell -NoProfile -ExecutionPolicy Bypass -File $autofix -Reset
            $script:LastOk = ($LASTEXITCODE -eq 0)
        }
        default {
            Write-Err ('неизвестный аргумент autofix: ' + $a + ' (all|youtube|modrinth|status|log|reset)')
            $script:LastOk = $false
        }
    }
}

function Invoke-ListsCmd([string]$raw) {
    if (-not (Test-Path -LiteralPath $updLists)) { Write-Err 'не найден tools\update-lists.ps1'; $script:LastOk = $false; return }
    $a = if ($null -eq $raw) { '' } else { $raw.Trim().ToLowerInvariant() }
    switch ($a) {
        '' { & powershell -NoProfile -ExecutionPolicy Bypass -File $updLists; $script:LastOk = ($LASTEXITCODE -eq 0) }
        'update' { & powershell -NoProfile -ExecutionPolicy Bypass -File $updLists; $script:LastOk = ($LASTEXITCODE -eq 0) }
        'verify' { & powershell -NoProfile -ExecutionPolicy Bypass -File $updLists -Verify; $script:LastOk = ($LASTEXITCODE -eq 0) }
        'check' { & powershell -NoProfile -ExecutionPolicy Bypass -File $updLists -Verify; $script:LastOk = ($LASTEXITCODE -eq 0) }
        'reset' { & powershell -NoProfile -ExecutionPolicy Bypass -File $updLists -ResetAuto; $script:LastOk = ($LASTEXITCODE -eq 0) }
        default {
            Write-Err ('неизвестный аргумент lists: ' + $a + ' (update|verify|reset)')
            $script:LastOk = $false
        }
    }
}

function Invoke-ScriptFile([string]$raw) {
    $f = if ($null -eq $raw) { '' } else { $raw.Trim().Trim('"') }
    if (-not $f) { Write-Err 'укажите файл: run{demo.nkb}'; $script:LastOk = $false; return }
    if ($script:RunDepth -ge 5) { Write-Err 'слишком глубокая вложенность run{}'; $script:LastOk = $false; return }
    $cands = New-Object System.Collections.Generic.List[string]
    if ([IO.Path]::IsPathRooted($f)) { $cands.Add($f) }
    else {
        $cands.Add((Join-Path $root $f))
        $cands.Add((Join-Path $configDir $f))
        $cands.Add((Join-Path (Join-Path $configDir 'sdk-scripts') $f))
        try { $cands.Add((Join-Path (Get-Location).Path $f)) } catch { }
        if (-not [IO.Path]::GetExtension($f)) {
            $cands.Add((Join-Path $root ($f + '.nkb')))
            $cands.Add((Join-Path $configDir ($f + '.nkb')))
            $cands.Add((Join-Path (Join-Path $configDir 'sdk-scripts') ($f + '.nkb')))
        }
    }
    $found = ''
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { try { $found = (Resolve-Path -LiteralPath $c).Path } catch { $found = $c }; break }
    }
    if (-not $found) { Write-Err ('скрипт не найден: ' + $f); $script:LastOk = $false; return }
    try {
        $lines = @([IO.File]::ReadAllLines($found, $script:utf8))
    } catch {
        Write-Err ('не удалось прочитать ' + $found + ': ' + $_.Exception.Message)
        $script:LastOk = $false; return
    }
    Write-Info ('скрипт: ' + $found + ' (' + $lines.Count + ' строк)')
    Write-SdkLog ('run ' + $found)
    $script:RunDepth++
    $ok = $true
    try {
        foreach ($ln in $lines) {
            if ($script:ShouldExit) { break }
            $t = ([string]$ln).Trim()
            if (-not $t -or $t.StartsWith('#')) { continue }
            Invoke-InputLine $t
            if (-not $script:LastOk) { $ok = $false }
        }
    } finally { $script:RunDepth-- }
    if (-not $ok) { Write-Warn ('скрипт завершился с ошибками: ' + [IO.Path]::GetFileName($found)) }
    $script:LastOk = $ok
}

# ------------------------------------------------------------------ печать и макросы

function Write-Say([string]$verb, [string]$raw) {
    $text = if ($null -eq $raw) { '' } else { $raw }
    if (-not $text.Trim()) {
        $text = 'Мяу! NekoBход на связи.'
        Write-Host ('  ' + $text) -ForegroundColor Magenta
    } else {
        Write-Host ('  ' + $text) -ForegroundColor White
    }
    Write-SdkLog ('print: ' + $text)
    $script:LastOk = $true
}

function Write-Joy([string]$raw) {
    $text = if ($null -eq $raw) { '' } else { $raw.Trim() }
    if (-not $text) { $text = 'мур-р-р!' }
    Write-Host ('  (^_^) ' + $text) -ForegroundColor Cyan
    $script:LastOk = $true
}

function Set-MacroDef([string]$raw) {
    if ($null -eq $raw -or -not $raw.Trim()) {
        Write-Err 'формат: def{имя=команды}  пример: def{hi=writehere{Привет, $1!}}'
        $script:LastOk = $false; return
    }
    $eq = $raw.IndexOf('=')
    if ($eq -lt 1) { Write-Err 'формат: def{имя=команды}'; $script:LastOk = $false; return }
    $name = $raw.Substring(0, $eq).Trim().ToLowerInvariant()
    $body = $raw.Substring($eq + 1).Trim()
    if ($name -notmatch '^[a-z][a-z0-9_-]{0,31}$') {
        Write-Err ('недопустимое имя макроса «' + $name + '» (латиница, цифры, _ и -, с буквы)')
        $script:LastOk = $false; return
    }
    if ($script:CoreVerbs -contains $name) {
        Write-Err ('«' + $name + '» — встроенная команда, выберите другое имя')
        $script:LastOk = $false; return
    }
    if (-not $body) { Write-Err 'тело макроса пустое'; $script:LastOk = $false; return }
    $existed = $script:macros.ContainsKey($name)
    $script:macros[$name] = $body
    try { Save-Macros } catch {
        Write-Err ('не удалось сохранить макросы: ' + $_.Exception.Message)
        $script:LastOk = $false; return
    }
    $what = if ($existed) { 'макрос обновлён: ' } else { 'макрос создан: ' }
    Write-Ok ($what + $name + ' -> ' + $body)
    Write-SdkLog ('def ' + $name + '=' + $body)
    $script:LastOk = $true
}

function Remove-MacroDef([string]$raw) {
    $name = if ($null -eq $raw) { '' } else { $raw.Trim().ToLowerInvariant() }
    if (-not $name) { Write-Err 'укажите имя: undef{имя}'; $script:LastOk = $false; return }
    if (-not $script:macros.ContainsKey($name)) {
        Write-Info ('макроса «' + $name + '» нет')
        $script:LastOk = $true; return
    }
    $existed = $script:macros[$name]
    $script:macros.Remove($name)
    try { Save-Macros } catch { Write-Warn ('не удалось сохранить макросы: ' + $_.Exception.Message) }
    Write-Ok ('макрос удалён: ' + $name + ' (был: ' + $existed + ')')
    Write-SdkLog ('undef ' + $name)
    $script:LastOk = $true
}

function Invoke-Macro([string]$name, [string]$rawArgs, [int]$depth) {
    if ($depth -gt 8) { Write-Err 'слишком глубокая вложенность макросов'; $script:LastOk = $false; return }
    $body = [string]$script:macros[$name]
    $argList = @()
    if ($null -ne $rawArgs -and $rawArgs.Length -gt 0) { $argList = @($rawArgs -split '\|') }
    for ($i = 9; $i -ge 1; $i--) {
        $val = if ($i -le $argList.Count) { [string]$argList[$i - 1] } else { '' }
        $body = $body.Replace('$' + [string]$i, $val)
    }
    $body = $body.Replace('$*', ($argList -join ' '))
    Invoke-InputText $body ($depth + 1)
}

# ------------------------------------------------------------------ статус и справка

function Show-Status {
    Write-Host ''
    Write-Host '  Статус NekoBhod SDK' -ForegroundColor Magenta
    $admin = Test-Admin
    Write-Host ('  права администратора: ' + $(if ($admin) { 'да' } else { 'нет' })) -ForegroundColor Gray

    $engineLine = 'неизвестно'
    if (Test-Path -LiteralPath $bat) {
        try {
            $out = @(& cmd.exe /c ('call "' + $bat + '" --status --no-elevate') 2>$null)
            $first = ''
            foreach ($o in $out) { $s = ([string]$o).Trim(); if ($s) { $first = $s; break } }
            if ($first -match '^RUNNING\s+PID\s+(\d+)') { $engineLine = 'работает (PID ' + $Matches[1] + ')' }
            elseif ($first -match '^STOPPED') { $engineLine = 'остановлен' }
            elseif ($first) { $engineLine = $first }
        } catch { }
    }
    $ecolor = if ($engineLine -like 'работает*') { 'Green' } else { 'Yellow' }
    Write-Host ('  движок: ' + $engineLine) -ForegroundColor $ecolor

    if (Test-Path -LiteralPath $fastping) {
        $fpOut = @()
        try {
            $fpOut = @(& powershell -NoProfile -ExecutionPolicy Bypass -File $fastping -Action status -Set all 2>$null | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
        } catch { }
        if ($fpOut.Count -gt 0 -and $fpOut[0] -like 'FIXED*') {
            Write-Host '  закреплённые IP:' -ForegroundColor Gray
            foreach ($l in $fpOut) { Write-Host ('    ' + $l) -ForegroundColor Green }
        } else {
            Write-Host '  закреплённые IP: нет' -ForegroundColor Gray
        }
    }

    $lf = @(Get-ListFiles)
    $dataTotal = 0
    foreach ($f in $lf) {
        foreach ($ln in [IO.File]::ReadAllLines($f.FullName, $script:utf8)) {
            $t = $ln.Trim()
            if ($t -and -not $t.StartsWith('#')) { $dataTotal++ }
        }
    }
    Write-Host ('  списки: ' + $lf.Count + ' файлов, ' + $dataTotal + ' доменов') -ForegroundColor Gray
    Write-Host ('  макросов: ' + $script:macros.Count) -ForegroundColor Gray
    Write-Host ''
    $script:LastOk = $true
}

$script:CmdHelp = [ordered]@{
    'help'      = @('help [тема]', 'показать справку или справку по команде; ? — то же самое', 'Пример: help{add}')
    'writehere' = @('writehere{текст}', 'напечатать текст (синонимы: say, echo, print)', 'say без аргументов печатает приветствие.', 'Пример: writehere{privet}')
    'joy'       = @('joy{текст}', 'встроенная радость (^_^); можно переопределить макросом', 'Пример: say + joy{AR1}')
    'ver'       = @('ver', 'версия SDK, права и окружение')
    'status'    = @('status', 'движок, закреплённые IP, списки, макросы')
    'start'     = @('start', 'запустить обход (nekobhod.bat --start --no-elevate)')
    'stop'      = @('stop', 'остановить обход')
    'restart'   = @('restart', 'перезапустить обход')
    'ping'      = @('ping{key|games|host[:port]}', 'замер пинга: ключевые сайты, игры или хост', 'Примеры: ping{key}, ping{games}, ping{github.com}, ping{play.cubecraft.net:25565}')
    'test'      = @('test{url}', 'HTTP-проверка через curl (код, IP, DNS/TCP/TLS/TTFB)', 'Пример: test{https://github.com}')
    'opt'       = @('opt{набор|host[:port]}', 'замерить и закрепить быстрые IP в hosts', 'Наборы: all, discord, github, reddit, faceit, radmin, minecraft, games', 'Примеры: opt{games}, opt{reddit}, opt{play.cubecraft.net:25565}')
    'bench'     = @('bench{набор|host[:port]}', 'только замер кандидатов, без записи в hosts', 'Пример: bench{games}')
    'pin'       = @('pin{host[:port]}', 'закрепить один хост (host:port — чистый TCP-замер)', 'Примеры: pin{discord.com}, pin{play.cubecraft.net:25565}')
    'unpin'     = @('unpin{набор|host|all}', 'снять закрепление (пусто или all — снять все fast/sdk-пины)', 'Примеры: unpin{}, unpin{games}, unpin{discord.com}')
    'add'       = @('add{[список:]домен}', 'добавить домен в hostlist (по умолчанию nekobhod)', 'Списки: nekobhod, games, cloud, youtube, ai, auto. Несколько: через |', 'Примеры: add{example.com}, add{games:example.com}')
    'del'       = @('del{домен|метка}', 'удалить домен из ручных строк hostlist-*.txt (авто-блоки не трогает)', 'Метка без точки удаляет домены с такой частью (например del{vr}).', 'Примеры: del{vr}, del{example.com}')
    'skip'      = @('skip{домен}', 'исключить домен из desync (lists\hostlist-exclude.txt)', 'Пример: skip{example.com}')
    'unskip'    = @('unskip{домен}', 'убрать домен из lists\hostlist-exclude.txt', 'Пример: unskip{example.com}')
    'skipip'    = @('skipip{ip|cidr}', 'исключить IP или подсеть из обхода (lists\ipset-exclude.txt)', 'Пример: skipip{203.0.113.0/24}')
    'unskipip'  = @('unskipip{ip|cidr}', 'убрать IP или подсеть из lists\ipset-exclude.txt', 'Пример: unskipip{203.0.113.0/24}')
    'show'      = @('show{что}', 'показать hosts-блоки, конфиг, списки, макросы, журнал', 'Что: hosts, conf, lists, macros, log, exclude, а также games/cloud/youtube/ai/nekobhod', 'Пример: show{hosts}')
    'autofix'   = @('autofix{all|youtube|modrinth|status|log|reset}', 'запустить автофикс или его часть', 'Примеры: autofix{youtube}, autofix{log}')
    'lists'     = @('lists{update|verify|reset}', 'обновить, проверить или сбросить списки (FlowSeal/Cloudflare/...)', 'Пример: lists{verify}')
    'run'       = @('run{файл}', 'выполнить скрипт .nkb (config\sdk-scripts\, config\, корень)', 'Пример: run{demo.nkb}')
    'def'       = @('def{имя=команды}', 'создать макрос (хранится в config\sdk.macros)', 'Подстановки: $1..$9 — аргументы через |, $* — все аргументы.', 'Пример: def{hi=writehere{Привет, $1!}}')
    'undef'     = @('undef{имя}', 'удалить макрос', 'Пример: undef{hi}')
    'defs'      = @('defs', 'показать пользовательские макросы (синоним: macros)')
    'clear'     = @('clear', 'очистить экран (синоним: cls)')
    'exit'      = @('exit', 'выйти из SDK (синонимы: quit, q)')
}

function Show-HelpCmd([string]$raw) {
    $topic = if ($null -eq $raw) { '' } else { $raw.Trim().ToLowerInvariant() }
    if (-not $topic -or $topic -eq 'all' -or $topic -eq 'commands') {
        Write-Host ''
        Write-Host '  NekoBhod SDK — короткие команды' -ForegroundColor Magenta
        Write-Host '  Формат: команда{аргумент} или просто команда. Пробелы внутри { } сохраняются.' -ForegroundColor Gray
        Write-Host '  Несколько команд в строке: через + или ; (вне фигурных скобок). Комментарий: #.' -ForegroundColor Gray
        Write-Host ''
        Write-Host '  Команды:' -ForegroundColor Cyan
        foreach ($k in $script:CmdHelp.Keys) {
            $e = $script:CmdHelp[$k]
            Write-Host ('    ' + $e[0].PadRight(40)) -NoNewline -ForegroundColor White
            Write-Host (' ' + $e[1]) -ForegroundColor Gray
        }
        Write-Host ''
        Write-Host '  Примеры:' -ForegroundColor Cyan
        foreach ($ex in @(
            'writehere{privet}',
            'del{vr}',
            'say + joy{AR1}',
            'ping{games}',
            'opt{games}',
            'pin{play.cubecraft.net:25565}',
            'def{hi=writehere{Привет, $1!}} + hi{мир}',
            'add{games:example.com}; show{games}',
            'run{demo.nkb}'
        )) {
            Write-Host ('    ' + $ex) -ForegroundColor White
        }
        Write-Host ''
        Write-Host '  Подробнее: help{команда} · docs\sdk.md · скрипты: config\sdk-scripts\*.nkb' -ForegroundColor DarkGray
        Write-Host ''
        $script:LastOk = $true
        return
    }
    $alias = @{
        'apply' = 'opt'; 'remove' = 'unpin'; 'unopt' = 'unpin'; 'cls' = 'clear';
        'print' = 'writehere'; 'echo' = 'writehere'; 'say' = 'writehere'; 'version' = 'ver';
        'about' = 'ver'; 'macros' = 'defs'; 'q' = 'exit'; 'quit' = 'exit'; 'online' = 'status'
    }
    if ($alias.ContainsKey($topic)) { $topic = $alias[$topic] }
    if ($script:CmdHelp.Contains($topic)) {
        $e = $script:CmdHelp[$topic]
        Write-Host ''
        Write-Host ('  ' + $topic + ' — ' + $e[1]) -ForegroundColor Magenta
        Write-Host ('  Формат: ' + $e[0]) -ForegroundColor White
        for ($i = 2; $i -lt $e.Count; $i++) { Write-Host ('  ' + $e[$i]) -ForegroundColor Gray }
        Write-Host ''
        $script:LastOk = $true
    } else {
        Write-Err ('нет справки по «' + $topic + '». Список команд: help')
        $script:LastOk = $false
    }
}

function Show-Version {
    Write-Host ''
    Write-Host ('  NekoBhod SDK v' + $script:Version) -ForegroundColor Magenta
    Write-Host ('  Папка: ' + $root) -ForegroundColor Gray
    Write-Host ('  PowerShell: ' + $PSVersionTable.PSVersion.ToString() + ' · права администратора: ' + $(if (Test-Admin) { 'да' } else { 'нет' })) -ForegroundColor Gray
    Write-Host '  Команды: команда{аргумент}; последовательности: + и ;; макросы: def{имя=...}.' -ForegroundColor Gray
    Write-Host '  Руководство: docs\sdk.md · HELP в консоли: help' -ForegroundColor DarkGray
    Write-Host ''
    $script:LastOk = $true
}

# ------------------------------------------------------------------ приветствие и приглашение

function Show-Banner {
    Write-Host ''
    Write-Host ('   /\_/\    NekoBhod SDK v' + $script:Version) -ForegroundColor Magenta
    Write-Host '  ( o.o )   тонкая настройка: hosts, списки, пинг, макросы' -ForegroundColor White
    Write-Host '   > ^ <    help · writehere{privet} · del{vr} · say + joy{AR1}' -ForegroundColor DarkGray
    Write-Host ''
    if (-not (Test-Admin)) {
        Write-Host '  Режим без прав администратора: просмотр, списки и макросы доступны,' -ForegroundColor Yellow
        Write-Host '  а pin/opt/start/stop требуют запуска от администратора (NekoSDK.bat или меню [N]).' -ForegroundColor Yellow
        Write-Host ''
    }
}

function Write-Prompt {
    Write-Host 'nekob' -NoNewline -ForegroundColor Magenta
    Write-Host '@' -NoNewline -ForegroundColor DarkGray
    Write-Host 'sdk' -NoNewline -ForegroundColor Cyan
    Write-Host '> ' -NoNewline -ForegroundColor DarkGray
}

# ------------------------------------------------------------------ разбор и выполнение

function Invoke-Segment([string]$seg, [int]$depth = 0) {
    if ($depth -gt 8) { Write-Err 'слишком глубокая вложенность команд'; $script:LastOk = $false; return }
    $parsed = $null
    try {
        $parsed = Parse-Segment $seg
    } catch {
        Write-Err $_.Exception.Message
        Write-SdkLog ('parse error: ' + $seg + ' — ' + $_.Exception.Message)
        $script:LastOk = $false; return
    }
    if (-not $parsed) { $script:LastOk = $true; return }
    $verb = $parsed.Verb
    $rawArgs = $parsed.Args
    try {
        switch ($verb) {
            'help' { Show-HelpCmd $rawArgs; return }
            { $_ -in @('ver', 'version', 'about') } { Show-Version; return }
            'status' { Show-Status; return }
            { $_ -in @('start', 'stop', 'restart') } { Invoke-EngineAction $verb; return }
            'ping' { Invoke-Ping $rawArgs; return }
            'test' { Invoke-UrlTest $rawArgs; return }
            { $_ -in @('opt', 'apply') } { Invoke-MultiFastPing 'apply' $rawArgs; return }
            'bench' { Invoke-MultiFastPing 'bench' $rawArgs; return }
            { $_ -in @('unpin', 'unopt', 'remove') } { Invoke-UnpinCmd $rawArgs; return }
            'pin' { Invoke-PinCmd $rawArgs; return }
            'add' { Invoke-MultiAdd $rawArgs; return }
            'del' { Invoke-MultiRemove $rawArgs; return }
            'skip' { Invoke-MultiSkip $rawArgs; return }
            'unskip' { Invoke-MultiUnskip $rawArgs; return }
            'skipip' { Invoke-MultiSkipIp $rawArgs; return }
            'unskipip' { Invoke-MultiUnskipIp $rawArgs; return }
            'show' { Show-Target $rawArgs; return }
            'autofix' { Invoke-AutofixCmd $rawArgs; return }
            'lists' { Invoke-ListsCmd $rawArgs; return }
            'run' { Invoke-ScriptFile $rawArgs; return }
            { $_ -in @('writehere', 'say', 'echo', 'print') } { Write-Say $verb $rawArgs; return }
            'joy' {
                if ($script:macros.ContainsKey('joy')) { Invoke-Macro 'joy' $rawArgs $depth; return }
                Write-Joy $rawArgs; return
            }
            { $_ -in @('clear', 'cls') } {
                try { Clear-Host } catch { try { [Console]::Clear() } catch { } }
                $script:LastOk = $true; return
            }
            { $_ -in @('exit', 'quit', 'q') } { $script:ShouldExit = $true; $script:LastOk = $true; return }
            'def' { Set-MacroDef $rawArgs; return }
            'undef' { Remove-MacroDef $rawArgs; return }
            { $_ -in @('defs', 'macros') } { Show-Macros; return }
            default {
                if ($script:macros.ContainsKey($verb)) { Invoke-Macro $verb $rawArgs $depth; return }
                Write-Err ('неизвестная команда «' + $verb + '». Подсказка: help или help{' + $verb + '}')
                Write-SdkLog ('unknown command: ' + $verb)
                $script:LastOk = $false; return
            }
        }
    } catch {
        Write-Err ('ошибка выполнения «' + $seg + '»: ' + $_.Exception.Message)
        Write-SdkLog ('error ' + $seg + ': ' + $_.Exception.Message)
        $script:LastOk = $false
    }
}

function Invoke-InputLine([string]$line, [int]$depth = 0) {
    if ($null -eq $line) { $script:LastOk = $true; return }
    $text = $line.Trim()
    if (-not $text -or $text.StartsWith('#')) { $script:LastOk = $true; return }
    if ($text -eq '?') { $text = 'help' }
    $segs = @()
    try {
        $segs = @(Split-Commands $text)
    } catch {
        Write-Err $_.Exception.Message
        Write-SdkLog ('syntax: ' + $text + ' — ' + $_.Exception.Message)
        $script:LastOk = $false; return
    }
    $allOk = $true
    foreach ($s in $segs) {
        if ($script:ShouldExit) { break }
        Invoke-Segment $s $depth
        if (-not $script:LastOk) { $allOk = $false }
    }
    $script:LastOk = $allOk
}

function Invoke-InputText([string]$text, [int]$depth = 0) {
    $allOk = $true
    if ($null -eq $text) { $script:LastOk = $true; return }
    foreach ($rawLine in ($text -split "`r?`n")) {
        if ($script:ShouldExit) { break }
        $line = $rawLine.Trim()
        if (-not $line -or $line.StartsWith('#')) { continue }
        Write-SdkLog ('> ' + $line)
        Invoke-InputLine $line $depth
        if (-not $script:LastOk) { $allOk = $false }
    }
    $script:LastOk = $allOk
}

# ------------------------------------------------------------------ запуск

Load-Macros

if ($Exec) {
    Invoke-InputText $Exec 0
    if ($script:LastOk) { exit 0 } else { exit 1 }
}

if (-not $NoBanner) { Show-Banner }

while (-not $script:ShouldExit) {
    Write-Prompt
    $line = $null
    try { $line = [Console]::In.ReadLine() } catch { $line = $null }
    if ($null -eq $line) { Write-Host ''; break }
    $t = $line.Trim()
    if (-not $t) { continue }
    Write-SdkLog ('> ' + $t)
    Invoke-InputLine $t 0
}

if (-not $NoBanner) {
    Write-Host '  Выход из SDK. Обход, если был запущен, продолжает работать.' -ForegroundColor DarkGray
}
exit 0
