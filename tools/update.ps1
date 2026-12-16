param(
    [switch]$Apply
)

# Проверка обновлений: движок zapret2 и прокси TgWsProxy.
# У zapret2 нет готового windows-архива в релизах (только исходники), поэтому
# движок скрипт не подменяет: он показывает, что вышло нового, и даёт ссылку.
# TgWsProxy — один exe, его скрипт обновляет сам.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$stateFile = Join-Path $root 'config\update.state'
$tgDir = Join-Path $root 'tools\tgws'
$tgExe = Join-Path $tgDir 'TgWsProxy_windows.exe'
$tgExe7 = Join-Path $tgDir 'TgWsProxy_windows_7_64bit.exe'
$curl = Join-Path $env:SystemRoot 'System32\curl.exe'

function Write-Step([string]$text) {
    Write-Host ('  ' + $text)
}

function Get-Json([string]$url) {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
        $wc = New-Object Net.WebClient
        $wc.Headers.Add('User-Agent', 'NekoBhod')
        $wc.Headers.Add('Accept', 'application/vnd.github+json')
        $wc.Encoding = [Text.Encoding]::UTF8
        return ($wc.DownloadString($url) | ConvertFrom-Json)
    } catch { }
    if (Test-Path $curl) {
        $raw = & $curl -sL --ssl-no-revoke --noproxy '*' --max-time 25 -H 'User-Agent: NekoBhod' -H 'Accept: application/vnd.github+json' $url 2>$null
        if ($raw) {
            try { return (($raw -join "`n") | ConvertFrom-Json) } catch { }
        }
    }
    return $null
}

function Read-State {
    $s = @{}
    if (Test-Path $stateFile) {
        foreach ($line in [IO.File]::ReadAllLines($stateFile, [Text.Encoding]::UTF8)) {
            $i = $line.IndexOf('=')
            if ($i -gt 0) { $s[$line.Substring(0, $i).Trim()] = $line.Substring($i + 1).Trim() }
        }
    }
    return $s
}

