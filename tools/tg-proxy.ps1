param(
    [switch]$NoOpen,
    [switch]$Status
)

# Telegram in Russia is blocked by IP: TCP SYN to Telegram DCs is dropped, so
# DPI tricks (zapret / winws2) cannot help. The working fix is a local MTProto
# proxy that tunnels the same encrypted traffic over WebSocket through
# Cloudflare. We use Flowseal's TgWsProxy (MIT), download it on first use,
# run it in portable mode next to this folder, and open Telegram with a
# ready tg://proxy link.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$logs = Join-Path $root 'logs'
$tgDir = Join-Path $root 'tools\tgws'
$dataDir = Join-Path $tgDir 'TgWsProxy_data'
$cfgPath = Join-Path $dataDir 'config.json'
$linkFile = Join-Path $logs 'tg-link.txt'

New-Item -ItemType Directory -Path $logs -Force | Out-Null
New-Item -ItemType Directory -Path $tgDir -Force | Out-Null

function Write-Step([string]$text) {
    Write-Host ('  ' + $text)
}

function Get-Json([string]$url) {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
    } catch { }
    try {
        $wc = New-Object Net.WebClient
        $wc.Headers.Add('User-Agent', 'NekoBhod')
        $wc.Headers.Add('Accept', 'application/vnd.github+json')
        $wc.Encoding = [Text.Encoding]::UTF8
        return ($wc.DownloadString($url) | ConvertFrom-Json)
    } catch { }
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (Test-Path $curl) {
        $raw = & $curl -sL --ssl-no-revoke --noproxy '*' --max-time 25 -H 'User-Agent: NekoBhod' -H 'Accept: application/vnd.github+json' $url 2>$null
        if ($raw) {
            try { return (($raw -join "`n") | ConvertFrom-Json) } catch { }
        }
    }
    return $null
}

function Save-File([string]$url, [string]$path) {
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (Test-Path $curl) {
        & $curl -L --ssl-no-revoke --retry 3 --connect-timeout 15 --progress-bar -o $path $url
        if ((Test-Path $path) -and ((Get-Item $path).Length -gt 1048576)) { return $true }
    }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
        $wc = New-Object Net.WebClient
        $wc.Headers.Add('User-Agent', 'NekoBhod')
        $wc.DownloadFile($url, $path)
        return ((Test-Path $path) -and ((Get-Item $path).Length -gt 1048576))
    } catch {
        return $false
    }
}

function Test-Port([string]$hostName, [int]$port, [int]$timeoutMs = 700) {
    $client = New-Object Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect($hostName, $port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($timeoutMs)) { return $false }
        $client.EndConnect($async)
        return $true
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Get-ProxyProcess {
    return @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'TgWsProxy*' })
}

function New-Secret {
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $bytes = New-Object byte[] 16
        $rng.GetBytes($bytes)
        return (-join ($bytes | ForEach-Object { $_.ToString('x2') }))
    } finally {
        $rng.Dispose()
    }
}

