param(
    [switch]$Apply,
    [switch]$Startup,
    [switch]$Check,
    [switch]$InstallApp
)

# Проверка обновлений NekoBход, zapret2 и TgWsProxy.
#
#   tools\update.ps1            полная проверка; если есть новая версия
#                               NekoBход или TgWsProxy — спросить «да/нет»
#                               и скачать/запустить установщик;
#   tools\update.ps1 -Startup   тихая ежедневная проверка при запуске
#                               NekoBход (без таблицы, только вопрос при
#                               наличии новой версии приложения);
#   tools\update.ps1 -Check     без вопросов; коды выхода:
#                               0 — обновлений нет, 10 — новое приложение,
#                               11 — новый TgWsProxy, 2 — нет связи;
#   tools\update.ps1 -Apply     без вопросов обновить только TgWsProxy
#                               (совместимость с прежним поведением).
#
# Версия приложения хранится в файле VERSION в корне. Установщик
# NekoBhod-Setup.exe проверяется по SHA-256 из GitHub API (digest) или из
# docs\version.json на сайте. Код выхода 20 = установщик приложения запущен.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$stateFile = Join-Path $root 'config\update.state'
$tgDir = Join-Path $root 'tools\tgws'
$tgExe = Join-Path $tgDir 'TgWsProxy_windows.exe'
$tgExe7 = Join-Path $tgDir 'TgWsProxy_windows_7_64bit.exe'
$curl = Join-Path $env:SystemRoot 'System32\curl.exe'
$siteUrl = 'https://wyou25f.github.io/nekoobhod/'
$apiLatest = 'https://api.github.com/repos/wyou25f/nekoobhod/releases/latest'

function Write-Step([string]$text) {
    Write-Host ('  ' + $text)
}

function Get-Json([string]$url, [int]$timeoutSec = 20) {
    $obj = $null
    if (Test-Path -LiteralPath $curl) {
        $raw = & $curl -sL --ssl-no-revoke --noproxy '*' --max-time $timeoutSec -H 'User-Agent: NekoBhod' -H 'Accept: application/vnd.github+json' $url 2>$null
        $code = $LASTEXITCODE
        if ($code -eq 0 -and $raw) {
            try { $obj = (($raw -join "`n") | ConvertFrom-Json) } catch { $obj = $null }
        }
    }
    if (-not $obj) {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
            $req = [Net.HttpWebRequest]::Create($url)
            $req.UserAgent = 'NekoBhod'
            $req.Accept = 'application/vnd.github+json'
            $req.Timeout = $timeoutSec * 1000
            $resp = $req.GetResponse()
            try {
                $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
                $txt = $sr.ReadToEnd()
                $sr.Close()
            } finally { $resp.Close() }
            $obj = ($txt | ConvertFrom-Json)
        } catch { $obj = $null }
    }
    # GitHub при превышении лимита запросов отдаёт JSON с message вместо релиза.
    if ($obj -and ($obj.PSObject.Properties.Name -contains 'message') -and -not ($obj.PSObject.Properties.Name -contains 'tag_name')) { return $null }
    return $obj
}