function Save-State($s) {
    $lines = @()
    foreach ($k in ($s.Keys | Sort-Object)) { $lines += ('{0}={1}' -f $k, $s[$k]) }
    [IO.File]::WriteAllText($stateFile, (($lines -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($false)))
}

function Get-LocalTgws {
    $exe = if (Test-Path $tgExe7) { $tgExe7 } else { $tgExe }
    if (Test-Path $exe) {
        $v = (Get-Item $exe).VersionInfo.FileVersion
        if ($v) { return ('v' + ($v -replace '\.0$', '')) }
        return 'неизвестно'
    }
    return 'нет'
}

function Get-LocalZapret {
    $f = Join-Path $root 'config\engine.version'
    if (Test-Path $f) {
        $v = (Get-Content -LiteralPath $f -Raw).Trim()
        if ($v) { return $v }
    }
    return 'неизвестно'
}

$state = Read-State

Write-Host ''
Write-Step 'Проверяю обновления на GitHub...'

$zap = Get-Json 'https://api.github.com/repos/bol-van/zapret2/releases/latest'
$tg = Get-Json 'https://api.github.com/repos/Flowseal/tg-ws-proxy/releases/latest'

if (-not $zap -and -not $tg) {
    Write-Host ''
    Write-Step 'Не удалось связаться с GitHub. Проверьте интернет и повторите.'
    exit 2
}

$zapTag = if ($zap) { $zap.tag_name } else { '?' }
$zapDate = if ($zap) { ([datetime]$zap.published_at).ToString('yyyy-MM-dd') } else { '?' }
$tgTag = if ($tg) { $tg.tag_name } else { '?' }
$localTg = Get-LocalTgws
$localZap = Get-LocalZapret

Write-Host ''
Write-Host ('  {0,-24} {1,-16} {2}' -f 'Компонент', 'У вас', 'На GitHub')
Write-Host ('  {0,-24} {1,-16} {2}' -f '------------------------', '----------------', '----------------')
Write-Host ('  {0,-24} {1,-16} {2}' -f 'zapret2 (движок)', $localZap, ($zapTag + ' / ' + $zapDate))
Write-Host ('  {0,-24} {1,-16} {2}' -f 'TgWsProxy (Telegram)', $localTg, $tgTag)

# ---- TgWsProxy ----
$tgNewer = $false
if ($tg -and $localTg -notin @('нет', 'неизвестно')) {
    try {
        $tgNewer = ([version]($tgTag.TrimStart('v'))) -gt ([version]($localTg.TrimStart('v')))
    } catch { $tgNewer = $false }
}

if ($tgNewer) {
    if (-not $Apply) {
        Write-Host ''
        Write-Step ('TgWsProxy: доступна новая версия {0} (у вас {1}).' -f $tgTag, $localTg)
        Write-Step 'Обновить: [U] и ответить y (или tools\update.ps1 -Apply).'
    } else {
        $assetName = if (Test-Path $tgExe7) { 'TgWsProxy_windows_7_64bit.exe' } else { 'TgWsProxy_windows.exe' }
        $asset = $tg.assets | Where-Object { $_.name -eq $assetName } | Select-Object -First 1
        if (-not $asset) { $asset = $tg.assets | Where-Object { $_.name -eq 'TgWsProxy_windows.exe' } | Select-Object -First 1 }
        if (-not $asset) {
            Write-Host ''
            Write-Step 'В релизе нет windows-сборки, обновление пропущено.'
        } else {
            Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'TgWsProxy*' } | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 1
            $target = Join-Path $tgDir $assetName
            Write-Host ''
            Write-Step ('Качаю ' + $asset.name + ' (' + [math]::Round($asset.size / 1MB) + ' МБ)...')
            $ok = $false
            if (Test-Path $curl) {
                & $curl -L --ssl-no-revoke --retry 3 --connect-timeout 15 --progress-bar -o $target $asset.browser_download_url
                $ok = ((Test-Path $target) -and ((Get-Item $target).Length -gt 10485760))
            }
            if (-not $ok) {
                Write-Step 'Скачать не удалось. Попробуйте позже или через [T] -> [1].'
            } else {
                Write-Step 'Готово: TgWsProxy обновлён. Откройте Telegram: [T] -> [1].'
            }
        }
    }
} elseif ($localTg -eq 'нет') {
    Write-Host ''
    Write-Step 'TgWsProxy не установлен — он скачается сам при [T] -> [1].'
} else {
    Write-Host ''
    Write-Step 'TgWsProxy: обновлений нет.'
}

# ---- zapret2 ----
if ($zapTag -ne '?') {
    Write-Host ''
    if ($localZap -eq 'неизвестно') {
        Write-Step ('На GitHub вышел {0}. Версия локального движка неизвестна:' -f $zapTag)
        Write-Step 'замените winws2.exe, lua\ и files\ из релиза, затем [3].'
    } elseif ($localZap -eq $zapTag) {
        Write-Step ('zapret2: обновлений нет (у вас {0}).' -f $localZap)
    } else {
        $newer = $false
        try { $newer = ([version]($zapTag.TrimStart('v'))) -gt ([version]($localZap.TrimStart('v'))) } catch { }
        if ($newer) {
            Write-Step ('zapret2: у вас {0}, на GitHub {1}.' -f $localZap, $zapTag)
            Write-Step 'Готового windows-exe у проекта нет — движок собирается из исходников:'
            Write-Step ('https://github.com/bol-van/zapret2/archive/refs/tags/' + $zapTag + '.zip')
            Write-Step 'После сборки замените winws2.exe, lua\ и files\, затем [3].'
        } else {
            Write-Step ('zapret2: у вас {0} — это новее GitHub-релиза ({1}).' -f $localZap, $zapTag)
        }
    }
}

if ($tgTag -ne '?') { $state['seen_tg'] = $tgTag }
$state['checked'] = (Get-Date).ToString('yyyy-MM-dd HH:mm')
Save-State $state

Write-Host ''
Write-Step ('Состояние проверки: ' + $stateFile)
Write-Host ''
exit 0