function Read-Config {
    if (-not (Test-Path -LiteralPath $cfgPath)) { return $null }
    try {
        return (Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Write-Config($cfg) {
    New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
    $json = $cfg | ConvertTo-Json -Depth 6
    # Python reads this file as UTF-8 without BOM.
    [IO.File]::WriteAllText($cfgPath, $json, (New-Object Text.UTF8Encoding($false)))
}

function Get-ProxyAssetName {
    if ([Environment]::OSVersion.Version.Major -eq 6) {
        return 'TgWsProxy_windows_7_64bit.exe'
    }
    return 'TgWsProxy_windows.exe'
}

function Get-ReleaseAssetUrl([string]$repo, [long]$minBytes, [string]$pattern) {
    $releases = Get-Json ("https://api.github.com/repos/{0}/releases?per_page=10" -f $repo)
    if (-not $releases) { return $null }
    foreach ($rel in @($releases)) {
        foreach ($asset in @($rel.assets)) {
            if ($asset.name -like $pattern -and $asset.size -gt $minBytes) {
                return $asset.browser_download_url
            }
        }
    }
    return $null
}

function Install-ProxyExe {
    $asset = Get-ProxyAssetName
    $exePath = Join-Path $tgDir $asset
    if (Test-Path -LiteralPath $exePath) { return $exePath }

    Write-Host ''
    Write-Step 'Первый запуск: скачиваю TgWsProxy (около 21 МБ) с GitHub...'
    $url = Get-ReleaseAssetUrl 'Flowseal/tg-ws-proxy' 5000000 '*windows*.exe'
    if (-not $url) {
        Write-Step 'Не удалось получить ссылку на TgWsProxy (GitHub недоступен).'
        return $null
    }
    $tmp = Join-Path $env:TEMP ('tgws-' + [Guid]::NewGuid().ToString('N') + '.exe')
    if (-not (Save-File $url $tmp)) {
        Write-Step 'Не удалось скачать TgWsProxy. Проверьте интернет и повторите.'
        if (Test-Path $tmp) { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
        return $null
    }
    Move-Item -LiteralPath $tmp -Destination $exePath -Force
    Write-Step ('Готово: tools\tgws\' + $asset)
    return $exePath
}

function Get-TelegramExe {
    $candidates = @(
        (Join-Path $root 'tools\telegram\Telegram.exe'),
        (Join-Path $env:LOCALAPPDATA 'Telegram Desktop\Telegram.exe'),
        (Join-Path $env:APPDATA 'Telegram Desktop\Telegram.exe')
    )
    if ($env:ProgramFiles) { $candidates += (Join-Path $env:ProgramFiles 'Telegram Desktop\Telegram.exe') }
    if (${env:ProgramFiles(x86)}) { $candidates += (Join-Path ${env:ProgramFiles(x86)} 'Telegram Desktop\Telegram.exe') }
    foreach ($path in $candidates) {
        if ($path -and (Test-Path -LiteralPath $path)) { return $path }
    }
    foreach ($key in @('HKCU:\Software\Classes\tg\shell\open\command',
                       'HKLM:\Software\Classes\tg\shell\open\command')) {
        if (Test-Path $key) {
            try {
                $command = (Get-ItemProperty -Path $key).'(default)'
                $match = [regex]::Match([string]$command, '"([^"]+\.exe)"')
                if ($match.Success -and (Test-Path -LiteralPath $match.Groups[1].Value)) {
                    return $match.Groups[1].Value
                }
            } catch { }
        }
    }
    return $null
}

function Install-TelegramPortable {
    $target = Join-Path $root 'tools\telegram'
    Write-Host ''
    Write-Step 'Telegram Desktop не установлен.'
    $answer = Read-Host '  Скачать портативный Telegram (~88 МБ)? [y/N]'
    if ($answer -notmatch '^[YyДд]') {
        Write-Step 'Пропускаю. Установите Telegram и нажмите [T] снова.'
        Write-Step 'https://desktop.telegram.org'
        return $null
    }

    $url = Get-ReleaseAssetUrl 'telegramdesktop/tdesktop' 20000000 'td-portable-win-x64-*.zip'
    if (-not $url) {
        Write-Step 'Не удалось получить ссылку на Telegram (GitHub недоступен).'
        return $null
    }
    $zip = Join-Path $env:TEMP ('td-portable-' + [Guid]::NewGuid().ToString('N') + '.zip')
    Write-Step 'Скачиваю Telegram...'
    if (-not (Save-File $url $zip)) {
        Write-Step 'Не удалось скачать Telegram.'
        if (Test-Path $zip) { Remove-Item $zip -Force -ErrorAction SilentlyContinue }
        return $null
    }

    New-Item -ItemType Directory -Path $target -Force | Out-Null
    Write-Step 'Распаковываю...'
    try {
        Expand-Archive -LiteralPath $zip -DestinationPath $target -Force
    } catch {
        $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
        if (Test-Path $tar) {
            & $tar -xf $zip -C $target
        } else {
            Write-Step ('Не удалось распаковать архив: ' + $_.Exception.Message)
            Remove-Item $zip -Force -ErrorAction SilentlyContinue
            return $null
        }
    }
    Remove-Item $zip -Force -ErrorAction SilentlyContinue

    $exe = Get-ChildItem -LiteralPath $target -Filter 'Telegram.exe' -Recurse -File -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $exe) {
        Write-Step 'В архиве не найден Telegram.exe.'
        return $null
    }
    Write-Step ('Готово: ' + $exe.FullName)
    return $exe.FullName
}

function Register-TelegramHandler([string]$exePath) {
    $classKey = 'HKCU:\Software\Classes\tg'
    $commandKey = Join-Path $classKey 'shell\open\command'
    if (Test-Path -LiteralPath $commandKey) { return }
    try {
        New-Item -Path $classKey -Force | Out-Null
        Set-ItemProperty -Path $classKey -Name '(default)' -Value 'URL:Telegram Link'
        New-ItemProperty -Path $classKey -Name 'URL Protocol' -Value '' -PropertyType String -Force | Out-Null
        New-Item -Path $commandKey -Force | Out-Null
        Set-ItemProperty -Path $commandKey -Name '(default)' -Value ('"{0}" "%1"' -f $exePath)
    } catch { }
}

function Get-ConfigOrCreate {
    $cfg = Read-Config
    if (-not $cfg) {
        $cfg = [ordered]@{
            port = 1443
            host = '127.0.0.1'
            secret = (New-Secret)
            dc_ip = @('2:149.154.167.220', '4:149.154.167.220')
            verbose = $false
            check_updates = $false
            log_max_mb = 5
            buf_kb = 256
            pool_size = 4
            cfproxy = $true
            h2 = $true
            cfproxy_user_domain_enabled = $false
            cfproxy_user_domain = @()
            cfproxy_worker_enabled = $false
            cfproxy_worker_domain = @()
            force_test_dc = $false
            no_secure = $false
            appearance = 'auto'
            language = 'ru'
            autostart = $false
        }
        Write-Config $cfg
        return $cfg
    }
    if (-not $cfg.secret -or $cfg.secret.Length -ne 32) {
        $cfg | Add-Member -NotePropertyName secret -NotePropertyValue (New-Secret) -Force
        Write-Config $cfg
    }
    return $cfg
}

# ---------------------------------------------------------------- main

$running = Get-ProxyProcess
$cfg = Get-ConfigOrCreate
$port = 1443
if ($cfg.port) { $port = [int]$cfg.port }
$hostName = '127.0.0.1'
if ($cfg.host) { $hostName = [string]$cfg.host }
$secret = [string]$cfg.secret
$link = 'tg://proxy?server={0}&port={1}&secret=dd{2}' -f $hostName, $port, $secret
[IO.File]::WriteAllText($linkFile, $link + "`r`n", (New-Object Text.UTF8Encoding($false)))

if ($Status) {
    if ($running.Count -gt 0 -and (Test-Port $hostName $port)) {
        Write-Host ('RUNNING 127.0.0.1:{0}' -f $port)
        exit 0
    }
    Write-Host 'STOPPED'
    exit 1
}

Write-Host ''
if ($running.Count -eq 0) {
    $exe = Install-ProxyExe
    if (-not $exe) { exit 2 }

    Write-Step ('Запускаю TgWsProxy на {0}:{1}...' -f $hostName, $port)
    $proc = Start-Process -FilePath $exe -ArgumentList '--portable' -WorkingDirectory $tgDir -PassThru
    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        if (Test-Port $hostName $port) { $ready = $true; break }
        Start-Sleep -Milliseconds 500
    }
    if (-not $ready) {
        Write-Step 'Прокси не поднялся за 20 секунд.'
        $logPath = Join-Path $dataDir 'proxy.log'
        if (Test-Path $logPath) {
            Write-Host ''
            Write-Step 'Последние строки лога:'
            Get-Content -LiteralPath $logPath -Tail 12 | ForEach-Object { Write-Host ('    ' + $_) }
        }
        exit 3
    }
    Write-Step 'TgWsProxy запущен (иконка в трее).'
} else {
    if (-not (Test-Port $hostName $port)) {
        Write-Step 'TgWsProxy уже запущен, жду порт...'
        for ($i = 0; $i -lt 20 -and -not (Test-Port $hostName $port); $i++) { Start-Sleep -Milliseconds 500 }
    }
    if (-not (Test-Port $hostName $port)) {
        Write-Step ('TgWsProxy запущен, но {0}:{1} не отвечает.' -f $hostName, $port)
        $logPath = Join-Path $dataDir 'proxy.log'
        if (Test-Path $logPath) {
            Write-Host ''
            Write-Step 'Последние строки лога:'
            Get-Content -LiteralPath $logPath -Tail 12 | ForEach-Object { Write-Host ('    ' + $_) }
        }
        Write-Step 'Выйдите из TgWsProxy в трее (Exit) и нажмите [T] снова.'
        exit 3
    }
    Write-Step ('TgWsProxy уже работает на {0}:{1}.' -f $hostName, $port)
}

Write-Host ''
Write-Step ('Прокси для Telegram: {0}:{1}' -f $hostName, $port)
Write-Step ('Секрет: dd{0}' -f $secret)
Write-Step 'Ссылка сохранена: logs\tg-link.txt'

$tgExe = Get-TelegramExe
if (-not $tgExe -and -not $NoOpen) {
    $tgExe = Install-TelegramPortable
}

if ($tgExe) { Register-TelegramHandler $tgExe }

if (-not $NoOpen) {
    if (-not $tgExe) {
        Write-Host ''
        Write-Step 'Telegram не найден. Установите его: https://desktop.telegram.org'
        Write-Step 'Затем нажмите [T] снова — прокси подключится автоматически.'
    } else {
        Write-Host ''
        Write-Step 'Открываю Telegram...'
        try {
            Start-Process -FilePath $tgExe -ArgumentList ('"{0}"' -f $link)
        } catch {
            Write-Step 'Не удалось запустить Telegram автоматически.'
        }
        Write-Host ''
        Write-Step 'В Telegram нажмите "Включить прокси" (Enable proxy).'
    }
}

Write-Host ''
Write-Step 'Если Telegram просит настроить вручную:'
Write-Step ('  Тип: MTProto, сервер: {0}, порт: {1}' -f $hostName, $port)
Write-Step ('  Секрет: dd{0}' -f $secret)
Write-Host ''
Write-Step 'Прокси можно выключить в Telegram: Настройки - Продвинутые -'
Write-Step 'Тип соединения. Сам TgWsProxy живёт в трее, выход - через его меню.'
exit 0