function Read-State {
    $s = @{}
    if (Test-Path -LiteralPath $stateFile) {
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
    try { [IO.File]::WriteAllText($stateFile, (($lines -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($false))) } catch { }
}

function Read-AppVersion {
    $f = Join-Path $root 'VERSION'
    if (Test-Path -LiteralPath $f) {
        $v = ([IO.File]::ReadAllText($f, [Text.Encoding]::UTF8)).Trim().TrimStart([char[]]'vV')
        if ($v -match '^\d+(\.\d+)*$') { return $v }
    }
    return '3.0'
}

function Normalize-Tag([string]$tag) {
    if (-not $tag) { return '' }
    return $tag.Trim().TrimStart([char[]]'vV')
}

function Test-Newer([string]$remote, [string]$local) {
    $r = Normalize-Tag $remote
    $l = Normalize-Tag $local
    if (-not $r -or -not $l) { return $false }
    if ($r -notmatch '^\d+(\.\d+)*$' -or $l -notmatch '^\d+(\.\d+)*$') { return $false }
    try { return ([version]$r -gt [version]$l) } catch { return ($r -ne $l) }
}

function Get-RemoteManifest([int]$timeoutSec = 12, [switch]$SiteOnly) {
    if ($script:remoteManifestLoaded) { return $script:remoteManifest }
    $script:remoteManifestLoaded = $true
    $script:remoteManifest = $null
    $urls = @(($siteUrl + 'version.json'))
    if (-not $SiteOnly) { $urls += 'https://raw.githubusercontent.com/wyou25f/nekoobhod/main/docs/version.json' }
    foreach ($u in $urls) {
        $m = Get-Json $u $timeoutSec
        if ($m -and $m.version) { $script:remoteManifest = $m; break }
    }
    return $script:remoteManifest
}

function Get-ManifestRelease([int]$timeoutSec = 12, [switch]$SiteOnly) {
    # Запасной вариант, когда GitHub API недоступен или исчерпан лимит запросов:
    # релиз собирается из docs\version.json (версия, тег, ссылки и SHA-256).
    $m = Get-RemoteManifest $timeoutSec -SiteOnly:$SiteOnly
    if (-not $m) { return $null }
    $tag = ''
    if ($m.tag) { $tag = [string]$m.tag }
    elseif ($m.version) { $tag = 'v' + ([string]$m.version).TrimStart([char[]]'vV') }
    if (-not $tag) { return $null }
    $assets = @()
    foreach ($a in @($m.assets)) {
        if (-not $a -or -not $a.name) { continue }
        $url = ''
        if ($a.url) { $url = [string]$a.url }
        elseif ($a.github_url) { $url = [string]$a.github_url }
        if (-not $url) { continue }
        $digest = ''
        if ($a.sha256) { $digest = 'sha256:' + ([string]$a.sha256).Trim().ToLowerInvariant() }
        $size = 0
        try { if ($a.size) { $size = [long]$a.size } } catch { $size = 0 }
        $assets += [pscustomobject]@{
            name = [string]$a.name
            size = $size
            browser_download_url = $url
            digest = $digest
        }
    }
    if ($assets.Count -eq 0) { return $null }
    $pub = $null
    if ($m.released) { $pub = [string]$m.released }
    return [pscustomobject]@{ tag_name = $tag; published_at = $pub; assets = $assets; source = 'manifest' }
}

function Get-AppRelease([int]$timeoutSec = 15, [switch]$FastManifest) {
    $rel = Get-Json $apiLatest $timeoutSec
    if ($rel -and $rel.tag_name) { return $rel }
    if ($FastManifest) { return (Get-ManifestRelease 3 -SiteOnly) }
    return (Get-ManifestRelease)
}

function Get-LocalTgws {
    $exe = if (Test-Path -LiteralPath $tgExe7) { $tgExe7 } else { $tgExe }
    if (Test-Path -LiteralPath $exe) {
        $v = (Get-Item -LiteralPath $exe).VersionInfo.FileVersion
        if ($v) { return ('v' + ($v -replace '\.0$', '')) }
        return 'неизвестно'
    }
    return 'нет'
}

function Get-LocalZapret {
    $f = Join-Path $root 'config\engine.version'
    if (Test-Path -LiteralPath $f) {
        $v = (Get-Content -LiteralPath $f -Raw -Encoding UTF8).Trim()
        if ($v) { return $v }
    }
    return 'неизвестно'
}

function Ask-YesNo([string]$menuId, [string]$question) {
    $nkb = Join-Path $root 'tools\nkb.exe'
    $interactive = $true
    try {
        if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { $interactive = $false }
    } catch { $interactive = $false }
    if ($interactive -and $menuId -and (Test-Path -LiteralPath $nkb)) {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('nkb-ask-' + [guid]::NewGuid().ToString('N') + '.txt')
        try {
            & $nkb ui pick $menuId $tmp 2>$null
            $rc = $LASTEXITCODE
            if ($rc -eq 0 -and (Test-Path -LiteralPath $tmp)) {
                $ans = ([IO.File]::ReadAllText($tmp, [Text.Encoding]::UTF8)).Trim()
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                if ($ans) { return ($ans -ieq 'y') }
            }
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        } catch { }
    }
    Write-Host ''
    Write-Host ('  ' + $question + ' (да/нет): ') -NoNewline
    $ans = Read-Host
    return ($ans -match '^(y|yes|д|да|давай|1)$')
}

function Invoke-Download([string]$url, [string]$dest, [long]$expectSize = 0) {
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $curl) {
        & $curl -L --ssl-no-revoke --noproxy '*' --retry 2 --connect-timeout 15 --max-time 300 --progress-bar -o $dest $url
        if ($LASTEXITCODE -ne 0) { return $false }
    } else {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
            $wc = New-Object Net.WebClient
            $wc.Headers.Add('User-Agent', 'NekoBhod')
            $wc.DownloadFile($url, $dest)
        } catch { return $false }
    }
    if (-not (Test-Path -LiteralPath $dest)) { return $false }
    $len = (Get-Item -LiteralPath $dest).Length
    if ($len -lt 1024) { return $false }
    if ($expectSize -gt 0 -and $len -ne $expectSize) { return $false }
    return $true
}

function Get-AppAssetHash($asset, [string]$name) {
    if ($asset -and ($asset.PSObject.Properties.Name -contains 'digest') -and $asset.digest) {
        $d = [string]$asset.digest
        if ($d -match '^sha256:([0-9a-fA-F]{64})$') { return $Matches[1].ToUpperInvariant() }
    }
    $m = Get-RemoteManifest
    if ($m) {
        foreach ($a in @($m.assets)) {
            if ($a -and ([string]$a.name -ieq $name) -and $a.sha256) { return ([string]$a.sha256).Trim().ToUpperInvariant() }
        }
    }
    return ''
}

function Install-AppUpdate($rel, [string]$tag) {
    $asset = $null
    if ($rel) { $asset = @($rel.assets | Where-Object { $_.name -eq 'NekoBhod-Setup.exe' }) | Select-Object -First 1 }
    if (-not $asset) {
        Write-Host ''
        Write-Host ('  В релизе ' + $tag + ' нет установщика. Скачайте вручную: ' + $siteUrl + 'download.html')
        return 1
    }
    $tmpDir = Join-Path ([IO.Path]::GetTempPath()) 'nekobhod-update'
    try { New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null } catch { }
    $dest = Join-Path $tmpDir 'NekoBhod-Setup.exe'
    $size = 0
    try { if ($asset.size) { $size = [long]$asset.size } } catch { $size = 0 }
    Write-Host ''
    if ($size -gt 0) {
        Write-Host ('  Качаю NekoBhod-Setup.exe ' + $tag + ' (' + [math]::Round($size / 1MB, 1) + ' МБ)...')
    } else {
        Write-Host ('  Качаю NekoBhod-Setup.exe ' + $tag + '...')
    }
    $ok = Invoke-Download ([string]$asset.browser_download_url) $dest $size
    if (-not $ok) {
        Write-Host '  Скачать не удалось. Попробуйте позже или скачайте с сайта: ' + $siteUrl + 'download.html'
        return 2
    }
    $expect = Get-AppAssetHash $asset 'NekoBhod-Setup.exe'
    $actual = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($expect -and $actual -ne $expect) {
        Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
        Write-Host ('  Хэш не совпал (ожидался ' + $expect + ', получен ' + $actual + '). Файл удалён.')
        return 3
    }
    Write-Host ('  SHA-256: ' + $actual)
    try {
        Start-Process -FilePath $dest -ArgumentList ('/D="' + $root + '"') | Out-Null
    } catch {
        try {
            Start-Process -FilePath $dest | Out-Null
        } catch {
            Write-Host ('  Не удалось запустить установщик: ' + $_.Exception.Message)
            Write-Host ('  Файл сохранён: ' + $dest)
            return 4
        }
    }
    Write-Host '  Установщик запущен: проверьте окно «NekoBход Setup».'
    return 20
}

function Ask-InstallApp($rel, [string]$tag) {
    $yes = Ask-YesNo 'update-yn' ('Скачать NekoBход ' + $tag + ' и запустить установщик?')
    if (-not $yes) {
        Write-Host '  Хорошо, оставляю текущую версию. Проверю снова позже.'
        return 0
    }
    return (Install-AppUpdate $rel $tag)
}

function Invoke-DownloadTgws($tg) {
    if (-not $tg -or -not $tg.assets) { Write-Step 'В релизе нет windows-сборки, обновление пропущено.'; return $false }
    $assetName = if (Test-Path -LiteralPath $tgExe7) { 'TgWsProxy_windows_7_64bit.exe' } else { 'TgWsProxy_windows.exe' }
    $asset = $tg.assets | Where-Object { $_.name -eq $assetName } | Select-Object -First 1
    if (-not $asset) { $asset = $tg.assets | Where-Object { $_.name -eq 'TgWsProxy_windows.exe' } | Select-Object -First 1 }
    if (-not $asset) { Write-Step 'В релизе нет windows-сборки, обновление пропущено.'; return $false }
    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'TgWsProxy*' } | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1
    if (-not (Test-Path -LiteralPath $tgDir)) { New-Item -ItemType Directory -Path $tgDir -Force | Out-Null }
    $target = Join-Path $tgDir $asset.name
    Write-Host ''
    Write-Step ('Качаю ' + $asset.name + ' (' + [math]::Round($asset.size / 1MB) + ' МБ)...')
    $ok = $false
    if (Test-Path -LiteralPath $curl) {
        & $curl -L --ssl-no-revoke --noproxy '*' --retry 3 --connect-timeout 15 --progress-bar -o $target $asset.browser_download_url
        $ok = ((Test-Path -LiteralPath $target) -and ((Get-Item -LiteralPath $target).Length -gt 10485760))
    }
    if (-not $ok) {
        Write-Step 'Скачать не удалось. Попробуйте позже или через [T] -> [1].'
        return $false
    }
    Write-Step 'Готово: TgWsProxy обновлён. Откройте Telegram: [T] -> [1].'
    return $true
}

$state = Read-State
$today = Get-Date -Format 'yyyy-MM-dd'
$appVersion = Read-AppVersion

if ($InstallApp) {
    # Тихий режим для трея: проверить последнюю версию приложения и, если она
    # новее локальной, скачать установщик с проверкой SHA-256 и запустить его.
    $rel = Get-AppRelease 15
    if (-not $rel -or -not $rel.tag_name) { exit 2 }
    $tag = [string]$rel.tag_name
    $state['app_checked'] = $today
    $state['seen_app'] = $tag
    $state['checked'] = (Get-Date).ToString('yyyy-MM-dd HH:mm')
    Save-State $state
    if (-not (Test-Newer $tag $appVersion)) { exit 0 }
    $rc = Install-AppUpdate $rel $tag
    exit $rc
}

if ($Startup) {
    # Ежедневная проверка при запуске: без таблицы и без лишних запросов.
    if ($env:NEKO_NO_UPDATE -eq '1') { exit 0 }
    if ($state['app_checked'] -eq $today) { exit 0 }
    $relApp = Get-AppRelease 4 -FastManifest
    $state['app_checked'] = $today
    if (-not $relApp -or -not $relApp.tag_name) { Save-State $state; exit 0 }
    $appTag = [string]$relApp.tag_name
    $state['seen_app'] = $appTag
    Save-State $state
    if (-not (Test-Newer $appTag $appVersion)) { exit 0 }
    Write-Host ''
    Write-Host ('  Доступна новая версия NekoBход: ' + $appTag + ' (у вас v' + $appVersion + ').') -ForegroundColor Magenta
    $rc = Ask-InstallApp $relApp $appTag
    exit $rc
}

Write-Host ''
Write-Step 'Проверяю обновления на GitHub...'

$relApp = Get-AppRelease 15
$zap = Get-Json 'https://api.github.com/repos/bol-van/zapret2/releases/latest' 15
$tg = Get-Json 'https://api.github.com/repos/Flowseal/tg-ws-proxy/releases/latest' 15

if (-not $relApp -and -not $zap -and -not $tg) {
    Write-Host ''
    Write-Step 'Не удалось связаться с GitHub. Проверьте интернет и повторите.'
    exit 2
}

$appTag = '?'
if ($relApp -and $relApp.tag_name) { $appTag = [string]$relApp.tag_name }
else {
    $m = Get-RemoteManifest
    if ($m -and $m.tag) { $appTag = [string]$m.tag }
}
$zapTag = if ($zap -and $zap.tag_name) { [string]$zap.tag_name } else { '?' }
$zapDate = if ($zap -and $zap.published_at) { ([datetime]$zap.published_at).ToString('yyyy-MM-dd') } else { '?' }
$tgTag = if ($tg -and $tg.tag_name) { [string]$tg.tag_name } else { '?' }
$localTg = Get-LocalTgws
$localZap = Get-LocalZapret

$appNewer = $false
if ($appTag -ne '?') { $appNewer = Test-Newer $appTag $appVersion }
$tgNewer = $false
if ($tg -and $localTg -notin @('нет', 'неизвестно')) { $tgNewer = Test-Newer $tgTag $localTg }

Write-Host ''
Write-Host ('  {0,-24} {1,-16} {2}' -f 'Компонент', 'У вас', 'На GitHub')
Write-Host ('  {0,-24} {1,-16} {2}' -f '------------------------', '----------------', '----------------')
Write-Host ('  {0,-24} {1,-16} {2}' -f 'NekoBход (приложение)', ('v' + $appVersion), ($appTag + $(if ($appTag -ne '?' -and $relApp -and $relApp.published_at) { ' / ' + ([datetime]$relApp.published_at).ToString('yyyy-MM-dd') } else { '' })))
Write-Host ('  {0,-24} {1,-16} {2}' -f 'zapret2 (движок)', $localZap, ($zapTag + ' / ' + $zapDate))
Write-Host ('  {0,-24} {1,-16} {2}' -f 'TgWsProxy (Telegram)', $localTg, $tgTag)

$exitCode = 0
$state['checked'] = (Get-Date).ToString('yyyy-MM-dd HH:mm')
$state['app_checked'] = $today
if ($appTag -ne '?') { $state['seen_app'] = $appTag }

# ---- NekoBход ----
if ($appNewer) {
    Write-Host ''
    Write-Host ('  NekoBход: доступна новая версия ' + $appTag + ' (у вас v' + $appVersion + ').')
    Write-Host ('  Сайт: ' + $siteUrl + 'download.html')
    if ($Check) {
        if ($exitCode -eq 0) { $exitCode = 10 }
    } elseif ($Apply) {
        Write-Host '  Обновить приложение: [U] в меню или tools\update.ps1 без -Apply.'
    } else {
        $rc = Ask-InstallApp $relApp $appTag
        if ($rc -eq 20) { Save-State $state; exit 20 }
        if ($rc -ne 0) { $exitCode = $rc }
    }
} elseif ($appTag -ne '?') {
    Write-Host ''
    if (Test-Newer $appVersion $appTag) {
        Write-Host ('  NekoBход: у вас v' + $appVersion + ' — новее GitHub-релиза (' + $appTag + ').')
    } else {
        Write-Host ('  NekoBход: обновлений нет (у вас v' + $appVersion + ').')
    }
}

# ---- TgWsProxy ----
if ($tgNewer) {
    if ($Apply) {
        $tgOk = Invoke-DownloadTgws $tg
        if (-not $tgOk -and $exitCode -eq 0) { $exitCode = 1 }
    } elseif ($Check) {
        Write-Host ''
        Write-Host ('  TgWsProxy: доступна новая версия ' + $tgTag + ' (у вас ' + $localTg + ').')
        if ($exitCode -eq 0) { $exitCode = 11 }
    } else {
        Write-Host ''
        Write-Host ('  TgWsProxy: доступна новая версия ' + $tgTag + ' (у вас ' + $localTg + ').')
        $yes = Ask-YesNo 'update-tg' ('Скачать новую версию TgWsProxy ' + $tgTag + '?')
        if ($yes) {
            $tgOk = Invoke-DownloadTgws $tg
            if (-not $tgOk -and $exitCode -eq 0) { $exitCode = 1 }
        } else {
            Write-Host '  TgWsProxy оставлен как есть.'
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
        Write-Step ('На GitHub вышел ' + $zapTag + '. Версия локального движка неизвестна:')
        Write-Step 'замените winws2.exe, lua\ и files\ из релиза, затем [3].'
    } elseif ((Normalize-Tag $localZap) -eq (Normalize-Tag $zapTag)) {
        Write-Step ('zapret2: обновлений нет (у вас ' + $localZap + ').')
    } elseif (Test-Newer $zapTag $localZap) {
        Write-Step ('zapret2: у вас ' + $localZap + ', на GitHub ' + $zapTag + '.')
        Write-Step 'Готового windows-exe у проекта нет — движок собирается из исходников:'
        Write-Step ('https://github.com/bol-van/zapret2/archive/refs/tags/' + $zapTag.TrimStart([char[]]'vV') + '.zip')
        Write-Step 'После сборки замените winws2.exe, lua\ и files\, затем [3].'
    } else {
        Write-Step ('zapret2: у вас ' + $localZap + ' — это новее GitHub-релиза (' + $zapTag + ').')
    }
    $state['seen_zapret'] = $zapTag
}
if ($tgTag -ne '?') { $state['seen_tg'] = $tgTag }
Save-State $state

if ($Check) { exit $exitCode }

Write-Host ''
Write-Step ('Состояние проверки: ' + $stateFile)
Write-Host ''
exit $exitCode
